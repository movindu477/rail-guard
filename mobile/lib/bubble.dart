/// The floating bubble: what a driver sees after leaving the app mid-journey.
///
/// Why it exists
/// -------------
/// A driver cannot sit in the app for a whole run. They answer a call, check a
/// timetable, put the phone down. duty.dart already keeps the position
/// reporting alive in the background, so other drivers still see this train -
/// but this driver sees nothing. A warning that only appears when the app is
/// in front is a warning that arrives when it is least needed.
///
/// So the bubble is not a convenience. It is the only thing standing between a
/// driver who switched apps and a hazard ahead of them.
///
/// It runs in a SEPARATE Flutter engine from the main app. Nothing is shared:
/// no providers, no singletons, no Firestore listener. The app pushes it a
/// small snapshot with FlutterOverlayWindow.shareData() whenever something
/// changes, and the bubble renders whatever it last received.
///
/// What it shows: a three-line status band, read in one glance.
///   ⚠  BRAKE NOW                 level, with an icon (largest)
///      Person · 45 m ahead       detail
///      10005 DOWN · 2 s ago      footer: train, age, queued reports
///
/// Trust. Only the ABSENCE of a warning loses value with age; a warning does
/// not. So hazard levels are shown whatever the age of the data, and "clear"
/// is downgraded as the position ages:
///   position < 15 s     CLEAR, green
///   15 - 45 s           CLEAR, amber, "position 30 s old"
///   > 45 s / none       POSITION LOST, grey
///   no push for 20 s    NO DATA - app not responding, grey
/// Colour and word always agree, the icon changes with the level so it reads
/// without colour, and nothing animates: a moving box in peripheral vision
/// pulls the eye off the track.
///
/// Native views cannot render here: the overlay engine has no platform-view
/// registrar (tried GoogleMap: MissingPluginException on
/// flutter/platform_views). The drawn rail map below works offline and costs
/// nothing, and is kept behind [bubbleShowsMiniMap].
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:android_intent_plus/android_intent.dart';
import 'package:android_intent_plus/flag.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_overlay_window/flutter_overlay_window.dart';

// Only the constant: track.dart imports driver.dart (Firestore,
// SharedPreferences), and nothing of that may run in the overlay engine.
import 'track.dart' show earthRadiusM;

/// The bubble is an information band, not a map. The drawn rail map is kept
/// because it works offline and cost nothing, but a driver glancing at a
/// floating box needs the status, not geography.
const bubbleShowsMiniMap = false;

/// Stale after 20 s without a push. This catches the app going mute while
/// its process lives - a stuck isolate, a hung call, an error in the push
/// path - which is the dangerous case, because the bubble would otherwise
/// keep showing a confident CLEAR. It cannot catch the process being
/// killed: the overlay runs in that process and dies with it. A vanished
/// bubble is a visible failure; a lying one is not.
const staleAfter = Duration(seconds: 20);

/// "Clear" goes amber once the position is older than this...
const clearAgingAfter = Duration(seconds: 15);

/// ...and becomes POSITION LOST once older than this.
const positionLostAfter = Duration(seconds: 45);

/// Width of the drawn mini-map view, in metres.
const mapWidthM = 800.0;

/// The app's package: must match applicationId in
/// android/app/build.gradle.kts. The bubble launches MainActivity by explicit
/// component, so if the two differ the tap silently does nothing - no error,
/// no log. Change both together (com.example.* cannot go on the Play Store,
/// so this WILL change).
const _appPackage = 'com.example.railguard_app';

/// MainActivity's full class name: its Kotlin package (the first line of
/// android/app/src/main/kotlin/.../MainActivity.kt, which follows `namespace`
/// in build.gradle.kts) plus ".MainActivity". Deliberately NOT built from
/// [_appPackage]: changing applicationId does not move the class, so the two
/// can differ. Update this only if MainActivity.kt's package changes.
const _mainActivity = 'com.example.railguard_app.MainActivity';

