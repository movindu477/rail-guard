// Unit tests for spoken hazard warning decision logic (speech.dart), completely
// separate from the FlutterTts plugin:
// - speaks once on a new STOP, twice at most (10 s unacknowledged repeat, silent thereafter)
// - silent off duty
// - a nearer (or newer) hazard interrupts and speaks immediately
// - a stale position produces the no-distance phrase
// - an unavailable language falls back to English and flags the one-time notice
// - CAUTION speaks once with no repeat; ARB strings match in en, si, and ta.

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:railguard_app/alarm.dart';
import 'package:railguard_app/speech.dart';
import 'package:railguard_app/voice.dart';

/// Stands in for the audioplayers plugin, which has no platform side in a unit
/// test. An AudioPlayer registers itself from its constructor without being
/// awaited, so without this its MissingPluginException lands in whichever test
/// is running at the time. Returns the calls made; nothing is ever played.
List<MethodCall> _mockAudioPlayers(TestDefaultBinaryMessenger messenger) {
  final calls = <MethodCall>[];
  final events = <EventChannel>[const EventChannel('xyz.luan/audioplayers.global/events')];
  final silent = MockStreamHandler.inline(onListen: (_, _) {});
  const channels = [
    MethodChannel('xyz.luan/audioplayers'),
    MethodChannel('xyz.luan/audioplayers.global'),
  ];
  messenger.setMockStreamHandler(events.single, silent);
  for (final c in channels) {
    messenger.setMockMethodCallHandler(c, (call) async {
      calls.add(call);
      if (call.method == 'create') {
        // Each player then listens on a channel of its own.
        final id = (call.arguments as Map)['playerId'];
        final own = EventChannel('xyz.luan/audioplayers/events/$id');
        events.add(own);
        messenger.setMockStreamHandler(own, silent);
      }
      return null;
    });
  }
  addTearDown(() {
    for (final c in channels) {
      messenger.setMockMethodCallHandler(c, null);
    }
    for (final e in events) {
      messenger.setMockStreamHandler(e, null);
    }
  });
  return calls;
}

class _RecordingTtsEngine implements TtsEngine {
  // Starts on media with unset volume so only an explicit call can pass.
  TtsAudioStream stream = TtsAudioStream.media;
  double? volume;
  double? speechRate;
  double? pitch;
  bool? awaitCompletion;

  @override
  Future<void> awaitSpeakCompletion(bool value) async {
    awaitCompletion = value;
  }

  @override
  Future<void> setAudioStream(TtsAudioStream value) async {
    stream = value;
  }

  @override
  Future<void> setVolume(double value) async {
    volume = value;
  }

  @override
  Future<void> setSpeechRate(double value) async {
    speechRate = value;
  }

  @override
  Future<void> setPitch(double value) async {
    pitch = value;
  }

  @override
  Future<bool> isLanguageAvailable(String ttsLocale) async => ttsLocale == 'en-US';

  @override
  Future<void> setLanguage(String ttsLocale) async {}

  @override
  Future<void> speak(String text) async {}

  @override
  Future<void> stop() async {}
}

final _t0 = DateTime.utc(2026, 12, 11, 6, 30, 0);

SpeechCandidate _cand({
  String id = 'h1',
  String objectType = 'person',
  SpeechTier tier = SpeechTier.stop,
  required double distanceM,
  DateTime? reportedAt,
}) =>
    SpeechCandidate(
      hazardId: id,
      objectType: objectType,
      tier: tier,
      distanceM: distanceM,
      reportedAt: reportedAt ?? _t0,
    );

SpeechLanguageSupport _probed({
  bool en = true,
  bool ta = true,
  bool si = false,
}) {
  final s = SpeechLanguageSupport();
  s.recordProbed({'en': en, 'ta': ta, 'si': si});
  return s;
}

