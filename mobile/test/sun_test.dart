import 'package:flutter_test/flutter_test.dart';

import 'package:railguard_app/sun.dart';

// Colombo Fort, as in warning_test.dart.
const fortLat = 6.9337, fortLon = 79.8500;
const kandyLat = 7.2914, kandyLon = 80.6350;
const jaffnaLat = 9.6615, jaffnaLon = 80.0255;

/// The documented accuracy is 0.01 degrees; this allows rounding on top.
const tolDeg = 0.02;

/// A Sri Lanka clock time (UTC+5:30) as an instant, whatever zone the machine
/// running the tests is in.
DateTime lk(int y, int mo, int d, int h, int mi) =>
    DateTime.utc(y, mo, d, h, mi).subtract(const Duration(hours: 5, minutes: 30));

void main() {
  test('published example: NREL Solar Position Algorithm, 39.872 degrees', () {
    // The worked example in NREL/TP-560-34302: 17 Oct 2003 12:30:30, UTC-7, Golden,
    // Colorado. Their topocentric elevation before refraction is 39.872046.
    final e = sunElevationDeg(DateTime.utc(2003, 10, 17, 19, 30, 30), 39.742476, -105.1786);
    expect(e, closeTo(39.872, tolDeg));
  });

  // Reference values: Meeus, Astronomical Algorithms (the NOAA calculator's
  // method), which goes by the equation of time and so shares no formula with
  // sun.dart. It gives 39.8721 for the NREL example above.
  group('reference values (Meeus)', () {
    final cases = <(String, DateTime, double, double, double)>[
      ('Fort 12 Dec 05:30, before dawn', lk(2026, 12, 12, 5, 30), fortLat, fortLon, -10.522),
      ('Fort 12 Dec 06:30, just risen', lk(2026, 12, 12, 6, 30), fortLat, fortLon, 3.193),
      ('Fort 12 Dec 17:45, just before sunset', lk(2026, 12, 12, 17, 45), fortLat, fortLon, 1.692),
      ('Fort 12 Dec 18:15, dusk', lk(2026, 12, 12, 18, 15), fortLat, fortLon, -5.155),
      ('Fort 12 Dec 18:45, dark', lk(2026, 12, 12, 18, 45), fortLat, fortLon, -12.035),
      ('Fort midnight', lk(2026, 12, 13, 0, 0), fortLat, fortLon, -73.784),
      ('Fort equinox midday', lk(2026, 3, 20, 12, 15), fortLat, fortLon, 82.894),
      ('Fort 21 Jun midday, sun to the north', lk(2026, 6, 21, 12, 12), fortLat, fortLon, 73.495),
      ('Fort 21 Dec midday, sun to the south', lk(2026, 12, 21, 12, 9), fortLat, fortLon, 59.630),
      ('Kandy 21 Jun 18:30', lk(2026, 6, 21, 18, 30), kandyLat, kandyLon, -1.813),
      ('Jaffna 21 Jun 06:00', lk(2026, 6, 21, 6, 0), jaffnaLat, jaffnaLon, 1.199),
      ('Fort 1 Sep 2040 18:00', lk(2040, 9, 1, 18, 0), fortLat, fortLon, 3.521),
      // Far from Sri Lanka: a swapped longitude or latitude sign shows here.
      ('New York 21 Jun 12:00', DateTime.utc(2026, 6, 21, 16), 40.7128, -74.0060, 68.880),
      ('Sydney 21 Dec 09:00', DateTime.utc(2026, 12, 20, 22), -33.8688, 151.2093, 38.510),
    ];
    for (final (name, time, lat, lon, want) in cases) {
      test('$name: $want', () {
        expect(sunElevationDeg(time, lat, lon), closeTo(want, tolDeg));
      });
    }
  });

  group('isNight: on below -4, off above -3', () {
    test('clear of the limits, the last state does not matter', () {
      for (final was in [true, false]) {
        expect(isNight(-4.01, wasNight: was), isTrue);
        expect(isNight(-60, wasNight: was), isTrue);
        expect(isNight(-2.99, wasNight: was), isFalse);
        expect(isNight(80, wasNight: was), isFalse);
      }
    });
    test('between the limits, and exactly on them, it stays as it was', () {
      for (final e in [-4.0, -3.5, -3.0]) {
        expect(isNight(e, wasNight: true), isTrue, reason: '$e');
        expect(isNight(e, wasNight: false), isFalse, reason: '$e');
      }
    });
    test('an elevation that is not a number changes nothing', () {
      expect(isNight(double.nan, wasNight: true), isTrue);
      expect(isNight(double.nan, wasNight: false), isFalse);
    });
    // Switch times from the Meeus reference: 18:09:57 and 06:03:20.
    test('Fort, noon to noon from 12 Dec 2026: on at 18:10, off at 06:04, once each', () {
      var night = false;
      final switches = <(DateTime, bool)>[];
      for (var t = lk(2026, 12, 12, 12, 0);
          t.isBefore(lk(2026, 12, 13, 12, 0));
          t = t.add(const Duration(minutes: 1))) {
        final now = isNight(sunElevationDeg(t, fortLat, fortLon), wasNight: night);
        if (now != night) switches.add((t, now));
        night = now;
      }
      expect(switches, [(lk(2026, 12, 12, 18, 10), true), (lk(2026, 12, 13, 6, 4), false)]);
    });
  });

  test('a local DateTime and the same instant in UTC agree', () {
    final utc = lk(2026, 12, 12, 18, 15);
    expect(sunElevationDeg(utc.toLocal(), fortLat, fortLon),
        sunElevationDeg(utc, fortLat, fortLon));
  });

  test('always a real angle, every 10 minutes for a year', () {
    var t = DateTime.utc(2026);
    while (t.year == 2026) {
      expect(sunElevationDeg(t, fortLat, fortLon), inInclusiveRange(-90, 90), reason: '$t');
      t = t.add(const Duration(minutes: 10));
    }
  });
}