/// The overlay runs in its own engine but the same process, so it can bring
/// MainActivity forward itself. Routing the tap through the app engine was
/// unreliable: shareData echoed back to the bubble and never arrived.
/// MainActivity is launchMode="singleTop", so this resumes the running
/// instance rather than starting a second one.
Future<void> _openApp() async {
  try {
    const intent = AndroidIntent(
      action: 'android.intent.action.MAIN',
      package: _appPackage,
      componentName: _mainActivity,
      flags: <int>[Flag.FLAG_ACTIVITY_NEW_TASK, Flag.FLAG_ACTIVITY_SINGLE_TOP],
    );
    await intent.launch();
  } catch (e) {
    // The bubble stays up: the driver keeps the warnings even if the app
    // could not be brought forward.
    debugPrint('RG_BUBBLE: launch failed: $e');
  }
}

/// One hazard in front of the train.
class BubbleHazard {
  final double lat;
  final double lon;
  final String what;
  final double? distanceM;
  final bool stop; // true = BRAKE NOW, false = CAUTION
  const BubbleHazard({
    required this.lat,
    required this.lon,
    required this.what,
    this.distanceM,
    required this.stop,
  });

  Map<String, dynamic> toJson() => {
        'lat': lat,
        'lon': lon,
        'what': what,
        'distance_m': distanceM,
        'stop': stop,
      };

  static BubbleHazard fromJson(Map<String, dynamic> m) => BubbleHazard(
        lat: (m['lat'] as num).toDouble(),
        lon: (m['lon'] as num).toDouble(),
        what: (m['what'] ?? 'object') as String,
        distanceM: (m['distance_m'] as num?)?.toDouble(),
        stop: (m['stop'] ?? false) as bool,
      );
}

class BubbleData {
  const BubbleData({
    this.trainLabel = '',
    this.level,            // null, 'CAUTION' or 'BRAKE NOW'
    this.what,             // 'person', 'cow', ...
    this.distanceM,        // null when not measurable
    this.gpsOk = false,
    this.lat,
    this.lon,
    this.headingDeg,       // null when stationary
    this.speedKmh,
    this.fixAt,            // when the GPS fix was taken (phone clock)
    this.ahead = const [], // hazards in front, nearest first
    this.queued = 0,       // driver reports waiting to send
    this.at,               // when the bubble RECEIVED this snapshot
  });

  final String trainLabel;
  final String? level;
  final String? what;
  final double? distanceM;
  final bool gpsOk;
  final double? lat;
  final double? lon;
  final double? headingDeg;
  final double? speedKmh;
  final DateTime? fixAt;
  final List<BubbleHazard> ahead;
  final int queued;
  final DateTime? at;

  static BubbleData fromJson(String s) {
    final m = jsonDecode(s) as Map<String, dynamic>;
    final fixMs = m['fix_at_ms'] as num?;
    return BubbleData(
      trainLabel: (m['train'] ?? '') as String,
      level: m['level'] as String?,
      what: m['what'] as String?,
      distanceM: (m['distance_m'] as num?)?.toDouble(),
      gpsOk: (m['gps_ok'] ?? false) as bool,
      lat: (m['lat'] as num?)?.toDouble(),
      lon: (m['lon'] as num?)?.toDouble(),
      headingDeg: (m['heading_deg'] as num?)?.toDouble(),
      speedKmh: (m['speed_kmh'] as num?)?.toDouble(),
      fixAt: fixMs == null ? null : DateTime.fromMillisecondsSinceEpoch(fixMs.toInt()),
      ahead: [
        for (final h in (m['ahead'] as List? ?? const []))
          BubbleHazard.fromJson(h as Map<String, dynamic>),
      ],
      queued: ((m['queued'] ?? 0) as num).toInt(),
      at: DateTime.now(),
    );
  }

  String toJsonString() => jsonEncode({
        'train': trainLabel,
        'level': level,
        'what': what,
        'distance_m': distanceM,
        'gps_ok': gpsOk,
        'lat': lat,
        'lon': lon,
        'heading_deg': headingDeg,
        'speed_kmh': speedKmh,
        'fix_at_ms': fixAt?.millisecondsSinceEpoch,
        'ahead': [for (final h in ahead) h.toJson()],
        'queued': queued,
      });
}

