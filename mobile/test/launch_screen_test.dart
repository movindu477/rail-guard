// Android draws the launch window before any Flutter code runs, so the app
// cannot fix a white flash later. Every launch resource must use the night
// card colour, and that colour must be the palette's.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:railguard_app/ui/palette.dart';

const _res = 'android/app/src/main/res';

Iterable<File> _files(String name) => Directory(_res)
    .listSync(recursive: true)
    .whereType<File>()
    .where((f) => f.uri.pathSegments.last == name);

void main() {
  test('the launch colour is the night card colour', () {
    final hex = RegExp(r'name="launch_background">#([0-9A-Fa-f]{6})<')
        .firstMatch(File('$_res/values/colors.xml').readAsStringSync())!
        .group(1)!;
    expect(int.parse('FF$hex', radix: 16), Palette.night.surface.toARGB32());
  });

  test('every launch theme and drawable uses it, for every Android version', () {
    final styles = _files('styles.xml').toList();
    expect(styles, hasLength(4));
    final item = RegExp(
      r'name="android:(windowBackground|windowSplashScreenBackground)">([^<]+)<',
    );
    for (final f in styles) {
      final found = item.allMatches(f.readAsStringSync()).toList();
      expect(found, hasLength(2), reason: f.path); // LaunchTheme and NormalTheme
      for (final m in found) {
        expect(m.group(2), anyOf('@color/launch_background', '@drawable/launch_background'),
            reason: f.path);
      }
    }
    final drawables = _files('launch_background.xml').toList();
    expect(drawables, hasLength(2));
    for (final f in drawables) {
      expect(RegExp(r'android:drawable="([^"]+)"').allMatches(f.readAsStringSync()).map((m) => m.group(1)),
          ['@color/launch_background'],
          reason: f.path);
    }
  });
}
