// The status card and the bubble describe the same track, so they must never
// disagree, and neither may say CLEAR on a position or feed too old to know.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:railguard_app/bubble.dart';
import 'package:railguard_app/l10n/app_localizations.dart';
import 'package:railguard_app/l10n/app_localizations_en.dart';
import 'package:railguard_app/line_status.dart';
import 'package:railguard_app/ui/palette.dart';
import 'package:railguard_app/ui/status_card.dart';
import 'package:railguard_app/ui/theme.dart';
import 'package:railguard_app/warning.dart';

final _now = DateTime(2026, 12, 12, 10, 0, 0);
DateTime? _ago(int? s) => s == null ? null : _now.subtract(Duration(seconds: s));

Widget _card({
  int? fixAge,
  bool gpsOk = true,
  int? feedAge = 0,
  String? feedProblem,
  HazardWarning? warning,
  String lang = 'en',
  bool night = false,
}) =>
    MaterialApp(
      locale: Locale(lang),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      theme: railGuardTheme(locale: Locale(lang), p: night ? Palette.night : Palette.day),
      home: Scaffold(
        body: StatusCard(
          warning: warning,
          line: lineStatus(
            now: _now,
            fixAt: _ago(fixAge),
            gpsOk: gpsOk,
            feedAt: _ago(feedAge),
            feedProblem: feedProblem,
          ),
          position: fixAge == null ? null : (6.92037, 79.86124),
          now: _now,
        ),
      ),
    );

Widget _bubble({
  int? fixAge,
  bool gpsOk = true,
  int? feedAge = 0,
  String? feedProblem,
  String? level,
}) =>
    MaterialApp(
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: 360,
            height: 182,
            child: BubbleCard(
              // Through JSON: that is how it reaches the real bubble.
              data: BubbleData.fromJson(BubbleData(
                level: level,
                what: level == null ? null : 'person',
                distanceM: level == null ? null : 2000,
                gpsOk: gpsOk,
                fixAt: _ago(fixAge),
                feedAt: _ago(feedAge),
                feedProblem: feedProblem,
                at: _now,
              ).toJsonString()),
              now: _now,
            ),
          ),
        ),
      ),
    );

