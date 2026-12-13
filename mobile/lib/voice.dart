/// Runtime TTS adapter bridging pure [SpeechPlanner] decisions to `FlutterTts`
/// on Android's alarm stream (`USAGE_ALARM` / `CONTENT_TYPE_SONIFICATION`), and
/// coordinating with [Alarm] so speech follows the first alarm cycle rather
/// than talking over the siren.
///
/// No UI mute switch exists here or anywhere else: device volume only.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_tts/flutter_tts.dart';

import 'alarm.dart';
import 'l10n/app_localizations.dart';
import 'speech.dart';
import 'ui/theme.dart';
import 'warning.dart';

/// Native method channel implemented in `MainActivity.kt` to configure
/// `FlutterTtsPlugin`'s underlying Android `TextToSpeech` with
/// `AudioAttributes.USAGE_ALARM` + `CONTENT_TYPE_SONIFICATION` and
/// `AudioManager.STREAM_ALARM`.
const MethodChannel ttsAudioChannel = MethodChannel('railguard/tts_audio');

/// Production [TtsEngine] wrapping [FlutterTts] + Android alarm-stream setup.
class FlutterTtsEngine implements TtsEngine {
  final FlutterTts _tts;
  TtsAudioStream _stream = TtsAudioStream.media;

  FlutterTtsEngine([FlutterTts? tts]) : _tts = tts ?? FlutterTts();

  TtsAudioStream get currentStream => _stream;

  bool get _isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  @override
  Future<void> awaitSpeakCompletion(bool awaitCompletion) async {
    await _tts.awaitSpeakCompletion(awaitCompletion);
  }

  @override
  Future<void> setAudioStream(TtsAudioStream stream) async {
    _stream = stream;
    if (!_isAndroid) return;
    switch (stream) {
      case TtsAudioStream.alarm:
        await ttsAudioChannel.invokeMethod<dynamic>(
          'setAlarmStream',
          const <String, String>{
            'usage': 'USAGE_ALARM',
            'contentType': 'CONTENT_TYPE_SONIFICATION',
            'stream': 'STREAM_ALARM',
          },
        );
      case TtsAudioStream.navigation:
        await _tts.setAudioAttributesForNavigation();
      case TtsAudioStream.media:
        break;
    }
  }

  @override
  Future<void> setVolume(double volume) async {
    await _tts.setVolume(volume);
  }

  @override
  Future<void> setSpeechRate(double rate) async {
    await _tts.setSpeechRate(rate);
  }

  @override
  Future<void> setPitch(double pitch) async {
    await _tts.setPitch(pitch);
  }

  @override
  Future<bool> isLanguageAvailable(String ttsLocale) async {
    final res = await _tts.isLanguageAvailable(ttsLocale);
    return res == true || res == 1;
  }

  @override
  Future<void> setLanguage(String ttsLocale) async {
    await _tts.setLanguage(ttsLocale);
  }

  @override
  Future<void> speak(String text) async {
    if (_isAndroid && _stream == TtsAudioStream.alarm) {
      // Re-apply before speaking in case the Android TTS service rebound, and
      // request transient audio focus on USAGE_ALARM rather than FlutterTts's
      // built-in focus=true (which requests focus on USAGE_MEDIA).
      try {
        await ttsAudioChannel.invokeMethod<dynamic>('setAlarmStream');
        await ttsAudioChannel.invokeMethod<dynamic>('requestAlarmFocus');
      } catch (e) {
        debugPrint('RG_TTS: alarm focus error: $e');
      }
      try {
        await _tts.speak(text, focus: false);
      } finally {
        try {
          await ttsAudioChannel.invokeMethod<dynamic>('abandonAlarmFocus');
        } catch (_) {}
      }
    } else {
      await _tts.speak(text, focus: true);
    }
  }

  @override
  Future<void> stop() async {
    await _tts.stop();
  }
}

/// Converts [HazardWarning] items ahead of the train into pure [SpeechCandidate]s
/// (dropping INFO/none warnings, which never speak).
List<SpeechCandidate> toSpeechCandidates(Iterable<HazardWarning> warnings) => [
  for (final w in warnings)
    if (w.level == AlertLevel.stop || w.level == AlertLevel.caution)
      SpeechCandidate(
        hazardId: w.hazard.id,
        objectType: w.hazard.objectType,
        tier: w.level == AlertLevel.stop ? SpeechTier.stop : SpeechTier.caution,
        distanceM: w.distanceM,
        reportedAt: w.hazard.time,
      ),
];

/// Builds a [SpeechPhraseCatalog] backed by `.arb`-generated [AppLocalizations].
SpeechPhraseCatalog arbSpeechCatalog(String languageCode) {
  final l10n = lookupAppLocalizations(Locale(languageCode));
  return SpeechPhraseCatalog(
    hazardName: (id) => localizedHazardType(l10n, id),
    metres: (count) =>
        count == 1 && languageCode == 'en' ? '1 metre' : l10n.ttsMetres(count),
    kilometres: l10n.ttsKilometres,
    brakeDistance: l10n.ttsBrakeDistance,
    brakeAhead: l10n.ttsBrakeAhead,
    cautionDistance: l10n.ttsCautionDistance,
    cautionAhead: l10n.ttsCautionAhead,
  );
}

