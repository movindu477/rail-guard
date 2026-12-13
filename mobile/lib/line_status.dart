/// How far "clear" can be trusted when no hazard is ahead.
///
/// One rule, used by the status card in the app and by the floating bubble, so
/// the two cannot disagree about the same track. Only the ABSENCE of a warning
/// loses value with age; warnings are shown whatever the age, before any of
/// this is asked.
///
/// Pure Dart: the bubble runs in its own engine and must not import plugins.
library;

/// "Clear" goes amber once the position is older than this...
const clearAgingAfter = Duration(seconds: 15);

/// ...and becomes POSITION LOST once older than this.
const positionLostAfter = Duration(seconds: 45);

/// Feeds older than this without a server update are stale: there may be
/// hazards this phone has not heard of.
const feedStaleThreshold = Duration(seconds: 60);

enum FixTrust { live, old, lost }

/// [fixAt] is when the GPS fix was taken. [gpsOk] is false while the app knows
/// of a problem (location off, permission refused), whatever the age.
FixTrust fixTrust({required DateTime now, required DateTime? fixAt, required bool gpsOk}) {
  if (!gpsOk || fixAt == null) return FixTrust.lost;
  final age = now.difference(fixAt);
  if (age > positionLostAfter) return FixTrust.lost;
  return age > clearAgingAfter ? FixTrust.old : FixTrust.live;
}

enum LineState {
  /// The hazard feed is stale: new hazards may be missing.
  noSignal,

  /// The hazard feed reported an error.
  notChecked,

  /// No position, or one too old to say what is ahead.
  positionLost,

  /// Clear when last seen, but the position is ageing.
  clearOld,

  /// Clear, on a live position and a live feed.
  clear,
}

class LineStatus {
  final LineState state;

  /// Age of the feed for [LineState.noSignal], of the position otherwise. Null
  /// when there has never been one.
  final Duration? age;

  /// What the hazard feed said, for [LineState.notChecked].
  final String? problem;

  const LineStatus(this.state, {this.age, this.problem});

  /// Whether the word CLEAR may be shown at all.
  bool get saysClear => state == LineState.clear || state == LineState.clearOld;

  /// The bubble's words. The card has the same ones, translated, in the ARB
  /// files; test/status_card_test.dart holds the English equal to these.
  String get word => switch (state) {
    LineState.noSignal => 'CANNOT CHECK',
    LineState.notChecked => 'NOT CHECKED',
    LineState.positionLost => 'POSITION LOST',
    LineState.clearOld || LineState.clear => 'CLEAR',
  };

  String get detail {
    final a = age;
    return switch (state) {
      LineState.noSignal =>
        a == null ? 'No signal' : 'No signal · last updated ${ageText(a)} ago',
      LineState.notChecked => problem ?? 'Hazards not checked',
      LineState.positionLost => a == null ? 'No GPS fix' : 'No position for ${ageText(a)}',
      LineState.clearOld => 'Position ${ageText(a!)} old · line not seen since',
      LineState.clear => 'Line clear within 3 km',
    };
  }
}

/// The status when nothing is ahead. [feedAt] is the last server update of the
/// staler feed; null means unknown, which is not clear.
LineStatus lineStatus({
  required DateTime now,
  required DateTime? fixAt,
  required bool gpsOk,
  required DateTime? feedAt,
  String? feedProblem,
}) {
  final feedAge = feedAt == null ? null : now.difference(feedAt);
  if (feedAge == null || feedAge > feedStaleThreshold) {
    return LineStatus(LineState.noSignal, age: feedAge);
  }
  if (feedProblem != null) return LineStatus(LineState.notChecked, problem: feedProblem);
  final age = fixAt == null ? null : now.difference(fixAt);
  return LineStatus(switch (fixTrust(now: now, fixAt: fixAt, gpsOk: gpsOk)) {
    FixTrust.lost => LineState.positionLost,
    FixTrust.old => LineState.clearOld,
    FixTrust.live => LineState.clear,
  }, age: age);
}

String ageText(Duration d) {
  final s = d.inSeconds.clamp(0, 1 << 30);
  if (s < 60) return '$s s';
  if (s < 3600) return '${s ~/ 60} min';
  return '${s ~/ 3600} h';
}