/// What the band says, its colour and icon. Colour, word and icon always
/// come from the same row, so they cannot disagree.
class _Status {
  final String level;
  final String detail;
  final Color colour;
  final IconData icon;
  const _Status(this.level, this.detail, this.colour, this.icon);
}

const _red = Color(0xFFDC2626);
const _amber = Color(0xFFD97706);
const _green = Color(0xFF15803D);
const _grey = Color(0xFF52525B);

String _ageText(Duration d) {
  final s = d.inSeconds.clamp(0, 1 << 30);
  if (s < 60) return '$s s';
  if (s < 3600) return '${s ~/ 60} min';
  return '${s ~/ 3600} h';
}

String _cap(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

/// One rail line as plain (lat, lon) records, with its bounding box so lines
/// far from the train are skipped without looking at their points.
class _Line {
  final List<(double, double)> pts;
  final double minLat, maxLat, minLon, maxLon;
  _Line(this.pts)
      : minLat = pts.map((p) => p.$1).reduce(min),
        maxLat = pts.map((p) => p.$1).reduce(max),
        minLon = pts.map((p) => p.$2).reduce(min),
        maxLon = pts.map((p) => p.$2).reduce(max);
}

class BubbleApp extends StatefulWidget {
  const BubbleApp({super.key});

  @override
  State<BubbleApp> createState() => _BubbleAppState();
}

class _BubbleAppState extends State<BubbleApp> {
  BubbleData _data = const BubbleData();
  StreamSubscription? _sub;
  Timer? _tick;
  List<_Line>? _lines;

  @override
  void initState() {
    super.initState();
    _sub = FlutterOverlayWindow.overlayListener.listen((event) {
      // Parse only what looks like the app's JSON snapshot, and never let a
      // bad message take the bubble down.
      if (event is! String) return;
      final s = event.trim();
      if (!s.startsWith('{')) return;
      try {
        final d = BubbleData.fromJson(s);
        setState(() => _data = d);
      } catch (e) {
        debugPrint('RG_BUBBLE: ignored unparseable message: $e');
      }
    });
    // Redraw once a second so ages and staleness update on their own, with
    // no message from the app. If the app goes mute, nothing else will say so
    // (if its process is killed, the bubble goes with it: see staleAfter).
    // (A redraw, not an animation: nothing on screen moves between states.)
    _tick = Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));
    if (bubbleShowsMiniMap) _loadLines();
  }

  // The overlay runs in its own engine but the same package, so rootBundle
  // reaches the same assets. Parsed into plain records, so the drawn map needs
  // nothing native.
  Future<void> _loadLines() async {
    try {
      final data = jsonDecode(await rootBundle.loadString('assets/railway_line.json'));
      final lines = <_Line>[
        for (final line in data['lines'] as List)
          if ((line as List).length >= 2)
            _Line([
              for (final p in line)
                ((p[0] as num).toDouble(), (p[1] as num).toDouble()),
            ]),
      ];
      if (mounted) setState(() => _lines = lines);
    } catch (e) {
      debugPrint('bubble: rail lines not loaded: $e');
    }
  }

  @override
  void dispose() {
    _sub?.cancel();
    _tick?.cancel();
    super.dispose();
  }

  Duration? get _pushAge => _data.at == null ? null : DateTime.now().difference(_data.at!);

  bool get _stale => _pushAge == null || _pushAge! > staleAfter;

  /// Age of the GPS fix, or null when there is none.
  Duration? get _fixAge =>
      _data.fixAt == null ? null : DateTime.now().difference(_data.fixAt!);

  /// Hazards in front, as one line: "Person · 45 m ahead (+2 more)".
  String _hazardLine() {
    final ahead = _data.ahead;
    if (ahead.isEmpty) {
      final d = _data.distanceM;
      return '${_cap(_data.what ?? 'object')} · '
          '${d == null ? 'distance unknown' : '${d.round()} m ahead'}';
    }
    final h = ahead.first;
    final d = h.distanceM == null ? 'distance unknown' : '${h.distanceM!.round()} m ahead';
    final more = ahead.length > 1 ? ' (+${ahead.length - 1} more)' : '';
    return '${_cap(h.what)} · $d$more';
  }

  _Status _status() {
    // The app has stopped sending: nothing here can be trusted.
    if (_stale) {
      return const _Status('NO DATA', 'App not responding', _grey, Icons.cloud_off_rounded);
    }
    // Warnings are shown whatever the age: a stale warning is still a warning.
    if (_data.level == 'BRAKE NOW') {
      return _Status('BRAKE NOW', _hazardLine(), _red, Icons.do_not_disturb_on_rounded);
    }
    if (_data.level == 'CAUTION') {
      return _Status('CAUTION', _hazardLine(), _amber, Icons.warning_amber_rounded);
    }
    // No warning: how much that is worth depends on how fresh the position is.
    final age = _fixAge;
    if (!_data.gpsOk || age == null || age > positionLostAfter) {
      return _Status(
        'POSITION LOST',
        age == null ? 'No GPS fix' : 'No position for ${_ageText(age)}',
        _grey,
        Icons.gps_off_rounded,
      );
    }
    if (age > clearAgingAfter) {
      return _Status(
        'CLEAR',
        'Position ${_ageText(age)} old · line not seen since',
        _amber,
        Icons.history_rounded,
      );
    }
    return const _Status('CLEAR', 'Line clear within 3 km', _green, Icons.check_circle_rounded);
  }

  String _footer() {
    final parts = <String>[if (_data.trainLabel.isNotEmpty) _data.trainLabel];
    if (_stale) {
      final a = _pushAge;
      parts.add(a == null ? 'waiting for the app' : 'last update ${_ageText(a)} ago');
    } else {
      final a = _fixAge;
      if (a != null) parts.add('${_ageText(a)} ago');
    }
    if (_data.queued > 0) {
      parts.add('${_data.queued} report${_data.queued == 1 ? '' : 's'} queued');
    }
    return parts.join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final st = _status();
    const white = Colors.white;

    final band = Container(
      width: double.infinity,
      color: st.colour,
      padding: const EdgeInsets.fromLTRB(14, 6, 14, 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Icon(st.icon, size: 34, color: white),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  st.level,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: white,
                    fontSize: 32,
                    height: 1.05,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                Text(
                  st.detail,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: white, fontSize: 18, height: 1.15),
                ),
                Text(
                  _footer(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: white.withValues(alpha: 0.8), fontSize: 13),
                ),
              ],
            ),
          ),
        ],
      ),
    );

    final hasPos = _data.lat != null && _data.lon != null;
    final Widget body = bubbleShowsMiniMap
        ? Column(
            children: [
              Expanded(
                child: _stale
                    ? const SizedBox.expand()
                    : CustomPaint(
                        painter: _MiniMapPainter(
                          lines: _lines ?? const [],
                          lat: _data.lat,
                          lon: _data.lon,
                          headingDeg: _data.headingDeg,
                          hazards: _data.ahead,
                          showTrain: hasPos,
                          positionOld: _fixAge == null || _fixAge! > clearAgingAfter,
                        ),
                        child: const SizedBox.expand(),
                      ),
              ),
              band,
            ],
          )
        : band;

    return MaterialApp(
      debugShowCheckedModeBanner: false,
      home: Material(
        color: Colors.transparent,
        child: GestureDetector(
          // Tap anywhere on the bubble to come back to the full map.
          onTap: _openApp,
          child: Container(
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: st.colour,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: Colors.white24, width: 1),
            ),
            child: body,
          ),
        ),
      ),
    );
  }
}

