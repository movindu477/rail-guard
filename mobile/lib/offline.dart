/// Offline visibility and Firestore write-quota discipline.
/// Pure Dart: no Flutter or Firebase SDK dependencies, so every rule is unit
/// tested directly in test/offline_test.dart.
library;

import 'line_status.dart';
import 'warning.dart';

/// Minimum distance moved (metres) before triggering an early position upload.
const double uploadMinMoveM = 10.0;

/// Maximum time between position uploads when standing still (30 s -> 120/hr).
const Duration uploadHeartbeatInterval = Duration(seconds: 30);

/// Cadence for checking/uploading position while moving (5 s -> 720/hr).
const Duration uploadMovingCadence = Duration(seconds: 5);

/// Pending reports still unsent after 5 minutes trigger an explicit warning.
const Duration pendingReportWarnAge = Duration(minutes: 5);

/// Controls when train_position writes are sent to Firestore so standing trains
/// do not burn through the Spark daily write quota.
///
/// Rule: upload only on the first fix, when moved > 10 m since the last upload,
/// or when 30 seconds have elapsed since the last upload.
class PositionUploadGate {
  double? _lastLat;
  double? _lastLon;
  DateTime? _lastUploadedAt;
  int _uploadCount = 0;

  int get uploadCount => _uploadCount;
  DateTime? get lastUploadedAt => _lastUploadedAt;

  /// True if a position upload should fire for ([lat], [lon]) at [now].
  bool shouldUpload({
    required double lat,
    required double lon,
    required DateTime now,
  }) {
    if (_lastUploadedAt == null || _lastLat == null || _lastLon == null) {
      return true;
    }
    if (now.difference(_lastUploadedAt!) >= uploadHeartbeatInterval) {
      return true;
    }
    final movedM = distanceM(_lastLat!, _lastLon!, lat, lon);
    if (movedM > uploadMinMoveM) {
      return true;
    }
    return false;
  }

  /// Records that a position upload was dispatched at ([lat], [lon]) at [now].
  void recordUpload({
    required double lat,
    required double lon,
    required DateTime now,
  }) {
    _lastLat = lat;
    _lastLon = lon;
    _lastUploadedAt = now;
    _uploadCount++;
  }

  /// True, and recorded, if a position upload should go now. [fixAt] is when
  /// the GPS fix was taken and [gpsOk] is false while the app knows of a GPS
  /// problem: a fix that line_status.dart calls lost is never sent, because
  /// the upload is stamped with server time and would show this train as
  /// reporting live from where it was. The same rule, with the same
  /// thresholds, makes the card and the bubble say POSITION LOST.
  ///
  /// Nor is anything sent while [offline] (the app's "No signal" rule,
  /// [FeedFreshnessTracker.isStale]). Firestore would hold the write and send
  /// it on reconnecting, stamped with the server time it lands: a position
  /// minutes old, shown as current. Nobody needs where a train was; they need
  /// where it is. Hazard reports are different and still queue: a hazard stays
  /// true while it waits.
  ///
  /// A refused upload is not recorded, so the first good fix afterwards goes
  /// at once.
  bool tryUpload({
    required double lat,
    required double lon,
    required DateTime now,
    required DateTime? fixAt,
    required bool gpsOk,
    required bool offline,
  }) {
    if (offline) return false;
    if (fixTrust(now: now, fixAt: fixAt, gpsOk: gpsOk) == FixTrust.lost) return false;
    if (!shouldUpload(lat: lat, lon: lon, now: now)) return false;
    recordUpload(lat: lat, lon: lon, now: now);
    return true;
  }
}

/// How old the fix was when it was uploaded, in ms: `fix_age_ms` in
/// train_position. A duration measured on one clock, so it is right even on a
/// phone whose clock is hours out; the upload's own time is the server's.
/// A receiver's position age is (its now - timestamp) + fix_age_ms.
int fixAgeMs({required DateTime now, required DateTime fixAt}) {
  final ms = now.difference(fixAt).inMilliseconds;
  return ms < 0 ? 0 : ms;
}

/// Formats a stale age duration for the persistent offline banner:
/// e.g. "1 minute ago", "4 minutes ago", "10 minutes ago".
String staleAgeText(Duration age) {
  final secs = age.inSeconds < 0 ? 0 : age.inSeconds;
  if (secs < 60) {
    return '$secs ${secs == 1 ? 'second' : 'seconds'} ago';
  }
  final mins = secs ~/ 60;
  if (mins < 60) {
    return '$mins ${mins == 1 ? 'minute' : 'minutes'} ago';
  }
  final hrs = mins ~/ 60;
  final remMins = mins % 60;
  if (remMins == 0) {
    return '$hrs ${hrs == 1 ? 'hour' : 'hours'} ago';
  }
  return '$hrs ${hrs == 1 ? 'hour' : 'hours'} $remMins min ago';
}

