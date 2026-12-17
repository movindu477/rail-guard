/// Elephant corridors: where they are on the track, and whether the train is
/// approaching one, inside it, or has left it.
///
/// Works on chainage (track.dart), so a corridor follows the line round its
/// curves, and a road or another line nearby is never mistaken for it.
///
/// Silent: it only says where the train is. lib/ui/corridor_band.dart shows
/// it. Tested in test/corridors_test.dart (the maths) and
/// test/corridor_assets_test.dart (that the app can read the data at all).
library;

import 'dart:convert';

import 'package:flutter/services.dart' show AssetBundle, rootBundle;

import 'track.dart';
import 'warning.dart' show distanceM;

/// Registered in pubspec.yaml. Read through the asset bundle, as the app does;
/// a file path works under `flutter test` and never on a phone.
const corridorsAsset = 'assets/elephant_corridors.json';
const stationsAsset = 'assets/stations.json';

/// The corridors, as the app reads them.
Future<List<ElephantCorridor>> loadCorridors({AssetBundle? bundle}) async =>
    parseCorridors(await (bundle ?? rootBundle).loadString(corridorsAsset));

/// The corridors' stations, as the app reads them.
Future<List<CorridorStation>> loadStations({AssetBundle? bundle}) async =>
    parseStations(await (bundle ?? rootBundle).loadString(stationsAsset));

/// A station from assets/stations.json: an OpenStreetMap node, not surveyed.
class CorridorStation {
  final String name;
  final double lat;
  final double lon;
  const CorridorStation(this.name, this.lat, this.lon);
}

/// Parses assets/stations.json.
List<CorridorStation> parseStations(String json) => [
      for (final s in (jsonDecode(json) as Map<String, dynamic>)['stations'] as List)
        CorridorStation(
          (s as Map<String, dynamic>)['name'] as String,
          (s['lat'] as num).toDouble(),
          (s['lon'] as num).toDouble(),
        ),
    ];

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

/// What the driver is told about one corridor: approaching it or inside it.
class CorridorNotice {
  final ElephantCorridor corridor;
  final CorridorPhase phase; // approaching or inside, never another

  /// Approaching: track distance to its near end. Inside: to the end the train
  /// is heading for. Null inside while the direction is not yet known (the
  /// first fix was already inside and the train has not moved 100 m since).
  final double? metres;

  const CorridorNotice(this.corridor, this.phase, this.metres);
}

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

/// A fix farther than this in a straight line from every part of a corridor is
/// neither approaching it (that is measured along the track, which is never
/// shorter) nor inside it. The corridor is dropped at once, whatever came
/// before: a position that jumps 250 km must not leave the band behind.
const double corridorFarM = corridorApproachM + 500;

/// Spacing of the points a corridor is measured against for [corridorFarM].
const double corridorSampleM = 100;

/// Follows the train against every corridor whose place is known. One per
/// train; call [update] with each fix.
class CorridorTracker {
  /// With [network], each corridor's track is known, so a fix far from it
  /// drops it at once ([corridorFarM]). The app always passes one.
  CorridorTracker(Iterable<ElephantCorridor> corridors, {RailNetwork? network})
      : _watches = [
          for (final c in corridors)
            if (c.range case final r?) _Watch(c, r, _samples(network, r)),
        ];

  static List<(double, double)> _samples(RailNetwork? network, (String, double, double) range) {
    final (route, start, end) = range;
    final pts = network?.routes[route]?.points;
    if (pts == null || pts.length < 2) return const [];
    final out = <(double, double)>[];
    var i = 0;
    for (var m = start; ; m += corridorSampleM) {
      final at = m > end ? end : m;
      while (i < pts.length - 2 && pts[i + 1].chainageM < at) {
        i++;
      }
      final a = pts[i], b = pts[i + 1];
      final span = b.chainageM - a.chainageM;
      final t = span <= 0 ? 0.0 : ((at - a.chainageM) / span).clamp(0.0, 1.0);
      out.add((a.lat + t * (b.lat - a.lat), a.lon + t * (b.lon - a.lon)));
      if (at >= end) break;
    }
    return out;
  }

  final List<_Watch> _watches;

  /// The corridors being watched: those with both ends known.
  Iterable<ElephantCorridor> get watched => _watches.map((w) => w.corridor);

