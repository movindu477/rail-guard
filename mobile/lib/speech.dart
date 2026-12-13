/// Spoken hazard warning decision logic: language availability fallback,
/// phrase construction, position-freshness gating, per-hazard two-utterance
/// limit, 10-second unacknowledged STOP repeat, and nearer/newer interruption.
///
/// Pure Dart (zero Flutter, Firebase, or TTS plugin dependencies), so every
/// rule is unit tested directly in test/speech_test.dart.
library;

/// Maximum spoken utterances allowed for any single hazard across its lifetime.
/// A phone that talks continuously gets muted, and a muted phone is a dead relay.
const int maxUtterancesPerHazard = 2;

/// Unacknowledged BRAKE NOW repeats once after 10 seconds, then stays silent.
const Duration stopRepeatInterval = Duration(seconds: 10);

/// Delay after the STOP alarm starts before speaking, so the driver hears one
/// full alarm cycle (~1.15 s) first rather than speech fighting the siren.
const Duration postSirenFirstCycleDelay = Duration(milliseconds: 1400);

/// Brief delay after the short CAUTION beep (~0.46 s) before speaking.
const Duration postCautionBeepDelay = Duration(milliseconds: 650);

/// Maximum GPS fix age for speaking a numeric distance. Matches the app's
/// 15-second fresh-position rule (line_status.dart `clearAgingAfter`): past this
/// age, drop the number and say "ahead" rather than speaking an outdated metre
/// figure the driver has no way to qualify by ear.
const Duration maxTrustworthyPositionAge = Duration(seconds: 15);

/// BCP-47 tags probed at startup via `FlutterTts.isLanguageAvailable`.
const Map<String, String> ttsLocaleByLanguageCode = {
  'en': 'en-US',
  'ta': 'ta-IN',
  'si': 'si-LK',
};

/// Output audio stream for spoken warnings. Must be [alarm] (`USAGE_ALARM` /
/// `CONTENT_TYPE_SONIFICATION`, `STREAM_ALARM`) — never [media] or [navigation]
/// (Android maps `USAGE_ASSISTANCE_NAVIGATION_GUIDANCE` to `STREAM_MUSIC`), so
/// muting media volume cannot silence a safety warning and one alarm slider
/// governs both the siren and the voice.
enum TtsAudioStream {
  media,
  navigation,
  alarm,
}

/// Explicit maximum utterance gain (0.0–1.0). Never rely on plugin defaults.
const double warningSpeechVolume = 1.0;

/// `flutter_tts` maps `0.5` to `1.0x` normal speech rate on Android. Slowing a
/// little (`0.42` -> `0.84x`) keeps a short warning phrase heard once over cab
/// and engine noise clear and distinguishable at arm's length.
const double flutterTtsDefaultSpeechRate = 0.5;
const double warningSpeechRate = 0.42;
const double warningSpeechPitch = 1.0;

/// Engine port abstracting the TTS plugin so stream routing, volume, and rate
/// setup are enforced and unit-tested directly.
abstract interface class TtsEngine {
  Future<void> awaitSpeakCompletion(bool awaitCompletion);
  Future<void> setAudioStream(TtsAudioStream stream);
  Future<void> setVolume(double volume);
  Future<void> setSpeechRate(double rate);
  Future<void> setPitch(double pitch);
  Future<bool> isLanguageAvailable(String ttsLocale);
  Future<void> setLanguage(String ttsLocale);
  Future<void> speak(String text);
  Future<void> stop();
}

/// Applies mandatory safety-audio settings to [tts]: routes output to the
/// [TtsAudioStream.alarm] stream, sets volume explicitly to maximum (`1.0`),
/// and slows speech rate slightly below the `0.5` default for clarity.
Future<void> configureWarningTts(TtsEngine tts) async {
  await tts.awaitSpeakCompletion(true);
  await tts.setAudioStream(TtsAudioStream.alarm);
  await tts.setVolume(warningSpeechVolume);
  await tts.setSpeechRate(warningSpeechRate);
  await tts.setPitch(warningSpeechPitch);
}

