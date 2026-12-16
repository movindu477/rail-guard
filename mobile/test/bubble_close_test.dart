// The bubble's ✕: it asks first, and then the bubble and the app go together
// or not at all.

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:railguard_app/bubble.dart';
import 'package:railguard_app/bubble_close.dart';

final _now = DateTime(2026, 12, 13, 10);

BubbleData _data({
  String? level,
  String what = 'obstruction',
  double distanceM = 120,
  int? fixAge = 11,
  int? pushAge = 1,
  int feedAge = 0,
  int queued = 0,
  bool night = false,
  String train = '10005 DOWN',
}) =>
    BubbleData(
      trainLabel: train,
      level: level,
      what: level == null ? null : what,
      distanceM: level == null ? null : distanceM,
      gpsOk: true,
      lat: 6.9292,
      lon: 79.8656,
      fixAt: fixAge == null ? null : _now.subtract(Duration(seconds: fixAge)),
      feedAt: _now.subtract(Duration(seconds: feedAge)),
      at: pushAge == null ? null : _now.subtract(Duration(seconds: pushAge)),
      queued: queued,
      night: night,
    );

/// The card at the real window's size, wired to a closer as BubbleApp does it.
Widget _bubble(BubbleCloser closer, {BubbleData? data, VoidCallback? onTap, double dpr = 2.75}) {
  final (w, h) = bubbleSizePx(dpr);
  return MaterialApp(
    theme: ThemeData(fontFamily: 'Poppins'),
    home: Material(
      child: Center(
        child: SizedBox(
          width: w / dpr,
          height: h / dpr,
          child: ListenableBuilder(
            listenable: closer,
            builder: (_, _) => BubbleCard(
              data: data ?? _data(),
              now: _now,
              onTap: onTap,
              close: closer.phase,
              onAskClose: closer.ask,
              onCancelClose: closer.cancel,
              onConfirmClose: closer.confirm,
            ),
          ),
        ),
      ),
    ),
  );
}

final _x = find.byKey(const ValueKey('bubble-close'));

