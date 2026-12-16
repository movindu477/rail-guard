// The corridor data as the app reads it: through the asset bundle, from the
// assets pubspec.yaml registers. test/corridors_test.dart reads the same files
// straight off disk, which works whether or not the app can see them; so it
// proves the maths and nothing about the data reaching a phone. This does.

import 'dart:io';

import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:railguard_app/corridors.dart';
import 'package:railguard_app/railway.dart';

/// Real I/O, as the app does it, with a limit: a load that fails must fail
/// the test, not hang the run (a missing asset once left the next test waiting).
Future<void> _real(WidgetTester tester, Future<void> Function() body) =>
    tester.runAsync(() => body().timeout(const Duration(seconds: 30)));

void main() {
  testWidgets('the corridors and stations load through rootBundle', (tester) async {
    await _real(tester, () async {
      final corridors = await loadCorridors();
      final stations = await loadStations();

      expect(corridors.map((c) => c.id), [
        'palugaswewa-gal-oya',
        'gal-oya-minneriya',
        'welikanda',
        'galgamuwa',
        'near-gal-oya-trincomalee-line',
        'aluth-oya-kantale',
      ]);
      // Galgamuwa (extent not known) is not watched: half a corridor would
      // read as safe.
      expect(CorridorTracker(corridors).watched.map((c) => c.id), [
        'palugaswewa-gal-oya',
        'gal-oya-minneriya',
        'welikanda',
        'near-gal-oya-trincomalee-line',
        'aluth-oya-kantale',
      ]);

      // Every station a corridor names is in stations.json. Aluth Oya is not
      // a station, and no corridor names it as one.
      final names = stations.map((s) => s.name).toSet();
      for (final c in corridors) {
        for (final end in [c.from, c.to]) {
          final s = end.station;
          if (s == null) continue;
          expect(names, contains(s), reason: '${c.id}: $s');
        }
      }
      expect(names, isNot(contains('Aluth Oya')));
    });
  });

  testWidgets('each watched corridor lies on a route the app loads', (tester) async {
    await _real(tester, () async {
      final network = await loadRailNetwork();
      for (final c in CorridorTracker(await loadCorridors()).watched) {
        final (route, start, end) = c.range!;
        final r = network.routes[route];
        expect(r, isNotNull, reason: '${c.id}: no route $route');
        expect(start, greaterThanOrEqualTo(0), reason: c.id);
        expect(end, lessThanOrEqualTo(r!.lengthM + 1), reason: c.id);
      }
    });
  });

  testWidgets('the bundle holds the same data the maths tests read from disk', (tester) async {
    await _real(tester, () async {
      expect(await rootBundle.loadString(corridorsAsset),
          File(corridorsAsset).readAsStringSync());
      expect(await rootBundle.loadString(stationsAsset),
          File(stationsAsset).readAsStringSync());
    });
  });

  test('the app loads the corridors through the loader', () {
    final src = File('lib/main.dart').readAsStringSync();
    expect(src, contains('await loadCorridors()'));
    expect(src, isNot(contains("File('assets/")));
  });
}