/// The two alert tiers that carry spoken warnings (INFO is silent).
enum SpeechTier {
  caution,
  stop,
}

/// One active hazard candidate ahead of the train, decoupled from Firebase/UI.
class SpeechCandidate {
  final String hazardId;
  final String objectType;
  final SpeechTier tier;
  final double distanceM;
  final DateTime? reportedAt;

  const SpeechCandidate({
    required this.hazardId,
    required this.objectType,
    required this.tier,
    required this.distanceM,
    this.reportedAt,
  });
}

/// Human-readable language label for the one-time fallback notice.
String speechLanguageDisplayName(String languageCode) => switch (languageCode) {
  'si' => 'Sinhala',
  'ta' => 'Tamil',
  'en' => 'English',
  _ => languageCode,
};

/// Result of resolving the driver's chosen language against what this phone's
/// TTS engine can actually speak.
class SpeechLanguageResolution {
  /// Language code to build the spoken phrase in ('en', 'ta', or 'si').
  final String spokenLanguageCode;

  /// BCP-47 tag to set on the TTS engine ('en-US', 'ta-IN', or 'si-LK').
  final String ttsLocale;

  /// True when the requested language was unavailable and fell back to English.
  final bool fellBackToEnglish;

  /// True once per unavailable language so the driver is told rather than left
  /// assuming warnings will be spoken in a language the phone lacks.
  final bool showFallbackNoticeOnce;

  const SpeechLanguageResolution({
    required this.spokenLanguageCode,
    required this.ttsLocale,
    required this.fellBackToEnglish,
    required this.showFallbackNoticeOnce,
  });
}

/// Checked at startup, never assumed. If the driver's language cannot be
/// spoken on this phone, warnings are spoken in English and the driver is
/// told once - a warning silently not spoken is worse than one spoken in
/// the wrong language.
class SpeechLanguageSupport {
  final Map<String, bool> _available = {};
  final Set<String> _notifiedUnavailable = {};
  bool _probed = false;

  bool get isProbed => _probed;

  Map<String, bool> get snapshot => Map.unmodifiable(_available);

  /// Probes `en-US`, `ta-IN`, and `si-LK` at startup and stores each result.
  Future<void> probe(Future<bool> Function(String ttsLocale) isLanguageAvailable) async {
    for (final entry in ttsLocaleByLanguageCode.entries) {
      var ok = false;
      try {
        ok = await isLanguageAvailable(entry.value);
      } catch (_) {
        ok = false;
      }
      _available[entry.key] = ok;
    }
    _probed = true;
  }

  /// Records pre-probed availability directly (used in synchronous unit tests).
  void recordProbed(Map<String, bool> availability) {
    _available
      ..clear()
      ..addAll(availability);
    _probed = true;
  }

  bool isAvailable(String languageCode) => _available[languageCode] ?? false;

  /// Resolves [requestedLanguageCode] ('en', 'si', 'ta') to a speakable
  /// language. Falls back to English and sets [showFallbackNoticeOnce] the
  /// first time an unavailable language is requested after probing.
  SpeechLanguageResolution resolve(String requestedLanguageCode) {
    final code = ttsLocaleByLanguageCode.containsKey(requestedLanguageCode)
        ? requestedLanguageCode
        : 'en';

    if (isAvailable(code)) {
      return SpeechLanguageResolution(
        spokenLanguageCode: code,
        ttsLocale: ttsLocaleByLanguageCode[code]!,
        fellBackToEnglish: false,
        showFallbackNoticeOnce: false,
      );
    }

    final fellBack = code != 'en';
    final shouldNotify = fellBack && _probed && _notifiedUnavailable.add(code);
    return SpeechLanguageResolution(
      spokenLanguageCode: 'en',
      ttsLocale: ttsLocaleByLanguageCode['en']!,
      fellBackToEnglish: fellBack,
      showFallbackNoticeOnce: shouldNotify,
    );
  }
}

