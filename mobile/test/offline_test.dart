// Offline visibility & Firestore write-quota tests: upload gating (> 10 m or
// 30 s heartbeat), 59 s vs 61 s stale feed banner, "Cannot check — no signal"
// status card rule, and pending report badge / 5-minute unsent warning.
// Pure Dart, runs offline with `flutter test`.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:railguard_app/line_status.dart';
import 'package:railguard_app/offline.dart';
import 'package:railguard_app/warning.dart';

final _t0 = DateTime.utc(2026, 11, 18, 12, 0, 0);

// Reference coordinate on route r7
const _lat0 = 6.95653;
const _lon0 = 80.65955;

/// Shifts latitude north by [metres] (1 deg lat ≈ 111,195 m).
double _latPlusM(double lat, double metres) => lat + (metres / 111195.0);

void main() {
  group('PositionUploadGate — quota discipline (Step 6 Part 1)', () {
    test('upload is skipped when moved under 10 m and 30 s have not passed', () {
      final gate = PositionUploadGate();

      // First fix always uploads
      expect(gate.tryUpload(lat: _lat0, lon: _lon0, now: _t0, fixAt: _t0, gpsOk: true, offline: false), isTrue);

      // Moved 5 m after 5 s -> skipped
      expect(
        gate.tryUpload(
          lat: _latPlusM(_lat0, 5.0),
          lon: _lon0,
          now: _t0.add(const Duration(seconds: 5)),
          fixAt: _t0.add(const Duration(seconds: 5)),
          gpsOk: true,
          offline: false,
        ),
        isFalse,
      );

      // Moved 9.5 m after 29 s -> still skipped
      expect(
        gate.tryUpload(
          lat: _latPlusM(_lat0, 9.5),
          lon: _lon0,
          now: _t0.add(const Duration(seconds: 29)),
          fixAt: _t0.add(const Duration(seconds: 29)),
          gpsOk: true,
          offline: false,
        ),
        isFalse,
      );

      expect(gate.uploadCount, equals(1));
    });

    test('upload fires at 30 s regardless of movement', () {
      final gate = PositionUploadGate();
      expect(gate.tryUpload(lat: _lat0, lon: _lon0, now: _t0, fixAt: _t0, gpsOk: true, offline: false), isTrue);

      // Standing completely still: skipped at 25 s, fires at 30 s
      expect(
        gate.tryUpload(lat: _lat0, lon: _lon0, now: _t0.add(const Duration(seconds: 25)), fixAt: _t0.add(const Duration(seconds: 25)), gpsOk: true, offline: false),
        isFalse,
      );
      expect(
        gate.tryUpload(lat: _lat0, lon: _lon0, now: _t0.add(const Duration(seconds: 30)), fixAt: _t0.add(const Duration(seconds: 30)), gpsOk: true, offline: false),
        isTrue,
      );
      expect(gate.uploadCount, equals(2));
    });

    test('upload fires immediately past 10 m', () {
      final gate = PositionUploadGate();
      expect(gate.tryUpload(lat: _lat0, lon: _lon0, now: _t0, fixAt: _t0, gpsOk: true, offline: false), isTrue);

      // Only 2 s later, moved 12 m (> 10 m) -> fires immediately
      final latMoved = _latPlusM(_lat0, 12.0);
      expect(distanceM(_lat0, _lon0, latMoved, _lon0), greaterThan(10.0));
      expect(
        gate.tryUpload(
          lat: latMoved,
          lon: _lon0,
          now: _t0.add(const Duration(seconds: 2)),
          fixAt: _t0.add(const Duration(seconds: 2)),
          gpsOk: true,
          offline: false,
        ),
        isTrue,
      );
      expect(gate.uploadCount, equals(2));
    });

    test('measured hourly write rate: standing = 120/hr, moving (5 s cadence) = 720/hr', () {
      // Simulate 1 full hour of 5-second timer ticks (720 ticks: t = 0..3595 s)
      final standingGate = PositionUploadGate();
      final movingGate = PositionUploadGate();

      var curLat = _lat0;
      for (var sec = 0; sec < 3600; sec += 5) {
        final now = _t0.add(Duration(seconds: sec));
        // Standing train: tiny 1 m GPS jitter
        final jitterLat = _latPlusM(_lat0, (sec % 10 == 0) ? 0.5 : -0.5);
        standingGate.tryUpload(lat: jitterLat, lon: _lon0, now: now, fixAt: now, gpsOk: true, offline: false);

        // Moving train (~50 km/h ≈ 13.9 m/s -> ~69.5 m every 5 s)
        curLat = _latPlusM(curLat, 69.5);
        movingGate.tryUpload(lat: curLat, lon: _lon0, now: now, fixAt: now, gpsOk: true, offline: false);
      }

      expect(standingGate.uploadCount, equals(120));
      expect(movingGate.uploadCount, equals(720));
    });
  });

  group('FeedFreshnessTracker — stale banner & status card (Step 6 Part 2)', () {
    test('feed stale by 59 s shows no banner; 61 s shows banner with correct age text', () {
      final tracker = FeedFreshnessTracker(startedAt: _t0);
      tracker.recordHazardServerUpdate(_t0);
      tracker.recordTrainServerUpdate(_t0);

      // 59 s -> fresh, no banner
      final t59 = _t0.add(const Duration(seconds: 59));
      expect(tracker.isStale(t59), isFalse);
      expect(tracker.staleBannerText(t59), isNull);

      // 60 s -> boundary, not yet strictly > 60 s
      final t60 = _t0.add(const Duration(seconds: 60));
      expect(tracker.isStale(t60), isFalse);
      expect(tracker.staleBannerText(t60), isNull);

      // 61 s -> stale, shows banner naming the age
      final t61 = _t0.add(const Duration(seconds: 61));
      expect(tracker.isStale(t61), isTrue);
      expect(
        tracker.staleBannerText(t61),
        equals('No signal — hazards shown were last updated 1 minute ago.'),
      );

      // 4 minutes -> names "4 minutes ago"
      final t4m = _t0.add(const Duration(minutes: 4, seconds: 10));
      expect(
        tracker.staleBannerText(t4m),
        equals('No signal — hazards shown were last updated 4 minutes ago.'),
      );

      // Even if train feed updates, hazard feed still 4 min old keeps banner up
      tracker.recordTrainServerUpdate(t4m);
      expect(tracker.isStale(t4m), isTrue);
      expect(
        tracker.staleBannerText(t4m),
        equals('No signal — hazards shown were last updated 4 minutes ago.'),
      );

      // Once hazard feed also gets a server update, banner clears
      tracker.recordHazardServerUpdate(t4m);
      expect(tracker.isStale(t4m), isFalse);
      expect(tracker.staleBannerText(t4m), isNull);
    });

    test('oldestFeedAt is the staler of the two feeds', () {
      final tracker = FeedFreshnessTracker(startedAt: _t0);
      expect(tracker.oldestFeedAt, _t0);
      tracker.recordHazardServerUpdate(_t0.add(const Duration(minutes: 4)));
      expect(tracker.oldestFeedAt, _t0);
      tracker.recordTrainServerUpdate(_t0.add(const Duration(minutes: 3)));
      expect(tracker.oldestFeedAt, _t0.add(const Duration(minutes: 3)));
    });
    // What a stale feed does to the status card: test/status_card_test.dart.
  });

  group('PendingReportTracker — unsent reports & 5-min warning (Step 6 Part 3)', () {
    test('pending report carries badge and top-bar count, and loses both on confirmation', () {
      final pending = PendingReportTracker();
      expect(pending.hasPending, isFalse);
      expect(pending.topBarLabel, isNull);

      // Report created offline -> marked pending
      pending.markPending('h-offline-1', _t0);
      expect(pending.isPending('h-offline-1'), isTrue);
      expect(pending.count, equals(1));
      expect(pending.topBarLabel, equals('1 report waiting to send'));

      final pendingHazard = Hazard(
        id: 'h-offline-1',
        latitude: _lat0,
        longitude: _lon0,
        objectType: 'obstruction',
        severity: 'blocked',
        reportedBy: 'driver',
        unitId: 'unit-01',
        time: _t0,
        pendingSend: pending.isPending('h-offline-1'),
      );
      expect(pendingHazard.pendingSend, isTrue);

      // Server confirms write -> badge and top-bar count clear
      pending.confirmSent('h-offline-1');
      expect(pending.isPending('h-offline-1'), isFalse);
      expect(pending.count, equals(0));
      expect(pending.topBarLabel, isNull);

      final confirmedHazard = pendingHazard.copyWith(
        pendingSend: pending.isPending('h-offline-1'),
      );
      expect(confirmedHazard.pendingSend, isFalse);
    });

    test('report still unsent after 5 minutes triggers plain warning to driver', () {
      final pending = PendingReportTracker();
      pending.markPending('h-offline-1', _t0);

      // At 4 min 59 s -> no overdue warning yet
      expect(
        pending.overdueWarningText(_t0.add(const Duration(minutes: 4, seconds: 59))),
        isNull,
      );

      // At 5 min -> plain warning telling driver trains behind have NOT been warned
      final warn = pending.overdueWarningText(_t0.add(const Duration(minutes: 5)));
      expect(warn, isNotNull);
      expect(warn, contains('5 minutes'));
      expect(warn, contains('NOT been warned'));

      // Confirming clears the overdue warning
      pending.confirmSent('h-offline-1');
      expect(pending.overdueWarningText(_t0.add(const Duration(minutes: 6))), isNull);
    });
  });

  // A refused retract must never go silent: the driver was told the report
  // was going, so they must be told when it comes back.
  group('PendingRetractTracker: a refused retract stays visible', () {
    test('in-run refusal raises a banner entry; accepted retract leaves none', () {
      final t = PendingRetractTracker()
        ..sent('h-1', _t0)
        ..sent('h-2', _t0);
      t.accepted('h-1');
      t.refused(RefusedRetract('h-2', 'animal', _t0));
      expect(t.isSent('h-1'), isFalse);
      expect(t.isSent('h-2'), isFalse);
      expect(t.refusedList.map((r) => r.hazardId), ['h-2']);
    });

    test('housekeeping (prune) never drops a banner entry; dismiss does', () {
      final t = PendingRetractTracker()..refused(RefusedRetract('h-1', 'animal', _t0));
      t.prune(_t0.add(const Duration(hours: 5)));
      expect(t.refusedList, hasLength(1));
      t.dismiss('h-1');
      expect(t.refusedList, isEmpty);
    });

    test('retract from this run is never judged from the feed (its future is exact)', () {
      final t = PendingRetractTracker()..sent('h-1', _t0);
      expect(t.refusedOnReload('h-1', fromServer: true, hasPendingWrites: false), isFalse);
    });

    test('after a restart: report back in a server snapshot means refused', () {
      final before = PendingRetractTracker()..sent('h-1', _t0);
      final after = PendingRetractTracker()..restore(before.encode());
      expect(after.isSent('h-1'), isTrue);
      expect(after.refusedOnReload('h-1', fromServer: true, hasPendingWrites: false), isTrue);
    });

    test('after a restart: cached data or a pending local write proves nothing', () {
      final t = PendingRetractTracker()..restore((PendingRetractTracker()..sent('h-1', _t0)).encode());
      expect(t.refusedOnReload('h-1', fromServer: false, hasPendingWrites: false), isFalse);
      expect(t.refusedOnReload('h-1', fromServer: true, hasPendingWrites: true), isFalse);
      expect(t.refusedOnReload('h-other', fromServer: true, hasPendingWrites: false), isFalse);
    });

    test('refused banners survive a restart', () {
      final before = PendingRetractTracker()..refused(RefusedRetract('h-1', 'person', _t0));
      final after = PendingRetractTracker()..restore(before.encode());
      final r = after.refusedList.single;
      expect(r.hazardId, 'h-1');
      expect(r.objectType, 'person');
      expect(r.reportedAt, _t0.toLocal());
    });

    test('unanswered retracts are forgotten once the report would have expired anyway', () {
      final t = PendingRetractTracker()..sent('h-1', _t0);
      t.prune(_t0.add(hazardMaxAge));
      expect(t.isSent('h-1'), isTrue);
      t.prune(_t0.add(hazardMaxAge + const Duration(seconds: 1)));
      expect(t.isSent('h-1'), isFalse);
    });

    // RT-24: the banner says the report "is still showing to other drivers".
    // It must go by itself the moment that stops being true.
    group('RT-24 the banner withdraws itself', () {
      PendingRetractTracker refusedAt(DateTime t) =>
          PendingRetractTracker()..refused(RefusedRetract('h-1', 'animal', t));

      test('still active on the server: the banner stays', () {
        final t = refusedAt(_t0);
        final went = t.withdrawIfGone('h-1',
            exists: true, status: 'active', time: _t0, now: _t0.add(const Duration(minutes: 6)));
        expect(went, isFalse);
        expect(t.refusedList, hasLength(1));
      });

      test('another driver cleared it: the banner goes', () {
        final t = refusedAt(_t0);
        expect(t.withdrawIfGone('h-1', exists: true, status: 'cleared', time: _t0, now: _t0), isTrue);
        expect(t.refusedList, isEmpty);
      });

      test('retracted after all, or deleted: the banner goes', () {
        final a = refusedAt(_t0);
        expect(a.withdrawIfGone('h-1', exists: true, status: 'retracted', now: _t0), isTrue);
        final b = refusedAt(_t0);
        expect(b.withdrawIfGone('h-1', exists: false, now: _t0), isTrue);
        expect(a.refusedList, isEmpty);
        expect(b.refusedList, isEmpty);
      });

      test('expired off every map: the banner goes', () {
        final t = refusedAt(_t0);
        expect(t.withdrawExpired(_t0.add(hazardMaxAge)), 0);
        expect(t.withdrawExpired(_t0.add(hazardMaxAge + const Duration(seconds: 1))), 1);
        expect(t.refusedList, isEmpty);
      });

      test('"Still there" refreshed it: expiry runs from the refreshed time', () {
        final t = refusedAt(_t0);
        final refreshed = _t0.add(const Duration(minutes: 20));
        t.withdrawIfGone('h-1', exists: true, status: 'active', time: refreshed, now: refreshed);
        expect(t.withdrawExpired(_t0.add(hazardMaxAge + const Duration(minutes: 1))), 0);
        expect(t.refusedList, hasLength(1));
        expect(t.withdrawExpired(refreshed.add(hazardMaxAge + const Duration(seconds: 1))), 1);
      });

      test('a withdrawn banner does not come back after a restart', () {
        final t = refusedAt(_t0)..withdrawIfGone('h-1', exists: true, status: 'cleared', now: _t0);
        final after = PendingRetractTracker()..restore(t.encode());
        expect(after.refusedList, isEmpty);
      });

      test('news about a report with no banner changes nothing', () {
        final t = refusedAt(_t0);
        expect(t.withdrawIfGone('h-other', exists: false, now: _t0), isFalse);
        expect(t.refusedList, hasLength(1));
      });
    });

    test('malformed saved data is ignored, not thrown', () {
      final t = PendingRetractTracker()
        ..restore({'sent': 'nonsense', 'refused': {'h-1': 3}})
        ..restore({'sent': {'h-2': 'x'}});
      expect(t.isSent('h-2'), isFalse);
      expect(t.refusedList, isEmpty);
    });
  });

  group('PositionUploadGate — a lost fix is never uploaded', () {
    const sec = Duration(seconds: 1);

    test('GPS lost: the last fix, offered every 5 s for 10 minutes, stops going at 45 s', () {
      final gate = PositionUploadGate();
      final sentAtAge = <Duration>[];
      for (var s = 0; s <= 600; s += 5) {
        final now = _t0.add(Duration(seconds: s));
        // The fix never changes: GPS is gone, the app still holds the last one.
        if (gate.tryUpload(lat: _lat0, lon: _lon0, now: now, fixAt: _t0, gpsOk: true, offline: false)) {
          sentAtAge.add(now.difference(_t0));
        }
      }
      expect(sentAtAge.where((a) => a > positionLostAfter), isEmpty,
          reason: 'uploaded a position older than $positionLostAfter');
      expect(sentAtAge, [Duration.zero, const Duration(seconds: 30)]); // first fix, one heartbeat
    });

    test('the boundary is line_status.dart\'s: 45 s goes, 46 s does not', () {
      PositionUploadGate fresh() => PositionUploadGate();
      final now = _t0.add(const Duration(minutes: 5));
      expect(
          fresh().tryUpload(
              lat: _lat0, lon: _lon0, now: now, fixAt: now.subtract(positionLostAfter), gpsOk: true, offline: false),
          isTrue);
      expect(
          fresh().tryUpload(
              lat: _lat0, lon: _lon0, now: now, fixAt: now.subtract(positionLostAfter + sec), gpsOk: true, offline: false),
          isFalse);
    });

    test('a known GPS problem, or no fix time, sends nothing however fresh', () {
      expect(PositionUploadGate().tryUpload(lat: _lat0, lon: _lon0, now: _t0, fixAt: _t0, gpsOk: false, offline: false),
          isFalse);
      expect(PositionUploadGate().tryUpload(lat: _lat0, lon: _lon0, now: _t0, fixAt: null, gpsOk: true, offline: false),
          isFalse);
    });

    test('a refused upload is not recorded: the first good fix after it goes at once', () {
      final gate = PositionUploadGate();
      expect(gate.tryUpload(lat: _lat0, lon: _lon0, now: _t0, fixAt: _t0, gpsOk: true, offline: false), isTrue);
      final t31 = _t0.add(const Duration(seconds: 31)), t32 = t31.add(sec);
      expect(gate.tryUpload(lat: _lat0, lon: _lon0, now: t31, fixAt: _t0, gpsOk: false, offline: false), isFalse);
      expect(gate.tryUpload(lat: _lat0, lon: _lon0, now: t32, fixAt: t32, gpsOk: true, offline: false), isTrue);
      expect(gate.uploadCount, 2);
    });

    test('the app hands the gate the fix\'s own time and its GPS state', () {
      final src = File('lib/main.dart').readAsStringSync();
      final call = RegExp(r'_uploadGate\.tryUpload\(([^;]*?)\)\)').firstMatch(src)?.group(1);
      expect(call, isNotNull);
      expect(call, allOf(contains('fixAt: pos.timestamp'), contains('gpsOk: _gpsOk')));
    });
  });

  group('fix_age_ms: how old the fix was when sent', () {
    test('a duration on one clock, never negative', () {
      final now = _t0.add(const Duration(seconds: 40));
      expect(fixAgeMs(now: now, fixAt: _t0), 40000);
      expect(fixAgeMs(now: _t0, fixAt: now), 0); // fix stamped ahead of the phone clock
    });

    test('it is right on a phone whose clock is hours out', () {
      final wrong = _t0.add(const Duration(hours: 5)); // same 40 s, both shifted
      expect(fixAgeMs(now: wrong.add(const Duration(seconds: 40)), fixAt: wrong), 40000);
    });

    test('the app sends it, from the fix\'s own time, next to the server timestamp', () {
      final src = File('lib/main.dart').readAsStringSync();
      expect(src, contains("'fix_age_ms': fixAgeMs(now: now, fixAt: pos.timestamp),"));
      expect(src, contains("'timestamp': FieldValue.serverTimestamp(),"));
    });
  });

  group('PositionUploadGate — positions are never queued offline', () {
    test('offline: nothing goes, however fresh the fix, for as long as it lasts', () {
      final gate = PositionUploadGate();
      var sent = 0;
      for (var s = 0; s <= 600; s += 5) {
        final now = _t0.add(Duration(seconds: s));
        if (gate.tryUpload(lat: _lat0, lon: _lon0, now: now, fixAt: now, gpsOk: true, offline: true)) {
          sent++;
        }
      }
      expect(sent, 0);
      expect(gate.uploadCount, 0);
    });

    test('back online, the first fix goes at once: the refusals were not recorded', () {
      final gate = PositionUploadGate();
      expect(gate.tryUpload(lat: _lat0, lon: _lon0, now: _t0, fixAt: _t0, gpsOk: true, offline: false), isTrue);
      final t31 = _t0.add(const Duration(seconds: 31)), t32 = t31.add(const Duration(seconds: 1));
      expect(gate.tryUpload(lat: _lat0, lon: _lon0, now: t31, fixAt: t31, gpsOk: true, offline: true), isFalse);
      expect(gate.tryUpload(lat: _lat0, lon: _lon0, now: t32, fixAt: t32, gpsOk: true, offline: false), isTrue);
      expect(gate.uploadCount, 2);
    });

    test('offline is the app\'s "No signal" rule: more than 60 s without the server', () {
      final f = FeedFreshnessTracker(startedAt: _t0)
        ..recordHazardServerUpdate(_t0)
        ..recordTrainServerUpdate(_t0);
      expect(f.isStale(_t0.add(const Duration(seconds: 60))), isFalse);
      expect(f.isStale(_t0.add(const Duration(seconds: 61))), isTrue);
    });

    test('the app passes that rule to the gate', () {
      final src = File('lib/main.dart').readAsStringSync();
      final call = RegExp(r'_uploadGate\.tryUpload\(([^;]*?)\)\)').firstMatch(src)?.group(1);
      expect(call, contains('offline: _freshness.isStale(now)'));
    });

    test('hazard reports still queue: _report writes whatever the signal', () {
      final src = File('lib/main.dart').readAsStringSync().replaceAll('\r\n', '\n');
      final start = src.indexOf('Future<void> _report(');
      final body = src.substring(start, src.indexOf('\n  }\n', start));
      expect(body, contains('docRef.set('));
      expect(body, isNot(contains('isStale')));
    });
  });
}
