/// Where the sun is, for night mode: pure Dart, no Flutter and no package, so
/// it works offline and is unit tested in test/sun_test.dart.
library;

import 'dart:math';

double _rad(double deg) => deg * pi / 180;
double _deg(double rad) => rad * 180 / pi;

/// J2000.0, the epoch the formulas below count days from.
final DateTime _j2000 = DateTime.utc(2000, 1, 1, 12);

/// Height of the sun above the horizon in degrees at [time], seen from
/// [latDeg], [lonDeg] (east positive). Negative means below the horizon.
///
/// [time] may be local or UTC; it is the same instant either way.
///
/// This is the centre of the sun without atmospheric refraction, the figure
/// twilight is defined by: sunset is about -0.83, civil twilight ends at -6.
///
/// Low-precision formulas from the Astronomical Almanac, good to about 0.01
/// degrees from 1950 to 2050. In Sri Lanka the sun sets at roughly 1 degree
/// every 4 to 5 minutes, so that error is a few seconds.
double sunElevationDeg(DateTime time, double latDeg, double lonDeg) {
  final n = time.toUtc().difference(_j2000).inMilliseconds / Duration.millisecondsPerDay;

  // The sun's position along the ecliptic.
  final meanLon = 280.460 + 0.9856474 * n;
  final anomaly = _rad(357.528 + 0.9856003 * n);
  final eclipticLon = _rad(meanLon + 1.915 * sin(anomaly) + 0.020 * sin(2 * anomaly));
  final tilt = _rad(23.439 - 0.0000004 * n);

  // The same position as right ascension and declination.
  final rightAscension = atan2(cos(tilt) * sin(eclipticLon), cos(eclipticLon));
  final declination = asin(sin(tilt) * sin(eclipticLon));

  // How far the earth has turned: sidereal time here, less right ascension.
  final siderealDeg = 280.46061837 + 360.98564736629 * n + lonDeg;
  final hourAngle = _rad(siderealDeg) - rightAscension;

  final lat = _rad(latDeg);
  final sinElevation =
      sin(lat) * sin(declination) + cos(lat) * cos(declination) * cos(hourAngle);
  return _deg(asin(sinElevation.clamp(-1.0, 1.0)));
}

/// Night mode comes on when the sun drops below this, and goes off again only
/// above [nightOffAboveDeg]. The gap stops it flickering at the boundary.
const double nightOnBelowDeg = -4;
const double nightOffAboveDeg = -3;

/// Whether night mode should be on. Between the two limits, and if the
/// elevation is not a number, it stays as it was ([wasNight]).
bool isNight(double elevationDeg, {required bool wasNight}) {
  if (elevationDeg < nightOnBelowDeg) return true;
  if (elevationDeg > nightOffAboveDeg) return false;
  return wasNight;
}
