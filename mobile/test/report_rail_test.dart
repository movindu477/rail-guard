// The report rail must always offer all four hazard types, whatever height
// the map leaves it. On the Samsung in the corridor demo, the old fixed column
// overflowed by 44 px and cut off Obstruction.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:railguard_app/l10n/app_localizations.dart';
import 'package:railguard_app/ui/palette.dart';
import 'package:railguard_app/ui/report_rail.dart';
import 'package:railguard_app/ui/theme.dart';

Future<List<String>> _pump(WidgetTester tester, double height, {String lang = 'en', Palette? p}) async {
  final tapped = <String>[];
  final palette = p ?? Palette.day;
  await tester.pumpWidget(MaterialApp(
    locale: Locale(lang),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    theme: railGuardTheme(locale: Locale(lang), p: palette),
    home: Scaffold(
      body: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          key: const Key('space'),
          width: 200,
          height: height,
          child: Align(
            alignment: const Alignment(-1, -0.55),
            child: ReportRail(onReport: (t) => tapped.add(t.id)),
          ),
        ),
      ),
    ),
  ));
  await tester.pumpAndSettle();
  return tapped;
}

/// Every button lies inside the space the rail was given, and a tap on its
/// centre reports that type.
Future<void> _allReachable(WidgetTester tester, List<String> tapped) async {
  final space = tester.getRect(find.byKey(const Key('space')));
  for (final t in hazardTypes) {
    final b = find.byKey(Key('report-${t.id}'));
    expect(b, findsOneWidget, reason: t.id);
    final r = tester.getRect(b);
    expect(space.contains(r.topLeft) && space.contains(r.bottomRight - const Offset(0.01, 0.01)), isTrue,
        reason: '${t.id} at $r must lie inside $space');
    await tester.tapAt(r.center);
  }
  expect(tapped, [for (final t in hazardTypes) t.id]);
}

void main() {
  // 336 px and up: the full column. The Samsung in the demo had about 292 px.
  for (final h in [420.0, 336.0, 292.0, 240.0, 200.0, 120.0]) {
    testWidgets('$h px: all four buttons inside the space, no overflow, every tap lands', (tester) async {
      final tapped = await _pump(tester, h);
      expect(tester.takeException(), isNull);
      await _allReachable(tester, tapped);
    });
  }

  testWidgets('tall enough: one column, at full size', (tester) async {
    await _pump(tester, 420);
    final xs = {for (final t in hazardTypes) tester.getRect(find.byKey(Key('report-${t.id}'))).left};
    expect(xs.length, 1, reason: 'one column');
    expect(tester.getRect(find.byKey(const Key('report-animal'))).width, closeTo(reportButtonWidth, 0.5),
        reason: 'not scaled down');
  });

  testWidgets('the Samsung\'s 292 px: two columns of two, still at full size', (tester) async {
    await _pump(tester, 292);
    final xs = {for (final t in hazardTypes) tester.getRect(find.byKey(Key('report-${t.id}'))).left};
    expect(xs.length, 2, reason: 'two columns');
    expect(tester.getRect(find.byKey(const Key('report-obstruction'))).width, closeTo(reportButtonWidth, 0.5),
        reason: 'two columns fit without shrinking');
  });

  for (final lang in ['si', 'ta']) {
    testWidgets('$lang, night, 292 px: all four reachable', (tester) async {
      final tapped = await _pump(tester, 292, lang: lang, p: Palette.night);
      expect(tester.takeException(), isNull);
      await _allReachable(tester, tapped);
    });
  }

  for (final lang in ['en', 'si', 'ta']) {
    testWidgets('$lang: every label whole, shrunk to fit rather than cut off', (tester) async {
      await _pump(tester, 292, lang: lang);
      for (final t in hazardTypes) {
        final button = find.byKey(Key('report-${t.id}'));
        final label = find.descendant(of: button, matching: find.byType(Text));
        final para = tester.renderObject<RenderParagraph>(find.descendant(of: label, matching: find.byType(RichText)));
        expect(para.didExceedMaxLines, isFalse, reason: '${t.id} cut off in $lang');
        final r = tester.getRect(label), b = tester.getRect(button);
        expect(r.left >= b.left && r.right <= b.right, isTrue, reason: '${t.id} label $r inside its button $b');
      }
    });
  }

  testWidgets('while a report is saving, nothing reports', (tester) async {
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: const Scaffold(body: ReportRail(onReport: null)),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('report-obstruction')));
    expect(tester.takeException(), isNull);
  });

  test('the map uses this rail, not a fixed column', () {
    final src = File('lib/main.dart').readAsStringSync();
    expect(src, contains('child: ReportRail('));
    expect(src, isNot(contains('_quickReportRail')));
  });
}