void main() {
  setUpAll(() async {
    // Real letter widths: the fit checks mean nothing in the test font.
    final fonts = FontLoader('Poppins');
    for (final f in Directory('assets').listSync(recursive: true).whereType<File>()) {
      if (f.path.contains('Poppins') && f.path.endsWith('.ttf')) {
        fonts.addFont(f.readAsBytes().then((b) => ByteData.sublistView(b)));
      }
    }
    await fonts.load();
  });

  group('the decision', () {
    testWidgets('✕ only asks; Cancel goes back; nothing is stopped', (tester) async {
      var stops = 0;
      final c = BubbleCloser(stop: () async => ++stops > 0);
      c.ask();
      expect(c.phase, ClosePhase.asking);
      c.cancel();
      expect(c.phase, ClosePhase.idle);
      expect(stops, 0);
      c.dispose();
    });

    testWidgets('confirm without the question does nothing', (tester) async {
      var stops = 0;
      final c = BubbleCloser(stop: () async => ++stops > 0);
      await c.confirm();
      expect((c.phase, stops), (ClosePhase.idle, 0));
      c.dispose();
    });

    testWidgets('confirm asks Android once, however often it is pressed', (tester) async {
      var stops = 0;
      final reply = Completer<bool>();
      final c = BubbleCloser(stop: () {
        stops++;
        return reply.future;
      });
      c.ask();
      unawaited(c.confirm());
      unawaited(c.confirm());
      c.ask();
      c.cancel(); // too late: it is already stopping
      expect((c.phase, stops), (ClosePhase.closing, 1));
      reply.complete(true);
      await tester.pump(closeLimit);
      c.dispose();
      await tester.pump(closeLimit);
    });

    testWidgets('an unanswered question goes away and stops nothing', (tester) async {
      var stops = 0;
      final c = BubbleCloser(stop: () async => ++stops > 0);
      c.ask();
      await tester.pump(closeQuestionTimeout - const Duration(seconds: 1));
      expect(c.phase, ClosePhase.asking);
      await tester.pump(const Duration(seconds: 1));
      expect((c.phase, stops), (ClosePhase.idle, 0));
      c.dispose();
    });

    testWidgets('a new or worse warning takes the question off the screen', (tester) async {
      final c = BubbleCloser(stop: () async => true);
      for (final (from, to, stays) in [
        (null, 'CAUTION', false),
        (null, 'BRAKE NOW', false),
        ('CAUTION', 'BRAKE NOW', false),
        (null, 'INFO', true),
        (null, null, true),
        ('BRAKE NOW', 'BRAKE NOW', true),
        ('BRAKE NOW', 'CAUTION', true),
      ]) {
        c.warningLevel(from);
        c.ask();
        c.warningLevel(to);
        expect(c.phase, stays ? ClosePhase.asking : ClosePhase.idle, reason: '$from -> $to');
        c.cancel();
        c.warningLevel(null);
      }
      c.dispose();
    });
  });

  group('both or neither', () {
    for (final (name, stop) in <(String, Future<bool> Function())>[
      ('Android refuses', () async => false),
      ('Android reports an error', () async => throw PlatformException(code: 'NOT_CLOSED')),
      ('nobody is listening', () async => throw MissingPluginException()),
      ('Android never answers', () => Completer<bool>().future),
    ]) {
      testWidgets('$name: the bubble stays and says the app is running', (tester) async {
        final c = BubbleCloser(stop: stop);
        await tester.pumpWidget(_bubble(c));
        await tester.tap(_x);
        await tester.pump();
        await tester.tap(find.text('Close'));
        await tester.pump(closeLimit);
        await tester.pump();
        expect(find.byType(BubbleCard), findsOneWidget);
        expect(find.text(closeFailedText), findsOneWidget);
        await tester.tap(find.text('OK'));
        await tester.pump();
        expect(find.text('CLEAR'), findsOneWidget);
        expect(_x, findsOneWidget, reason: 'the driver can try again');
        c.dispose();
      });
    }

    testWidgets('accepted but still alive: that is a failure too', (tester) async {
      final c = BubbleCloser(stop: () async => true);
      c.ask();
      unawaited(c.confirm());
      await tester.pump();
      expect(c.phase, ClosePhase.closing);
      await tester.pump(closeLimit);
      expect(c.phase, ClosePhase.failed);
      c.dispose();
    });

    testWidgets('one call on the method channel, and the overlay is never closed from here',
        (tester) async {
      final messenger = tester.binding.defaultBinaryMessenger;
      final calls = <MethodCall>[];
      final overlay = <MethodCall>[];
      messenger.setMockMethodCallHandler(appControlChannel, (call) async {
        calls.add(call);
        return true;
      });
      const overlayChannels = [
        MethodChannel('x-slayer/overlay_channel'),
        MethodChannel('x-slayer/overlay'),
      ];
      for (final ch in overlayChannels) {
        messenger.setMockMethodCallHandler(ch, (call) async {
          overlay.add(call);
          return null;
        });
      }
      addTearDown(() {
        for (final ch in [appControlChannel, ...overlayChannels]) {
          messenger.setMockMethodCallHandler(ch, null);
        }
      });
      final c = BubbleCloser();
      c.ask();
      unawaited(c.confirm());
      await tester.pump(closeLimit * 2);
      expect(calls.map((m) => (m.method, m.arguments)), [('closeApp', null)]);
      expect(overlay, isEmpty);
      c.dispose();
    });

    test('Android answers the same channel and method, on the bubble\'s engine', () {
      final kt = File('android/app/src/main/kotlin/com/example/railguard_app/AppCloser.kt')
          .readAsStringSync();
      expect(kt, contains('"${appControlChannel.name}"'));
      expect(kt, contains('call.method == "closeApp"'));
      expect(kt, contains('"myCachedEngine"'));
      // Stored state is left alone: sign-in and duty persist.
      expect(kt, isNot(matches(RegExp(r'SharedPreferences|signOut|clearApplicationUserData'))));
    });
  });

  group('on the card', () {
    testWidgets('the ✕ does not open the app, and the rest does not close it', (tester) async {
      var opened = 0, stops = 0;
      final c = BubbleCloser(stop: () async => ++stops > 0);
      await tester.pumpWidget(_bubble(c, onTap: () => opened++));
      final box = tester.getRect(_x);
      final card = tester.getRect(find.byType(BubbleCard));
      expect(box.width, greaterThanOrEqualTo(44));
      expect(box.height, greaterThanOrEqualTo(44));
      expect(card.right - box.right, lessThan(3));
      expect(box.top - card.top, lessThan(3));

      // All of its corner asks, never opens.
      for (final at in [box.center, box.bottomLeft + const Offset(1, -1)]) {
        await tester.tapAt(at);
        await tester.pump();
        expect((c.phase, opened), (ClosePhase.asking, 0));
        c.cancel();
        await tester.pump();
      }
      // Just outside it, and everywhere else, opens.
      for (final at in [
        box.bottomLeft + const Offset(-2, 2),
        card.center,
        card.bottomLeft + const Offset(30, -12),
      ]) {
        final before = opened;
        await tester.tapAt(at);
        await tester.pump();
        expect((c.phase, opened), (ClosePhase.idle, before + 1));
      }
      expect(stops, 0);
      c.dispose();
    });

    testWidgets('the question is the agreed wording, and a near miss on it does nothing',
        (tester) async {
      var opened = 0;
      final c = BubbleCloser(stop: () async => true);
      await tester.pumpWidget(_bubble(c, onTap: () => opened++));
      await tester.tap(_x);
      await tester.pump();
      expect('$closeQuestion $closeConsequence',
          'Close RailGuard? You will stop receiving warnings, and other drivers will stop '
          'seeing this train.');
      expect(find.text(closeQuestion), findsOneWidget);
      expect(find.text(closeConsequence), findsOneWidget);
      expect(find.text('CLEAR'), findsOneWidget, reason: 'the status stays in view');
      await tester.tap(find.text(closeConsequence));
      await tester.pump();
      expect((c.phase, opened), (ClosePhase.asking, 0));
      await tester.tap(find.text('Cancel'));
      await tester.pump();
      expect((c.phase, opened), (ClosePhase.idle, 0));
      c.dispose();
    });
  });

  group('at 640 wide', () {
    test('640 pixels on the screens we use, wider only where that would cut words', () {
      expect(bubbleSizePx(2.75), (640, 501)); // Pixel 5: 440 dpi
      expect(bubbleSizePx(2.625).$1, 640);
      expect(bubbleSizePx(3.5).$1, 798);
    });

    testWidgets('every word is whole, and the footer is one line, in every state',
        (tester) async {
      final c = BubbleCloser(stop: () async => false);
      for (final dpr in [2.75, 2.8125, 3.5]) {
        for (final (name, d) in [
          ('clear', _data()),
          ('old', _data(fixAge: 30, queued: 2)),
          ('lost', _data(fixAge: 52, queued: 12)),
          ('no signal', _data(feedAge: 240)),
          ('no data', _data(pushAge: 25)),
          ('waiting', _data(pushAge: null, fixAge: null, train: '')),
          ('brake', _data(level: 'BRAKE NOW', queued: 2)),
          ('caution', _data(level: 'CAUTION', distanceM: 680)),
          ('info', _data(level: 'INFO', distanceM: 2900)),
        ]) {
          for (final ask in [false, true]) {
            if (ask) c.ask();
            await tester.pumpWidget(_bubble(c, data: d, dpr: dpr));
            expect(tester.takeException(), isNull, reason: '$name at $dpr');
            for (final e in find.byType(Text).evaluate()) {
              final t = (e.widget as Text).data!;
              final r = e.findRenderObject()! as dynamic;
              expect(r.didExceedMaxLines, isFalse, reason: '"$t" cut, $name at $dpr');
              expect(r.size.height, greaterThanOrEqualTo(r.getMaxIntrinsicHeight(r.size.width) - 0.5),
                  reason: '"$t" clipped, $name at $dpr');
            }
            if (!ask && d.trainLabel.isNotEmpty) {
              expect(tester.getSize(find.text(d.trainLabel)).height, lessThan(17), reason: name);
            }
            c.cancel();
          }
        }
      }
      c.dispose();
    });

    testWidgets('a long train name is cut before the age is', (tester) async {
      final c = BubbleCloser(stop: () async => false);
      await tester.pumpWidget(_bubble(c,
          data: _data(train: 'A very long train name that cannot fit DOWN', queued: 3)));
      expect(tester.takeException(), isNull);
      final age = tester.renderObject(find.text(' · 11 s')) as dynamic;
      expect(age.didExceedMaxLines, isFalse);
      c.dispose();
    });
  });
}
