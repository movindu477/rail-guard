// The launch window and the splash screen look the same by day and by night:
// no night colour, no dimming, in the phone's dark mode or the app's.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:railguard_app/ui/palette.dart';
import 'package:railguard_app/ui/splash.dart';
import 'package:railguard_app/ui/theme.dart';

const _res = 'android/app/src/main/res';

void main() {
  test('the launch themes are the same in the phone\'s light and dark mode', () {
    for (final v in ['', '-v31']) {
      final day = File('$_res/values${v.isEmpty ? '' : v}/styles.xml').readAsStringSync();
      final night = File('$_res/values-night$v/styles.xml').readAsStringSync();
      expect(night, day, reason: 'styles$v');
    }
    // The launch drawables have no night copy to differ.
    for (final d in Directory(_res).listSync().whereType<Directory>()) {
      final name = d.path.replaceAll(r'\', '/').split('/').last;
      if (name.startsWith('drawable-night')) {
        expect(File('${d.path}/launch_background.xml').existsSync(), isFalse, reason: name);
      }
    }
  });

  testWidgets('the splash screen paints the same in both modes', (tester) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/shared_preferences'),
      (_) async => <String, Object>{},
    );
    Future<List<Object?>> look(Palette p) async {
      await tester.pumpWidget(MaterialApp(
        theme: railGuardTheme(locale: const Locale('en'), p: p),
        home: SplashScreen(key: ValueKey(p.dark), onReady: (_, _) {}),
      ));
      await tester.pump();
      return [
        for (final w in tester.allWidgets)
          switch (w) {
            Scaffold() => w.backgroundColor,
            Text() => (w.data, w.style?.color),
            Icon() => (w.icon, w.color),
            Image() => (w.image, w.color, w.colorBlendMode, w.opacity),
            Container() => w.decoration,
            AnnotatedRegion<SystemUiOverlayStyle>() => w.value,
            Opacity() => w.opacity,
            _ => null,
          },
      ].nonNulls.toList();
    }

    final day = await look(Palette.day);
    final night = await look(Palette.night);
    expect(day.length, greaterThan(8));
    expect(night, day);
    expect(day, contains(Palette.splashBg));
    for (final image in tester.widgetList<Image>(find.byType(Image))) {
      expect(image.color, isNull, reason: 'no dimming of ${image.image}');
      expect(image.opacity, isNull);
    }
  });
}
