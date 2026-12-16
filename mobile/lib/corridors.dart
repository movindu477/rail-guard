/// Elephant corridors: where they are on the track, and whether the train is
/// approaching one, inside it, or has left it.
///
/// Works on chainage (track.dart), so a corridor follows the line round its
/// curves, and a road or another line nearby is never mistaken for it.
///
/// Pure Dart and silent: it only says what changed. Showing it is for later.
/// Tested in test/corridors_test.dart.
library;

import 'dart:convert';

import 'track.dart';

/// One end of a corridor. [chainageM] is null when the station's place on the
/// track is not known.
class CorridorEnd {
  final String? station;
  final double? chainageM;
  final String basis; // how the chainage was found, or why it was not

  const CorridorEnd({this.station, this.chainageM, this.basis = ''});

  factory CorridorEnd.fromMap(Map<String, dynamic> m) => CorridorEnd(
        station: m['station'] as String?,
        chainageM: (m['chainage_m'] as num?)?.toDouble(),
        basis: m['basis'] as String? ?? '',
      );
}

class ElephantCorridor {
  final String id;
  final String name;
  final String line;
  final String? routeId;
  final CorridorEnd from;
  final CorridorEnd to;
  final double? lengthKm; // as the source gives it, not measured on the track
  final double? shareOfLinePct; // share of that line's collisions
  final int? collisions;
  final String source;
  final bool provisional;
  final bool extentInferred; // extent worked out from a vague description

  const ElephantCorridor({
    required this.id,
    required this.name,
    required this.line,
    required this.routeId,
    required this.from,
    required this.to,
    required this.source,
    this.lengthKm,
    this.shareOfLinePct,
    this.collisions,
    this.provisional = true,
    this.extentInferred = false,
  });

  factory ElephantCorridor.fromMap(Map<String, dynamic> m) {
    final hits = m['collisions'] as Map<String, dynamic>?;
    return ElephantCorridor(
      id: m['id'] as String,
      name: m['name'] as String,
      line: m['line'] as String,
      routeId: m['route_id'] as String?,
      from: CorridorEnd.fromMap(m['from'] as Map<String, dynamic>),
      to: CorridorEnd.fromMap(m['to'] as Map<String, dynamic>),
      lengthKm: (m['length_km'] as num?)?.toDouble(),
      shareOfLinePct: (hits?['share_of_line_pct'] as num?)?.toDouble(),
      collisions: (hits?['n'] as num?)?.toInt(),
      source: m['source'] as String,
      provisional: m['provisional'] as bool? ?? true,
      extentInferred: m['extent_inferred'] as bool? ?? false,
    );
  }

  /// (route, lower chainage, higher chainage), or null while either end is
  /// unknown. Half a corridor is not used: the missing half would read as safe.
  (String, double, double)? get range {
    final r = routeId, a = from.chainageM, b = to.chainageM;
    if (r == null || a == null || b == null || a == b) return null;
    return a < b ? (r, a, b) : (r, b, a);
  }
}

/// Parses assets/elephant_corridors.json.
List<ElephantCorridor> parseCorridors(String json) => [
      for (final c in (jsonDecode(json) as Map<String, dynamic>)['corridors'] as List)
        ElephantCorridor.fromMap(c as Map<String, dynamic>),
    ];

enum CorridorPhase { away, approaching, inside, left }

class CorridorChange {
  final ElephantCorridor corridor;
  final CorridorPhase from;
  final CorridorPhase to;
  const CorridorChange(this.corridor, this.from, this.to);

  @override
  String toString() => '${corridor.id}: ${from.name} -> ${to.name}';
}

/// How far before the corridor "approaching" starts.
const double corridorApproachM = 2000;

/// Inside from the boundary itself, but only left this far beyond it. The gap
/// is wider than GPS error, so a train standing on the boundary cannot flap.
const double corridorExitMarginM = 100;

