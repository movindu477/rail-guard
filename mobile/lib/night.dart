/// Whether the app is in night mode now. The rule itself is in sun.dart; this
/// holds the current answer and the testing override.
///
/// Used by the app and by the bubble, which is a separate engine: keep it free
/// of Firestore, plugins and widgets.
library;

import 'package:flutter/foundation.dart';

import 'sun.dart';

const _force = String.fromEnvironment('RG_FORCE_NIGHT');

/// Testing switch, debug builds only, so a screen can be checked in both modes
/// at any hour: --dart-define=RG_FORCE_NIGHT=true is always night, =false
/// always day. Left out, the sun decides.
const bool? forcedNight = !kDebugMode || _force == '' ? null : _force == 'true';

/// Colombo, used until there is a GPS fix. Anywhere in Sri Lanka the sun is
/// within about 3 degrees of its elevation here.
const _fallbackLat = 6.9271, _fallbackLon = 79.8612;

bool nightAt(DateTime now, {double? lat, double? lon, required bool wasNight}) =>
    forcedNight ??
    isNight(
      sunElevationDeg(now, lat ?? _fallbackLat, lon ?? _fallbackLon),
      wasNight: wasNight,
    );

class NightMode extends ValueNotifier<bool> {
  NightMode() : super(nightAt(DateTime.now(), wasNight: false));

  double? _lat, _lon;

  /// Call with each fix, and about once a minute without one. Listeners hear
  /// only a change. Without a position the last one known is used.
  void update(DateTime now, {double? lat, double? lon}) {
    if (lat != null && lon != null) {
      _lat = lat;
      _lon = lon;
    }
    value = nightAt(now, lat: _lat, lon: _lon, wasNight: value);
  }
}

/// The app's one instance. The bubble cannot see it: BubbleData.night.
final nightMode = NightMode();
