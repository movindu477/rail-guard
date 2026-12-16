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
/// Layout: a crisp navigation card, white by day and dark at night, with:
///   - Left vertical current-location dot rail (trailing dot -> glowing
///     current-location dot + upward heading chevron -> dashed track ahead).
///   - Status badge (icon + level), detail line, and footer metadata (train,
///     freshness age, queued reports) over a soft scrim.
///   - Full-bleed offline light railway map on the right showing the live blue
///     track, current-location pointer, and any alerting hazards ahead.
///
/// Trust. Only the ABSENCE of a warning loses value with age; a warning does
/// not. So hazard levels are shown whatever the age of the data, and "clear"
/// is downgraded as the position ages. That rule is in line_status.dart, shared
/// with the status card in the app, so the two cannot disagree:
///   position < 15 s     CLEAR, green
///   15 - 45 s           CLEAR, amber, "position 30 s old"
///   > 45 s / none       POSITION LOST, grey
///   feed > 60 s old     CANNOT CHECK, amber: hazards may be missing
///   no push for 20 s    NO DATA - app not responding, grey
/// Colour and word always agree, the icon changes with the level so it reads
/// without colour, and nothing animates: a moving box in peripheral vision
/// pulls the eye off the track.
///
/// Native views cannot render here: the overlay engine has no platform-view
/// registrar (tried GoogleMap: MissingPluginException on
/// flutter/platform_views). The drawn rail map below works offline and costs
/// nothing.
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
import 'bubble_close.dart';
import 'line_status.dart';
import 'night.dart';
import 'ui/palette.dart';

/// Whether the floating bubble renders the offline light railway mini-map.
const bubbleShowsMiniMap = true;

/// Stale after 20 s without a push. This catches the app going mute while
/// its process lives - a stuck isolate, a hung call, an error in the push
/// path - which is the dangerous case, because the bubble would otherwise
/// keep showing a confident CLEAR. It cannot catch the process being
/// killed: the overlay runs in that process and dies with it. A vanished
/// bubble is a visible failure; a lying one is not.
const staleAfter = Duration(seconds: 20);

/// The overlay window, in device pixels. 640 wide leaves the rest of the screen
/// to whatever the driver opened; [_minWidthDp] keeps the words whole on a
/// denser screen, where 640 pixels is narrower.
const bubbleWidthPx = 640;
const bubbleHeightDp = 182.0;
const _minWidthDp = 228.0;

(int, int) bubbleSizePx(double dpr) =>
    (max(bubbleWidthPx, (_minWidthDp * dpr).round()), (bubbleHeightDp * dpr).round());

/// Never "120" on one line and "m ahead" on the next.
String keepUnits(String s) =>
    s.replaceAllMapped(RegExp(r'(\d) (m|s|min|h|km)\b'), (m) => '${m[1]}\u00A0${m[2]}');

/// Default width of the drawn mini-map view, in metres.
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

/// Hazards only. Elephant corridors are left out on purpose, not forgotten: the
/// bubble says one thing, whether there is something on the line, and a
/// corridor would sit in it for kilometres as a second kind of message. They
/// are shown in the app's status area instead (lib/ui/corridor_band.dart).
class BubbleData {
  const BubbleData({
    this.trainLabel = '',
    this.level,            // null, 'INFO', 'CAUTION' or 'BRAKE NOW'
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
    this.feedAt,           // last server update of the staler feed; null = unknown
    this.feedProblem,      // hazard feed error, if any
    this.night = false,    // night mode, as the app has it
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
  final DateTime? feedAt;
  final String? feedProblem;
  final bool night;
  final DateTime? at;

  static BubbleData fromJson(String s) {
    final m = jsonDecode(s) as Map<String, dynamic>;
    final fixMs = m['fix_at_ms'] as num?;
    final feedMs = m['feed_at_ms'] as num?;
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
      feedAt: feedMs == null ? null : DateTime.fromMillisecondsSinceEpoch(feedMs.toInt()),
      feedProblem: m['feed_problem'] as String?,
      night: (m['night'] ?? false) as bool,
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
        'feed_at_ms': feedAt?.millisecondsSinceEpoch,
        'feed_problem': feedProblem,
        'night': night,
      });
}

/// What the banner says, its semantic palette and icon. Colour, word and icon
/// always come from the same row, so they cannot disagree.
class _Status {
  final String level;
  final String detail;
  final Color colour;
  final Color badgeBg;
  final Color badgeFg;
  final Color badgeBorder;
  final Color cardBorder;
  final Color leftTint;
  final IconData icon;
  final bool urgent;