  /// The one corridor to show, or null. Inside one beats approaching one; of
  /// two approached, the nearer. "Left" is not shown: leaving clears it.
  CorridorNotice? get notice {
    CorridorNotice? best;
    for (final w in _watches) {
      final n = w.notice;
      if (n == null) continue;
      if (best == null ||
          (n.phase == CorridorPhase.inside && best.phase != CorridorPhase.inside) ||
          (n.phase == best.phase && (n.metres ?? double.infinity) < (best.metres ?? double.infinity))) {
        best = n;
      }
    }
    return best;
  }

  CorridorPhase phaseOf(String id) {
    for (final w in _watches) {
      if (w.corridor.id == id) return w.phase;
    }
    return CorridorPhase.away;
  }

  /// What this fix changed, usually nothing.
  ///
  /// [lat], [lon]: the fix itself, null when there is none. Far from a
  /// corridor ([corridorFarM]) it drops that corridor at once.
  ///
  /// [position]: the fix on the track, null when there is no fix or it is not
  /// on a track. Near a corridor, every phase is then kept, because losing GPS
  /// inside a corridor is not leaving it; but no distance is given, as there
  /// is no fix on the corridor's line to measure from.
  List<CorridorChange> update(TrackPosition? position, DateTime now, {double? lat, double? lon}) {
    final changes = <CorridorChange>[];
    for (final w in _watches) {
      final before = w.phase;
      w.update(position, now, lat: lat, lon: lon);
      if (w.phase != before) changes.add(CorridorChange(w.corridor, before, w.phase));
    }
    return changes;
  }
}

class _Watch {
  _Watch(this.corridor, this._range, this._samples);

  final ElephantCorridor corridor;
  final (String, double, double) _range;
  final List<(double, double)> _samples; // along its track; empty without a network
  bool _measured = false; // this update's fix was on the corridor's line

  CorridorPhase phase = CorridorPhase.away;
  double? _gap; // last signed distance: < 0 before, 0 inside, > 0 beyond
  double _nearest = 0; // closest since the phase began
  double _farthest = 0; // farthest since it was last closest
  DateTime? _elsewhereSince;
  double? _chainage; // at the last fix on this corridor's route
  double? _anchor; // inside: where the train last proved its direction
  int _heading = 0; // inside: +1 towards higher chainage, -1 lower, 0 unknown

  void _enter(CorridorPhase p, double distance) {
    phase = p;
    _nearest = _farthest = distance;
    _anchor = null; // direction inside is worked out afresh
    _heading = 0;
  }

  CorridorNotice? get notice {
    switch (phase) {
      case CorridorPhase.approaching:
        return CorridorNotice(corridor, phase, _measured ? _gap?.abs() : null);
      case CorridorPhase.inside:
        final m = _measured ? _chainage : null;
        final (_, start, end) = _range;
        final ahead = m == null || _heading == 0 ? null : (_heading > 0 ? end - m : m - start);
        return CorridorNotice(corridor, phase, ahead == null ? null : (ahead < 0 ? 0 : ahead));
      case CorridorPhase.away:
      case CorridorPhase.left:
        return null;
    }
  }

  /// Inside: which way the train is going. Known on entry from the side it came
  /// from; otherwise, or if it reverses, once it has moved [corridorTurnM].
  void _followDirection(double m, double? lastGap) {
    if (phase != CorridorPhase.inside) return;
    if (_anchor == null) {
      _anchor = m;
      _heading = lastGap == null || lastGap == 0 ? 0 : (lastGap < 0 ? 1 : -1);
      return;
    }
    final moved = m - _anchor!;
    if (moved.abs() >= corridorTurnM) {
      _heading = moved > 0 ? 1 : -1;
      _anchor = m;
    }
  }

  bool _far(double lat, double lon) {
    if (_samples.isEmpty) return false;
    for (final (a, b) in _samples) {
      if (distanceM(lat, lon, a, b) <= corridorFarM) return false;
    }
    return true;
  }

  void update(TrackPosition? position, DateTime now, {double? lat, double? lon}) {
    _measured = false;
    if (lat != null && lon != null && _far(lat, lon)) {
      // Nowhere near it, so not in it or coming to it, however it got there.
      phase = CorridorPhase.away;
      _gap = _chainage = _anchor = _elsewhereSince = null;
      _heading = 0;
      _nearest = _farthest = 0;
      return;
    }
    if (position == null) return; // no fix, or off the track nearby: keep the phase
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
    _chainage = m;
    _measured = true;
    final gap = m < start ? m - start : (m > end ? m - end : 0.0);
    final distance = gap.abs();
    final last = _gap;
    _gap = gap;
    if (last == null) _nearest = _farthest = distance;
    _phaseFrom(gap, distance, last);
    _followDirection(m, last);
  }

  void _phaseFrom(double gap, double distance, double? last) {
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