/// Localized phrase templates for one spoken language, backed in the app by
/// `.arb`-generated `AppLocalizations` and in pure-Dart tests by [defaultCatalogFor].
class SpeechPhraseCatalog {
  final String Function(String objectType) hazardName;
  final String Function(int metres) metres;
  final String Function(String km) kilometres;
  final String Function(String type, String distance) brakeDistance;
  final String Function(String type) brakeAhead;
  final String Function(String type, String distance) cautionDistance;
  final String Function(String type) cautionAhead;

  const SpeechPhraseCatalog({
    required this.hazardName,
    required this.metres,
    required this.kilometres,
    required this.brakeDistance,
    required this.brakeAhead,
    required this.cautionDistance,
    required this.cautionAhead,
  });

  /// Pure-Dart fallback matching the three `.arb` files byte-for-byte.
  static SpeechPhraseCatalog defaultCatalogFor(String languageCode) {
    switch (languageCode) {
      case 'si':
        return SpeechPhraseCatalog(
          hazardName: (id) => switch (id) {
            'animal' => 'සතෙක්',
            'person' => 'පුද්ගලයෙක්',
            'vehicle' => 'වාහනයක්',
            'obstruction' => 'බාධකයක්',
            _ => _cap(id.isEmpty ? 'Hazard' : id),
          },
          metres: (count) => 'මීටර් $countක්',
          kilometres: (km) => 'කිලෝමීටර් $kmක්',
          brakeDistance: (t, d) => 'දැන් තිරිංග යොදන්න. $t. ඉදිරියෙන් $d.',
          brakeAhead: (t) => 'දැන් තිරිංග යොදන්න. ඉදිරියෙන් $t.',
          cautionDistance: (t, d) => 'අවවාදයයි. $t. ඉදිරියෙන් $d.',
          cautionAhead: (t) => 'අවවාදයයි. ඉදිරියෙන් $t.',
        );
      case 'ta':
        return SpeechPhraseCatalog(
          hazardName: (id) => switch (id) {
            'animal' => 'விலங்கு',
            'person' => 'நபர்',
            'vehicle' => 'வாகனம்',
            'obstruction' => 'தடை',
            _ => _cap(id.isEmpty ? 'Hazard' : id),
          },
          metres: (count) => '$count மீட்டர்',
          kilometres: (km) => '$km கிலோமீட்டர்',
          brakeDistance: (t, d) => 'உடனே பிரேக் போடவும். $t. $d முன்னால்.',
          brakeAhead: (t) => 'உடனே பிரேக் போடவும். முன்னால் $t.',
          cautionDistance: (t, d) => 'எச்சரிக்கை. $t. $d முன்னால்.',
          cautionAhead: (t) => 'எச்சரிக்கை. முன்னால் $t.',
        );
      default:
        return SpeechPhraseCatalog(
          hazardName: (id) => switch (id) {
            'animal' => 'Animal',
            'person' => 'Person',
            'vehicle' => 'Vehicle',
            'obstruction' => 'Obstruction',
            _ => _cap(id.isEmpty ? 'Hazard' : id),
          },
          metres: (count) => count == 1 ? '1 metre' : '$count metres',
          kilometres: (km) => '$km kilometres',
          brakeDistance: (t, d) => 'Brake now. $t. $d ahead.',
          brakeAhead: (t) => 'Brake now. $t ahead.',
          cautionDistance: (t, d) => 'Caution. $t. $d ahead.',
          cautionAhead: (t) => 'Caution. $t ahead.',
        );
    }
  }
}