  const _Status({
    required this.level,
    required this.detail,
    required this.colour,
    required this.badgeBg,
    required this.badgeFg,
    required this.badgeBorder,
    required this.cardBorder,
    required this.leftTint,
    required this.icon,
    this.urgent = false,
  });
}

String _cap(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

/// One rail line as plain (lat, lon) records, with its bounding box so lines
/// far from the train are skipped without looking at their points.
class BubbleRailLine {
  final List<(double, double)> pts;
  final double minLat, maxLat, minLon, maxLon;
  BubbleRailLine(this.pts)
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
  // Before the first snapshot the bubble works night out for itself, so it
  // never opens as a white card in a dark cab.
  BubbleData _data = BubbleData(night: nightAt(DateTime.now(), wasNight: false));
  StreamSubscription? _sub;
  Timer? _tick;
  List<BubbleRailLine>? _lines;
  final _closer = BubbleCloser();

  @override
  void initState() {
    super.initState();
    _closer.addListener(() => setState(() {}));
    _sub = FlutterOverlayWindow.overlayListener.listen((event) {
      // Parse only what looks like the app's JSON snapshot, and never let a
      // bad message take the bubble down.
      if (event is! String) return;
      final s = event.trim();
      if (!s.startsWith('{')) return;
      try {
        final d = BubbleData.fromJson(s);
        setState(() => _data = d);
        _closer.warningLevel(d.level);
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
      final lines = <BubbleRailLine>[
        for (final line in data['lines'] as List)
          if ((line as List).length >= 2)
            BubbleRailLine([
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
    _closer.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        fontFamily: 'Poppins',
        brightness: _data.night ? Brightness.dark : Brightness.light,
      ),
      home: Material(
        type: MaterialType.transparency,
        child: BubbleCard(
          data: _data,
          now: DateTime.now(),
          lines: _lines ?? const [],
          onTap: _openApp,
          close: _closer.phase,
          onAskClose: _closer.ask,
          onCancelClose: _closer.cancel,
          onConfirmClose: _closer.confirm,
        ),
      ),
    );
  }
}

/// Pure, testable floating banner card: white by day, dark at night, left current-location
/// dot rail, all driver status details, and live offline railway map on the right.
class BubbleCard extends StatelessWidget {
  const BubbleCard({
    super.key,
    required this.data,
    required this.now,
    this.lines = const [],
    this.onTap,
    this.close = ClosePhase.idle,
    this.onAskClose,
    this.onCancelClose,
    this.onConfirmClose,
  });

  final BubbleData data;
  final DateTime now;
  final List<BubbleRailLine> lines;
  final VoidCallback? onTap;

  /// The ✕ and its question: bubble_close.dart.
  final ClosePhase close;
  final VoidCallback? onAskClose;
  final VoidCallback? onCancelClose;
  final VoidCallback? onConfirmClose;

  Duration? get _pushAge => data.at == null ? null : now.difference(data.at!);

  bool get _stale => _pushAge == null || _pushAge! > staleAfter;

  /// Age of the GPS fix, or null when there is none.
  Duration? get _fixAge => data.fixAt == null ? null : now.difference(data.fixAt!);

  /// Hazards in front, as one line: "Person · 45 m ahead (+2 more)".
  String _hazardLine() {
    final ahead = data.ahead;
    if (ahead.isEmpty) {
      final d = data.distanceM;
      return '${_cap(data.what ?? 'object')} · '
          '${d == null ? 'distance unknown' : '${d.round()} m ahead'}';
    }
    final h = ahead.first;
    final d = h.distanceM == null ? 'distance unknown' : '${h.distanceM!.round()} m ahead';
    final more = ahead.length > 1 ? ' (+${ahead.length - 1} more)' : '';
    return '${_cap(h.what)} · $d$more';
  }

  Palette get _p => data.night ? Palette.night : Palette.day;

  _Status _status() {
    final p = _p;
    // The app has stopped sending: nothing here can be trusted.
    if (_stale) {
      return _Status(
        level: 'NO DATA',
        detail: 'App not responding',
        colour: p.textDim,
        badgeBg: p.chip,
        badgeFg: p.textDim,
        badgeBorder: p.fieldBorder,
        cardBorder: p.line,
        leftTint: p.surface,
        icon: Icons.cloud_off_rounded,
      );
    }
    // Warnings are shown whatever the age: a stale warning is still a warning.
    if (data.level == 'BRAKE NOW') {
      return _Status(
        level: 'BRAKE NOW',
        detail: _hazardLine(),
        colour: p.bubbleDanger,
        badgeBg: p.bubbleDanger,
        badgeFg: p.onDanger,
        badgeBorder: p.bubbleDanger,
        cardBorder: p.bubbleDanger,
        leftTint: p.dangerTint,
        icon: Icons.do_not_disturb_on_rounded,
        urgent: true,
      );
    }
    if (data.level == 'CAUTION') {
      return _Status(
        level: 'CAUTION',
        detail: _hazardLine(),
        colour: p.bubbleWarn,
        badgeBg: p.bubbleWarn,
        badgeFg: p.onWarn,
        badgeBorder: p.bubbleWarn,
        cardBorder: p.bubbleWarn,
        leftTint: p.warnTint,
        icon: Icons.warning_amber_rounded,
        urgent: true,
      );
    }
    // A hazard further off than CAUTION: the same word as the status card.
    if (data.level == 'INFO') {
      return _Status(
        level: 'INFO',
        detail: _hazardLine(),
        colour: p.infoInk,
        badgeBg: p.chip,
        badgeFg: p.infoInk,
        badgeBorder: p.fieldBorder,
        cardBorder: p.line,
        leftTint: p.surface,
        icon: Icons.info_outline_rounded,
      );
    }
    // No warning: how much that is worth depends on how fresh the position and
    // the hazard feed are. The same rule as the status card in the app.
    final line = lineStatus(
      now: now,
      fixAt: data.fixAt,
      gpsOk: data.gpsOk,
      feedAt: data.feedAt,
      feedProblem: data.feedProblem,
    );
    return switch (line.state) {
      LineState.noSignal || LineState.notChecked => _Status(
        level: line.word,
        detail: line.detail,
        colour: p.bubbleWarn,
        badgeBg: p.bubbleWarn,
        badgeFg: p.onWarn,
        badgeBorder: p.bubbleWarn,
        cardBorder: p.bubbleWarn,
        leftTint: p.warnTint,
        icon: line.state == LineState.noSignal
            ? Icons.signal_wifi_off_rounded
            : Icons.cloud_off_rounded,
      ),
      LineState.positionLost => _Status(
        level: line.word,
        detail: line.detail,
        colour: p.textDim,
        badgeBg: p.chip,
        badgeFg: p.textDim,
        badgeBorder: p.fieldBorder,
        cardBorder: p.line,
        leftTint: p.surface,
        icon: Icons.gps_off_rounded,
      ),
      LineState.clearOld => _Status(
        level: line.word,
        detail: line.detail,
        colour: p.bubbleWarn,
        badgeBg: p.noticeBg,
        badgeFg: p.agingInk,
        badgeBorder: p.agingBorder,
        cardBorder: p.warn,
        leftTint: p.agingTint,
        icon: Icons.history_rounded,
      ),
      LineState.clear => _Status(
        level: line.word,
        detail: line.detail,
        colour: p.okInk,
        badgeBg: p.okBg,
        badgeFg: p.okInk,
        badgeBorder: p.okBorder,
        cardBorder: p.line,
        leftTint: p.surface,
        icon: Icons.check_circle_rounded,
      ),
    };
  }

  /// What follows the train's name on the footer: "11 s". Kept apart from the
  /// name so that a long name is cut, never the age.
  String _footerAge() {
    final a = _stale ? _pushAge : _fixAge;
    if (a == null) return _stale ? 'waiting' : '';
    return _stale ? 'silent ${ageText(a)}' : ageText(a);
  }

  @override
  Widget build(BuildContext context) {
    final p = _p;
    final st = _status();
    final hasPos = data.lat != null && data.lon != null;
    final positionOld = _stale ||
        fixTrust(now: now, fixAt: data.fixAt, gpsOk: data.gpsOk) != FixTrust.live;
    final hasAlertHazard = !_stale && (data.level == 'BRAKE NOW' || data.level == 'CAUTION');
    final dotColour = positionOld ? p.stale : p.blue;

    // Keep typography crisp and prevent system font-size extremes from clipping
    // inside a fixed-size floating overlay window.
    final media = MediaQuery.of(context);
    final clampedScale = media.textScaler.clamp(minScaleFactor: 0.9, maxScaleFactor: 1.12);

    final asking = close != ClosePhase.idle;
    return MediaQuery(
      data: media.copyWith(textScaler: clampedScale),
      child: Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: p.surface,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(
            color: st.cardBorder,
            width: st.urgent ? 2.0 : 1.25,
          ),
        ),
        child: Stack(
          children: [
            // Tap anywhere but the ✕ to come back to the full map. Not while
            // the close question is up: a near miss must not open the app.
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: asking ? null : onTap,
                child: asking
                    ? _closePanel(p, st)
                    : _body(p, st, hasPos, positionOld, hasAlertHazard, dotColour),
              ),
            ),
            // The ✕ has its own 44 dp corner, over the tap area, not inside it.
            if (!asking)
              Positioned(
                top: 0,
                right: 0,
                child: Semantics(
                  button: true,
                  label: 'Close RailGuard',
                  child: GestureDetector(
                    key: const ValueKey('bubble-close'),
                    behavior: HitTestBehavior.opaque,
                    onTap: onAskClose,
                    child: SizedBox(
                      width: 44,
                      height: 44,
                      child: Center(
                        child: Container(
                          width: 24,
                          height: 24,
                          decoration: BoxDecoration(
                            color: p.chip,
                            shape: BoxShape.circle,
                            border: Border.all(color: p.fieldBorder),
                          ),
                          child: Icon(Icons.close_rounded, size: 15, color: p.textDim),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// Colour, word and icon always come from the same [_Status] row.
  Widget _badge(_Status st) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
        decoration: BoxDecoration(
          color: st.badgeBg,
          borderRadius: BorderRadius.circular(11),
          border: Border.all(color: st.badgeBorder, width: 1),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(st.icon, size: 16, color: st.badgeFg),
            const SizedBox(width: 5),
            Flexible(
              // The longest, CANNOT CHECK, is drawn a little smaller, not cut.
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  st.level,
                  maxLines: 1,
                  style: TextStyle(
                    color: st.badgeFg,
                    fontSize: 13.5,
                    height: 1.05,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.2,
                  ),
                ),
              ),
            ),
          ],
        ),
      );

  /// The close question, or that it failed. The status badge stays above it.
  Widget _closePanel(Palette p, _Status st) {
    final failed = close == ClosePhase.failed;
    final closing = close == ClosePhase.closing;
    Widget button(String text, VoidCallback? onTap, {bool solid = false}) => Expanded(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onTap,
            child: Container(
              height: 40,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: solid ? p.text : p.chip,
                borderRadius: BorderRadius.circular(12),
                border: solid ? null : Border.all(color: p.fieldBorder),
              ),
              child: Text(
                text,
                style: TextStyle(
                  color: solid ? p.surface : p.text,
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
        );
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 9, 12, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _badge(st),
          const SizedBox(height: 5),
          Text(
            failed ? closeFailedText : (closing ? 'Closing…' : closeQuestion),
            style: TextStyle(
              color: p.text,
              fontSize: 13.5,
              height: 1.2,
              fontWeight: FontWeight.w700,
            ),
          ),
          if (close == ClosePhase.asking)
            Expanded(
              child: Text(
                closeConsequence,
                style: TextStyle(
                  color: p.textDim,
                  fontSize: 11.5,
                  height: 1.25,
                  fontWeight: FontWeight.w500,
                ),
              ),
            )
          else
            const Spacer(),
          if (!closing)
            Row(
              children: [
                button(failed ? 'OK' : 'Cancel', onCancelClose),
                if (!failed) ...[
                  const SizedBox(width: 8),
                  button('Close', onConfirmClose, solid: true),
                ],
              ],
            ),
        ],
      ),
    );
  }

  Widget _body(
    Palette p,
    _Status st,
    bool hasPos,
    bool positionOld,
    bool hasAlertHazard,
    Color dotColour,
  ) {
    final age = _footerAge();
    final footerStyle = TextStyle(
      color: p.textDim,
      fontSize: 11.5,
      height: 1.25,
      fontWeight: FontWeight.w500,
    );
    return Stack(
      children: [
        // Layer 1: Full-bleed railway map.
        if (bubbleShowsMiniMap)
          Positioned.fill(
            child: CustomPaint(
              painter: _MiniMapPainter(
                lines: lines,
                lat: _stale ? null : data.lat,
                lon: _stale ? null : data.lon,
                headingDeg: _stale ? null : data.headingDeg,
                hazards: _stale ? const [] : data.ahead,
                showTrain: !_stale && hasPos,
                positionOld: positionOld,
                p: p,
              ),
            ),
          ),

        // Layer 2: Soft horizontal scrim so the left rail and
        // status details stay razor-sharp while blending smoothly into
        // the live map on the right.
        Positioned.fill(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.centerLeft,
                end: Alignment.centerRight,
                stops: const [0.0, 0.5, 0.64, 0.78, 1.0],
                colors: [
                  st.leftTint,
                  p.surface.withValues(alpha: 0.96),
                  p.surface.withValues(alpha: 0.74),
                  p.surface.withValues(alpha: 0.0),
                  p.surface.withValues(alpha: 0.0),
                ],
              ),
            ),
          ),
        ),

        // Layer 3: Left current-location dot rail + status details.
        Positioned.fill(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(9, 10, 10, 9),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Vertical current-location indicator rail (no destination,
                // no turn-by-turn items — only current location dot +
                // upward arrow and dashed track ahead).
                SizedBox(
                  width: 20,
                  child: CustomPaint(
                    painter: _LocationRailPainter(
                      dotColour: dotColour,
                      aheadAlertColour: hasAlertHazard ? st.colour : null,
                      p: p,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Clear of the ✕ in the corner.
                      Padding(padding: const EdgeInsets.only(right: 34), child: _badge(st)),
                      const SizedBox(height: 8),
                      // Primary detail (hazard + distance, or clear/GPS detail),
                      // in the left zone so the map stays unobstructed.
                      FractionallySizedBox(
                        widthFactor: 0.66,
                        child: Text(
                          keepUnits(st.detail),
                          maxLines: 4,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: p.text,
                            fontSize: 14,
                            height: 1.2,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      const Spacer(),
                      // Footer, one line: train, age, queued reports.
                      Container(
                        padding: const EdgeInsets.only(right: 5),
                        decoration: BoxDecoration(
                          color: p.surface.withValues(alpha: 0.85),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 6.5,
                              height: 6.5,
                              decoration: BoxDecoration(
                                color: positionOld ? p.stale : p.live,
                                shape: BoxShape.circle,
                              ),
                            ),
                            const SizedBox(width: 6),
                            if (data.trainLabel.isNotEmpty)
                              Flexible(
                                child: Text(
                                  data.trainLabel,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: footerStyle,
                                ),
                              ),
                            if (age.isNotEmpty)
                              Text(
                                data.trainLabel.isEmpty ? age : ' · $age',
                                maxLines: 1,
                                style: footerStyle,
                              ),
                            // Reports not sent yet: an icon and a number, as
                            // the words do not fit on one line.
                            if (data.queued > 0)
                              Semantics(
                                label: '${data.queued} report${data.queued == 1 ? '' : 's'} queued',
                                excludeSemantics: true,
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const SizedBox(width: 7),
                                    Icon(Icons.cloud_upload_outlined, size: 14, color: p.textDim),
                                    const SizedBox(width: 2),
                                    Text('${data.queued}', maxLines: 1, style: footerStyle),
                                  ],
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// Vertical current-location track rail on the left edge of the bubble.
///
/// Mirrors the clean vertical dashed rail + glowing current-location dot +
/// upward direction chevron without any destination node or turn-by-turn UI.
class _LocationRailPainter extends CustomPainter {
  const _LocationRailPainter({
    required this.dotColour,
    this.aheadAlertColour,
    required this.p,
  });

  final Color dotColour;
  final Color? aheadAlertColour;
  final Palette p;

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2;
    final topY = 8.0;
    final bottomY = size.height - 8.0;
    final dotY = size.height * 0.67;
    final arrowTipY = dotY - 17.5;
    final upperDashStartY = arrowTipY - 7.0;

    // 1. Trailing muted dot at the bottom + dashed tail behind the train.
    final tailPaint = Paint()
      ..color = p.trackMuted
      ..strokeWidth = 1.8
      ..strokeCap = StrokeCap.round;
    _drawDashedVertical(canvas, cx, dotY + 10.5, bottomY - 5.0, tailPaint);
    canvas.drawCircle(
      Offset(cx, bottomY),
      3.0,
      Paint()..color = p.trackMuted,
    );

    // 2. Dashed track ahead extending upward from above the arrow.
    final aheadColor = aheadAlertColour ?? p.trackMuted;
    final upperPaint = Paint()
      ..strokeWidth = 1.9
      ..strokeCap = StrokeCap.round
      ..shader = LinearGradient(
        begin: Alignment.bottomCenter,
        end: Alignment.topCenter,
        colors: aheadAlertColour != null
            ? [aheadColor.withValues(alpha: 0.75), aheadColor]
            : [aheadColor, aheadColor.withValues(alpha: 0.12)],
      ).createShader(Rect.fromLTRB(cx - 2, topY, cx + 2, upperDashStartY));
    _drawDashedVertical(
      canvas,
      cx,
      aheadAlertColour != null ? topY + 7.5 : topY,
      upperDashStartY,
      upperPaint,
    );

    // If alerting, place a crisp hazard indicator dot on the track ahead.
    if (aheadAlertColour != null) {
      final hazardCenter = Offset(cx, topY + 2.0);
      canvas.drawCircle(
        hazardCenter,
        7.5,
        Paint()..color = aheadAlertColour!.withValues(alpha: 0.18),
      );
      canvas.drawCircle(hazardCenter, 4.2, Paint()..color = aheadAlertColour!);
    }

    // 3. Miniature upward arrow directly above the current-location dot.
    final arrowPaint = Paint()
      ..color = dotColour
      ..strokeWidth = 1.9
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final arrowStemBottom = dotY - 9.5;
    canvas.drawLine(Offset(cx, arrowStemBottom), Offset(cx, arrowTipY), arrowPaint);
    final chevron = Path()
      ..moveTo(cx - 3.6, arrowTipY + 3.8)
      ..lineTo(cx, arrowTipY)
      ..lineTo(cx + 3.6, arrowTipY + 3.8);
    canvas.drawPath(chevron, arrowPaint);

    // 4. Current-location glowing dot (soft halo + crisp white ring + core).
    final dotCenter = Offset(cx, dotY);
    canvas.drawCircle(
      dotCenter,
      9.5,
      Paint()..color = dotColour.withValues(alpha: 0.18),
    );
    canvas.drawCircle(dotCenter, 6.2, Paint()..color = p.surface);
    canvas.drawCircle(dotCenter, 4.4, Paint()..color = dotColour);
  }

  void _drawDashedVertical(Canvas canvas, double x, double yStart, double yEnd, Paint paint) {
    if (yEnd <= yStart) return;
    const dash = 4.2;
    const gap = 4.2;
    var y = yStart;
    while (y < yEnd) {
      final next = min(y + dash, yEnd);
      canvas.drawLine(Offset(x, y), Offset(x, next), paint);
      y += dash + gap;
    }
  }

  @override
  bool shouldRepaint(covariant _LocationRailPainter old) =>
      old.dotColour != dotColour || old.aheadAlertColour != aheadAlertColour || old.p != p;
}

/// Offline railway map anchored to the train's current location on
/// the right side of the card. Rotates heading-up when heading is known so the
/// blue railway line sweeps ahead of the directional pointer.
class _MiniMapPainter extends CustomPainter {
  _MiniMapPainter({
    required this.lines,
    required this.lat,
    required this.lon,
    required this.headingDeg,
    required this.hazards,
    required this.showTrain,
    required this.positionOld,
    required this.p,
  });

  final List<BubbleRailLine> lines;
  final double? lat;
  final double? lon;
  final double? headingDeg;
  final List<BubbleHazard> hazards;
  final bool showTrain;
  final bool positionOld;
  final Palette p;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = p.surface);
    if (size.isEmpty) return;
    canvas.clipRect(Offset.zero & size);

    // Place current location in the right-lower quadrant so the track ahead
    // sweeps upward clearly on the right half of the card.
    final anchor = Offset(size.width * 0.72, size.height * 0.74);

    // Draw subtle light-map backdrop grid even before a GPS fix arrives.
    final lat0 = lat, lon0 = lon;
    if (lat0 == null || lon0 == null) {
      _paintFallbackGrid(canvas, size, anchor);
      return;
    }

    // Dynamically widen view slightly if the nearest alerting hazard is
    // between 450 m and 1200 m so both train and hazard appear on the map.
    var effectiveWidthM = mapWidthM;
    if (hazards.isNotEmpty) {
      final nearest = hazards.first.distanceM;
      if (nearest != null && nearest > 420) {
        effectiveWidthM = (nearest * 1.9).clamp(mapWidthM, 1800.0);
      }
    }

    final radM = earthRadiusM * pi / 180;
    final cosLat = cos(lat0 * pi / 180);
    final pxPerM = size.width / effectiveWidthM;

    // Heading-up rotation: when headingDeg is known, forward points straight UP.
    final hRad = (headingDeg ?? 0.0) * pi / 180;
    final sinH = sin(hRad);
    final cosH = cos(hRad);

    Offset toScreen(double la, double lo) {
      final eastM = (lo - lon0) * radM * cosLat;
      final northM = (la - lat0) * radM;
      final rightM = eastM * cosH - northM * sinH;
      final forwardM = eastM * sinH + northM * cosH;
      return Offset(
        anchor.dx + rightM * pxPerM,
        anchor.dy - forwardM * pxPerM,
      );
    }

    // World-aligned subtle map grid & distance rings (moves naturally with GPS).
    _paintWorldGrid(canvas, size, anchor, lat0, lon0, radM, cosLat, pxPerM, sinH, cosH);
    _paintRangeRings(canvas, anchor, pxPerM, effectiveWidthM);

    // Conservative bounding radius for culling across any heading rotation.
    final viewRadiusM = sqrt(size.width * size.width + size.height * size.height) / pxPerM * 1.15;
    final dLat = viewRadiusM / radM;
    final dLon = viewRadiusM / (radM * cosLat);
    final minLat = lat0 - dLat, maxLat = lat0 + dLat;
    final minLon = lon0 - dLon, maxLon = lon0 + dLon;
    bool inView(double la, double lo) =>
        la >= minLat && la <= maxLat && lo >= minLon && lo <= maxLon;

    // Identify visible rail lines and find the closest one to the train so the
    // active line stands out in vivid blue while distant lines stay muted.
    final visible = <(BubbleRailLine, double)>[];
    var bestDistSq = double.infinity;
    for (final line in lines) {
      if (line.maxLat < minLat ||
          line.minLat > maxLat ||
          line.maxLon < minLon ||
          line.minLon > maxLon) {
        continue;
      }
      var minLineDistSq = double.infinity;
      for (final (la, lo) in line.pts) {
        if (!inView(la, lo)) continue;
        final dx = (lo - lon0) * radM * cosLat;
        final dy = (la - lat0) * radM;
        final d2 = dx * dx + dy * dy;
        if (d2 < minLineDistSq) minLineDistSq = d2;
      }
      if (minLineDistSq.isFinite) {
        visible.add((line, minLineDistSq));
        if (minLineDistSq < bestDistSq) bestDistSq = minLineDistSq;
      }
    }

    // Build paths for secondary vs active tracks.
    final secondaryPaths = <Path>[];
    final activePaths = <Path>[];
    final highlightAll = bestDistSq > 160 * 160;
    for (final (line, distSq) in visible) {
      final path = _buildLinePath(line, inView, toScreen);
      if (path == null) continue;
      final isActive = highlightAll || distSq <= max(bestDistSq * 2.2, 65.0 * 65.0);
      if (isActive) {
        activePaths.add(path);
      } else {
        secondaryPaths.add(path);
      }
    }

    // Draw secondary tracks softly.
    final secondaryPaint = Paint()
      ..color = p.trackMuted
      ..strokeWidth = 2.4
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    for (final path in secondaryPaths) {
      canvas.drawPath(path, secondaryPaint);
    }

    // Draw active railway track in blue.
    final trackGlow = Paint()
      ..color = p.blue.withValues(alpha: 0.16)
      ..strokeWidth = 11.0
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final trackCore = Paint()
      ..color = p.blue
      ..strokeWidth = 4.4
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final trackHighlight = Paint()
      ..color = p.trackShine.withValues(alpha: 0.55)
      ..strokeWidth = 1.3
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    for (final path in activePaths) {
      canvas.drawPath(path, trackGlow);
      canvas.drawPath(path, trackCore);
      canvas.drawPath(path, trackHighlight);
    }

    // Draw alerting hazards ahead on the map with compact distance callout.
    for (final h in hazards) {
      final o = toScreen(h.lat, h.lon);
      if (o.dx < -16 || o.dx > size.width + 16 || o.dy < -16 || o.dy > size.height + 16) {
        continue;
      }
      final col = h.stop ? p.bubbleDanger : p.bubbleWarn;
      canvas.drawCircle(o, 12, Paint()..color = col.withValues(alpha: 0.2));
      canvas.drawCircle(o, 7.5, Paint()..color = p.surface);
      canvas.drawCircle(o, 5.4, Paint()..color = col);

      // Compact distance tag when the pin sits in the visible map zone.
      if (h.distanceM != null && o.dx > size.width * 0.45 && o.dy > 16 && o.dy < size.height - 16) {
        _paintHazardTag(canvas, o, '${h.distanceM!.round()}m', col, size);
      }
    }

    // Draw the train's current location marker.
    if (!showTrain) return;
    if (positionOld) {
      canvas.drawCircle(anchor, 8.5, Paint()..color = p.surface.withValues(alpha: 0.9));
      canvas.drawCircle(
        anchor,
        7.0,
        Paint()
          ..color = p.stale
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.4,
      );
      return;
    }

    // Translucent blue aura around the current-location marker.
    canvas.drawCircle(anchor, 17, Paint()..color = p.blue.withValues(alpha: 0.14));

    if (headingDeg != null) {
      // Crisp directional navigation arrowhead pointing UP along heading.
      final arrow = Path()
        ..moveTo(anchor.dx, anchor.dy - 11.5)
        ..lineTo(anchor.dx + 8.8, anchor.dy + 8.5)
        ..lineTo(anchor.dx, anchor.dy + 4.4)
        ..lineTo(anchor.dx - 8.8, anchor.dy + 8.5)
        ..close();

      // Subtle shadow beneath pointer for depth.
      canvas.drawPath(
        arrow.shift(const Offset(0, 1.8)),
        Paint()
          ..color = p.pointerShadow
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.5),
      );
      // Crisp outer casing in the card colour.
      canvas.drawPath(
        arrow,
        Paint()
          ..color = p.surface
          ..style = PaintingStyle.stroke
          ..strokeWidth = 4.2
          ..strokeJoin = StrokeJoin.round,
      );
      // Vivid blue core pointer.
      canvas.drawPath(arrow, Paint()..color = p.blue);
    } else {
      // Stationary with no prior heading: crisp glowing current-location dot.
      canvas.drawCircle(
        anchor + const Offset(0, 1.5),
        8.2,
        Paint()
          ..color = p.pointerShadow
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.5),
      );
      canvas.drawCircle(anchor, 8.0, Paint()..color = p.surface);
      canvas.drawCircle(anchor, 5.6, Paint()..color = p.blue);
    }
  }

  Path? _buildLinePath(
    BubbleRailLine line,
    bool Function(double la, double lo) inView,
    Offset Function(double la, double lo) toScreen,
  ) {
    final path = Path();
    var penDown = false;
    var hasPoints = false;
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
      hasPoints = true;
    }
    return hasPoints ? path : null;
  }

  void _paintFallbackGrid(Canvas canvas, Size size, Offset anchor) {
    final gridPaint = Paint()
      ..color = p.mapGrid
      ..strokeWidth = 1.0;
    const step = 28.0;
    for (var x = anchor.dx % step; x < size.width; x += step) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), gridPaint);
    }
    for (var y = anchor.dy % step; y < size.height; y += step) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
    }
  }

  void _paintWorldGrid(
    Canvas canvas,
    Size size,
    Offset anchor,
    double lat0,
    double lon0,
    double radM,
    double cosLat,
    double pxPerM,
    double sinH,
    double cosH,
  ) {
    const cellM = 140.0;
    final cellPx = cellM * pxPerM;
    if (cellPx < 12) return;

    // Anchor grid lines to fixed world coordinates so the light map texture
    // slides and rotates naturally with real geographic movement.
    final worldEastM = lon0 * radM * cosLat;
    final worldNorthM = lat0 * radM;
    final offEast = worldEastM % cellM;
    final offNorth = worldNorthM % cellM;

    final spanCells = (sqrt(size.width * size.width + size.height * size.height) / cellPx).ceil() + 1;
    final gridPaint = Paint()
      ..color = p.mapGrid
      ..strokeWidth = 1.0;

    Offset projectLocal(double eastM, double northM) {
      final rightM = eastM * cosH - northM * sinH;
      final forwardM = eastM * sinH + northM * cosH;
      return Offset(anchor.dx + rightM * pxPerM, anchor.dy - forwardM * pxPerM);
    }

    final extentM = spanCells * cellM;
    for (var i = -spanCells; i <= spanCells; i++) {
      final e = i * cellM - offEast;
      canvas.drawLine(projectLocal(e, -extentM), projectLocal(e, extentM), gridPaint);
      final n = i * cellM - offNorth;
      canvas.drawLine(projectLocal(-extentM, n), projectLocal(extentM, n), gridPaint);
    }
  }

  void _paintRangeRings(Canvas canvas, Offset anchor, double pxPerM, double effectiveWidthM) {
    final stepM = effectiveWidthM > 1100 ? 500.0 : 250.0;
    final ringPaint = Paint()
      ..color = p.mapRing
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0;
    for (final mult in [1, 2]) {
      final rPx = stepM * mult * pxPerM;
      if (rPx < 24 || rPx > 500) continue;
      canvas.drawCircle(anchor, rPx, ringPaint);
    }
  }

  void _paintHazardTag(Canvas canvas, Offset pin, String label, Color col, Size size) {
    final tp = TextPainter(
      text: TextSpan(
        text: label,
        style: TextStyle(
          // Red is too dim at night for words this small.
          color: p.dark && col == p.bubbleDanger ? p.dangerInk : col,
          fontSize: 10,
          fontWeight: FontWeight.w700,
          fontFamily: 'Poppins',
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();

    final padH = 5.0;
    final padV = 2.0;
    final boxW = tp.width + padH * 2;
    final boxH = tp.height + padV * 2;
    final placeLeft = pin.dx + 11 + boxW > size.width - 6;
    final left = placeLeft ? pin.dx - 11 - boxW : pin.dx + 11;
    final top = (pin.dy - boxH / 2).clamp(6.0, size.height - boxH - 6.0);
    final rrect = RRect.fromRectAndRadius(
      Rect.fromLTWH(left, top, boxW, boxH),
      const Radius.circular(6),
    );
    canvas.drawRRect(rrect, Paint()..color = p.surface.withValues(alpha: 0.94));
    canvas.drawRRect(
      rrect,
      Paint()
        ..color = col.withValues(alpha: 0.55)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0,
    );
    tp.paint(canvas, Offset(left + padH, top + padV));
  }

  @override
  bool shouldRepaint(covariant _MiniMapPainter old) =>
      old.lat != lat ||
      old.lon != lon ||
      old.headingDeg != headingDeg ||
      old.hazards != hazards ||
      old.showTrain != showTrain ||
      old.positionOld != positionOld ||
      old.lines != lines ||
      old.p != p;
}
