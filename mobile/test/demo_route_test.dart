// The corridor demo route (assets/demo_route_corridor.json), driven point by
// point through the app's real corridor tracker and real hazard rules: into,
// through and out of Welikanda, with BRAKE NOW inside the corridor taking the
// band's place. Rebuild the route with
// `python tool/make_demo_route.py --corridor welikanda`.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:railguard_app/corridors.dart';
import 'package:railguard_app/sim.dart';
import 'package:railguard_app/ui/corridor_band.dart';
import 'package:railguard_app/warning.dart';

final _t0 = DateTime(2026, 12, 17, 20);

void main() {
  final file = jsonDecode(File('assets/demo_route_corridor.json').readAsStringSync()) as Map<String, dynamic>;
  final network = RailNetwork.fromJson(File('assets/railway_routes.json').readAsStringSync());
  final corridors = parseCorridors(File('assets/elephant_corridors.json').readAsStringSync());
  final sim = SimDrive.parse(jsonEncode(file), () => false);
  final route = sim.route;
  final hz = file['hazard'] as List;
  final hazard = Hazard(
    id: 'demo',
    latitude: (hz[0] as num).toDouble(),
    longitude: (hz[1] as num).toDouble(),
    objectType: 'animal',
    severity: 'blocked', // what the camera writes, and what the tool files
    reportedBy: 'auto',
    unitId: 'test-camera',
    confidence: 0.9,
  );

  /// Drives every point, 1 s apart as the sim does, and records what the
  /// driver would see at each: the corridor band (or null) and the alert level.
  List<(CorridorNotice?, AlertLevel?, String)> drive() {
    final tracker = CorridorTracker(corridors, network: network); // as the app builds it
    final seen = <(CorridorNotice?, AlertLevel?, String)>[];
    var now = _t0;
    for (var i = 0; i < route.length; i++) {
      now = now.add(const Duration(seconds: 1));
      final (lat, lon) = route[i];
      final next = route[i + 1 < route.length ? i + 1 : i - 1];
      final heading = i + 1 < route.length
          ? bearingDeg(lat, lon, next.$1, next.$2)
          : (bearingDeg(next.$1, next.$2, lat, lon));
      final changes = tracker.update(network.snap(lat, lon, gpsAccuracyM: 5), now, lat: lat, lon: lon);
      final ahead = hazardsAhead(
        lat: lat,
        lon: lon,
        headingDeg: heading,
        hazards: [hazard],
        now: now,
        network: network,
        travelDirection: TravelDirection.increasing,
        gpsAccuracyM: 5,
      );
      final level = ahead.isEmpty ? null : ahead.first.level;
      seen.add((tracker.notice, level, changes.map((c) => '${c.corridor.id} ${c.to.name}').join(',')));
    }
    return seen;
  }

  final run = drive();

  test('the route file is the one the app loads, and says it is cut', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    expect(await rootBundle.loadString(simRouteAsset('corridor')),
        File('assets/demo_route_corridor.json').readAsStringSync());
    expect(simRouteAsset(''), 'assets/demo_route.json');
    expect(file['corridor'], 'welikanda');
    expect(file['note'], contains('cut'));
    expect(sim.skippedM, closeTo(12000, 1));
    expect(simLabel(sim.skippedM), 'Simulated GPS  ·  12.0 km cut');
    expect(simLabel(null), 'Simulated GPS');
  });

  test('approaching, inside, left: Welikanda only, each once', () {
    final changes = [for (final (_, _, c) in run) if (c.isNotEmpty) ...c.split(',')]
        .where((c) => !c.endsWith(' away'))
        .toList();
    expect(changes, ['welikanda approaching', 'welikanda inside', 'welikanda left']);
  });

  test('the cut is one step, and both sides of it are inside the corridor', () {
    final i = (file['cut'] as Map)['after_index'] as int;
    final (before, _, _) = run[i];
    final (after, _, _) = run[i + 1];
    expect(before?.phase, CorridorPhase.inside);
    expect(after?.phase, CorridorPhase.inside);
    expect(after?.metres, closeTo(1000, 30), reason: 'resumes 1 km before the far end');
  });

  test('BRAKE NOW comes inside the corridor, and the band gives way to it', () {
    final stopAt = run.indexWhere((s) => s.$2 == AlertLevel.stop);
    expect(stopAt, greaterThan(0), reason: 'the scripted hazard must reach BRAKE NOW');
    final (notice, level, _) = run[stopAt];
    expect(notice?.phase, CorridorPhase.inside, reason: 'BRAKE NOW inside the corridor');
    expect(corridorNoticeToShow(notice, level), isNull, reason: 'band hidden under BRAKE NOW');
    // Just before it, inside, the band was showing.
    final (before, beforeLevel, _) = run[stopAt - 1];
    expect(before?.phase, CorridorPhase.inside);
    expect(corridorNoticeToShow(before, beforeLevel), isNotNull);
  });

  test('the sim, braking at BRAKE NOW, stops short of the hazard and inside the corridor', () {
    final stopAt = run.indexWhere((s) => s.$2 == AlertLevel.stop);
    final stoppingM = SimDrive.cruiseMps * SimDrive.cruiseMps / (2 * SimDrive.brakeMps2);
    final ch = file['chainage_m'] as Map;
    final stopPoint = (ch['start'] as num) + stopAt * sim.stepM;
    expect(stopPoint + stoppingM, lessThan((ch['hazard'] as num) - 100));
    expect(stopPoint, greaterThan(ch['corridor_start'] as num));
  });
  test('after the run, a fix back in Colombo clears the band at once', () {
    final tracker = CorridorTracker(corridors, network: network);
    var now = _t0;
    final cutAt = (file['cut'] as Map)['after_index'] as int;
    for (final (lat, lon) in route.take(cutAt)) {
      now = now.add(const Duration(seconds: 1));
      tracker.update(network.snap(lat, lon, gpsAccuracyM: 5), now, lat: lat, lon: lon);
    }
    expect(tracker.notice?.phase, CorridorPhase.inside);
    tracker.update(null, now.add(const Duration(seconds: 1)), lat: 6.91858, lon: 79.86123);
    expect(tracker.notice, isNull);
  });

  test('switching duty in the demo build never swaps the simulated drive for the real GPS', () {
    final src = File('lib/main.dart').readAsStringSync().replaceAll('\r\n', '\n');
    final start = src.indexOf('Future<void> _restartGps() async {');
    final body = src.substring(start, src.indexOf('\n  }\n', start));
    expect(body.indexOf('if (simMode) return;'), greaterThan(0));
    expect(body.indexOf('if (simMode) return;'), lessThan(body.indexOf('_gpsSub?.cancel()')));
  });
}