void main() {
  final limit = positionLostAfter.inSeconds;

  testWidgets('the card never says CLEAR on a position older than the bubble\'s limit',
      (tester) async {
    for (final lang in ['en', 'si', 'ta']) {
      final l10n = lookupAppLocalizations(Locale(lang));
      for (final age in [limit + 1, 60, 600, 86400]) {
        // gpsOk stays true: nothing told the app that GPS had stopped.
        await tester.pumpWidget(_card(fixAge: age, lang: lang));
        await tester.pumpAndSettle();
        expect(find.text(l10n.statusClearTag), findsNothing, reason: '$lang, $age s');
        expect(find.text(l10n.statusNoHazardsAhead), findsNothing, reason: '$lang, $age s');
        expect(find.textContaining(l10n.statusLineClear3km), findsNothing, reason: '$lang, $age s');
        expect(find.text(l10n.statusPositionLost), findsOneWidget, reason: '$lang, $age s');
      }
    }
  });

  testWidgets('location switched off takes CLEAR away at once, whatever the age', (tester) async {
    await tester.pumpWidget(_card(fixAge: 1, gpsOk: false));
    await tester.pumpAndSettle();
    expect(find.text('CLEAR'), findsNothing);
    expect(find.text('POSITION LOST'), findsOneWidget);
  });

  testWidgets('card and bubble agree at every age, GPS state and feed state', (tester) async {
    final seen = <LineState>{};
    for (final fixAge in [null, 0, 15, 16, limit, limit + 1, 3600]) {
      for (final gpsOk in [true, false]) {
        for (final (feedAge, problem) in [
          (0, null), (60, null), (61, null), (null, null), (0, 'Hazard feed offline'),
        ]) {
          final why = 'fix $fixAge s, gpsOk $gpsOk, feed $feedAge s, problem $problem';
          final line = lineStatus(
            now: _now, fixAt: _ago(fixAge), gpsOk: gpsOk, feedAt: _ago(feedAge), feedProblem: problem,
          );
          seen.add(line.state);

          await tester.pumpWidget(
              _bubble(fixAge: fixAge, gpsOk: gpsOk, feedAge: feedAge, feedProblem: problem));
          expect(find.text(line.word), findsOneWidget, reason: 'bubble: $why');
          expect(find.text(keepUnits(line.detail)), findsOneWidget, reason: 'bubble: $why');
          final bubbleClear = find.text('CLEAR').evaluate().isNotEmpty;

          await tester.pumpWidget(
              _card(fixAge: fixAge, gpsOk: gpsOk, feedAge: feedAge, feedProblem: problem));
          await tester.pumpAndSettle();
          expect(find.text('CLEAR').evaluate().isNotEmpty, bubbleClear, reason: why);
          expect(bubbleClear, line.saysClear, reason: why);
          switch (line.state) {
            case LineState.positionLost:
              expect(find.text(line.word), findsOneWidget, reason: 'card: $why');
              expect(find.text(line.detail), findsOneWidget, reason: 'card: $why');
            case LineState.clear || LineState.clearOld || LineState.notChecked:
              expect(find.text(line.detail), findsOneWidget, reason: 'card: $why');
            case LineState.noSignal:
              expect(find.text('Cannot check — no signal'), findsOneWidget, reason: 'card: $why');
          }
        }
      }
    }
    expect(seen, LineState.values.toSet());
  });

  test('the thresholds are 15 s, 45 s and 60 s, and each is exclusive', () {
    LineState at(int fix, [int feed = 0]) =>
        lineStatus(now: _now, fixAt: _ago(fix), gpsOk: true, feedAt: _ago(feed)).state;
    expect(at(15), LineState.clear);
    expect(at(16), LineState.clearOld);
    expect(at(45), LineState.clearOld);
    expect(at(46), LineState.positionLost);
    expect(at(0, 60), LineState.clear);
    expect(at(0, 61), LineState.noSignal);
  });

  test('the card\'s English is the bubble\'s wording', () {
    final l10n = AppLocalizationsEn();
    String detail(LineState s, int? age) =>
        LineStatus(s, age: age == null ? null : Duration(seconds: age)).detail;
    expect(l10n.statusClearTag, const LineStatus(LineState.clear).word);
    expect(l10n.statusPositionLost, const LineStatus(LineState.positionLost).word);
    expect(l10n.statusLineClear3km, detail(LineState.clear, 0));
    expect(l10n.statusNoGpsFix, detail(LineState.positionLost, null));
    expect(l10n.statusNoPositionFor('52 s'), detail(LineState.positionLost, 52));
    expect(l10n.statusPositionOld('30 s'), detail(LineState.clearOld, 30));
  });

  testWidgets('a hazard beyond CAUTION range is INFO on both, never CLEAR', (tester) async {
    const h = Hazard(
      id: 'h1', latitude: 6.9, longitude: 79.8, objectType: 'person', time: null,
      severity: 'near', reportedBy: 'driver',
    );
    for (final fixAge in [1, 3600]) {
      await tester.pumpWidget(_card(fixAge: fixAge, warning: const HazardWarning(h, 2000, true)));
      await tester.pumpAndSettle();
      expect(find.text('INFO'), findsOneWidget);
      expect(find.text('CLEAR'), findsNothing);
      await tester.pumpWidget(_bubble(fixAge: fixAge, level: 'INFO'));
      expect(find.text('INFO'), findsOneWidget);
      expect(find.text('CLEAR'), findsNothing);
    }
  });

  testWidgets('every state fits a narrow phone in all three languages, day and night',
      (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    for (final lang in ['en', 'si', 'ta']) {
      for (final night in [false, true]) {
        for (final (fix, feed) in [(1, 0), (30, 0), (52, 0), (1, 240)]) {
          await tester.pumpWidget(_card(fixAge: fix, feedAge: feed, lang: lang, night: night));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: '$lang night=$night fix=$fix feed=$feed');
        }
      }
    }
  });
}
