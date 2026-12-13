import 'package:flutter_test/flutter_test.dart';

import 'package:railguard_app/night.dart';

/// A Sri Lanka clock time (UTC+5:30) as an instant.
DateTime lk(int d, int h, int mi) =>
    DateTime.utc(2026, 12, d, h, mi).subtract(const Duration(hours: 5, minutes: 30));

void main() {
  // Switch times are the Meeus reference in sun_test.dart: 18:10 and 06:04.
  test('Fort, 12 Dec: on at 18:10, off at 06:04, and listeners hear each once', () {
    final mode = NightMode()..update(lk(12, 12, 0), lat: 6.9337, lon: 79.8500);
    expect(mode.value, isFalse);
    var heard = 0;
    mode.addListener(() => heard++);
    mode.update(lk(12, 18, 9));
    expect(mode.value, isFalse);
    mode.update(lk(12, 18, 10));
    expect(mode.value, isTrue);
    mode.update(lk(12, 23, 0));
    mode.update(lk(13, 6, 3));
    expect(mode.value, isTrue);
    mode.update(lk(13, 6, 4));
    expect(mode.value, isFalse);
    expect(heard, 2);
  });

  test('works before any GPS fix', () {
    expect(nightAt(lk(12, 21, 0), wasNight: false), isTrue);
    expect(nightAt(lk(12, 12, 0), wasNight: true), isFalse);
  });

  test('the last position is kept when a later update has none', () {
    // London, where 12 Dec 2026 06:30 UTC is still night; in Colombo it is noon.
    final mode = NightMode()..update(DateTime.utc(2026, 12, 12, 0), lat: 51.5, lon: -0.13);
    mode.update(DateTime.utc(2026, 12, 12, 6, 30));
    expect(mode.value, isTrue);
  });

  test('nothing is forced unless a build asks for it', () => expect(forcedNight, isNull));
}