/// North-up drawn rail map centred on the train, [mapWidthM] metres across.
/// Only used when [bubbleShowsMiniMap] is true.
class _MiniMapPainter extends CustomPainter {
  _MiniMapPainter({
    required this.lines,
    required this.lat,
    required this.lon,
    required this.headingDeg,
    required this.hazards,
    required this.showTrain,
    required this.positionOld,
  });

  final List<_Line> lines;
  final double? lat;
  final double? lon;
  final double? headingDeg;
  final List<BubbleHazard> hazards;
  final bool showTrain;
  final bool positionOld;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = const Color(0xFF111827));
    final lat0 = lat, lon0 = lon;
    if (lat0 == null || lon0 == null || size.isEmpty) return;
    canvas.clipRect(Offset.zero & size);

    // Local equirectangular projection centred on the train, as in
    // track.dart's snapping: metres east (x) and north (y) of it.
    final radM = earthRadiusM * pi / 180;
    final cosLat = cos(lat0 * pi / 180);
    final pxPerM = size.width / mapWidthM;
    final centre = size.center(Offset.zero);
    Offset toScreen(double la, double lo) => Offset(
          centre.dx + (lo - lon0) * radM * cosLat * pxPerM,
          centre.dy - (la - lat0) * radM * pxPerM,
        );

    // The view in degrees, with a margin; everything outside is culled.
    final dLat = size.height / 2 / pxPerM * 1.1 / radM;
    final dLon = size.width / 2 / pxPerM * 1.1 / (radM * cosLat);
    final minLat = lat0 - dLat, maxLat = lat0 + dLat;
    final minLon = lon0 - dLon, maxLon = lon0 + dLon;
    bool inView(double la, double lo) =>
        la >= minLat && la <= maxLat && lo >= minLon && lo <= maxLon;

    final rail = Paint()
      ..color = const Color(0xFF9CA3AF)
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    for (final line in lines) {
      if (line.maxLat < minLat || line.minLat > maxLat ||
          line.maxLon < minLon || line.minLon > maxLon) {
        continue;
      }
      final path = Path();
      var penDown = false;
      final pts = line.pts;
      for (var i = 0; i < pts.length; i++) {
        final (la, lo) = pts[i];
        final keep = inView(la, lo) ||
            (i > 0 && inView(pts[i - 1].$1, pts[i - 1].$2)) ||
            (i + 1 < pts.length && inView(pts[i + 1].$1, pts[i + 1].$2));
        if (!keep) {
          penDown = false;
          continue;
        }
        final o = toScreen(la, lo);
        if (penDown) {
          path.lineTo(o.dx, o.dy);
        } else {
          path.moveTo(o.dx, o.dy);
          penDown = true;
        }
      }
      canvas.drawPath(path, rail);
    }

    for (final h in hazards) {
      if (!inView(h.lat, h.lon)) continue;
      final o = toScreen(h.lat, h.lon);
      canvas.drawCircle(o, 7, Paint()..color = Colors.white);
      canvas.drawCircle(o, 5.5, Paint()..color = h.stop ? _red : const Color(0xFFF59E0B));
    }

    if (!showTrain) return;
    if (positionOld) {
      canvas.drawCircle(
          centre,
          7,
          Paint()
            ..color = const Color(0xFF9CA3AF)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2);
      return;
    }
    final h = headingDeg;
    if (h != null) {
      final a = h * pi / 180;
      canvas.drawLine(
        centre,
        centre + Offset(sin(a), -cos(a)) * 22,
        Paint()
          ..color = Colors.white
          ..strokeWidth = 3
          ..strokeCap = StrokeCap.round,
      );
    }
    canvas.drawCircle(centre, 8, Paint()..color = const Color(0xFF111827));
    canvas.drawCircle(centre, 6, Paint()..color = Colors.white);
  }

  @override
  bool shouldRepaint(covariant _MiniMapPainter old) =>
      old.lat != lat ||
      old.lon != lon ||
      old.headingDeg != headingDeg ||
      old.hazards != hazards ||
      old.showTrain != showTrain ||
      old.positionOld != positionOld ||
      old.lines != lines;
}
