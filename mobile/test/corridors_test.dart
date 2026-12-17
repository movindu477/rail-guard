// Elephant corridors: the data says only what is known, and the detector says
// approaching, inside and left once each, however much the GPS wanders.
//
// No hazards, no alerts, no sound: nothing here touches them.

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:railguard_app/corridors.dart';
import 'package:railguard_app/track.dart';

final _t0 = DateTime(2026, 12, 13, 10);

/// 60 km to 70 km along r16. A test range, not a real corridor.
ElephantCorridor _corridor({
  String id = 'test',
  String? route = 'r16',
  double? from = 60000,
  double? to = 70000,
}) =>
    ElephantCorridor(
      id: id,
      name: id,
      line: 'test',
      routeId: route,
      from: CorridorEnd(chainageM: from),
      to: CorridorEnd(chainageM: to),
      source: 'test',
    );

TrackPosition _at(double m, {String route = 'r16', List<(String, double)> also = const []}) =>
    TrackPosition(routeId: route, chainageM: m, offsetM: 3, candidates: [
      TrackPosition(routeId: route, chainageM: m, offsetM: 3),
      for (final (r, c) in also) TrackPosition(routeId: r, chainageM: c, offsetM: 8),
    ]);

/// Feeds positions 3 s apart and returns the phases entered.
class _Run {
  _Run([ElephantCorridor? c]) : tracker = CorridorTracker([c ?? _corridor()]);
  final CorridorTracker tracker;
  var now = _t0;
  final entered = <CorridorPhase>[];

  void fix(TrackPosition? p) {
    now = now.add(const Duration(seconds: 3));
    entered.addAll(tracker.update(p, now).map((c) => c.to));
  }

  void drive(double a, double b, {double step = 50}) {
    final n = ((b - a).abs() / step).ceil();
    for (var i = 0; i <= n; i++) {
      fix(_at(a + (b - a) * i / n));
    }
  }

  CorridorPhase get phase => tracker.phaseOf('test');
}

