// RailGuard driver app: marks hazards with GPS and warns about hazards ahead.
// No camera here: detection runs on the train unit (see legacy_detection/README.md).
//
// Screen: full-screen dark railway map, a top bar (GPS status, follow toggle),
// and at the bottom the hazard status card and a large Report hazard button.
// Alerts for a following train, once each per hazard (warning.dart):
//   INFO 3 km grey card · CAUTION 1 km orange, beep, short vibration ·
//   STOP 400 m (1 km if the line is blocked) full screen, alarm until acknowledged.

import 'dart:async';
import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show SystemUiOverlayStyle, rootBundle;
import 'package:flutter_overlay_window/flutter_overlay_window.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'account.dart';
import 'alarm.dart';
import 'bubble.dart';
import 'corridors.dart';
import 'driver.dart';
import 'duty.dart';
import 'l10n/app_localizations.dart';
import 'lifecycle.dart';
import 'line_status.dart';
import 'locale_store.dart';
import 'night.dart';
import 'offline.dart';
import 'railway.dart';
import 'sim.dart';
import 'speech.dart';
import 'trains.dart';
import 'ui/login.dart';
import 'ui/corridor_band.dart';
import 'ui/markers.dart';
import 'ui/palette.dart';
import 'ui/register.dart';
import 'ui/sheets.dart';
import 'ui/splash.dart';
import 'ui/status_card.dart';
import 'ui/stop_alert.dart';
import 'ui/theme.dart';
import 'voice.dart';
import 'warning.dart';

/// Entry point for the floating bubble. It runs in a SEPARATE Flutter engine
/// from the app below: no shared state, no Firestore listener of its own. The
/// app pushes it snapshots; see lib/bubble.dart. flutter_overlay_window looks
/// for a top-level function with exactly this name.
@pragma("vm:entry-point")
void overlayMain() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const BubbleApp());
}

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const RailGuardApp());
}

class RailGuardApp extends StatefulWidget {
  const RailGuardApp({super.key});
  @override
  State<RailGuardApp> createState() => _RailGuardAppState();
}

class _RailGuardAppState extends State<RailGuardApp> {
  SplashRoute? _route;
  Timer? _nightTimer;

  /// Day or night is settled here, above every screen. The map screen also
  /// updates it with each GPS fix.
  @override
  void initState() {
    super.initState();
    _nightTimer = Timer.periodic(
      const Duration(minutes: 1),
      (_) => nightMode.update(DateTime.now()),
    );
  }

  @override
  void dispose() {
    _nightTimer?.cancel();
    super.dispose();
  }

  void _onSignOut() {
    setState(() {
      _signedIn = null;
      _route = SplashRoute.login;
    });
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([appLocaleNotifier, nightMode]),
    builder: (context, _) => _app(
      appLocaleNotifier.value,
      nightMode.value ? Palette.night : Palette.day,
    ),
  );

  Widget _app(Locale? locale, Palette palette) => MaterialApp(
      title: 'RailGuard',
      debugShowCheckedModeBanner: false,
      locale: locale,
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      localeResolutionCallback: (device, _) => resolveAppLocale(device),
      theme: railGuardTheme(locale: locale, p: palette),
      themeAnimationStyle: AnimationStyle.noAnimation,
      // Status bar icons that can be read: light ones on a dark screen.
      builder: (context, child) => AnnotatedRegion<SystemUiOverlayStyle>(
        value: palette.dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
        child: child!,
      ),
      home: switch (_route) {
        null => SplashScreen(
            onReady: (route, p) => setState(() {
              _signedIn = p;
              _route = route;
            }),
          ),
        SplashRoute.login => LoginScreen(
            onLoggedIn: (p) => setState(() {
              _signedIn = p;
              _route = SplashRoute.map;
            }),
            onGoToRegister: () => setState(() => _route = SplashRoute.register),
          ),
        SplashRoute.register => RegisterScreen(
            existing: _signedIn,
            onDone: (p) => setState(() {
              _signedIn = p;
              _route = SplashRoute.map;
            }),
            onBackToLogin: () => setState(() => _route = SplashRoute.login),
          ),
        SplashRoute.map => HomeScreen(
            key: ValueKey(_signedIn?.unitId ?? defaultUnitId),
            onSignOut: _onSignOut,
          ),
      },
  );
}

const _colombo = LatLng(6.9271, 79.8612);

/// The driver signed on to this phone, set in main() before the app starts
/// and replaced when the driver re-registers. Null only before registration,
/// which is the one screen that runs without it.
DriverProfile? _signedIn;

/// The signed-on driver. Falls back to an unnamed profile on the build-time
/// unit id so nothing can crash if a widget outlives registration.
DriverProfile get driver =>
    _signedIn ??
    const DriverProfile(unitId: defaultUnitId, driverName: '', driverId: '', trainNo: '');

/// This phone's train unit. The laptop's hazard publisher reads
/// `train_position/{unitId}` to place automatic hazards, so both must match:
/// the unit id typed at registration / publisher --unit unit-02.
String get unitId => driver.unitId;

/// How often the train position is sent to Firestore.
const positionUploadInterval = Duration(seconds: 5);

/// Test only. With --dart-define=RG_PAUSE_PUSHES=true the app stops pushing
/// to the bubble 30 s after going on duty, so the NO DATA state can be
/// exercised. Never true in a release build; there is no way to set it from
/// inside the app.
const _pausePushesForTest = bool.fromEnvironment('RG_PAUSE_PUSHES') && kDebugMode;

class HomeScreen extends StatefulWidget {
  final VoidCallback? onSignOut;
  const HomeScreen({super.key, this.onSignOut});
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  Palette get _p => Palette.of(context);

  // GPS
  Position? _pos; // latest GPS fix, null until the first one
  double? _lastHeading; // last known heading: kept while standing
  StreamSubscription<Position>? _gpsSub;
  SimDrive? _sim; // demo build only: simulated GPS
  StreamSubscription<ServiceStatus>? _serviceSub;
  bool _gpsStarting = false;
  String? _gpsProblem = 'GPS starting…'; // why there is no usable fix, if any
  DutyState _duty = DutyState.onDuty; // position is shared only while on duty
  DateTime? _onDutySince; // when duty last went on; null off duty (test hook only)
  bool _backgroundAllowed = false;    // "Allow all the time" granted?

  // Hazards and alerts
  List<Hazard> _hazards = []; // active reports from Firestore
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _hazardSub;
  String? _hazardProblem; // Firestore read error, if any
  List<HazardWarning> _ahead = []; // hazards ahead in range, most urgent first
  final _tracker = AlertTracker(); // which level has sounded for each hazard
  final _passTracker = HazardPassTracker(); // detects passing within 100 m then past a hazard
  final List<Hazard> _pendingPassPrompts = []; // queued "Still there?" prompts
  bool _passPromptOpen = false;
  final _uploadGate = PositionUploadGate(); // quota discipline: > 10 m or 30 s
  late final FeedFreshnessTracker _freshness = FeedFreshnessTracker(startedAt: DateTime.now());
  final _pendingReports = PendingReportTracker(); // queued reports awaiting server confirmation
  final _retracts = PendingRetractTracker(); // retracts sent, and any the server refused
  QuerySnapshot<Map<String, dynamic>>? _lastHazardSnap; // re-checked once _retracts loads
  final Map<String, StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>> _refusedWatch =
      {}; // one per refused-retract banner, to withdraw it when no longer true
  final _alarm = Alarm();
  late final _voice = VoiceSpeaker(alarm: _alarm);
  final Set<String> _acknowledged = {}; // STOP alerts the driver has acknowledged
  Timer? _recheck; // re-runs the check while standing still
  Timer? _positionUpload; // 5 s moving cadence, gated by _uploadGate
  Timer? _freshnessProbe; // periodic server check when feeds are quiet
  Timer? _clock; // refreshes "updated ... ago" and stale age once a second
  bool _saving = false;

  // Other trains on the line (map presence only; never feeds into alerting)
  List<OtherTrain> _trains = [];
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _trainSub;
  String? _trainProblem; // Firestore read error on train_position, if any

  // Map
  GoogleMapController? _map;
  final Map<bool, String> _mapStyles = {}; // by night
  List<List<LatLng>> _railLines = [];
  Set<Polyline> _rail = {};
  Palette? _mapPalette; // what _rail and the pins were last drawn in
  RailNetwork? _railNetwork;
  TrackPosition? _prevTrackPos;
  CorridorTracker? _corridors; // elephant corridors; null until loaded
  TravelDirection _travelDir = TravelDirection.unknown;
  bool _follow = true; // keep the train in view
  bool _centred = false; // camera moved to the first fix yet
  final Map<String, BitmapDescriptor> _icons = {};
  BitmapDescriptor? _trainIcon;

  /// The most urgent hazard ahead, shown in the status card.
  HazardWarning? get _warning => _ahead.isEmpty ? null : _ahead.first;

  bool get _gpsOk => _pos != null && _gpsProblem == null;

  FixTrust _fixTrust(DateTime now) => fixTrust(now: now, fixAt: _pos?.timestamp, gpsOk: _gpsOk);

  /// What can be said about the line when no hazard is ahead. The bubble gets
  /// the same inputs and works it out by the same rule.
  LineStatus _lineStatus(DateTime now) => lineStatus(
    now: now,
    fixAt: _pos?.timestamp,
    gpsOk: _gpsOk,
    feedAt: _freshness.oldestFeedAt,
    feedProblem: _hazardProblem,
  );