class VoiceSpeaker {
  final Alarm alarm;
  final TtsEngine _tts;
  final SpeechLanguageSupport languages = SpeechLanguageSupport();
  final SpeechPlanner planner = SpeechPlanner();

  Timer? _delayTimer;
  Timer? _repeatTimer;
  String? _pendingOrSpeakingHazardId;
  int _gen = 0;
  bool _disposed = false;

  VoiceSpeaker({required this.alarm, TtsEngine? tts})
    : _tts = tts ?? FlutterTtsEngine();

  /// Routes TTS to the alarm stream at full volume (1.0) with a slightly
  /// slowed speech rate, then probes `en-US`, `ta-IN`, and `si-LK` at startup.
  /// Never assumes availability.
  Future<void> init() async {
    try {
      await configureWarningTts(_tts);
    } catch (e) {
      debugPrint('RG_TTS: config failed: $e');
    }

    await languages.probe(_tts.isLanguageAvailable);
    debugPrint('RG_TTS: probed availability=${languages.snapshot}');
  }

  /// Executes a [SpeechDecision] from [planner], scheduling the post-alarm
  /// delay, interrupting any prior utterance when required, pausing the looping
  /// siren while speaking, and arming the 10-second repeat check timer.
  void execute(
    SpeechDecision decision, {
    required VoidCallback onRepeatCheckDue,
  }) {
    if (_disposed) return;

    _delayTimer?.cancel();
    _delayTimer = null;

    if (decision.repeatCheckAfter != null) {
      _repeatTimer?.cancel();
      _repeatTimer = Timer(
        decision.repeatCheckAfter! + const Duration(milliseconds: 50),
        () {
          if (!_disposed) onRepeatCheckDue();
        },
      );
    }

    final token = ++_gen;
    _pendingOrSpeakingHazardId = decision.hazardId;

    if (decision.interrupt) {
      debugPrint('RG_TTS: interrupting for hazard ${decision.hazardId}');
      unawaited(_stopTtsQuietly());
    }

    if (decision.delay <= Duration.zero) {
      unawaited(_speakNow(decision, token));
    } else {
      debugPrint(
        'RG_TTS: scheduled #${decision.utteranceNumber} for ${decision.hazardId} '
        'after ${decision.delay.inMilliseconds} ms: "${decision.phrase}"',
      );
      _delayTimer = Timer(decision.delay, () {
        if (!_disposed && _gen == token) {
          unawaited(_speakNow(decision, token));
        }
      });
    }
  }

  Future<void> _speakNow(SpeechDecision d, int token) async {
    if (_disposed || _gen != token) return;
    debugPrint(
      'RG_TTS: speak [${d.ttsLocale}] #${d.utteranceNumber}'
      '${d.isRepeat ? " (10s repeat)" : ""}'
      '${d.interrupt ? " (interrupt)" : ""} '
      '(${d.hazardId}): "${d.phrase}"',
    );
    if (alarmsMuted) return;

    final wasRinging = alarm.ringing;
    await alarm.pauseForSpeech();
    try {
      if (wasRinging) {
        // Brief gap so siren speaker reverb settles before the first syllable.
        await Future<void>.delayed(const Duration(milliseconds: 120));
      }
      if (_disposed || _gen != token) return;
      await _tts.setLanguage(d.ttsLocale);
      if (_disposed || _gen != token) return;
      await _tts
          .speak(d.phrase)
          .timeout(const Duration(seconds: 7), onTimeout: () {});
      if (wasRinging && !_disposed && _gen == token) {
        // Brief tail gap so the final word ("ahead") is not clipped by the siren.
        await Future<void>.delayed(const Duration(milliseconds: 150));
      }
    } catch (e) {
      debugPrint('RG_TTS: speak error: $e');
    } finally {
      if (_pendingOrSpeakingHazardId == d.hazardId && _gen == token) {
        _pendingOrSpeakingHazardId = null;
      }
      // Only resume the siren if no newer utterance immediately took over.
      if (!_disposed && _gen == token) {
        await alarm.resumeAfterSpeech();
      }
    }
  }

  /// Cancels pending or active speech for [hazardId] (e.g. when acknowledged).
  Future<void> cancelHazard(String hazardId) async {
    _repeatTimer?.cancel();
    _repeatTimer = null;
    if (_pendingOrSpeakingHazardId == hazardId) {
      _gen++;
      _pendingOrSpeakingHazardId = null;
      _delayTimer?.cancel();
      _delayTimer = null;
      await _stopTtsQuietly();
      await alarm.resumeAfterSpeech();
    }
  }

  /// Immediately stops all pending and active speech (e.g. going off duty or
  /// when all hazards clear).
  Future<void> stopAll() async {
    _gen++;
    _pendingOrSpeakingHazardId = null;
    _delayTimer?.cancel();
    _delayTimer = null;
    _repeatTimer?.cancel();
    _repeatTimer = null;
    await _stopTtsQuietly();
    await alarm.resumeAfterSpeech();
  }

  Future<void> _stopTtsQuietly() async {
    try {
      await _tts.stop();
    } catch (e) {
      debugPrint('RG_TTS: stop error: $e');
    }
  }

  void dispose() {
    _disposed = true;
    _gen++;
    _delayTimer?.cancel();
    _repeatTimer?.cancel();
    unawaited(_stopTtsQuietly());
  }
}