/// Tracks when the hazard and train feeds last received a real server update
/// (never counting cache-only snapshots).
class FeedFreshnessTracker {
  final DateTime startedAt;
  DateTime? lastHazardServerUpdate;
  DateTime? lastTrainServerUpdate;

  FeedFreshnessTracker({required this.startedAt});

  void recordHazardServerUpdate(DateTime now) {
    if (lastHazardServerUpdate == null || now.isAfter(lastHazardServerUpdate!)) {
      lastHazardServerUpdate = now;
    }
  }

  void recordTrainServerUpdate(DateTime now) {
    if (lastTrainServerUpdate == null || now.isAfter(lastTrainServerUpdate!)) {
      lastTrainServerUpdate = now;
    }
  }

  /// Age since the hazard feed last received a server update (or since start).
  Duration hazardAge(DateTime now) {
    final ref = lastHazardServerUpdate ?? startedAt;
    final diff = now.difference(ref);
    return diff.isNegative ? Duration.zero : diff;
  }

  /// Age since the train feed last received a server update (or since start).
  Duration trainAge(DateTime now) {
    final ref = lastTrainServerUpdate ?? startedAt;
    final diff = now.difference(ref);
    return diff.isNegative ? Duration.zero : diff;
  }

  /// The stalest (largest) age across both the hazard feed and train feed.
  Duration oldestFeedAge(DateTime now) {
    final h = hazardAge(now);
    final t = trainAge(now);
    return h >= t ? h : t;
  }

  /// When the staler of the two last heard from the server, or since start.
  DateTime get oldestFeedAt {
    final h = lastHazardServerUpdate ?? startedAt, t = lastTrainServerUpdate ?? startedAt;
    return h.isBefore(t) ? h : t;
  }

  /// True when either the hazard feed or the train feed is stale by MORE than
  /// 60 seconds (59 s -> false, 60 s -> false, 61 s -> true).
  bool isStale(DateTime now) => oldestFeedAge(now) > feedStaleThreshold;

  /// Persistent offline banner text when stale, or null when fresh.
  /// Always names the age, e.g.:
  /// "No signal — hazards shown were last updated 4 minutes ago."
  String? staleBannerText(DateTime now) {
    if (!isStale(now)) return null;
    final age = oldestFeedAge(now);
    return 'No signal — hazards shown were last updated ${staleAgeText(age)}.';
  }
}

/// Top-bar pending report count label, e.g. "1 report waiting to send".
String pendingReportsLabel(int count) =>
    '$count ${count == 1 ? 'report' : 'reports'} waiting to send';

/// Tracks locally queued hazard reports that have not yet been confirmed by
/// the Firestore server.
class PendingReportTracker {
  final Map<String, DateTime> _pending = {};

  /// Marks [hazardId] as queued locally at [queuedAt] (idempotent: preserves
  /// original queue timestamp if already tracked).
  void markPending(String hazardId, DateTime queuedAt) {
    _pending.putIfAbsent(hazardId, () => queuedAt);
  }

  /// Clears the pending state once the server confirms the write.
  void confirmSent(String hazardId) {
    _pending.remove(hazardId);
  }

  bool isPending(String hazardId) => _pending.containsKey(hazardId);

  int get count => _pending.length;

  bool get hasPending => _pending.isNotEmpty;

  /// Top-bar text when anything is pending, or null when nothing is pending.
  String? get topBarLabel => _pending.isEmpty ? null : pendingReportsLabel(_pending.length);

  /// Pending report IDs that have remained unsent for at least 5 minutes.
  List<String> overdueIds(DateTime now) => [
    for (final entry in _pending.entries)
      if (now.difference(entry.value) >= pendingReportWarnAge) entry.key,
  ];

  /// Plain warning text when one or more reports are still unsent after 5 minutes.
  String? overdueWarningText(DateTime now) {
    final overdue = overdueIds(now);
    if (overdue.isEmpty) return null;
    final n = overdue.length;
    return '$n ${n == 1 ? 'report has' : 'reports have'} not been sent after 5 minutes — '
        'trains behind have NOT been warned.';
  }
}

/// A report whose retraction the server refused. Kept until the driver taps
/// the banner away.
class RefusedRetract {
  final String hazardId;
  final String objectType;
  final DateTime? reportedAt;
  const RefusedRetract(this.hazardId, this.objectType, this.reportedAt);
}

/// Retractions this phone has sent that the server has not yet accepted, and
/// the ones it refused.
///
/// A retract made offline is queued, and the driver is told so. When signal
/// returns the server can still refuse it: the 5-minute window has closed, or
/// another driver confirmed the report in the meantime. Firestore then puts
/// the report back without a word. That is the safe outcome, but the driver
/// was told the report was going, so silence would leave them believing a
/// warning is gone that every other phone still shows.
///
/// While the app keeps running, the write's own future reports the refusal.
/// After a restart that future is gone, so this state is saved on the phone
/// ([encode]/[restore]) and a refusal is recognised instead by the report
/// coming back: active, confirmed by the server, no local write pending.
class PendingRetractTracker {
  final Map<String, DateTime> _sent = {}; // hazard id -> when the retract was sent
  final Set<String> _fromEarlierRun = {}; // restored: no write future to listen to
  final Map<String, RefusedRetract> _refused = {};