  /// The STOP alert to show full screen: most urgent one not yet acknowledged.
  HazardWarning? get _stopAlert {
    for (final w in _ahead) {
      if (w.level == AlertLevel.stop && !_acknowledged.contains(w.hazard.id)) return w;
    }
    return null;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    appLocaleNotifier.addListener(_onLocaleChanged);
    _alarm.init();
    _initVoice();
    _startHazards();
    _loadRetracts();
    _startTrains();
    _loadMap();
    _loadCorridors();
    if (simMode) {
      _startSim();
    } else {
      _restoreDutyThenStartGps();
      // Location switched on (or off) from the quick settings: retry or report it.
      _serviceSub = Geolocator.getServiceStatusStream().listen((status) {
        if (status == ServiceStatus.enabled) {
          _startGps();
        } else if (mounted) {
          setState(() => _gpsProblem = 'Location is off. Turn on location in phone settings.');
          _pushBubble();
        }
      });
    }
    _positionUpload = Timer.periodic(positionUploadInterval, (_) => _uploadPosition());
    _freshnessProbe = Timer.periodic(const Duration(seconds: 25), (_) => _probeServerFreshness());
    _clock = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted &&
          (_pos != null || _freshness.isStale(DateTime.now()) || _pendingReports.hasPending)) {
        setState(() {});
      }
    });
  }

  /// The line and the pins are drawn ahead of time, so they are redrawn when
  /// day turns to night.
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final p = _p;
    if (p == _mapPalette) return;
    _mapPalette = p;
    _rail = _railPolylines(p);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _makeIcons(p);
    });
  }

  /// Back from Settings (permission or location changed there): retry.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Timers sleep with the phone: dusk may have passed in a pocket.
    if (state == AppLifecycleState.resumed) nightMode.update(DateTime.now());
    if (state == AppLifecycleState.resumed && !simMode) _startGps();
    // The bubble is the only warning a driver gets once the app is not in
    // front. It follows duty, not the app: off duty nothing is shown, because
    // off duty nothing is being reported either.
    if (state == AppLifecycleState.paused) {
      if (_duty.isOn) _showBubble();
    } else if (state == AppLifecycleState.resumed) {
      _hideBubble();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _serviceSub?.cancel();
    _gpsSub?.cancel();
    _sim?.stop();
    _hazardSub?.cancel();
    for (final w in _refusedWatch.values) {
      w.cancel();
    }
    _trainSub?.cancel();
    _recheck?.cancel();
    _positionUpload?.cancel();
    _freshnessProbe?.cancel();
    _clock?.cancel();
    appLocaleNotifier.removeListener(_onLocaleChanged);
    _voice.dispose();
    _alarm.dispose();
    _map?.dispose();
    super.dispose();
  }

  // ---------------------------------------------------------------- GPS

  /// True only if location services are on and the app may use location.
  /// Asks for permission if it has not been decided yet.
  Future<bool> _ensureLocationPermission() async {
    if (!await Geolocator.isLocationServiceEnabled()) {
      setState(() => _gpsProblem = 'Location is off. Turn on location in phone settings.');
      return false;
    }
    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }
    if (permission == LocationPermission.denied ||
        permission == LocationPermission.deniedForever ||
        permission == LocationPermission.unableToDetermine) {
      setState(
        () => _gpsProblem = permission == LocationPermission.deniedForever
            ? 'Location permission blocked. Allow it in Settings > Apps > RailGuard.'
            : 'Location permission denied. Restart the app and allow location.',
      );
      return false;
    }
    return true;
  }

  /// Starts the position stream; safe to call again (does nothing if running).
  Future<void> _startGps() async {
    if (_gpsSub != null || _gpsStarting) return;
    _gpsStarting = true;
    try {
      if (!await _ensureLocationPermission()) return;
      setState(() => _gpsProblem = 'Waiting for GPS fix… (go outside)');
      // On duty this carries a foreground-service notification, so the stream
      // survives the driver leaving the app. See duty.dart.
      _gpsSub =
          Geolocator.getPositionStream(
            locationSettings: dutyLocationSettings(
              duty: _duty,
              trainLabel: driver.trainNo.isEmpty ? unitId : driver.trainLabel,
            ),
          ).listen(
            _onPosition,
            onError: (e) {
              // e.g. location switched off: drop the stream so _startGps can restart it.
              _gpsSub?.cancel();
              _gpsSub = null;
              if (mounted) setState(() => _gpsProblem = 'GPS error: $e');
            },
          );
    } catch (e) {
      if (mounted) setState(() => _gpsProblem = 'GPS error: $e');
    } finally {
      _gpsStarting = false;
    }
  }

  /// Demo build: positions from a simulated drive instead of the GPS. The
  /// simulated driver brakes while a STOP alert is on, and pulls away again
  /// once it is gone (hazard cleared or passed).
  Future<void> _startSim() async {
    final sim = await SimDrive.load(() => _ahead.any((w) => w.level == AlertLevel.stop));
    if (!mounted) return;
    _sim = sim;
    _gpsSub = sim.start().listen(_onPosition);
  }

  void _onPosition(Position pos) {
    if (!mounted) return;
    final firstFix = _uploadGate.lastUploadedAt == null;
    setState(() {
      _pos = pos;
      _gpsProblem = null;
      _lastHeading = usableHeading(pos.heading, pos.speed) ?? _lastHeading;
    });
    nightMode.update(DateTime.now(), lat: pos.latitude, lon: pos.longitude);
    if (firstFix) _uploadPosition();
    // _updateWarning() also pushes the bubble, so every real fix reaches it.
    // (The 15 s re-check pushes too, so the bubble's "app not responding"
    // only means the app went mute while its process lives. The fix time travels in the snapshot, and
    // on duty a fix arrives every few seconds even when standing (duty.dart),
    // so the bubble's position age is a real measure of GPS health.)
    _updateWarning();
    if (_follow || !_centred) _moveTo(LatLng(pos.latitude, pos.longitude));
  }

  /// One document per unit, overwritten: where this train is now, for the
  /// laptop to place the hazards its camera finds and for other trains to see
  /// on the map. Gated by [_uploadGate] (> 10 m moved or 30 s elapsed) on a
  /// 5-second moving cadence so standing trains do not exhaust the Firestore
  /// write quota. Nothing is sent once the fix is lost (line_status.dart).
  void _uploadPosition() {
    final pos = _pos;
    if (pos == null) return; // no fix: send nothing rather than a stale or wrong position
    if (simMode) return; // never let the laptop place hazards from simulated positions
    final now = DateTime.now();
    // A lost fix is not sent: it would arrive with a fresh server timestamp.
    // Nor is anything sent offline: Firestore would queue it and deliver it
    // late, looking current. Hazard reports still queue (see _report).
    if (!_uploadGate.tryUpload(
      lat: pos.latitude,
      lon: pos.longitude,
      now: now,
      fixAt: pos.timestamp,
      gpsOk: _gpsOk,
      offline: _freshness.isStale(now),
    )) {
      return;
    }
    FirebaseFirestore.instance
        .collection('train_position')
        .doc(unitId)
        .set({
          'unit_id': unitId,
          'train_no': driver.trainNo,
          'driver_name': driver.driverName,
          'service': driver.service.id,
          'latitude': pos.latitude,
          'longitude': pos.longitude,
          'heading': usableHeading(pos.heading, pos.speed), // null = unknown (standing / slow)
          'speed_mps': pos.speed >= 0 ? pos.speed : 0.0,
          'accuracy_m': pos.accuracy,
          // Server time, so the laptop can tell how old the upload is without
          // depending on the phone's clock, plus how old the fix already was
          // (a duration, so the phone's clock does not matter either).
          'timestamp': FieldValue.serverTimestamp(),
          'fix_age_ms': fixAgeMs(now: now, fixAt: pos.timestamp),
        })
        .catchError((Object e) => debugPrint('train_position upload failed: $e'));
  }

  /// Lightweight server freshness probe run every 25 s when a feed has been
  /// quiet, so an online phone with no recent changes never shows a false
  /// "No signal" banner, while an offline phone stops refreshing and shows
  /// stale age past 60 s.
  Future<void> _probeServerFreshness() async {
    final now = DateTime.now();
    if (_freshness.hazardAge(now) >= const Duration(seconds: 25)) {
      try {
        await FirebaseFirestore.instance
            .collection('hazards')
            .where('status', isEqualTo: 'active')
            .limit(1)
            .get(const GetOptions(source: Source.server))
            .timeout(const Duration(seconds: 5));
        _freshness.recordHazardServerUpdate(DateTime.now());
        if (mounted) setState(() {});
      } catch (_) {
        // Offline or unreachable: leave lastHazardServerUpdate unchanged.
      }
    }
    if (_freshness.trainAge(now) >= const Duration(seconds: 25)) {
      try {
        await FirebaseFirestore.instance
            .collection('train_position')
            .limit(1)
            .get(const GetOptions(source: Source.server))
            .timeout(const Duration(seconds: 5));
        _freshness.recordTrainServerUpdate(DateTime.now());
        if (mounted) setState(() {});
      } catch (_) {
        // Offline or unreachable: leave lastTrainServerUpdate unchanged.
      }
    }
  }

  // ------------------------------------------------------------ trains

  /// Keeps [_trains] in step with the `train_position` collection in Firestore.
  void _startTrains() {
    _trainSub = FirebaseFirestore.instance
        .collection('train_position')
        .snapshots(includeMetadataChanges: true)
        .listen(
          (snap) {
            if (!mounted) return;
            if (!snap.metadata.isFromCache) {
              _freshness.recordTrainServerUpdate(DateTime.now());
            }
            setState(() {
              _trains = [for (final doc in snap.docs) ?_parseTrain(doc.id, doc.data())];
              _trainProblem = null;
            });
          },
          onError: (Object e) {
            if (mounted) setState(() => _trainProblem = 'Train feed offline');
          },
        );
  }

  static OtherTrain? _parseTrain(String id, Map<String, dynamic> d) {
    final t = d['timestamp'];
    final lastSeen = t is Timestamp ? t.toDate() : (t is String ? DateTime.tryParse(t) : null);
    return OtherTrain.fromMap(id, d, lastSeen: lastSeen);
  }

  List<OtherTrain> _visibleTrains() {
    final pos = _pos;
    return trainsToShow(
      trains: _trains,
      ownUnitId: unitId,
      now: DateTime.now(),
      lat: pos?.latitude,
      lon: pos?.longitude,
    );
  }

  TrainConflictInfo? _conflictForTrain(OtherTrain t) {
    final net = _railNetwork;
    final pos = _pos;
    if (net == null || pos == null) return null;
    final pTrain = net.snap(pos.latitude, pos.longitude, gpsAccuracyM: pos.accuracy);
    if (pTrain == null) return null;
    return classifyTrainConflict(
      network: net,
      ownTrackPos: pTrain,
      ownMeasuredDir: _travelDir,
      ownService: driver.service,
      ownSpeedMps: pos.speed >= 0 ? pos.speed : null,
      otherTrain: t,
    );
  }

  OtherTrain? get _mostUrgentApproachingTrain {
    final net = _railNetwork;
    final pos = _pos;
    if (net == null || pos == null) return null;
    final pTrain = net.snap(pos.latitude, pos.longitude, gpsAccuracyM: pos.accuracy);
    if (pTrain == null) return null;

    OtherTrain? bestTrain;
    double minGap = double.infinity;

    for (final t in _visibleTrains()) {
      final c = classifyTrainConflict(
        network: net,
        ownTrackPos: pTrain,
        ownMeasuredDir: _travelDir,
        ownService: driver.service,
        ownSpeedMps: pos.speed >= 0 ? pos.speed : null,
        otherTrain: t,
      );
      if (c.conflict == TrainConflict.approaching) {
        final gap = c.alongTrackGapM ?? double.infinity;
        if (gap < minGap) {
          minGap = gap;
          bestTrain = t;
        }
      }
    }
    return bestTrain;
  }

  Future<void> _showTrain(OtherTrain t) async {
    final pos = _pos;
    final straightD = t.distanceFrom(pos?.latitude, pos?.longitude);
    double? alongD;
    final net = _railNetwork;
    TrainConflictInfo? conflict;
    if (net != null && pos != null) {
      final pTrain = net.snap(pos.latitude, pos.longitude, gpsAccuracyM: pos.accuracy);
      final pOther = net.snap(t.lat, t.lon);
      if (pTrain != null && pOther != null) {
        final d = net.alongTrack(pTrain, pOther);
        if (d != null) alongD = d.abs();
      }
      if (pTrain != null) {
        conflict = classifyTrainConflict(
          network: net,
          ownTrackPos: pTrain,
          ownMeasuredDir: _travelDir,
          ownService: driver.service,
          ownSpeedMps: pos.speed >= 0 ? pos.speed : null,
          otherTrain: t,
        );
      }
    }
    await showTrainDetail(
      context,
      train: t,
      distanceM: straightD,
      alongTrackM: alongD,
      conflictInfo: conflict,
    );
  }

  Future<void> _showTrainList() async {
    final pos = _pos;
    final net = _railNetwork;
    Map<String, double>? alongDistances;
    Map<String, TrainConflictInfo>? conflicts;
    if (net != null && pos != null) {
      final pTrain = net.snap(pos.latitude, pos.longitude, gpsAccuracyM: pos.accuracy);
      if (pTrain != null) {
        alongDistances = {};
        conflicts = {};
        for (final t in _visibleTrains()) {
          final pOther = net.snap(t.lat, t.lon);
          if (pOther != null) {
            final d = net.alongTrack(pTrain, pOther);
            if (d != null) alongDistances[t.unitId] = d.abs();
          }
          conflicts[t.unitId] = classifyTrainConflict(
            network: net,
            ownTrackPos: pTrain,
            ownMeasuredDir: _travelDir,
            ownService: driver.service,
            ownSpeedMps: pos.speed >= 0 ? pos.speed : null,
            otherTrain: t,
          );
        }
      }
    }
    final picked = await showTrainList(
      context,
      trains: _visibleTrains(),
      fromLat: pos?.latitude,
      fromLon: pos?.longitude,
      alongTrackDistances: alongDistances,
      conflicts: conflicts,
    );
    if (picked == null || !mounted) return;
    setState(() => _follow = false);
    _moveTo(LatLng(picked.lat, picked.lon));
    await _showTrain(picked);
  }

  // ------------------------------------------------------------ hazards

  /// Keeps [_hazards] in step with the active reports in Firestore.
  void _startHazards() {
    _hazardSub = FirebaseFirestore.instance
        .collection('hazards')
        .where('status', isEqualTo: 'active')
        .snapshots(includeMetadataChanges: true)
        .listen(
          (snap) {
            final now = DateTime.now();
            if (!snap.metadata.isFromCache) {
              _freshness.recordHazardServerUpdate(now);
            }
            _lastHazardSnap = snap;
            _checkRefusedRetracts(snap);
            final parsed = <Hazard>[];
            for (final doc in snap.docs) {
              final data = doc.data();
              final isOwnDriverReport =
                  data['reported_by'] == 'driver' && data['unit_id'] == unitId;
              if (doc.metadata.hasPendingWrites && isOwnDriverReport) {
                final t = data['timestamp'];
                final queuedAt = t is Timestamp ? t.toDate() : now;
                _pendingReports.markPending(doc.id, queuedAt);
              } else if (!doc.metadata.hasPendingWrites && !snap.metadata.isFromCache) {
                _pendingReports.confirmSent(doc.id);
              }
              final pending = doc.metadata.hasPendingWrites || _pendingReports.isPending(doc.id);
              final h = _parseHazard(doc.id, data, pendingSend: pending);
              if (h != null) parsed.add(h);
            }
            _hazards = parsed;
            _hazardProblem = null;
            _updateWarning();
          },
          onError: (e) {
            if (mounted) setState(() => _hazardProblem = 'Hazard feed offline');
            _pushBubble();
          },
        );
    // Re-check regularly even if no fix arrives: reports still expire and new
    // ones still show.
    _recheck = Timer.periodic(const Duration(seconds: 15), (_) {
      if (_retracts.withdrawExpired(DateTime.now()) > 0) {
        _saveRetracts();
        if (mounted) setState(() {});
      }
      _updateWarning();
    });
  }

  static const _retractsKey = 'railguard.pending_retracts.v1';

  /// Restores retracts sent in an earlier run, so a refusal that arrives after
  /// a restart is still caught. The hazard feed is not held up waiting for
  /// this: the latest snapshot is re-checked once it has loaded.
  Future<void> _loadRetracts() async {
    try {
      final raw = (await SharedPreferences.getInstance()).getString(_retractsKey);
      if (raw != null) {
        final data = jsonDecode(raw);
        if (data is Map<String, dynamic>) _retracts.restore(data);
      }
      _retracts.prune(DateTime.now());
    } catch (e) {
      debugPrint('pending retracts not restored: $e');
    }
    final snap = _lastHazardSnap;
    if (snap != null) _checkRefusedRetracts(snap);
    _syncRefusedWatchers();
    if (mounted) setState(() {});
  }

  /// Every change to [_retracts] ends here, so the banner watchers follow it.
  void _saveRetracts() {
    _syncRefusedWatchers();
    SharedPreferences.getInstance()
        .then((p) => p.setString(_retractsKey, jsonEncode(_retracts.encode())))
        .then((_) {}, onError: (Object e) => debugPrint('pending retracts not saved: $e'));
  }

  /// Watches each report behind a refused-retract banner, so the banner goes
  /// as soon as the report is cleared, retracted, deleted or expires (RT-24).
  /// A watcher per document, not the active feed: a report missing from that
  /// feed could equally be one whose retract is still queued locally, and
  /// that must not be read as "gone".
  void _syncRefusedWatchers() {
    final ids = {for (final r in _retracts.refusedList) r.hazardId};
    for (final id in _refusedWatch.keys.where((id) => !ids.contains(id)).toList()) {
      _refusedWatch.remove(id)?.cancel();
    }
    for (final id in ids.where((id) => !_refusedWatch.containsKey(id))) {
      _refusedWatch[id] = FirebaseFirestore.instance
          .collection('hazards')
          .doc(id)
          .snapshots(includeMetadataChanges: true)
          .listen((doc) {
        // Only the server's word counts; a cached or locally edited copy
        // says nothing about what other phones are showing.
        if (doc.metadata.isFromCache || doc.metadata.hasPendingWrites) return;
        final d = doc.data();
        final t = d?['timestamp'];
        final withdrawn = _retracts.withdrawIfGone(
          id,
          exists: doc.exists,
          status: d?['status'] as String?,
          time: t is Timestamp ? t.toDate() : null,
          now: DateTime.now(),
        );
        if (withdrawn) {
          _saveRetracts();
          if (mounted) setState(() {});
        }
      }, onError: (Object e) => debugPrint('refused report watch failed: $e'));
    }
  }

  /// A retract from an earlier run that the server refused shows up as the
  /// report coming back into the active feed. See PendingRetractTracker.
  void _checkRefusedRetracts(QuerySnapshot<Map<String, dynamic>> snap) {
    var changed = false;
    for (final doc in snap.docs) {
      if (!_retracts.refusedOnReload(
        doc.id,
        fromServer: !snap.metadata.isFromCache,
        hasPendingWrites: doc.metadata.hasPendingWrites,
      )) {
        continue;
      }
      final h = _parseHazard(doc.id, doc.data());
      _retracts.refused(RefusedRetract(doc.id, h?.objectType ?? 'unknown', h?.time));
      changed = true;
    }
    if (changed) {
      _saveRetracts();
      if (mounted) setState(() {});
    }
  }

  static List<String> _stringList(dynamic raw) {
    if (raw is! List) return const [];
    return [for (final v in raw) if (v is String && v.isNotEmpty) v];
  }

  /// A Firestore document as a Hazard, or null if it has no usable position.
  static Hazard? _parseHazard(String id, Map<String, dynamic> d, {bool pendingSend = false}) {
    final lat = d['latitude'], lon = d['longitude'];
    if (lat is! num || lon is! num) return null;
    final t = d['timestamp'];
    final clearedT = d['cleared_at'];
    final retractedT = d['retracted_at'];
    final reportedBy = (d['reported_by'] as String?) ?? '';
    final dist = d['distance_m'], conf = d['confidence'];
    return Hazard(
      id: id,
      latitude: lat.toDouble(),
      longitude: lon.toDouble(),
      objectType: (d['object_type'] as String?) ?? 'unknown',
      // Timestamp from the app; ISO text from a hand-written test document.
      time: t is Timestamp ? t.toDate() : (t is String ? DateTime.tryParse(t) : null),
      severity: (d['severity'] as String?) ?? '',
      reportedBy: reportedBy,
      unitId: d['unit_id'] as String?,
      cameraDistanceM: reportedBy == 'auto' && dist is num ? dist.toDouble() : null,
      confidence: conf is num ? conf.toDouble() : null,
      status: (d['status'] as String?) ?? 'active',
      reportedByUid: d['reported_by_uid'] as String?,
      confirmedByUids: _stringList(d['confirmed_by_uids']),
      notSeenByUids: _stringList(d['not_seen_by_uids']),
      clearedByUids: _stringList(d['cleared_by_uids']),
      clearedBy: d['cleared_by'] as String?,
      clearedByUid: d['cleared_by_uid'] as String?,
      clearedAt: clearedT is Timestamp
          ? clearedT.toDate()
          : (clearedT is String ? DateTime.tryParse(clearedT) : null),
      retractedAt: retractedT is Timestamp
          ? retractedT.toDate()
          : (retractedT is String ? DateTime.tryParse(retractedT) : null),
      retractedByUid: d['retracted_by_uid'] as String?,
      pendingSend: pendingSend,
    );
  }

  /// Recomputes the alerts, and sounds each new level once.
  void _updateWarning() {
    final pos = _pos;
    final now = DateTime.now();

    // Track position and travel direction along the route
    final net = _railNetwork;
    if (net != null && pos != null) {
      final curPos = net.snap(pos.latitude, pos.longitude, gpsAccuracyM: pos.accuracy);
      // Silent: only what the band shows changes. Null (off every track) keeps
      // each phase, as losing the track inside a corridor is not leaving it.
      _corridors?.update(curPos, now);
      if (curPos != null) {
        if (_prevTrackPos != null && _prevTrackPos!.routeId == curPos.routeId) {
          final diff = curPos.chainageM - _prevTrackPos!.chainageM;
          if (diff.abs() >= 1.5) {
            _travelDir = diff > 0 ? TravelDirection.increasing : TravelDirection.decreasing;
            _prevTrackPos = curPos;
          }
        } else {
          _prevTrackPos = curPos;
          final usable = usableHeading(pos.heading, pos.speed);
          if (usable != null) {
            _travelDir = net.travelDirectionFromHeading(
              position: curPos,
              headingDeg: usable,
            );
          } else {
            _travelDir = TravelDirection.unknown;
          }
        }
      }
    }

    // This train's own reports do not alert it: its driver (or its camera
    // unit) already knows. They still show on the map and in the list.
    final others = _hazards.where((h) => h.unitId != unitId);
    final ahead = pos == null
        ? <HazardWarning>[]
        : hazardsAhead(
            lat: pos.latitude,
            lon: pos.longitude,
            headingDeg: usableHeading(pos.heading, pos.speed),
            hazards: others,
            now: now,
            network: _railNetwork,
            travelDirection: _travelDir,
            gpsAccuracyM: pos.accuracy,
          );
    _tracker.keepOnly(_hazards.map((h) => h.id).toSet());
    _acknowledged.retainWhere((id) => _hazards.any((h) => h.id == id));
    final raised = _tracker.raised(ahead);
    if (raised.any((w) => w.level == AlertLevel.caution) &&
        !raised.any((w) => w.level == AlertLevel.stop)) {
      _alarm.caution();
    }

    // Detect hazards passed within 100 m and now behind us along the track.
    if (pos != null) {
      final passed = _passTracker.checkPassed(
        lat: pos.latitude,
        lon: pos.longitude,
        travelDirection: _travelDir,
        hazards: _hazards,
        now: now,
        network: _railNetwork,
        gpsAccuracyM: pos.accuracy,
        ownUid: currentUid,
        ownUnitId: unitId,
      );
      for (final h in passed) {
        if (!_pendingPassPrompts.any((p) => p.id == h.id)) {
          _pendingPassPrompts.add(h);
        }
      }
    }

    if (!mounted) return;
    setState(() => _ahead = ahead);
    _pushBubble();   // no-op unless the bubble is showing
    // The alarm rings while an unacknowledged STOP is on screen; it stops by
    // itself if that hazard goes (passed, cleared, expired).
    if (_stopAlert != null) {
      _alarm.startStop();
    } else {
      _alarm.stopStop();
      _drainPassPrompts();
    }
    _evaluateSpeech();
  }

  Future<void> _initVoice() async {
    await _voice.init();
    if (!mounted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _checkSpeechFallbackNotice();
      _evaluateSpeech();
    });
  }

  void _onLocaleChanged() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _checkSpeechFallbackNotice();
    });
  }

  void _checkSpeechFallbackNotice() {
    if (!mounted || !_voice.languages.isProbed) return;
    final langCode = Localizations.localeOf(context).languageCode;
    final res = _voice.languages.resolve(langCode);
    if (res.showFallbackNoticeOnce) {
      _showSpeechFallbackSnackBar(langCode);
    }
  }

  void _showSpeechFallbackSnackBar(String langCode) {
    if (!mounted) return;
    final l10n = AppLocalizations.of(context)!;
    final msg = l10n.ttsFallbackNotice(speechLanguageDisplayName(langCode));
    debugPrint('RG_TTS: fallback notice shown for $langCode: $msg');
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        duration: const Duration(seconds: 7),
        content: Text(msg),
      ),
    );
  }

  void _evaluateSpeech() {
    if (!mounted || !_voice.languages.isProbed) return;
    if (!_duty.isOn) {
      unawaited(_voice.stopAll());
    }
    final hasSpeakable = _ahead.any(
      (w) =>
          (w.level == AlertLevel.stop && !_acknowledged.contains(w.hazard.id)) ||
          w.level == AlertLevel.caution,
    );
    if (!hasSpeakable) {
      unawaited(_voice.stopAll());
    }
    final pos = _pos;
    final langCode = Localizations.localeOf(context).languageCode;
    final decision = _voice.planner.evaluate(
      onDuty: _duty.isOn,
      candidates: toSpeechCandidates(_ahead),
      acknowledgedIds: _acknowledged,
      activeFeedIds: {for (final h in _hazards) h.id},
      gpsOk: _gpsOk,
      fixAt: pos?.timestamp,
      now: DateTime.now(),
      requestedLanguageCode: langCode,
      languageSupport: _voice.languages,
      catalogFor: arbSpeechCatalog,
    );
    if (decision == null) return;
    if (decision.showFallbackNoticeOnce) {
      _showSpeechFallbackSnackBar(langCode);
    }
    _voice.execute(decision, onRepeatCheckDue: _evaluateSpeech);
  }

  void _acknowledge(HazardWarning w) {
    setState(() => _acknowledged.add(w.hazard.id));
    unawaited(_voice.cancelHazard(w.hazard.id));
    if (_stopAlert == null) {
      _alarm.stopStop();
      _drainPassPrompts();
    }
    _evaluateSpeech();
    // Recorded, to show the alert reached the driver. Does not clear the hazard.
    FirebaseFirestore.instance
        .collection('acknowledgements')
        .add({
          'hazard_id': w.hazard.id,
          'unit_id': unitId,
          'level': w.level.name,
          'distance_m': w.distanceM.round(),
          'timestamp': FieldValue.serverTimestamp(),
        })
        .then((_) {}, onError: (Object e) => debugPrint('acknowledgement upload failed: $e'));
  }

  /// Active reports not yet expired (what the map and the list show).
  List<Hazard> _fresh() {
    final now = DateTime.now();
    return _hazards
        .where((h) => h.time == null || now.difference(h.time!) <= hazardMaxAge)
        .toList();
  }

  HazardRow _row(Hazard h) {
    final pos = _pos;
    if (pos == null) return HazardRow(h, null, null);

    final net = _railNetwork;
    if (net != null) {
      final tPos = net.snap(pos.latitude, pos.longitude);
      final hPos = net.snap(h.latitude, h.longitude);
      if (tPos != null && hPos != null && tPos.offsetM <= 15.0 && hPos.offsetM <= 15.0 && tPos.routeId == hPos.routeId) {
        final diff = hPos.chainageM - tPos.chainageM;
        final bool? isAhead;
        if (_travelDir == TravelDirection.increasing) {
          isAhead = diff > 0;
        } else if (_travelDir == TravelDirection.decreasing) {
          isAhead = diff < 0;
        } else {
          isAhead = null;
        }
        return HazardRow(
          h,
          diff.abs(),
          isAhead,
          alongTrack: true,
        );
      }
    }

    final heading = usableHeading(pos.heading, pos.speed);
    return HazardRow(
      h,
      distanceM(pos.latitude, pos.longitude, h.latitude, h.longitude),
      heading == null
          ? null
          : isAhead(bearingDeg(pos.latitude, pos.longitude, h.latitude, h.longitude), heading),
      alongTrack: false,
    );
  }

  /// Writes to Firestore without leaving the driver waiting: with no signal the
  /// change is kept on the phone and uploaded later.
  /// [failed], if given, replaces the raw error text when the write is refused.
  Future<void> _write(Future<void> write, String done, String queued, {String? failed}) async {
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _saving = true);
    try {
      await write.timeout(const Duration(seconds: 8));
      messenger.showSnackBar(SnackBar(content: Text(done)));
    } on TimeoutException {
      messenger.showSnackBar(SnackBar(content: Text(queued)));
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(failed ?? 'FAILED: $e')));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  /// Report button (pick type, then severity) or a quick-report button
  /// ([type] given: straight to severity).
  Future<void> _report({HazardType? type}) async {
    final pos = _pos;
    if (pos == null) {
      // Refuse rather than save a wrong location.
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('No GPS fix yet, nothing sent. ${_gpsProblem ?? ''}')));
      return;
    }
    final choice = await showReportSheet(context, accuracyM: pos.accuracy, type: type);
    if (choice == null || !mounted) return; // closed without choosing
    final (objectType, severity) = choice;
    final label = typeInfo(objectType).label;
    final now = DateTime.now();
    final docRef = FirebaseFirestore.instance.collection('hazards').doc();
    setState(() => _pendingReports.markPending(docRef.id, now));
    final writeFuture = docRef.set({
      'latitude': pos.latitude,
      'longitude': pos.longitude,
      'timestamp': Timestamp.fromDate(now),
      'object_type': objectType,
      'severity': severity,
      'distance_m': 0,
      'status': 'active',
      'reported_by': 'driver',
      'reported_by_uid': currentUid ?? unitId,
      'unit_id': unitId,
      'confirmed_by_uids': const <String>[],
      'not_seen_by_uids': const <String>[],
      'cleared_by_uids': const <String>[],
    }).then((_) {
      _pendingReports.confirmSent(docRef.id);
      if (mounted) setState(() {});
    });
    await _write(
      writeFuture,
      '$label reported (${severity == 'blocked' ? 'line blocked' : 'near the line'})',
      '$label saved on the phone — not yet sent; uploads when signal returns',
    );
  }

  /// Applies a driver's Cleared / Still there / Did not see answer via Firestore
  /// `.update(...)`. Never deletes a hazard document.
  Future<void> _submitHazardAnswer(Hazard h, HazardPassAnswer answer) async {
    _passTracker.markPrompted(h.id);
    // Use the freshest snapshot of this hazard if still in the active feed.
    final latest = _hazards.cast<Hazard?>().firstWhere(
          (item) => item?.id == h.id,
          orElse: () => h,
        ) ??
        h;
    final now = DateTime.now();
    final result = applyHazardAnswer(
      hazard: latest,
      answer: answer,
      driverUid: currentUid ?? unitId,
      unitId: unitId,
      now: now,
      firestoreTimestamp: Timestamp.fromDate(now),
      arrayUnion: FieldValue.arrayUnion,
    );
    await _write(
      FirebaseFirestore.instance.collection('hazards').doc(latest.id).update(result.firestoreUpdate),
      result.feedbackMessage,
      'Saved on the phone; uploads when signal returns',
    );
  }

  /// Withdraws a report this driver made. Not a clear: no claim is made about
  /// the line, so no vote is needed. Writes a status, never a delete, so the
  /// record of the mistake survives - a report that was retracted is evidence
  /// about the reporting interface, not noise to be hidden.
  ///
  /// The feed filters status == 'active', so a retracted report drops off
  /// every phone with no further change. firestore.rules repeats every check
  /// in [canRetract] and refuses the write if any no longer holds.
  ///
  /// A retract that the server refuses must be visible. The report returning
  /// is the safe outcome, but the driver was already told it was removed, so
  /// silence here leaves them believing a warning is gone when every other
  /// phone still shows it. Refusal - the window closed while the write sat in
  /// the offline queue, or another driver confirmed the report meanwhile -
  /// raises a banner that stays until the driver taps it, and survives a
  /// restart (PendingRetractTracker).
  Future<void> _retractReport(Hazard h) async {
    final l10n = AppLocalizations.of(context)!;
    _retracts.sent(h.id, DateTime.now());
    _saveRetracts();
    final write = FirebaseFirestore.instance.collection('hazards').doc(h.id).update({
      'status': 'retracted',
      'retracted_at': FieldValue.serverTimestamp(),
      'retracted_by_uid': currentUid,
    });
    write.then(
      (_) {
        _retracts.accepted(h.id);
        _saveRetracts();
        // Once retracted the report leaves the active feed, so the listener
        // never sees it again to clear its "not yet sent" mark. Writes upload
        // in order: if this one landed, so did the report itself.
        _pendingReports.confirmSent(h.id);
        if (mounted) setState(() {});
      },
      onError: (Object e) {
        debugPrint('retract refused: $e');
        _retracts.refused(RefusedRetract(h.id, h.objectType, h.time));
        _saveRetracts();
        if (mounted) setState(() {});
      },
    );
    await _write(
      write,
      l10n.retractDone,
      l10n.retractQueued,
      failed: l10n.retractRefusedBanner,
    );
  }

  /// Displays queued "Still there?" prompts one at a time when no STOP alert is active.
  void _drainPassPrompts() {
    if (_passPromptOpen || _stopAlert != null || _pendingPassPrompts.isEmpty || !mounted) return;
    _passPromptOpen = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      try {
        while (mounted && _stopAlert == null && _pendingPassPrompts.isNotEmpty) {
          final next = _pendingPassPrompts.removeAt(0);
          final latest = _hazards.cast<Hazard?>().firstWhere(
                (item) => item?.id == next.id,
                orElse: () => null,
              );
          if (latest == null || !isHazardActiveOnMap(latest, DateTime.now())) continue;
          if (!mounted) return;
          final answer = await showStillTherePrompt(context, hazard: latest);
          if (answer != null && mounted) {
            await _submitHazardAnswer(latest, answer);
          }
        }
      } finally {
        _passPromptOpen = false;
      }
    });
  }

  Future<void> _showHazard(Hazard h) async {
    final action = await showHazardDetail(
      context,
      row: _row(h),
      canRetract: canRetract(h, uid: currentUid, now: DateTime.now()),
    );
    if (action == null || !mounted) return;
    switch (action) {
      case HazardDetailAction.cleared:
        await _submitHazardAnswer(h, HazardPassAnswer.cleared);
      case HazardDetailAction.retract:
        if (!await confirmRetract(context, hazard: h) || !mounted) return;
        final l10n = AppLocalizations.of(context)!;
        // The sheet and the dialogue can stay open for a while: check again
        // against the latest copy. Someone may have confirmed it meanwhile, or
        // the window may have closed. The rule would refuse; say so plainly.
        final latest = _hazards.cast<Hazard?>().firstWhere(
              (item) => item?.id == h.id,
              orElse: () => null,
            );
        if (latest == null || !canRetract(latest, uid: currentUid, now: DateTime.now())) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l10n.retractNotAllowed)));
          return;
        }
        await _retractReport(latest);
    }
  }

  Future<void> _showList() async {
    final rows = _fresh().map(_row).toList()
      ..sort((a, b) {
        if (a.level != b.level) return b.level.index.compareTo(a.level.index);
        if (a.distanceM != null && b.distanceM != null) return a.distanceM!.compareTo(b.distanceM!);
        return (b.hazard.time ?? DateTime(0)).compareTo(a.hazard.time ?? DateTime(0));
      });
    final h = await showHazardList(context, rows: rows);
    if (h == null || !mounted) return;
    setState(() => _follow = false);
    _moveTo(LatLng(h.latitude, h.longitude));
    await _showHazard(h);
  }

  // ---------------------------------------------------------------- map

  Future<void> _loadMap() async {
    final day = await rootBundle.loadString('assets/map_style.json');
    final night = await rootBundle.loadString('assets/map_style_night.json');
    final lines = await loadRailway();
    final network = await loadRailNetwork();
    if (!mounted) return;
    setState(() {
      _mapStyles[false] = day;
      _mapStyles[true] = night;
      _railNetwork = network;
      _railLines = lines;
      _rail = _railPolylines(_p);
    });
  }

  /// Elephant corridors, read through the asset bundle like the map. Shown
  /// silently in the status area (ui/corridor_band.dart).
  Future<void> _loadCorridors() async {
    final corridors = await loadCorridors();
    if (!mounted) return;
    setState(() => _corridors = CorridorTracker(corridors));
  }

  Set<Polyline> _railPolylines(Palette p) => {
    for (final (i, line) in _railLines.indexed) ...[
      // Soft glow under a thin bright line.
      Polyline(
        polylineId: PolylineId('glow$i'),
        points: line,
        color: p.blue.withValues(alpha: 0.18),
        width: 9,
        zIndex: 0,
      ),
      Polyline(
        polylineId: PolylineId('rail$i'),
        points: line,
        color: p.blue,
        width: 3,
        zIndex: 1,
      ),
    ],
  };

  Future<void> _makeIcons(Palette p) async {
    final dpr = MediaQuery.of(context).devicePixelRatio;
    final icons = <String, BitmapDescriptor>{};
    // One pin per hazard type and alert level; 'other' covers unknown types.
    // Also pre-render a "not yet sent" badged pin for offline queued reports.
    for (final t in [...hazardTypes, typeInfo('other')]) {
      for (final level in AlertLevel.values) {
        final colour = level == AlertLevel.none ? p.typeColour(t.id) : p.level(level);
        final on = level == AlertLevel.none ? p.onStatus : p.onLevel(level);
        icons['${t.id}/${level.name}'] = await hazardPin(t.icon, colour, on, dpr, p);
        icons['${t.id}/${level.name}/pending'] = await pendingHazardPin(t.icon, colour, on, dpr, p);
      }
    }
    final train = await BitmapDescriptor.asset(
      ImageConfiguration(devicePixelRatio: dpr),
      'assets/train_icon.png',
      width: 44,
    );
    if (!mounted || p != _mapPalette) return; // the mode changed while drawing
    setState(() {
      _icons
        ..clear()
        ..addAll(icons);
      _trainIcon = train;
    });
  }

  void _moveTo(LatLng target) {
    final map = _map;
    if (map == null) return;
    map.animateCamera(
      _centred ? CameraUpdate.newLatLng(target) : CameraUpdate.newLatLngZoom(target, 15),
    );
    _centred = true;
  }

  Set<Marker> _markers() {
    final levels = {for (final w in _ahead) w.hazard.id: w.level};
    final mode = _p.dark ? '/night' : '';
    final markers = <Marker>{};
    for (final h in _fresh()) {
      final known = hazardTypes.any((t) => t.id == h.objectType);
      final key = known ? h.objectType : 'other';
      final level = levels[h.id] ?? AlertLevel.none;
      final suffix = h.pendingSend ? '/pending' : '';
      markers.add(
        Marker(
          // Level, pending and mode in the id: forces Google Maps to redraw when icon swaps.
          markerId: MarkerId('${h.id}/${level.name}$suffix$mode'),
          position: LatLng(h.latitude, h.longitude),
          icon: _icons['$key/${level.name}$suffix'] ?? BitmapDescriptor.defaultMarker,
          anchor: const Offset(0.5, 1.0),
          zIndexInt: h.pendingSend ? 3 : 0,
          consumeTapEvents: true,
          onTap: () => _showHazard(h),
        ),
      );
    }
    final pos = _pos;
    final now = DateTime.now();
    if (_trainIcon != null) {
      for (final t in _visibleTrains()) {
        final live = t.isLive(now);
        markers.add(
          Marker(
            markerId: MarkerId('train/${t.unitId}/${live ? 'live' : 'stale'}'),
            position: LatLng(t.lat, t.lon),
            icon: _trainIcon!,
            rotation: t.heading ?? 0,
            flat: true,
            alpha: live ? 1.0 : 0.45,
            anchor: const Offset(0.5, 0.5),
            zIndexInt: 1,
            infoWindow: InfoWindow(title: t.markerLabel),
            consumeTapEvents: true,
            onTap: () => _showTrain(t),
          ),
        );
      }
    }
    if (pos != null && _trainIcon != null) {
      markers.add(
        Marker(
          markerId: const MarkerId('train'),
          position: LatLng(pos.latitude, pos.longitude),
          icon: _trainIcon!,
          // Nose along the heading; while standing, keep the last one (not north).
          rotation: usableHeading(pos.heading, pos.speed) ?? _lastHeading ?? 0,
          flat: true,
          anchor: const Offset(0.5, 0.5),
          zIndexInt: 2,
          consumeTapEvents: true,
        ),
      );
    }
    return markers;
  }

  Set<Circle> _circles() {
    final pos = _pos;
    if (pos == null) return {};
    return {
      // GPS accuracy around the train, under the train icon.
      Circle(
        circleId: const CircleId('accuracy'),
        center: LatLng(pos.latitude, pos.longitude),
        radius: pos.accuracy,
        fillColor: _p.blue.withValues(alpha: 0.14),
        strokeColor: _p.blue.withValues(alpha: 0.45),
        strokeWidth: 1,
      ),
    };
  }

  // ------------------------------------------------------------- screen
  //
  // After the design reference: full-screen map, light by day and dark at night; a profile-style pill
  // (logo, name, unit) and a bell (active hazards) at the top; a quick-report
  // rail on the left; at the bottom a dark live-status pill and a
  // status card, then a bar with Follow, the red REPORT button and Speed.

  @override
  Widget build(BuildContext context) {
    final stop = _stopAlert;
    return Scaffold(
      body: Stack(
        children: [
          Positioned.fill(
            // The map takes no touches under the STOP screen: acknowledging must
            // not pan it or switch Follow off.
            child: IgnorePointer(
              ignoring: stop != null,
              // Dragging the map stops following the train.
              child: Listener(
                onPointerMove: (e) {
                  if (_follow && e.delta.distance > 4) setState(() => _follow = false);
                },
                child: GoogleMap(
                  initialCameraPosition: const CameraPosition(target: _colombo, zoom: 13),
                  style: _mapStyles[_p.dark],
                  polylines: _rail,
                  markers: _markers(),
                  circles: _circles(),
                  myLocationEnabled: false,
                  myLocationButtonEnabled: false,
                  zoomControlsEnabled: false,
                  mapToolbarEnabled: false,
                  compassEnabled: false,
                  // Keep the Google logo and the train clear of the overlays.
                  padding: const EdgeInsets.only(top: 90, bottom: 300),
                  onMapCreated: (c) {
                    _map = c;
                    final pos = _pos;
                    if (pos != null) _moveTo(LatLng(pos.latitude, pos.longitude));
                  },
                ),
              ),
            ),
          ),
          // Overlays. Empty space between them passes touches to the map.
          Positioned.fill(
            child: SafeArea(
              child: Column(
                children: [
                  _topBar(),
                  _staleOfflineBanner(),
                  _pendingOverdueBanner(),
                  ..._refusedRetractBanners(),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Padding(
                      padding: const EdgeInsets.only(left: 12, bottom: 4),
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          _trainsChip(),
                          _pendingReportsChip(),
                        ],
                      ),
                    ),
                  ),
                  Expanded(
                    child: Align(
                      alignment: const Alignment(-1, -0.55),
                      child: Padding(
                        padding: const EdgeInsets.only(left: 12),
                        child: _quickReportRail(),
                      ),
                    ),
                  ),
                  _statusPanel(),
                  _bottomBar(),
                ],
              ),
            ),
          ),
          // STOP: takes over the screen until acknowledged.
          if (stop != null)
            Positioned.fill(
              child: StopAlert(
                warning: stop,
                simulated: simMode,
                onAcknowledge: () => _acknowledge(stop),
              ),
            ),
        ],
      ),
    );
  }

  /// The RailGuard logo, centred in its own circle.
  Widget _logo(double size) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      color: _p.logoDisc,
      shape: BoxShape.circle,
      border: Border.all(color: _p.border),
    ),
    child: ClipOval(
      // Multiplied by the disc colour: its white background dims with it.
      child: Image.asset(
        'assets/images/logo_mark.png',
        fit: BoxFit.cover,
        color: _p.logoDisc,
        colorBlendMode: BlendMode.modulate,
      ),
    ),
  );

  /// Round button with an optional red count badge.
  Widget _roundButton(IconData icon, VoidCallback onTap, {int badge = 0}) => Stack(
    clipBehavior: Clip.none,
    children: [
      Container(
        decoration: BoxDecoration(shape: BoxShape.circle, boxShadow: _p.cardShadow),
        child: Material(
          color: _p.surface,
          shape: CircleBorder(
            side: _p.dark ? BorderSide(color: _p.border) : BorderSide.none,
          ),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onTap,
            child: SizedBox(width: 48, height: 48, child: Icon(icon, color: _p.text, size: 24)),
          ),
        ),
      ),
      if (badge > 0)
        Positioned(
          right: -2,
          top: -2,
          child: Container(
            constraints: const BoxConstraints(minWidth: 20),
            height: 20,
            padding: const EdgeInsets.symmetric(horizontal: 5),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: _p.brand,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: _p.surface, width: 2),
            ),
            child: Text(
              '$badge',
              style: TextStyle(
                color: _p.onDanger,
                fontSize: 10,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ),
    ],
  );

  /// Opens the registration form again, so the train can be handed over.
  /// Changing the unit id restarts the screen (HomeScreen is keyed on it),
  /// which re-subscribes the feeds under the new unit.
  Future<void> _editDriver() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => RegisterScreen(
          existing: driver,
          onDone: (p) {
            _signedIn = p;
            Navigator.of(context).pop();
            setState(() {});
          },
          onSignOut: () {
            Navigator.of(context).pop();
            widget.onSignOut?.call();
          },
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  /// Reads the saved duty state first, so the position stream is created with
  /// the right settings rather than started plain and restarted a moment later.
  Future<void> _restoreDutyThenStartGps() async {
    final saved = await loadDuty();
    final granted = await Geolocator.checkPermission() == LocationPermission.always;
    if (!mounted) return;
    setState(() {
      _duty = saved;
      _onDutySince = saved.isOn ? DateTime.now() : null;
      _backgroundAllowed = granted;
    });
    await _startGps();
  }

  /// Restarts the position stream so new duty settings take effect: a running
  /// stream keeps the settings it was created with.
  Future<void> _restartGps() async {
    await _gpsSub?.cancel();
    _gpsSub = null;
    await _startGps();
  }

  /// Switches duty. Going on duty asks for background location, because
  /// without it the position stops the moment the driver leaves the app and
  /// the train disappears from every other map.
  Future<void> _setDuty(DutyState next) async {
    if (next.isOn) {
      final granted = await ensureBackgroundLocation();
      if (!mounted) return;
      setState(() => _backgroundAllowed = granted);
      if (!granted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            duration: Duration(seconds: 6),
            content: Text(
              'Location is only allowed while the app is open. Your train will '
              'disappear from other drivers when you switch away. Set location '
              'to "Allow all the time" in Settings to stay visible.',
            ),
          ),
        );
      }
    }
    if (next.isOn) {
      // Ask once, when going on duty. A driver who refuses keeps a working
      // app; they just lose the warning after they switch away, and are told
      // so rather than left to discover it.
      if (!await _ensureBubblePermission()) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            duration: Duration(seconds: 6),
            content: Text(
              'Without "draw over other apps", you will see no warnings once '
              'you leave RailGuard. Other drivers still see you. Allow it in '
              'Settings to get the floating alert.',
            ),
          ),
        );
      }
    } else {
      await _voice.stopAll();
      await _hideBubble();
    }
    setState(() {
      if (next.isOn && !_duty.isOn) _onDutySince = DateTime.now();
      if (!next.isOn) _onDutySince = null;
      _duty = next;
    });
    await saveDuty(next);
    await _restartGps();
    if (!mounted) return;
    if (next.isOn) _evaluateSpeech();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(next.isOn
            ? 'On duty — your position is shared with other drivers'
            : 'Off duty — your position is no longer shared'),
      ),
    );
  }

  /// On duty / off duty, stated plainly. A driver must be able to see whether
  /// they are being tracked without opening a menu.
  Widget _dutyChip() {
    final on = _duty.isOn;
    // On duty without background permission is the misleading state: the
    // driver believes they are visible and they are not, so it is marked.
    final warn = on && !_backgroundAllowed;
    final p = _p;
    return GestureDetector(
      onTap: () => _setDuty(on ? DutyState.offDuty : DutyState.onDuty),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: on ? (warn ? p.offline : p.dutyOn) : p.surface,
          borderRadius: BorderRadius.circular(32),
          border: on ? null : p.cardEdge,
          boxShadow: p.cardShadow,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              on ? (warn ? Icons.warning_amber_rounded : Icons.podcasts_rounded)
                 : Icons.pause_circle_outline_rounded,
              size: 18,
              color: on ? p.onStatus : p.textDim,
            ),
            const SizedBox(width: 6),
            Text(
              warn ? 'App only' : _duty.label,
              style: p.small.copyWith(
                color: on ? p.onStatus : p.text,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }

  // --------------------------------------------------------------- bubble


  /// Android grants "draw over other apps" from a settings screen, not a
  /// dialogue, so this leaves the app. Returns whether it ended up granted.
  Future<bool> _ensureBubblePermission() async {
    if (await FlutterOverlayWindow.isPermissionGranted()) return true;
    await FlutterOverlayWindow.requestPermission();
    return FlutterOverlayWindow.isPermissionGranted();
  }

  Future<void> _showBubble() async {
    if (!await FlutterOverlayWindow.isPermissionGranted()) return;
    if (await FlutterOverlayWindow.isActive()) return;
    // Device pixels, not dp: see bubbleSizePx.
    var (widthPx, heightPx) = (bubbleWidthPx, 500);
    if (mounted) {
      final view = View.of(context);
      final dpr = view.devicePixelRatio;
      if (dpr > 0) (widthPx, heightPx) = bubbleSizePx(dpr);
    }
    await FlutterOverlayWindow.showOverlay(
      height: heightPx,
      width: widthPx,
      alignment: OverlayAlignment.topCenter,
      flag: OverlayFlag.defaultFlag,          // tappable
      enableDrag: true,                       // driver moves it anywhere
      positionGravity: PositionGravity.none,  // and it stays there
      overlayTitle: 'RailGuard',
      overlayContent: 'Watching the line',
      visibility: NotificationVisibility.visibilityPublic,
    );
    // The bubble's engine is still starting, so a snapshot sent now can be
    // lost. With fixes arriving the next one follows in seconds; with GPS lost
    // it would be up to 15 s of "App not responding" instead of POSITION LOST.
    for (var i = 0; i < 5; i++) {
      await _pushBubble();
      await Future<void>.delayed(const Duration(seconds: 1));
      if (!mounted) return;
    }
  }

  Future<void> _hideBubble() async {
    if (await FlutterOverlayWindow.isActive()) {
      await FlutterOverlayWindow.closeOverlay();
    }
  }


  /// Sends the bubble one snapshot. Called when the hazard picture changes,
  /// never on a timer: the bubble marks its own data stale after 20 s, so
  /// silence from here shows as NO DATA rather than being mistaken for
  /// "all clear".
  Future<void> _pushBubble() async {
    // Test hook (debug builds only): go mute 30 s after going on duty, so the
    // bubble's NO DATA state can be seen with the app's process still alive.
    final since = _onDutySince;
    if (_pausePushesForTest &&
        since != null &&
        DateTime.now().difference(since) > const Duration(seconds: 30)) {
      return;
    }
    if (!await FlutterOverlayWindow.isActive()) return;
    final w = _warning;   // already the most urgent
    final pos = _pos;
    // The same hazard list the main screen uses; only those that alert
    // (CAUTION / BRAKE NOW) go on the mini-map, nearest first.
    final ahead = [
      for (final a in _ahead)
        if (a.level == AlertLevel.stop || a.level == AlertLevel.caution)
          BubbleHazard(
            lat: a.hazard.latitude,
            lon: a.hazard.longitude,
            what: a.hazard.objectType,
            distanceM: a.distanceM,
            stop: a.level == AlertLevel.stop,
          ),
    ]..sort((x, y) => (x.distanceM ?? double.infinity).compareTo(y.distanceM ?? double.infinity));
    await FlutterOverlayWindow.shareData(BubbleData(
      trainLabel: driver.trainNo.isEmpty ? unitId : driver.trainLabel,
      level: w == null
          ? null
          : switch (w.level) {
              AlertLevel.stop => 'BRAKE NOW',
              AlertLevel.caution => 'CAUTION',
              _ => 'INFO',
            },
      what: w?.hazard.objectType,
      distanceM: w?.distanceM,
      gpsOk: _gpsOk,
      lat: pos?.latitude,
      lon: pos?.longitude,
      headingDeg: pos == null ? null : (usableHeading(pos.heading, pos.speed) ?? _lastHeading),
      speedKmh: pos == null || pos.speed < 0 ? null : pos.speed * 3.6,
      fixAt: pos?.timestamp,
      ahead: ahead,
      queued: _pendingReports.count,
      feedAt: _freshness.oldestFeedAt,
      feedProblem: _hazardProblem,
      night: nightMode.value,
    ).toJsonString());
  }

  Widget _topBar() {
    final p = _p;
    final pos = _pos;
    final train = driver.trainNo.isEmpty ? unitId : '${driver.trainLabel}  ·  $unitId';
    final subtitle = simMode
        ? simLabel(_sim?.skippedM)
        : pos == null || _fixTrust(DateTime.now()) == FixTrust.lost
        ? '$train  ·  no GPS fix'
        : '$train  ·  GPS ±${pos.accuracy.toStringAsFixed(0)} m';
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          // Tap the name plate to change driver or train: a unit is handed
          // over between drivers without reinstalling the app.
          // Flexible: the plate takes the space the buttons leave and long
          // names or train details end in "…" instead of pushing the buttons
          // off the screen.
          Flexible(
            child: GestureDetector(
              onTap: _editDriver,
              child: Container(
                padding: const EdgeInsets.fromLTRB(5, 5, 14, 5),
                decoration: BoxDecoration(
                  color: p.surface,
                  borderRadius: BorderRadius.circular(32),
                  border: p.cardEdge,
                  boxShadow: p.cardShadow,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _logo(42),
                    const SizedBox(width: 10),
                    Flexible(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            driver.driverName.isEmpty ? 'RailGuard' : driver.driverName,
                            style: p.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          Text(
                            subtitle,
                            style: p.small,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          // Fixed size on the right: always fully on screen.
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _dutyChip(),
              const SizedBox(width: 8),
              _roundButton(Icons.notifications_none_rounded, _showList, badge: _fresh().length),
            ],
          ),
        ],
      ),
    );
  }

  /// Persistent offline banner shown whenever either feed is more than 60 s stale.
  /// Always names the age and sits at the top of the overlay stack so it never
  /// disappears behind other UI.
  Widget _staleOfflineBanner() {
    final now = DateTime.now();
    if (!_freshness.isStale(now)) return const SizedBox.shrink();
    final p = _p;
    final l10n = AppLocalizations.of(context)!;
    final text = l10n.bannerNoSignal(staleAgeText(_freshness.oldestFeedAge(now)));
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 6),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: p.offline,
        borderRadius: BorderRadius.circular(14),
        boxShadow: p.cardShadow,
      ),
      child: Row(
        children: [
          Icon(Icons.signal_wifi_off_rounded, color: p.onStatus, size: 18),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                color: p.onStatus,
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                fontFamilyFallback: scriptFontFallbacks,
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Plain warning banner when a locally queued report has still not gone out
  /// after 5 minutes — prevents the driver from believing trains behind were warned.
  Widget _pendingOverdueBanner() {
    final text = _pendingReports.overdueWarningText(DateTime.now());
    if (text == null) return const SizedBox.shrink();
    final p = _p;
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 6),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: p.brand,
        borderRadius: BorderRadius.circular(14),
        boxShadow: p.cardShadow,
      ),
      child: Row(
        children: [
          Icon(Icons.error_outline_rounded, color: p.onDanger, size: 18),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                color: p.onDanger,
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// One banner per retract the server refused. Not a snackbar: it must not
  /// vanish while the driver is looking at the line. Tapping it is the only
  /// way to dismiss it.
  List<Widget> _refusedRetractBanners() {
    final refused = _retracts.refusedList;
    if (refused.isEmpty) return const [];
    final l10n = AppLocalizations.of(context)!;
    final p = _p;
    final style = TextStyle(
      color: p.onDanger,
      fontSize: 12.5,
      fontWeight: FontWeight.w700,
      fontFamilyFallback: scriptFontFallbacks,
    );
    return [
      for (final r in refused)
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {
            setState(() => _retracts.dismiss(r.hazardId));
            _saveRetracts();
          },
          child: Container(
            width: double.infinity,
            margin: const EdgeInsets.fromLTRB(12, 0, 12, 6),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: p.brand,
              borderRadius: BorderRadius.circular(14),
              boxShadow: p.cardShadow,
            ),
            child: Row(
              children: [
                Icon(Icons.report_rounded, color: p.onDanger, size: 20),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(l10n.retractRefusedBanner, style: style),
                      const SizedBox(height: 2),
                      Text(
                        l10n.retractRefusedWhich(
                          localizedHazardType(l10n, r.objectType),
                          r.reportedAt == null ? '?' : hhmm(r.reportedAt!),
                        ),
                        style: style.copyWith(fontWeight: FontWeight.w500, fontSize: 12),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
    ];
  }

  /// Top-bar area chip showing how many driver reports are waiting to send.
  Widget _pendingReportsChip() {
    if (!_pendingReports.hasPending) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context)!;
    final p = _p;
    final label = _pendingReports.count == 1
        ? l10n.pendingWaitingSingle
        : l10n.pendingWaitingPlural(_pendingReports.count);
    return Material(
      color: p.noticeBg,
      borderRadius: BorderRadius.circular(20),
      elevation: 0,
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: _showList,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: p.noticeBorder, width: 1.2),
            boxShadow: p.cardShadow,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.cloud_upload_outlined, size: 16, color: p.noticeInk),
              const SizedBox(width: 6),
              Text(
                label,
                style: p.label.copyWith(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: p.noticeInk,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Small chip below the top bar showing how many other trains are on the line
  /// (or "Train feed offline" in amber if the Firestore stream fails).
  Widget _trainsChip() {
    final p = _p;
    if (_trainProblem != null) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: p.warn,
          borderRadius: BorderRadius.circular(20),
          boxShadow: p.cardShadow,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.cloud_off_rounded, size: 16, color: p.onWarn),
            const SizedBox(width: 6),
            Text(
              _trainProblem!,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: p.onWarn,
              ),
            ),
          ],
        ),
      );
    }
    final trains = _visibleTrains();
    if (trains.isEmpty) return const SizedBox.shrink();

    final urgentTrain = _mostUrgentApproachingTrain;
    final isConflict = urgentTrain != null;
    final count = trains.length;
    final label = isConflict
        ? 'Approaching: ${urgentTrain.trainNo.isEmpty ? urgentTrain.unitId : urgentTrain.trainNo}'
        : (count == 1 ? '1 train on the line' : '$count trains on the line');
    final chipColor = isConflict ? (p.dark ? p.conflictIcon : p.conflict) : p.blue;
    final chipBg = isConflict ? p.conflictBg : p.surface;

    return Material(
      color: chipBg,
      borderRadius: BorderRadius.circular(20),
      elevation: 0,
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: _showTrainList,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            boxShadow: p.cardShadow,
            border: isConflict ? Border.all(color: p.conflictBorder, width: 1.2) : p.cardEdge,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.train_rounded, size: 16, color: chipColor),
              const SizedBox(width: 6),
              Text(
                label,
                style: p.label.copyWith(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: isConflict ? p.conflictInk : p.text,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Quick report: one tap on a type goes straight to the severity choice.
  Widget _quickReportRail() {
    final p = _p;
    final l10n = AppLocalizations.of(context)!;
    return Container(
      width: 74,
      padding: const EdgeInsets.symmetric(vertical: 10),
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: BorderRadius.circular(22),
        border: p.cardEdge,
        boxShadow: p.cardShadow,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                l10n.btnReport,
                maxLines: 1,
                style: TextStyle(
                  fontSize: 9,
                  letterSpacing: 0.6,
                  color: p.textDim,
                  fontFamilyFallback: scriptFontFallbacks,
                ),
              ),
            ),
          ),
          const SizedBox(height: 4),
          for (final t in hazardTypes)
            InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: _saving ? null : () => _report(type: t),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 3),
                child: Column(
                  children: [
                    iconCircle(t.icon, p.typeColour(t.id), size: 40),
                    const SizedBox(height: 4),
                    Text(
                      localizedHazardType(l10n, t.id),
                      style: p.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _approachingTrainBanner(OtherTrain t, TrainConflictInfo c) {
    final p = _p;
    return InkWell(
      onTap: () => _showTrain(t),
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: p.conflictBg,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: p.conflictBorder, width: 1.5),
        ),
        child: Row(
          children: [
            Icon(Icons.warning_amber_rounded, color: p.conflictIcon, size: 22),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          AppLocalizations.of(context)!.advisoryTrainConflict,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: p.conflictInk,
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.5,
                            fontFamilyFallback: scriptFontFallbacks,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        t.trainNo.isEmpty ? t.unitId : 'Train ${t.trainNo}',
                        style: TextStyle(
                          color: p.conflictInk,
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      if (c.isDirectionUnknown) ...[
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                          decoration: BoxDecoration(
                            color: p.conflictIcon.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(
                            'dir unknown',
                            style: TextStyle(
                              color: p.conflictInk,
                              fontSize: 9,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${formatDistance(c.alongTrackGapM ?? 0)} along line  ·  closing ${c.closingSpeedKmh ?? 0} km/h  ·  meet in ${c.timeToMeetText}',
                    style: TextStyle(
                      color: p.conflictInk,
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
            Icon(Icons.chevron_right_rounded, color: p.conflictIcon, size: 20),
          ],
        ),
      ),
    );
  }

  /// Dark live-status pill on top of the status card, in one panel.
  Widget _statusPanel() {
    final now = DateTime.now();
    final pos = _pos;
    final urgentTrain = _mostUrgentApproachingTrain;
    TrainConflictInfo? conflict;
    if (urgentTrain != null) {
      conflict = _conflictForTrain(urgentTrain);
    }

    return Container(
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 10),
      padding: const EdgeInsets.all(6),
      decoration: BoxDecoration(
        color: _p.surface,
        borderRadius: BorderRadius.circular(24),
        border: _p.cardEdge,
        boxShadow: _p.cardShadow,
      ),
      child: Column(
        children: [
          _livePill(),
          if (urgentTrain != null && conflict != null) ...[
            const SizedBox(height: 6),
            _approachingTrainBanner(urgentTrain, conflict),
          ],
          const SizedBox(height: 6),
          StatusCard(
            warning: _warning,
            line: _lineStatus(now),
            nearby: _fresh().length,
            gpsProblem: _gpsProblem,
            position: pos == null ? null : (pos.latitude, pos.longitude),
            now: now,
            onTap: _showList,
          ),
          // Under the card, never in place of it; gone while BRAKE NOW shows.
          if (corridorNoticeToShow(_corridors?.notice, _warning?.level) case final notice?) ...[
            const SizedBox(height: 6),
            CorridorBand(notice: notice, positionLive: _fixTrust(now) == FixTrust.live),
          ],
        ],
      ),
    );
  }

  Widget _livePill() {
    final p = _p;
    final pos = _pos;
    final trust = _fixTrust(DateTime.now());
    final (dot, label) = simMode
        ? (p.blue, simLabel(_sim?.skippedM))
        : switch (trust) {
            FixTrust.live => (p.live, 'GPS live'),
            FixTrust.old => (p.warn, 'GPS position old'),
            FixTrust.lost => (p.warn, 'No GPS fix'),
          };
    var detail = '';
    if (pos != null && trust != FixTrust.lost) {
      final secs = DateTime.now().difference(pos.timestamp).inSeconds.clamp(0, 99999);
      detail =
          '±${pos.accuracy.toStringAsFixed(0)} m  ·  updated '
          '${secs < 60 ? '$secs sec' : '${secs ~/ 60} min'} ago';
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      decoration: BoxDecoration(color: p.pill, borderRadius: BorderRadius.circular(18)),
      child: Row(
        children: [
          Container(
            width: 10,
            height: 10,
            decoration: BoxDecoration(
              color: dot,
              shape: BoxShape.circle,
              boxShadow: [BoxShadow(color: dot.withValues(alpha: 0.6), blurRadius: 6)],
            ),
          ),
          const SizedBox(width: 10),
          Text(
            label,
            style: TextStyle(color: p.onPill, fontSize: 14, fontWeight: FontWeight.w600),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              detail,
              textAlign: TextAlign.right,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: p.onPill.withValues(alpha: 0.65), fontSize: 12),
            ),
          ),
        ],
      ),
    );
  }

  Widget _navItem(IconData icon, String label, {VoidCallback? onTap, bool active = false}) =>
      InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: SizedBox(
          width: 86,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: active ? _p.blue : _p.surfaceHigh,
                  shape: BoxShape.circle,
                ),
                child: Icon(icon, size: 21, color: active ? _p.onBlue : _p.text),
              ),
              const SizedBox(height: 4),
              Text(label, style: _p.label),
            ],
          ),
        ),
      );

  /// Follow, the red REPORT button raised in the middle, and Speed.
  Widget _bottomBar() {
    final p = _p;
    final l10n = AppLocalizations.of(context)!;
    final pos = _pos;
    final speed = pos == null || pos.speed < 0 ? 'Speed' : '${(pos.speed * 3.6).round()} km/h';
    return SizedBox(
      height: 96,
      child: Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.topCenter,
        children: [
          Positioned.fill(
            top: 18,
            child: Container(
              decoration: BoxDecoration(
                color: p.surface,
                borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
                border: p.cardEdge,
                boxShadow: p.cardShadow,
              ),
              padding: const EdgeInsets.symmetric(horizontal: 18),
              child: Row(
                children: [
                  _navItem(
                    Icons.navigation_rounded,
                    l10n.btnFollow,
                    active: _follow,
                    onTap: () {
                      setState(() => _follow = !_follow);
                      final here = _pos;
                      if (_follow && here != null) _moveTo(LatLng(here.latitude, here.longitude));
                    },
                  ),
                  const Spacer(),
                  _navItem(Icons.speed_rounded, speed),
                ],
              ),
            ),
          ),
          // Large: pressed in a moving cab.
          Positioned(
            top: 0,
            child: GestureDetector(
              onTap: _saving ? null : () => _report(),
              child: Container(
                width: 84,
                height: 84,
                decoration: BoxDecoration(
                  color: p.brand,
                  shape: BoxShape.circle,
                  border: Border.all(color: p.surface, width: 5),
                  boxShadow: [
                    BoxShadow(
                      color: p.brand.withValues(alpha: p.dark ? 0 : 0.35),
                      blurRadius: 16,
                      offset: const Offset(0, 6),
                    ),
                  ],
                ),
                child: _saving
                    ? Padding(
                        padding: const EdgeInsets.all(26),
                        child: CircularProgressIndicator(strokeWidth: 3, color: p.onDanger),
                      )
                    : Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(Icons.campaign_rounded, color: p.onDanger, size: 28),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 6),
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                l10n.btnReport,
                                maxLines: 1,
                                style: TextStyle(
                                  color: p.onDanger,
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: 0.5,
                                  fontFamilyFallback: scriptFontFallbacks,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
