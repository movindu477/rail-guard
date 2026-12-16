import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:railguard_app/bubble.dart';
import 'package:railguard_app/ui/palette.dart';

List<BubbleRailLine> _sampleRailLines() {
  var path = 'assets/railway_line.json';
  if (!File(path).existsSync()) {
    path = 'mobile/assets/railway_line.json';
  }
  final raw = jsonDecode(File(path).readAsStringSync()) as Map<String, dynamic>;
  return [
    for (final line in raw['lines'] as List)
      if ((line as List).length >= 2)
        BubbleRailLine([
          for (final p in line) ((p[0] as num).toDouble(), (p[1] as num).toDouble()),
        ]),
  ];
}

/// The footer as the driver reads it: the last line of words on the card.
String _footer(WidgetTester tester) {
  final texts = tester.widgetList<Text>(find.byType(Text)).map((t) => t.data!).toList();
  return texts.skip(texts.length - 2).join();
}

Widget _wrapCard(BubbleCard card, {double width = 360, double height = 182}) {
  return MaterialApp(
    debugShowCheckedModeBanner: false,
    home: Scaffold(
      backgroundColor: const Color(0xFFE5E7EB),
      body: Center(
        child: SizedBox(width: width, height: height, child: card),
      ),
    ),
  );
}

void main() {
  late List<BubbleRailLine> railLines;
  final now = DateTime(2026, 12, 8, 10, 0, 30);

  setUpAll(() {
    railLines = _sampleRailLines();
  });

  group('BubbleCard redesigned white map banner', () {
    testWidgets('CLEAR state shows white background, live map, and all existing details',
        (tester) async {
      final data = BubbleData(
        trainLabel: '10005 DOWN',
        gpsOk: true,
        lat: 6.9292,
        lon: 79.8656,
        headingDeg: 105,
        speedKmh: 52,
        fixAt: now.subtract(const Duration(seconds: 2)),
        feedAt: now,
        at: now.subtract(const Duration(seconds: 1)),
      );

      await tester.pumpWidget(_wrapCard(BubbleCard(data: data, now: now, lines: railLines)));
      expect(tester.takeException(), isNull);

      // All existing CLEAR details preserved.
      expect(find.text('CLEAR'), findsOneWidget);
      expect(find.text(keepUnits('Line clear within 3 km')), findsOneWidget);
      expect(_footer(tester), '10005 DOWN · 2 s');
      expect(find.byIcon(Icons.check_circle_rounded), findsOneWidget);

      // Must NOT contain destination or turn-by-turn strings.
      expect(find.textContaining('Destination'), findsNothing);
      expect(find.textContaining('Turn right'), findsNothing);

      // White card background + mini-map enabled.
      expect(bubbleShowsMiniMap, isTrue);
      final container = tester.widget<Container>(
        find.descendant(of: find.byType(BubbleCard), matching: find.byType(Container)).first,
      );
      final deco = container.decoration! as BoxDecoration;
      expect(deco.color, Colors.white);
    });

    testWidgets('BRAKE NOW state shows hazard, distance, count, and queued reports',
        (tester) async {
      final data = BubbleData(
        trainLabel: '10005 DOWN',
        level: 'BRAKE NOW',
        what: 'person',
        distanceM: 45,
        gpsOk: true,
        lat: 6.9292,
        lon: 79.8656,
        headingDeg: 105,
        fixAt: now.subtract(const Duration(seconds: 3)),
        feedAt: now,
        at: now.subtract(const Duration(seconds: 1)),
        queued: 2,
        ahead: const [
          BubbleHazard(lat: 6.9290, lon: 79.8660, what: 'person', distanceM: 45, stop: true),
          BubbleHazard(lat: 6.9286, lon: 79.8675, what: 'vehicle', distanceM: 220, stop: false),
        ],
      );

      await tester.pumpWidget(_wrapCard(BubbleCard(data: data, now: now, lines: railLines)));
      expect(tester.takeException(), isNull);

      expect(find.text('BRAKE NOW'), findsOneWidget);
      expect(find.text(keepUnits('Person · 45 m ahead (+1 more)')), findsOneWidget);
      expect(find.text('10005 DOWN'), findsOneWidget);
      expect(find.text(' · 3 s'), findsOneWidget);
      expect(find.bySemanticsLabel('2 reports queued'), findsOneWidget);
      expect(find.byIcon(Icons.do_not_disturb_on_rounded), findsOneWidget);
    });

    testWidgets('CAUTION state shows caution icon, hazard detail, and footer', (tester) async {
      final data = BubbleData(
        trainLabel: 'unit-02',
        level: 'CAUTION',
        what: 'animal',
        distanceM: 680,
        gpsOk: true,
        lat: 6.9292,
        lon: 79.8656,
        headingDeg: 285,
        fixAt: now.subtract(const Duration(seconds: 4)),
        feedAt: now,
        at: now.subtract(const Duration(seconds: 2)),
        ahead: const [
          BubbleHazard(lat: 6.9310, lon: 79.8595, what: 'animal', distanceM: 680, stop: false),
        ],
      );

      await tester.pumpWidget(_wrapCard(BubbleCard(data: data, now: now, lines: railLines)));
      expect(tester.takeException(), isNull);

      expect(find.text('CAUTION'), findsOneWidget);
      expect(find.text(keepUnits('Animal · 680 m ahead')), findsOneWidget);
      expect(_footer(tester), 'unit-02 · 4 s');
      expect(find.byIcon(Icons.warning_amber_rounded), findsOneWidget);
    });

    testWidgets('aging CLEAR, POSITION LOST, and NO DATA trust states hold', (tester) async {
      // 1. Aging CLEAR (15-45 s old position)
      final aging = BubbleData(
        trainLabel: '10005 DOWN',
        gpsOk: true,
        lat: 6.9292,
        lon: 79.8656,
        fixAt: now.subtract(const Duration(seconds: 30)),
        feedAt: now,
        at: now.subtract(const Duration(seconds: 2)),
      );
      await tester.pumpWidget(_wrapCard(BubbleCard(data: aging, now: now, lines: railLines)));
      expect(find.text('CLEAR'), findsOneWidget);
      expect(find.text(keepUnits('Position 30 s old · line not seen since')), findsOneWidget);
      expect(find.byIcon(Icons.history_rounded), findsOneWidget);

      // 2. POSITION LOST (> 45 s old)
      final lost = BubbleData(
        trainLabel: '10005 DOWN',
        gpsOk: true,
        lat: 6.9292,
        lon: 79.8656,
        fixAt: now.subtract(const Duration(seconds: 52)),
        feedAt: now,
        at: now.subtract(const Duration(seconds: 2)),
      );
      await tester.pumpWidget(_wrapCard(BubbleCard(data: lost, now: now, lines: railLines)));
      expect(find.text('POSITION LOST'), findsOneWidget);
      expect(find.text(keepUnits('No position for 52 s')), findsOneWidget);
      expect(find.byIcon(Icons.gps_off_rounded), findsOneWidget);

      // 3. NO DATA (> 20 s since push)
      final stale = BubbleData(
        trainLabel: '10005 DOWN',
        gpsOk: true,
        fixAt: now.subtract(const Duration(seconds: 25)),
        feedAt: now,
        at: now.subtract(const Duration(seconds: 25)),
      );
      await tester.pumpWidget(_wrapCard(BubbleCard(data: stale, now: now, lines: railLines)));
      expect(find.text('NO DATA'), findsOneWidget);
      expect(find.text('App not responding'), findsOneWidget);
      expect(_footer(tester), '10005 DOWN · silent 25 s');
      expect(find.byIcon(Icons.cloud_off_rounded), findsOneWidget);
    });

    testWidgets('compact width (310x170) renders without overflow and handles tap', (tester) async {
      var tapped = false;
      final data = BubbleData(
        trainLabel: '10005 DOWN',
        level: 'BRAKE NOW',
        what: 'obstruction',
        distanceM: 120,
        gpsOk: true,
        lat: 6.9292,
        lon: 79.8656,
        fixAt: now.subtract(const Duration(seconds: 1)),
        feedAt: now,
        at: now.subtract(const Duration(seconds: 1)),
        queued: 1,
        ahead: const [
          BubbleHazard(lat: 6.9288, lon: 79.8665, what: 'obstruction', distanceM: 120, stop: true),
        ],
      );

      await tester.pumpWidget(
        _wrapCard(
          BubbleCard(
            data: data,
            now: now,
            lines: railLines,
            onTap: () => tapped = true,
          ),
          width: 310,
          height: 170,
        ),
      );
      expect(tester.takeException(), isNull);

      await tester.tap(find.byType(BubbleCard));
      expect(tapped, isTrue);
    });

    testWidgets('night: every state is a dark card, and only BRAKE NOW has a red edge',
        (tester) async {
      BubbleData data({String? level, int fixAge = 2, int pushAge = 1}) => BubbleData(
            level: level,
            what: level == null ? null : 'person',
            distanceM: level == null ? null : 180,
            gpsOk: true,
            lat: 6.9292,
            lon: 79.8656,
            fixAt: now.subtract(Duration(seconds: fixAge)),
            feedAt: now,
            at: now.subtract(Duration(seconds: pushAge)),
            night: true,
          );
      for (final (name, d) in [
        ('CLEAR', data()),
        ('BRAKE NOW', data(level: 'BRAKE NOW')),
        ('CAUTION', data(level: 'CAUTION')),
        ('CLEAR', data(fixAge: 30)),
        ('POSITION LOST', data(fixAge: 60)),
        ('NO DATA', data(pushAge: 30)),
      ]) {
        await tester.pumpWidget(_wrapCard(BubbleCard(data: d, now: now, lines: railLines)));
        expect(tester.takeException(), isNull);
        expect(find.text(name), findsOneWidget);
        final deco = tester
            .widget<Container>(
              find.descendant(of: find.byType(BubbleCard), matching: find.byType(Container)).first,
            )
            .decoration! as BoxDecoration;
        expect(deco.color, Palette.night.surface, reason: name);
        expect((deco.border! as Border).top.color == Palette.night.bubbleDanger,
            name == 'BRAKE NOW', reason: name);
      }
    });

    test('night travels in the snapshot; an older one without it means day', () {
      for (final night in [true, false]) {
        expect(BubbleData.fromJson(BubbleData(night: night).toJsonString()).night, night);
      }
      expect(BubbleData.fromJson('{}').night, isFalse);
    });
  });
}