void main() {
  group('Speech decision logic (Step 6)', () {
    test('speaks once on a new STOP, repeats once at 10 s if unacknowledged, twice at most', () {
      final planner = SpeechPlanner();
      final langs = _probed();
      final c = _cand(id: 'h-stop', objectType: 'person', distanceM: 50);

      // 1. First time reaching BRAKE NOW -> speaks once, after first alarm cycle (~1.4 s)
      final first = planner.evaluate(
        onDuty: true,
        candidates: [c],
        gpsOk: true,
        fixAt: _t0.subtract(const Duration(seconds: 2)),
        now: _t0,
        requestedLanguageCode: 'en',
        languageSupport: langs,
      );
      expect(first, isNotNull);
      expect(first!.utteranceNumber, equals(1));
      expect(first.isRepeat, isFalse);
      expect(first.interrupt, isFalse);
      expect(first.delay, equals(postSirenFirstCycleDelay));
      expect(first.phrase, equals('Brake now. Person. 50 metres ahead.'));
      expect(first.repeatCheckAfter, equals(stopRepeatInterval));

      // Before 10 s (e.g. at +5 s and +9 s) -> silent
      for (final secs in [5, 9]) {
        final mid = planner.evaluate(
          onDuty: true,
          candidates: [c],
          gpsOk: true,
          fixAt: _t0.add(Duration(seconds: secs - 1)),
          now: _t0.add(Duration(seconds: secs)),
          requestedLanguageCode: 'en',
          languageSupport: langs,
        );
        expect(mid, isNull);
      }

      // 2. At +10 s, still BRAKE NOW and unacknowledged -> speaks once more (#2)
      final second = planner.evaluate(
        onDuty: true,
        candidates: [c],
        gpsOk: true,
        fixAt: _t0.add(const Duration(seconds: 9)),
        now: _t0.add(const Duration(seconds: 10)),
        requestedLanguageCode: 'en',
        languageSupport: langs,
      );
      expect(second, isNotNull);
      expect(second!.utteranceNumber, equals(2));
      expect(second.isRepeat, isTrue);
      expect(second.repeatCheckAfter, isNull);
      expect(second.phrase, equals('Brake now. Person. 50 metres ahead.'));

      // 3. Same hazard after that (+15 s, +20 s, +60 s) -> silent forever
      for (final secs in [15, 20, 60]) {
        final after = planner.evaluate(
          onDuty: true,
          candidates: [c],
          gpsOk: true,
          fixAt: _t0.add(Duration(seconds: secs - 1)),
          now: _t0.add(Duration(seconds: secs)),
          requestedLanguageCode: 'en',
          languageSupport: langs,
        );
        expect(after, isNull);
      }
      expect(planner.utterancesFor('h-stop'), equals(maxUtterancesPerHazard));
    });

    test('acknowledged STOP does not repeat at 10 s', () {
      final planner = SpeechPlanner();
      final langs = _probed();
      final c = _cand(id: 'h-ack', objectType: 'vehicle', distanceM: 180);

      final first = planner.evaluate(
        onDuty: true,
        candidates: [c],
        gpsOk: true,
        fixAt: _t0,
        now: _t0,
        requestedLanguageCode: 'en',
        languageSupport: langs,
      );
      expect(first, isNotNull);
      expect(first!.utteranceNumber, equals(1));

      final at10s = planner.evaluate(
        onDuty: true,
        candidates: [c],
        acknowledgedIds: {'h-ack'},
        gpsOk: true,
        fixAt: _t0.add(const Duration(seconds: 9)),
        now: _t0.add(const Duration(seconds: 10)),
        requestedLanguageCode: 'en',
        languageSupport: langs,
      );
      expect(at10s, isNull);
      expect(planner.utterancesFor('h-ack'), equals(1));
    });

    test('CAUTION speaks once and never repeats', () {
      final planner = SpeechPlanner();
      final langs = _probed();
      final c = _cand(id: 'h-caut', objectType: 'animal', tier: SpeechTier.caution, distanceM: 650);

      final first = planner.evaluate(
        onDuty: true,
        candidates: [c],
        gpsOk: true,
        fixAt: _t0,
        now: _t0,
        requestedLanguageCode: 'en',
        languageSupport: langs,
      );
      expect(first, isNotNull);
      expect(first!.utteranceNumber, equals(1));
      expect(first.phrase, equals('Caution. Animal. 650 metres ahead.'));
      expect(first.repeatCheckAfter, isNull);

      for (final secs in [10, 30]) {
        expect(
          planner.evaluate(
            onDuty: true,
            candidates: [c],
            gpsOk: true,
            fixAt: _t0.add(Duration(seconds: secs)),
            now: _t0.add(Duration(seconds: secs)),
            requestedLanguageCode: 'en',
            languageSupport: langs,
          ),
          isNull,
        );
      }
    });

    test('silent off duty', () {
      final planner = SpeechPlanner();
      final langs = _probed();
      final stopC = _cand(id: 'h-off-1', objectType: 'person', distanceM: 60);
      final cautC = _cand(id: 'h-off-2', objectType: 'animal', tier: SpeechTier.caution, distanceM: 600);

      for (final secs in [0, 5, 10, 20]) {
        final d = planner.evaluate(
          onDuty: false,
          candidates: [stopC, cautC],
          gpsOk: true,
          fixAt: _t0.add(Duration(seconds: secs)),
          now: _t0.add(Duration(seconds: secs)),
          requestedLanguageCode: 'en',
          languageSupport: langs,
        );
        expect(d, isNull);
      }
      expect(planner.utterancesFor('h-off-1'), equals(0));
      expect(planner.utterancesFor('h-off-2'), equals(0));
    });

    test('a nearer hazard interrupts and speaks immediately', () {
      final planner = SpeechPlanner();
      final langs = _probed();
      final farStop = _cand(id: 'h-far', objectType: 'obstruction', distanceM: 320);

      final first = planner.evaluate(
        onDuty: true,
        candidates: [farStop],
        gpsOk: true,
        fixAt: _t0,
        now: _t0,
        requestedLanguageCode: 'en',
        languageSupport: langs,
      );
      expect(first, isNotNull);
      expect(first!.hazardId, equals('h-far'));
      expect(first.interrupt, isFalse);

      final t2 = _t0.add(const Duration(seconds: 2));
      final nearStop = _cand(
        id: 'h-near',
        objectType: 'person',
        distanceM: 90,
        reportedAt: t2,
      );
      final second = planner.evaluate(
        onDuty: true,
        candidates: [nearStop, farStop],
        gpsOk: true,
        fixAt: t2,
        now: t2,
        requestedLanguageCode: 'en',
        languageSupport: langs,
      );
      expect(second, isNotNull);
      expect(second!.hazardId, equals('h-near'));
      expect(second.interrupt, isTrue);
      expect(second.delay, equals(Duration.zero));
      expect(second.phrase, equals('Brake now. Person. 90 metres ahead.'));
    });

    test('a stale position produces the no-distance phrase', () {
      final planner = SpeechPlanner();
      final langs = _probed();
      final c = _cand(id: 'h-stale', objectType: 'person', distanceM: 50);

      final staleFix = _t0.subtract(const Duration(minutes: 3));
      final decision = planner.evaluate(
        onDuty: true,
        candidates: [c],
        gpsOk: true,
        fixAt: staleFix,
        now: _t0,
        requestedLanguageCode: 'en',
        languageSupport: langs,
      );

      expect(decision, isNotNull);
      expect(decision!.omittedStaleDistance, isTrue);
      expect(decision.phrase, equals('Brake now. Person ahead.'));
      expect(decision.phrase, isNot(contains('50')));
    });

    test('an unavailable language falls back to English and flags the notice once', () async {
      final langs = SpeechLanguageSupport();
      final probedTags = <String>[];
      await langs.probe((tag) async {
        probedTags.add(tag);
        return tag != 'si-LK';
      });
      expect(probedTags, containsAll(['en-US', 'ta-IN', 'si-LK']));
      expect(langs.isAvailable('en'), isTrue);
      expect(langs.isAvailable('ta'), isTrue);
      expect(langs.isAvailable('si'), isFalse);

      final planner = SpeechPlanner();
      final c = _cand(id: 'h-si', objectType: 'person', distanceM: 50);

      final first = planner.evaluate(
        onDuty: true,
        candidates: [c],
        gpsOk: true,
        fixAt: _t0,
        now: _t0,
        requestedLanguageCode: 'si',
        languageSupport: langs,
        catalogFor: arbSpeechCatalog,
      );
      expect(first, isNotNull);
      expect(first!.spokenLanguageCode, equals('en'));
      expect(first.ttsLocale, equals('en-US'));
      expect(first.showFallbackNoticeOnce, isTrue);
      expect(first.phrase, equals('Brake now. Person. 50 metres ahead.'));

      final t3 = _t0.add(const Duration(seconds: 3));
      final c2 = _cand(id: 'h-si-2', objectType: 'animal', distanceM: 40, reportedAt: t3);
      final second = planner.evaluate(
        onDuty: true,
        candidates: [c2, c],
        gpsOk: true,
        fixAt: t3,
        now: t3,
        requestedLanguageCode: 'si',
        languageSupport: langs,
        catalogFor: arbSpeechCatalog,
      );
      expect(second, isNotNull);
      expect(second!.spokenLanguageCode, equals('en'));
      expect(second.ttsLocale, equals('en-US'));
      expect(second.showFallbackNoticeOnce, isFalse);

      final taRes = langs.resolve('ta');
      expect(taRes.spokenLanguageCode, equals('ta'));
      expect(taRes.ttsLocale, equals('ta-IN'));
      expect(taRes.fellBackToEnglish, isFalse);
      expect(taRes.showFallbackNoticeOnce, isFalse);
    });

    test('ARB-backed catalog produces localized phrases across en, si, and ta', () {
      TestWidgetsFlutterBinding.ensureInitialized();
      for (final code in ['en', 'si', 'ta']) {
        final cat = arbSpeechCatalog(code);
        final withDist = buildSpokenWarningPhrase(
          tier: SpeechTier.stop,
          objectType: 'person',
          distanceM: 50,
          gpsOk: true,
          fixAt: _t0,
          now: _t0,
          catalog: cat,
        );
        final noDist = buildSpokenWarningPhrase(
          tier: SpeechTier.stop,
          objectType: 'person',
          distanceM: 50,
          gpsOk: true,
          fixAt: _t0.subtract(const Duration(minutes: 2)),
          now: _t0,
          catalog: cat,
        );
        expect(withDist, isNotEmpty);
        expect(noDist, isNotEmpty);
        expect(withDist, contains('50'));
        expect(noDist, isNot(contains('50')));
      }
    });

    test('sets speech volume explicitly to maximum (1.0) and routes to the alarm stream', () async {
      final fake = _RecordingTtsEngine();
      await configureWarningTts(fake);

      expect(fake.stream, equals(TtsAudioStream.alarm));
      expect(fake.stream, isNot(equals(TtsAudioStream.media)));
      expect(fake.stream, isNot(equals(TtsAudioStream.navigation)));
      expect(fake.volume, equals(1.0));
      expect(fake.speechRate, isNotNull);
      expect(fake.speechRate!, lessThan(flutterTtsDefaultSpeechRate));
      expect(fake.speechRate!, greaterThan(0.3));
      expect(fake.awaitCompletion, isTrue);
    });

    test('VoiceSpeaker.init configures Android alarm stream (USAGE_ALARM) and max volume over platform channels', () async {
      final binding = TestWidgetsFlutterBinding.ensureInitialized();
      const flutterTtsChannel = MethodChannel('flutter_tts');
      final ttsCalls = <MethodCall>[];
      final audioCalls = <MethodCall>[];
      final playerCalls = _mockAudioPlayers(binding.defaultBinaryMessenger);

      binding.defaultBinaryMessenger.setMockMethodCallHandler(flutterTtsChannel, (call) async {
        ttsCalls.add(call);
        if (call.method == 'isLanguageAvailable') return true;
        return 1;
      });
      binding.defaultBinaryMessenger.setMockMethodCallHandler(ttsAudioChannel, (call) async {
        audioCalls.add(call);
        return <String, Object>{'stream': 'alarm', 'ttsApplied': true, 'bundleApplied': true};
      });

      final prevPlatform = debugDefaultTargetPlatformOverride;
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      try {
        final alarm = Alarm();
        await alarm.init(); // waits until both players are registered
        final speaker = VoiceSpeaker(alarm: alarm);
        await speaker.init();
        speaker.dispose();
      } finally {
        debugDefaultTargetPlatformOverride = prevPlatform;
        binding.defaultBinaryMessenger.setMockMethodCallHandler(flutterTtsChannel, null);
        binding.defaultBinaryMessenger.setMockMethodCallHandler(ttsAudioChannel, null);
      }

      // Both alarm players were set up, and setting up plays nothing.
      expect(playerCalls.where((c) => c.method == 'create'), hasLength(2));
      expect(playerCalls.where((c) => c.method == 'setAudioContext'), hasLength(2));
      expect(playerCalls.where((c) => c.method == 'resume'), isEmpty);

      // 1. Stream routed to alarm (USAGE_ALARM / CONTENT_TYPE_SONIFICATION / STREAM_ALARM),
      // never left on media or routed to navigation (which uses STREAM_MUSIC on Android).
      final alarmStreamCalls = audioCalls.where((c) => c.method == 'setAlarmStream').toList();
      expect(alarmStreamCalls, isNotEmpty);
      final args = Map<String, dynamic>.from(alarmStreamCalls.first.arguments as Map);
      expect(args['usage'], equals('USAGE_ALARM'));
      expect(args['contentType'], equals('CONTENT_TYPE_SONIFICATION'));
      expect(args['stream'], equals('STREAM_ALARM'));
      expect(
        ttsCalls.where((c) => c.method == 'setAudioAttributesForNavigation'),
        isEmpty,
      );

      // 2. Volume explicitly set to maximum (1.0).
      final volumeCalls = ttsCalls.where((c) => c.method == 'setVolume').toList();
      expect(volumeCalls, hasLength(1));
      expect(volumeCalls.single.arguments, equals(1.0));

      // 3. Speech rate slowed slightly below the 0.5 default.
      final rateCalls = ttsCalls.where((c) => c.method == 'setSpeechRate').toList();
      expect(rateCalls, hasLength(1));
      expect(rateCalls.single.arguments as double, lessThan(flutterTtsDefaultSpeechRate));
    });
  });
}