void main() {
  const p = CorridorPhase.values;
  final [away, approaching, inside, left] = p;

  group('elephant_corridors.json', () {
    final raw = File('assets/elephant_corridors.json').readAsStringSync();
    final file = jsonDecode(raw) as Map<String, dynamic>;
    final all = parseCorridors(raw);
    final byId = {for (final c in all) c.id: c};
    final network =
        RailNetwork.fromJson(File('assets/railway_routes.json').readAsStringSync());
    final stationsFile =
        jsonDecode(File('assets/stations.json').readAsStringSync()) as Map<String, dynamic>;
    final stations = {
      for (final s in stationsFile['stations'] as List) s['name'] as String: s as Map,
    };
    double routeEnd(String r) => network.routes[r]!.points.last.chainageM;

    /// A station's place on [route], worked out from stations.json and the
    /// track. Fails if the station is not beside that route.
    double on(String route, String station) {
      final s = stations[station]!;
      final p = network
          .snap((s['lat'] as num).toDouble(), (s['lon'] as num).toDouble())
          ?.candidateForRoute(route);
      expect(p, isNotNull, reason: '$station is not beside $route');
      expect(p!.offsetM, lessThan(15), reason: station);
      return p.chainageM;
    }

    test('there are six hotspots, and only hotspots 4 and 5 have inferred extents', () {
      expect(all, hasLength(6));
      expect([for (final c in all) if (c.extentInferred) c.id],
          ['near-gal-oya-trincomalee-line', 'aluth-oya-kantale']);
      expect(raw, contains('close to Gal Oya'));
    });

    test('the six corridors, with the study\'s figures', () {
      expect(
        [for (final c in all) (c.name, c.line, c.routeId, c.lengthKm, c.shareOfLinePct, c.collisions)],
        [
          ('Palugaswewa – Gal Oya', 'Maho–Gal Oya', 'r16', 26.8, 81.8, 27),
          ('Gal Oya – Minneriya', 'Gal Oya–Batticaloa', 'r17', 10.2, 22.2, 6),
          ('Welikanda', 'Gal Oya–Batticaloa', 'r17', 15.3, 44.4, 12),
          ('Galgamuwa', 'Northern', null, null, null, null),
          ('Near Gal Oya (Trincomalee line)', 'Gal Oya–Trincomalee', 'r115', 5.2, 14.3, 2),
          ('Aluth Oya – Kantale', 'Gal Oya–Trincomalee', 'r115', 11.4, 71.4, 10),
        ],
      );
      for (final c in all) {
        expect(c.provisional, isTrue, reason: c.id);
        expect(c.source, file['source_short'], reason: c.id);
      }
      expect(file['source'], allOf(startsWith('Karunasena, T.'), contains('WILDLANKA'), contains('2024')));
    });

    test('the 16 km and 10.2 km figures, and why corridors err long, are in the file', () {
      final note = (file['_comment'] as List).join(' ');
      expect(note, allOf(contains('16 km'), contains('10.2 km'), contains('The study is what is used')));
      expect(note, allOf(contains('fails silently'), contains('only over-warns'), contains('Junction rule')));
    });

    test('stations.json is OpenStreetMap, credited, and separate from the track', () {
      final src = stationsFile['source'] as Map;
      expect(src['name'], 'OpenStreetMap');
      expect(src['licence'], 'ODbL 1.0');
      expect(src['attribution'], contains('OpenStreetMap contributors'));
      expect(File('assets/railway_routes.json').readAsStringSync(), isNot(contains('"stations"')));
      for (final c in all) {
        for (final end in [c.from, c.to]) {
          final s = end.station;
          if (s == null) continue;
          if (end.chainageM == null) {
            // Named but not found: absent from stations.json, and the file says so.
            expect(stations, isNot(contains(s)), reason: '${c.id}: $s');
            expect(end.basis, contains('not in stations.json'), reason: '${c.id}: $s');
          } else {
            expect(stations, contains(s), reason: '${c.id} names $s');
          }
        }
      }
    });

    test('Gal Oya is where r16 ends, r17 starts and r115 ends', () {
      final r16 = network.routes['r16']!, r17 = network.routes['r17']!;
      final r115 = network.routes['r115']!;
      for (final end in [r17.points.first, r115.points.last]) {
        expect((end.lat, end.lon), (r16.points.last.lat, r16.points.last.lon));
      }
      expect(routeEnd('r16') - on('r16', 'Gal Oya'), closeTo(171.1, 0.5)); // station before junction
    });

    test('Palugaswewa – Gal Oya: junction rule, 26.8 km back from the junction', () {
      final c = byId['palugaswewa-gal-oya']!;
      expect(c.to.chainageM, closeTo(routeEnd('r16'), 0.05));
      expect(c.from.chainageM, closeTo(routeEnd('r16') - 26800, 0.05));
      expect(on('r16', 'Palugaswewa'), inExclusiveRange(c.from.chainageM!, c.to.chainageM!));
      expect(on('r16', 'Gal Oya'), inExclusiveRange(c.from.chainageM!, c.to.chainageM!));
    });

    test('Gal Oya – Minneriya: junction rule, 10.2 km on from the junction', () {
      final c = byId['gal-oya-minneriya']!;
      expect(c.from.chainageM, network.routes['r17']!.points.first.chainageM);
      expect(c.to.chainageM, 10200);
      expect(on('r17', 'Minneriya'), inExclusiveRange(c.from.chainageM!, c.to.chainageM!));
    });

    test('every watched corridor is the study\'s length on the track', () {
      for (final c in CorridorTracker(all).watched) {
        final (_, lo, hi) = c.range!;
        expect(hi - lo, closeTo(c.lengthKm! * 1000, 0.5), reason: c.id);
      }
    });

    test('Welikanda: 15.3 km centred on the station', () {
      final w = on('r17', 'Welikanda'), c = byId['welikanda']!;
      expect(c.from.chainageM, closeTo(w - 7650, 0.2));
      expect(c.to.chainageM, closeTo(w + 7650, 0.2));
    });

    test('hotspot 4: 5.2 km out from the Gal Oya junction on r115', () {
      final c = byId['near-gal-oya-trincomalee-line']!;
      expect(c.to.chainageM, closeTo(routeEnd('r115'), 0.05));
      expect(c.from.chainageM, closeTo(routeEnd('r115') - 5200, 0.05));
    });

    test('hotspot 5: anchored at Kantale, 11.4 km back toward Gal Oya', () {
      final c = byId['aluth-oya-kantale']!;
      final kantale = on('r115', 'Kantale');
      expect(c.to.station, 'Kantale');
      expect(c.to.chainageM, closeTo(kantale, 0.2));
      // Gal Oya is the end of r115, so toward it is up the chainage.
      expect(routeEnd('r115'), greaterThan(kantale));
      expect(c.from.chainageM, closeTo(kantale + 11400, 0.2));
      expect(c.from.station, isNull, reason: 'the far end is the study\'s length, not a station');
      expect(c.extentInferred, isTrue);
      // Clear of hotspot 4, which runs from the junction.
      expect(c.from.chainageM!, lessThan(byId['near-gal-oya-trincomalee-line']!.range!.$2));
    });

    test('Aluth Oya: recorded as searched for and not a station, so nobody repeats it', () {
      final entry = (file['corridors'] as List).firstWhere((c) => c['id'] == 'aluth-oya-kantale') as Map;
      final note = entry['aluth_oya'] as String;
      expect(note, contains('not a railway station'));
      expect(note, contains('do not search again'));
      expect(note, contains('Agbopura'));
      expect(stations, isNot(contains('Aluth Oya')));
      for (final c in all) {
        expect([c.from.station, c.to.station], isNot(contains('Aluth Oya')), reason: c.id);
      }
    });

    test('every chainage is on its route, and an unknown one says why', () {
      for (final c in all) {
        for (final end in [c.from, c.to]) {
          expect(end.basis, isNotEmpty, reason: c.id);
          final m = end.chainageM;
          if (m != null) {
            expect(m, inInclusiveRange(0, network.routes[c.routeId]!.lengthM), reason: c.id);
          }
        }
      }
    });

    test('watched: all but Galgamuwa, whose extent is not known', () {
      expect([for (final c in CorridorTracker(all).watched) c.id], [
        'palugaswewa-gal-oya',
        'gal-oya-minneriya',
        'welikanda',
        'near-gal-oya-trincomalee-line',
        'aluth-oya-kantale',
      ]);
    });

    test('Maho to Batticaloa on the real track: each corridor in turn', () {
      final t = CorridorTracker(all);
      var now = _t0;
      final seen = <String>[];
      for (final r in ['r16', 'r17']) {
        for (final pt in network.routes[r]!.points) {
          now = now.add(const Duration(seconds: 3));
          final changes = t.update(network.snap(pt.lat, pt.lon, gpsAccuracyM: 10), now);
          seen.addAll([for (final c in changes) if (c.to != CorridorPhase.away) '${c.corridor.id} ${c.to.name}']);
        }
      }
      expect(seen, [
        'palugaswewa-gal-oya approaching',
        'palugaswewa-gal-oya inside',
        // Coming off r16, Gal Oya – Minneriya is never "approaching": the
        // approach is only looked for on the corridor's own route.
        'gal-oya-minneriya inside',
        // Hotspot 4 ends at the junction, the one point all three lines share,
        // so passing through Gal Oya touches it. "Left" after 30 s on r17.
        'near-gal-oya-trincomalee-line inside',
        'palugaswewa-gal-oya left',
        'near-gal-oya-trincomalee-line left',
        'gal-oya-minneriya left',
        'welikanda approaching',
        'welikanda inside',
        'welikanda left',
      ]);
    });

    test('Trincomalee to Gal Oya on the real track: hotspot 5, then hotspot 4', () {
      final t = CorridorTracker(all);
      var now = _t0;
      final seen = <String>[];
      final notices = <String, double?>{};
      // Fixes no more than 100 m apart, as a train gives them: the track's own
      // points are up to 2.8 km apart here, which would skip "approaching".
      final pts = network.routes['r115']!.points;
      final fixes = <(double, double)>[(pts.first.lat, pts.first.lon)];
      for (var i = 1; i < pts.length; i++) {
        final a = pts[i - 1], b = pts[i];
        final n = max(1, ((b.chainageM - a.chainageM) / 100).ceil());
        for (var k = 1; k <= n; k++) {
          fixes.add((a.lat + (b.lat - a.lat) * k / n, a.lon + (b.lon - a.lon) * k / n));
        }
      }
      for (final (lat, lon) in fixes) {
        now = now.add(const Duration(seconds: 3));
        final changes = t.update(network.snap(lat, lon, gpsAccuracyM: 10), now);
        seen.addAll([for (final c in changes) if (c.to != CorridorPhase.away) '${c.corridor.id} ${c.to.name}']);
        final n = t.notice;
        if (n != null && n.corridor.id == 'aluth-oya-kantale' && n.phase == CorridorPhase.inside) {
          notices.putIfAbsent('first inside', () => n.metres);
        }
      }
      expect(seen, [
        'aluth-oya-kantale approaching',
        'aluth-oya-kantale inside',
        'aluth-oya-kantale left',
        'near-gal-oya-trincomalee-line approaching',
        'near-gal-oya-trincomalee-line inside',
        // The junction is the one point the three lines share, as above.
        'palugaswewa-gal-oya inside',
        'gal-oya-minneriya inside',
      ]);
      // Entering at Kantale heading for Gal Oya: the whole 11.4 km is ahead.
      expect(notices['first inside'], closeTo(11400, 300));
    });

    group('a jump never leaves the band behind', () {
      // Into Welikanda on the real track, the way the app feeds it: the snapped
      // position and the fix itself, 3 s apart.
      (CorridorTracker, DateTime) intoWelikanda() {
        final t = CorridorTracker(all, network: network);
        var now = _t0;
        for (final p in network.routes['r17']!.points) {
          if (p.chainageM < 48000 || p.chainageM > 60000) continue;
          now = now.add(const Duration(seconds: 3));
          t.update(network.snap(p.lat, p.lon, gpsAccuracyM: 5), now, lat: p.lat, lon: p.lon);
        }
        expect(t.notice?.corridor.id, 'welikanda');
        expect(t.notice?.phase, CorridorPhase.inside);
        expect(t.notice?.metres, isNotNull);
        return (t, now);
      }

      test('to Colombo, off every track: gone on the first fix', () {
        final (t, now) = intoWelikanda();
        const lat = 6.91858, lon = 79.86123; // the phone's real fix in the demo run
        final snapped = network.snap(lat, lon, gpsAccuracyM: 10);
        expect(snapped, isNull, reason: 'this fix is off every track');
        final changes = t.update(snapped, now.add(const Duration(seconds: 1)), lat: lat, lon: lon);
        expect(t.notice, isNull);
        expect(t.phaseOf('welikanda'), CorridorPhase.away);
        expect(changes.map((c) => '${c.corridor.id} ${c.to.name}'), ['welikanda away']);
      });

      test('to another line far away, on a track: gone on the first fix, no 30 s grace', () {
        final (t, now) = intoWelikanda();
        final far = network.routes['r16']!.points.first; // the Maho end, far from Welikanda
        final snapped = network.snap(far.lat, far.lon, gpsAccuracyM: 5);
        expect(snapped, isNotNull);
        t.update(snapped, now.add(const Duration(seconds: 1)), lat: far.lat, lon: far.lon);
        expect(t.notice, isNull);
      });

      test('no fix at all inside: the corridor stays, with no distance', () {
        final (t, now) = intoWelikanda();
        t.update(null, now.add(const Duration(seconds: 1)));
        expect(t.notice?.phase, CorridorPhase.inside);
        expect(t.notice?.metres, isNull, reason: 'no fix to measure from');
      });

      test('a fix off the track but close to it: kept, with no distance', () {
        final (t, now) = intoWelikanda();
        final on = network.routes['r17']!.points.lastWhere((p) => p.chainageM < 58000);
        final lat = on.lat + 300 / 111320; // 300 m north of the track
        final snapped = network.snap(lat, on.lon, gpsAccuracyM: 5);
        expect(snapped?.candidateForRoute('r17'), isNull, reason: 'not on the line');
        t.update(snapped, now.add(const Duration(seconds: 1)), lat: lat, lon: on.lon);
        expect(t.notice?.phase, CorridorPhase.inside);
        expect(t.notice?.metres, isNull);
      });

      test('back on the line after the gap: the distance returns', () {
        final (t, now) = intoWelikanda();
        t.update(null, now.add(const Duration(seconds: 1)));
        final p = network.routes['r17']!.points.firstWhere((p) => p.chainageM > 60100);
        t.update(network.snap(p.lat, p.lon, gpsAccuracyM: 5), now.add(const Duration(seconds: 2)),
            lat: p.lat, lon: p.lon);
        expect(t.notice?.metres, closeTo(66887 - p.chainageM, 5));
      });

      test('the app gives the tracker the network and the fix', () {
        final src = File('lib/main.dart').readAsStringSync();
        expect(src, contains('CorridorTracker(list, network: net)'));
        expect(src, contains('_corridors?.update(curPos, now, lat: pos.latitude, lon: pos.longitude)'));
      });
    });
  });

  group('range', () {
    test('either way round is the same stretch', () {
      expect(_corridor(from: 70000, to: 60000).range, ('r16', 60000.0, 70000.0));
    });
    test('no range without a route and both ends', () {
      for (final c in [_corridor(route: null), _corridor(from: null), _corridor(to: null)]) {
        expect(c.range, isNull);
        final t = CorridorTracker([c]);
        for (var m = 55000.0; m < 75000; m += 100) {
          expect(t.update(_at(m), _t0), isEmpty);
        }
      }
    });
  });

  group('approaching, inside, left', () {
    test('a run through says each once, in order, in either direction', () {
      for (final (a, b) in [(50000.0, 80000.0), (80000.0, 50000.0)]) {
        final r = _Run()..drive(a, b);
        expect(r.entered, [approaching, inside, left, away], reason: '$a -> $b');
      }
    });

    test('where each one happens', () {
      final r = _Run()..drive(50000, 57990);
      expect(r.phase, away); // 2,010 m before
      r.drive(57990, 58010);
      expect(r.phase, approaching); // 1,990 m before
      r.drive(58010, 59999);
      expect(r.phase, approaching);
      r.fix(_at(60000));
      expect(r.phase, inside); // at the boundary, not after it
      r.drive(60000, 70099);
      expect(r.phase, inside); // within the margin
      r.fix(_at(70101));
      expect(r.phase, left);
      r.drive(70101, 70499);
      expect(r.phase, left);
      r.drive(70499, 70510);
      expect(r.phase, away);
    });

    test('a train going away nearby is not approaching', () {
      expect((_Run()..drive(59500, 50000)).entered, isEmpty);
    });

    test('the app opened inside a corridor says inside at once', () {
      expect((_Run()..fix(_at(65000))).entered, [inside]);
    });

    test('the app opened just before one: only once the train moves towards it', () {
      final r = _Run();
      for (var i = 0; i < 50; i++) {
        r.fix(_at(59000));
      }
      expect(r.entered, isEmpty);
      r.drive(59000, 59150);
      expect(r.entered, [approaching]);
    });

    test('turning back before it ends approaching; coming again starts it again', () {
      final r = _Run()
        ..drive(55000, 59000)
        ..drive(59000, 57500);
      expect(r.entered, [approaching, away]);
      r.drive(57500, 60500);
      expect(r.entered, [approaching, away, approaching, inside]);
    });

    test('turning back inside leaves by the end it came in', () {
      final r = _Run()
        ..drive(55000, 62000)
        ..drive(62000, 58000);
      expect(r.entered, [approaching, inside, left, away]);
    });

    test('turning back after leaving is inside again', () {
      final r = _Run()
        ..drive(65000, 70300)
        ..drive(70300, 69000);
      expect(r.entered, [inside, left, approaching, inside]);
    });
  });

  group('no flapping', () {
    for (final (name, where) in [
      ('2 km before', 58000.0),
      ('the near boundary', 60000.0),
      ('the far boundary', 70000.0),
      ('the exit margin', 70100.0),
      ('where left becomes away', 70500.0),
    ]) {
      test('an hour standing at $name, GPS wandering 45 m either way', () {
        for (var seed = 0; seed < 20; seed++) {
          final rnd = Random(seed);
          double wander() => (rnd.nextDouble() * 2 - 1) * 45;
          final r = _Run()..drive(where > 65000 ? 65000 : 55000, where - 50);
          final before = r.entered.length;
          for (var i = 0; i < 1200; i++) {
            r.fix(_at(where + wander()));
          }
          final changes = r.entered.skip(before).toList();
          expect(changes.length, lessThanOrEqualTo(1), reason: 'seed $seed: $changes');
        }
      });
    }

    test('a slow, noisy run through still says each once', () {
      for (var seed = 0; seed < 20; seed++) {
        final rnd = Random(seed);
        final r = _Run();
        for (var m = 55000.0; m < 75000; m += 8) {
          r.fix(_at(m + (rnd.nextDouble() * 2 - 1) * 45));
        }
        expect(r.entered, [approaching, inside, left, away], reason: 'seed $seed');
      }
    });
  });

  group('GPS lost, and other tracks', () {
    test('no position keeps the phase, for as long as it lasts', () {
      final r = _Run()..drive(55000, 65000);
      for (var i = 0; i < 1200; i++) {
        r.fix(null);
      }
      expect(r.phase, inside);
      expect(r.entered, [approaching, inside]);
    });

    test('GPS lost before it and back beyond it: left, not nothing', () {
      final r = _Run()..drive(55000, 59000);
      r
        ..fix(null)
        ..fix(_at(70300));
      expect(r.entered, [approaching, left]);
    });

    test('a parallel track within GPS error is the same line', () {
      final r = _Run()..drive(55000, 65000);
      for (var i = 0; i < 100; i++) {
        r.fix(_at(1200, route: 'r90', also: [('r16', 65000)]));
      }
      expect(r.entered, [approaching, inside]);
    });

    test('a station loop for under 30 s changes nothing', () {
      final r = _Run()..drive(55000, 65000);
      for (var i = 0; i < 9; i++) {
        r.fix(_at(100, route: 'r90'));
      }
      r.fix(_at(65500));
      expect(r.entered, [approaching, inside]);
    });

    test('taking another line at a junction leaves it', () {
      final r = _Run()..drive(55000, 65000);
      for (var i = 0; i < 30; i++) {
        r.fix(_at(100.0 + i * 50, route: 'r115'));
      }
      expect(r.entered, [approaching, inside, left, away]);
    });

    test('another line altogether is never near it', () {
      final r = _Run();
      for (var m = 50000.0; m < 80000; m += 50) {
        r.fix(_at(m, route: 'r17'));
      }
      expect(r.entered, isEmpty);
    });
  });

  test('two corridors are followed separately', () {
    final t = CorridorTracker([_corridor(), _corridor(id: 'next', from: 71000, to: 75000)]);
    final seen = <String>[];
    for (var m = 55000.0; m < 80000; m += 50) {
      seen.addAll(t.update(_at(m), _t0).map((c) => '$c'));
    }
    expect(seen, [
      'test: away -> approaching',
      'test: approaching -> inside',
      'next: away -> approaching',
      'test: inside -> left',
      'test: left -> away',
      'next: approaching -> inside',
      'next: inside -> left',
      'next: left -> away',
    ]);
  });

  test('on the real track, from coordinates, following its curves', () {
    final network =
        RailNetwork.fromJson(File('assets/railway_routes.json').readAsStringSync());
    final r = _Run();
    for (final pt in network.routes['r16']!.points) {
      if (pt.chainageM < 50000) continue;
      r.fix(network.snap(pt.lat, pt.lon, gpsAccuracyM: 10));
    }
    expect(r.entered.where((x) => x != away), [approaching, inside, left]);
  });
}