String _cap(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

/// True only when the phone has a live GPS fix no older than [maxAge].
bool isPositionTrustworthyForDistance({
  required bool gpsOk,
  required DateTime? fixAt,
  required DateTime now,
  Duration maxAge = maxTrustworthyPositionAge,
}) {
  if (!gpsOk || fixAt == null) return false;
  final raw = now.difference(fixAt);
  final age = raw.isNegative ? Duration.zero : raw;
  return age <= maxAge;
}

/// Formats the spoken warning phrase (3 parts with distance when trustworthy,
/// or no-distance "ahead" phrase when position is stale or distance unknown).
String buildSpokenWarningPhrase({
  required SpeechTier tier,
  required String objectType,
  required double? distanceM,
  required bool gpsOk,
  required DateTime? fixAt,
  required DateTime now,
  required SpeechPhraseCatalog catalog,
}) {
  final typeLabel = catalog.hazardName(objectType);
  final trustDist = distanceM != null &&
      distanceM.isFinite &&
      distanceM >= 0 &&
      isPositionTrustworthyForDistance(gpsOk: gpsOk, fixAt: fixAt, now: now);

  if (!trustDist) {
    return tier == SpeechTier.stop
        ? catalog.brakeAhead(typeLabel)
        : catalog.cautionAhead(typeLabel);
  }

  final distText = distanceM >= 1000
      ? catalog.kilometres((distanceM / 1000).toStringAsFixed(1))
      : catalog.metres(distanceM.round());

  return tier == SpeechTier.stop
      ? catalog.brakeDistance(typeLabel, distText)
      : catalog.cautionDistance(typeLabel, distText);
}

/// One spoken utterance chosen by [SpeechPlanner.evaluate].
class SpeechDecision {
  final String hazardId;
  final SpeechTier tier;
  final String phrase;
  final String spokenLanguageCode;
  final String ttsLocale;

  /// True when superseding an earlier active hazard (nearer or newer arrival):
  /// flush any playing/scheduled speech and speak immediately.
  final bool interrupt;

  /// True when this is the 10-second unacknowledged BRAKE NOW repeat.
  final bool isRepeat;

  /// 1 or 2 (never exceeds [maxUtterancesPerHazard]).
  final int utteranceNumber;

  /// How long to wait before starting TTS (e.g. ~1.4 s after the STOP siren
  /// starts so the first siren cycle plays cleanly first; zero on interrupt).
  final Duration delay;

  /// When non-null, re-run [SpeechPlanner.evaluate] after this duration so the
  /// 10-second unacknowledged BRAKE NOW repeat fires even while standing still.
  final Duration? repeatCheckAfter;

  /// True when the driver's language fell back to English for the first time
  /// and the UI must display a one-time notice.
  final bool showFallbackNoticeOnce;

  /// True when the spoken phrase omitted the numeric distance due to stale/lost GPS.
  final bool omittedStaleDistance;

  const SpeechDecision({
    required this.hazardId,
    required this.tier,
    required this.phrase,
    required this.spokenLanguageCode,
    required this.ttsLocale,
    required this.interrupt,
    required this.isRepeat,
    required this.utteranceNumber,
    required this.delay,
    required this.repeatCheckAfter,
    required this.showFallbackNoticeOnce,
    required this.omittedStaleDistance,
  });
}

/// Stateful decision engine enforcing Step 4 & Step 5 speech rules:
/// - Hazard first reaches BRAKE NOW -> speak once (after first siren cycle)
/// - Still BRAKE NOW after 10 s, unacknowledged -> speak once more
/// - Same hazard after that -> silent (max 2 utterances per hazard)
/// - A nearer or newer hazard arrives -> interrupt and speak immediately
/// - Off duty -> never
/// - CAUTION -> speak once, no repeat
class SpeechPlanner {
  final Map<String, int> _utterances = {};
  final Map<String, SpeechTier> _highestTierSpoken = {};
  final Map<String, DateTime> _firstStopSpokenAt = {};
  final Set<String> _knownSpeakableIds = {};

  String? _activeHazardId;
  SpeechTier? _activeTier;
  double? _activeDistanceM;
  DateTime? _activeHazardTime;
  DateTime? _sirenRingingSince;

  int utterancesFor(String hazardId) => _utterances[hazardId] ?? 0;

  /// Drops state for hazards no longer in the active feed.
  void keepOnly(Set<String> activeFeedIds) {
    _utterances.removeWhere((id, _) => !activeFeedIds.contains(id));
    _highestTierSpoken.removeWhere((id, _) => !activeFeedIds.contains(id));
    _firstStopSpokenAt.removeWhere((id, _) => !activeFeedIds.contains(id));
    _knownSpeakableIds.removeWhere((id) => !activeFeedIds.contains(id));
    if (_activeHazardId != null && !activeFeedIds.contains(_activeHazardId)) {
      _clearActive();
    }
  }

  void _clearActive() {
    _activeHazardId = null;
    _activeTier = null;
    _activeDistanceM = null;
    _activeHazardTime = null;
  }

  /// Evaluates current hazard candidates and returns a [SpeechDecision] if the
  /// phone should speak right now, or `null` if it must stay silent.
  SpeechDecision? evaluate({
    required bool onDuty,
    required List<SpeechCandidate> candidates,
    Set<String> acknowledgedIds = const {},
    Set<String>? activeFeedIds,
    required bool gpsOk,
    required DateTime? fixAt,
    required DateTime now,
    required String requestedLanguageCode,
    required SpeechLanguageSupport languageSupport,
    SpeechPhraseCatalog Function(String spokenLanguageCode)? catalogFor,
  }) {
    if (activeFeedIds != null) {
      keepOnly(activeFeedIds);
    }

    final hasUnackedStop = candidates.any(
      (c) => c.tier == SpeechTier.stop && !acknowledgedIds.contains(c.hazardId),
    );
    if (!hasUnackedStop) {
      _sirenRingingSince = null;
    } else {
      _sirenRingingSince ??= now;
    }

    // Off duty: never speak.
    if (!onDuty) {
      _clearActive();
      return null;
    }

    // Filter out acknowledged STOP warnings and sort most urgent first, then nearest.
    final speakable = <SpeechCandidate>[
      for (final c in candidates)
        if (c.tier == SpeechTier.caution || !acknowledgedIds.contains(c.hazardId)) c,
    ]..sort(
        (a, b) => a.tier != b.tier
            ? b.tier.index.compareTo(a.tier.index)
            : a.distanceM.compareTo(b.distanceM),
      );

    final newlyArrivedIds = <String>{
      for (final c in speakable)
        if (!_knownSpeakableIds.contains(c.hazardId)) c.hazardId,
    };
    _knownSpeakableIds
      ..clear()
      ..addAll(speakable.map((c) => c.hazardId));

    if (speakable.isEmpty) {
      _clearActive();
      return null;
    }

    if (_activeHazardId != null) {
      SpeechCandidate? stillHere;
      for (final c in speakable) {
        if (c.hazardId == _activeHazardId) {
          stillHere = c;
          break;
        }
      }
      if (stillHere == null) {
        _clearActive();
      } else {
        _activeDistanceM = stillHere.distanceM;
        _activeHazardTime = stillHere.reportedAt;
      }
    }

    final topTier = speakable.first.tier;
    final tierCandidates = [for (final c in speakable) if (c.tier == topTier) c];

    SpeechCandidate? chosen;
    var interrupt = false;
    var isRepeat = false;

    bool canSpeakFirstAtTier(SpeechCandidate c) {
      final count = _utterances[c.hazardId] ?? 0;
      if (count >= maxUtterancesPerHazard) return false;
      final highest = _highestTierSpoken[c.hazardId];
      return highest == null || c.tier.index > highest.index;
    }

    bool canRepeatStop(SpeechCandidate c) {
      if (c.tier != SpeechTier.stop) return false;
      if (acknowledgedIds.contains(c.hazardId)) return false;
      final count = _utterances[c.hazardId] ?? 0;
      if (count >= maxUtterancesPerHazard) return false;
      final firstAt = _firstStopSpokenAt[c.hazardId];
      if (firstAt == null) return false;
      return now.difference(firstAt) >= stopRepeatInterval;
    }

    if (_activeHazardId != null && _activeTier == topTier) {
      // 1. Did a nearer or newer hazard arrive at the active tier?
      for (final c in tierCandidates) {
        if (c.hazardId == _activeHazardId) continue;
        if (!canSpeakFirstAtTier(c)) continue;
        final isNearer = _activeDistanceM == null || c.distanceM < _activeDistanceM!;
        final isNewer = newlyArrivedIds.contains(c.hazardId) ||
            (c.reportedAt != null &&
                _activeHazardTime != null &&
                c.reportedAt!.isAfter(_activeHazardTime!));
        if (isNearer || isNewer) {
          chosen = c;
          interrupt = true;
          break;
        }
      }

      // 2. Otherwise check if the active STOP hazard is due for its single 10 s repeat.
      if (chosen == null) {
        for (final c in tierCandidates) {
          if (c.hazardId == _activeHazardId && canRepeatStop(c)) {
            chosen = c;
            isRepeat = true;
            break;
          }
        }
      }
    } else {
      final hadActive = _activeHazardId != null;
      final prevId = _activeHazardId;
      for (final c in tierCandidates) {
        if (canSpeakFirstAtTier(c)) {
          chosen = c;
          interrupt = hadActive && c.hazardId != prevId;
          break;
        }
        if (canRepeatStop(c)) {
          chosen = c;
          isRepeat = true;
          break;
        }
      }
    }

    if (chosen == null) return null;

    final lang = languageSupport.resolve(requestedLanguageCode);
    final catalog = (catalogFor ?? SpeechPhraseCatalog.defaultCatalogFor)(lang.spokenLanguageCode);

    final trustDist = chosen.distanceM.isFinite &&
        chosen.distanceM >= 0 &&
        isPositionTrustworthyForDistance(gpsOk: gpsOk, fixAt: fixAt, now: now);
    final phrase = buildSpokenWarningPhrase(
      tier: chosen.tier,
      objectType: chosen.objectType,
      distanceM: chosen.distanceM,
      gpsOk: gpsOk,
      fixAt: fixAt,
      now: now,
      catalog: catalog,
    );

    final Duration delay;
    if (interrupt || isRepeat) {
      delay = Duration.zero;
    } else if (chosen.tier == SpeechTier.stop) {
      final since = _sirenRingingSince;
      final elapsed = since == null ? Duration.zero : now.difference(since);
      delay = elapsed >= postSirenFirstCycleDelay
          ? Duration.zero
          : postSirenFirstCycleDelay - elapsed;
    } else {
      delay = postCautionBeepDelay;
    }

    final id = chosen.hazardId;
    final nextCount = (_utterances[id] ?? 0) + 1;
    _utterances[id] = nextCount;
    final prevHighest = _highestTierSpoken[id];
    if (prevHighest == null || chosen.tier.index > prevHighest.index) {
      _highestTierSpoken[id] = chosen.tier;
    }
    if (chosen.tier == SpeechTier.stop) {
      _firstStopSpokenAt.putIfAbsent(id, () => now);
    }

    _activeHazardId = id;
    _activeTier = chosen.tier;
    _activeDistanceM = chosen.distanceM;
    _activeHazardTime = chosen.reportedAt;

    final needsRepeatCheck = chosen.tier == SpeechTier.stop && nextCount < maxUtterancesPerHazard;

    return SpeechDecision(
      hazardId: id,
      tier: chosen.tier,
      phrase: phrase,
      spokenLanguageCode: lang.spokenLanguageCode,
      ttsLocale: lang.ttsLocale,
      interrupt: interrupt,
      isRepeat: isRepeat,
      utteranceNumber: nextCount,
      delay: delay,
      repeatCheckAfter: needsRepeatCheck ? stopRepeatInterval : null,
      showFallbackNoticeOnce: lang.showFallbackNoticeOnce,
      omittedStaleDistance: !trustDist,
    );
  }
}