  /// Records a retract just sent in this run.
  void sent(String hazardId, DateTime at) {
    _sent[hazardId] = at;
    _fromEarlierRun.remove(hazardId);
  }

  /// The server accepted the retract.
  void accepted(String hazardId) {
    _sent.remove(hazardId);
    _fromEarlierRun.remove(hazardId);
  }

  /// The server refused the retract; the report is live again.
  void refused(RefusedRetract r) {
    _sent.remove(r.hazardId);
    _fromEarlierRun.remove(r.hazardId);
    _refused[r.hazardId] = r;
  }

  /// The driver tapped the banner.
  void dismiss(String hazardId) {
    _refused.remove(hazardId);
    _liveTime.remove(hazardId);
  }

  /// Latest report time seen from the server per refused report. "Still
  /// there" refreshes a report's time, so expiry runs from here, not from
  /// when it was first reported. Not persisted: the watcher refills it.
  final Map<String, DateTime> _liveTime = {};

  /// The banner says the report "is still showing to other drivers". This
  /// withdraws it the moment that stops being true - the report was cleared,
  /// retracted or deleted, or has expired off every map - so it never goes on
  /// asserting a state of the line that has since changed. Feed it only
  /// server data with no local write pending. Returns true if a banner went.
  bool withdrawIfGone(
    String hazardId, {
    required bool exists,
    String? status,
    DateTime? time,
    required DateTime now,
  }) {
    if (!_refused.containsKey(hazardId)) return false;
    if (exists && time != null) _liveTime[hazardId] = time;
    final gone = !exists || (status ?? 'active') != 'active';
    if (gone) {
      _refused.remove(hazardId);
      _liveTime.remove(hazardId);
      return true;
    }
    return withdrawExpired(now) > 0;
  }

  /// Withdraws banners whose report has aged past [hazardMaxAge]: other
  /// phones stop showing it then, so the banner's claim is no longer true.
  /// Returns how many went.
  int withdrawExpired(DateTime now) {
    final expired = [
      for (final r in _refused.values)
        if ((_liveTime[r.hazardId] ?? r.reportedAt) case final t?
            when now.difference(t) > hazardMaxAge)
          r.hazardId,
    ];
    for (final id in expired) {
      _refused.remove(id);
      _liveTime.remove(id);
    }
    return expired.length;
  }

  bool isSent(String hazardId) => _sent.containsKey(hazardId);

  List<RefusedRetract> get refusedList => _refused.values.toList();

  /// True if a report seen in the hazard feed shows that a retract sent in an
  /// earlier run was refused. Only server-confirmed data with no local write
  /// pending counts: while the retract is still queued the report is hidden
  /// from the feed by the local copy, so it can only reappear once the server
  /// has said no. Retracts from this run are left to their write future, which
  /// is exact; this check could race a snapshot already in flight.
  bool refusedOnReload(String hazardId, {required bool fromServer, required bool hasPendingWrites}) =>
      _fromEarlierRun.contains(hazardId) && fromServer && !hasPendingWrites;

  /// Forgets retracts old enough that the report has expired off every map
  /// anyway ([hazardMaxAge]); an accepted retract from an earlier run is never
  /// otherwise heard of again. Refused entries stay until dismissed.
  void prune(DateTime now) =>
      _sent.removeWhere((id, at) => now.difference(at) > hazardMaxAge);

  Map<String, dynamic> encode() => {
    'sent': {for (final e in _sent.entries) e.key: e.value.millisecondsSinceEpoch},
    'refused': {
      for (final r in _refused.values)
        r.hazardId: {'type': r.objectType, 'at': r.reportedAt?.millisecondsSinceEpoch},
    },
  };

  /// Loads state saved by [encode]. Every sent entry becomes one from an
  /// earlier run. Malformed data is ignored rather than thrown.
  void restore(Map<String, dynamic> data) {
    final sent = data['sent'];
    if (sent is Map) {
      for (final e in sent.entries) {
        if (e.key is String && e.value is int) {
          _sent[e.key as String] = DateTime.fromMillisecondsSinceEpoch(e.value as int);
          _fromEarlierRun.add(e.key as String);
        }
      }
    }
    final refused = data['refused'];
    if (refused is Map) {
      for (final e in refused.entries) {
        final v = e.value;
        if (e.key is String && v is Map) {
          final at = v['at'];
          _refused[e.key as String] = RefusedRetract(
            e.key as String,
            v['type'] is String ? v['type'] as String : 'unknown',
            at is int ? DateTime.fromMillisecondsSinceEpoch(at) : null,
          );
        }
      }
    }
  }
}