/// Movement that proves which way the train is going, for the same reason.
const double corridorTurnM = 100;

/// "Left" becomes "away" this far beyond the corridor.
const double corridorLeftM = 500;

/// On another line for this long: the train has gone another way. Shorter than
/// this is a station loop, or a fix that snapped to the wrong track.
const Duration corridorElsewhereAfter = Duration(seconds: 30);

/// Follows the train against every corridor whose place is known. One per
/// train; call [update] with each fix.
class CorridorTracker {
  CorridorTracker(Iterable<ElephantCorridor> corridors)
      : _watches = [
          for (final c in corridors)
            if (c.range case final r?) _Watch(c, r),
        ];

  final List<_Watch> _watches;

  /// The corridors being watched: those with both ends known.
  Iterable<ElephantCorridor> get watched => _watches.map((w) => w.corridor);

  CorridorPhase phaseOf(String id) {
    for (final w in _watches) {
      if (w.corridor.id == id) return w.phase;
    }
    return CorridorPhase.away;
  }

  /// What this fix changed, usually nothing. [position] is null when there is
  /// no fix or it is not on a track: every phase is then kept, because losing
  /// GPS inside a corridor is not leaving it.
  List<CorridorChange> update(TrackPosition? position, DateTime now) {
    if (position == null) return const [];
    final changes = <CorridorChange>[];
    for (final w in _watches) {
      final before = w.phase;
      w.update(position, now);
      if (w.phase != before) changes.add(CorridorChange(w.corridor, before, w.phase));
    }
    return changes;
  }
}

class _Watch {
  _Watch(this.corridor, this._range);

  final ElephantCorridor corridor;
  final (String, double, double) _range;

  CorridorPhase phase = CorridorPhase.away;
  double? _gap; // last signed distance: < 0 before, 0 inside, > 0 beyond
  double _nearest = 0; // closest since the phase began
  double _farthest = 0; // farthest since it was last closest
  DateTime? _elsewhereSince;

  void _enter(CorridorPhase p, double distance) {
    phase = p;
    _nearest = _farthest = distance;
  }

  void update(TrackPosition position, DateTime now) {
    final (route, start, end) = _range;
    // Any candidate track counts: two parallel tracks are one line.
    final here = position.candidateForRoute(route);
    if (here == null) {
      final since = _elsewhereSince ??= now;
      if (now.difference(since) >= corridorElsewhereAfter) {
        phase = phase == CorridorPhase.inside ? CorridorPhase.left : CorridorPhase.away;
        _gap = null;
        _elsewhereSince = now; // "left" lasts as long again before "away"
      }
      return;
    }
    _elsewhereSince = null;

    final m = here.chainageM;
    final gap = m < start ? m - start : (m > end ? m - end : 0.0);
    final distance = gap.abs();
    final last = _gap;
    _gap = gap;
    if (last == null) _nearest = _farthest = distance;

    if (gap == 0) {
      if (phase != CorridorPhase.inside) _enter(CorridorPhase.inside, 0);
      return;
    }
    if (phase == CorridorPhase.inside) {
      if (distance > corridorExitMarginM) _enter(CorridorPhase.left, distance);
      return;
    }
    // Before it at the last fix and beyond it now: it was crossed unseen.
    if (last != null && last * gap < 0) {
      _enter(CorridorPhase.left, distance);
      return;
    }

    if (distance < _nearest) _nearest = distance;
    if (distance > _farthest) _farthest = distance;
    if (phase == CorridorPhase.approaching) {
      // Turned back.
      if (distance - _nearest >= corridorTurnM) _enter(CorridorPhase.away, distance);
      return;
    }
    if (_farthest - distance >= corridorTurnM) {
      // Coming nearer, however far away it was seen first.
      if (distance <= corridorApproachM) _enter(CorridorPhase.approaching, distance);
    } else if (phase == CorridorPhase.left && distance > corridorLeftM) {
      phase = CorridorPhase.away;
    }
  }
}
