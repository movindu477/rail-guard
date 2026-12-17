// The full-screen STOP alert. By day it is filled red. At night it still fills
// the screen but is not a light source: dark, a thick red frame, and a large
// BRAKE NOW in white.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:railguard_app/l10n/app_localizations.dart';
import 'package:railguard_app/ui/palette.dart';
import 'package:railguard_app/ui/stop_alert.dart';
import 'package:railguard_app/ui/theme.dart';
import 'package:railguard_app/warning.dart';

const _h = Hazard(
  id: 'h1',
  latitude: 8.1,
  longitude: 80.9,
  objectType: 'animal',
  severity: 'blocked',
  reportedBy: 'auto',
  unitId: 'test-camera',
  confidence: 0.9,
);

Widget _stop({required bool night, String lang = 'en'}) => MaterialApp(
      locale: Locale(lang),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      theme: railGuardTheme(locale: Locale(lang), p: night ? Palette.night : Palette.day),
      home: StopAlert(warning: const HazardWarning(_h, 201, false), onAcknowledge: () {}),
    );

double _lum(Color c) => c.computeLuminance();

void main() {
  const n = Palette.night, d = Palette.day;

  testWidgets('night: dark, framed in thick red, BRAKE NOW large and white', (tester) async {
    await tester.pumpWidget(_stop(night: true));

    final screen = tester.widget<Material>(find.byKey(const Key('stop-alert')));
    expect(screen.color, n.bg);
    expect(_lum(screen.color!), lessThan(0.02), reason: 'not a light source');

    final frame = tester.widget<Container>(find.byKey(const Key('stop-alert-frame')));
    final border = (frame.decoration! as BoxDecoration).border! as Border;
    for (final side in [border.top, border.right, border.bottom, border.left]) {
      expect(side.color, n.danger);
      expect(side.width, greaterThanOrEqualTo(10));
    }

    final headline = tester.widget<Text>(find.byKey(const Key('stop-headline')));
    expect(headline.data, 'BRAKE NOW');
    expect(headline.style!.color, n.onDanger);
    expect(headline.style!.fontSize, greaterThanOrEqualTo(40));
    // The largest words on the screen bar the distance.
    final sizes = tester
        .widgetList<Text>(find.byType(Text))
        .where((t) => t.data != '201 m')
        .map((t) => t.style?.fontSize ?? 0);
    expect(sizes.reduce((a, b) => a > b ? a : b), headline.style!.fontSize);
  });

  testWidgets('night: no red text, and the button is not a bright slab', (tester) async {
    await tester.pumpWidget(_stop(night: true));
    for (final t in tester.widgetList<Text>(find.byType(Text))) {
      expect(t.style?.color, isNot(n.danger), reason: '"${t.data}" is red (palette rule 3)');
    }
    final button = tester.widget<FilledButton>(find.byType(FilledButton));
    final bg = button.style!.backgroundColor!.resolve({});
    expect(_lum(bg!), lessThan(0.05));
  });

  for (final night in [false, true]) {
    testWidgets('status bar clear, no scrim, light icons (${night ? 'night' : 'day'})', (tester) async {
      await tester.pumpWidget(_stop(night: night));
      final region = tester.widget<AnnotatedRegion<SystemUiOverlayStyle>>(find
          .descendant(of: find.byType(StopAlert), matching: find.byType(AnnotatedRegion<SystemUiOverlayStyle>))
          .first);
      expect(region.value.statusBarColor, Colors.transparent);
      expect(region.value.systemStatusBarContrastEnforced, isFalse);
      expect(region.value.statusBarIconBrightness, Brightness.light);
      // And it covers the whole STOP screen, so it is what sits under the bar.
      expect(tester.getRect(find.byWidget(region)), tester.getRect(find.byType(StopAlert)));
    });
  }

  testWidgets('day: unchanged, filled red, no frame, no extra headline', (tester) async {
    await tester.pumpWidget(_stop(night: false));
    final screen = tester.widget<Material>(find.byKey(const Key('stop-alert')));
    expect(screen.color, d.danger);
    final frame = tester.widget<Container>(find.byKey(const Key('stop-alert-frame')));
    expect(frame.decoration, isNull);
    expect(find.byKey(const Key('stop-headline')), findsNothing);
  });

  for (final lang in ['en', 'si', 'ta']) {
    testWidgets('night fits a small phone without overflow ($lang)', (tester) async {
      tester.view.physicalSize = const Size(720, 1280); // 360 x 640 logical
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(_stop(night: true, lang: lang));
      expect(tester.takeException(), isNull);
      // Not just no overflow error: everything on screen, nothing under the
      // button. (Content that spills past its box raises no error.)
      final screen = Offset.zero & tester.view.physicalSize / tester.view.devicePixelRatio;
      final button = tester.getRect(find.byType(FilledButton));
      final icon = tester.getRect(find.byType(Icon).first);
      final headline = tester.getRect(find.byKey(const Key('stop-headline')));
      final last = tester.getRect(find.textContaining('test-camera')); // lowest words
      for (final r in [icon, headline, last, button]) {
        expect(screen.contains(r.topLeft) && screen.contains(r.bottomRight - const Offset(1, 1)), isTrue,
            reason: '$r is off a $screen screen');
      }
      expect(last.bottom, lessThanOrEqualTo(button.top), reason: 'words under the button');
      expect(icon.top, greaterThanOrEqualTo(stopNightBorderWidth), reason: 'icon under the frame');
    });
  }
}
