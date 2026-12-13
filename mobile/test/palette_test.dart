import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:railguard_app/ui/palette.dart';
import 'package:railguard_app/ui/theme.dart';
import 'package:railguard_app/warning.dart';

const d = Palette.day, n = Palette.night;

double lum(Color c) => c.computeLuminance();
double hue(Color c) => HSLColor.fromColor(c).hue;
double saturation(Color c) => HSLColor.fromColor(c).saturation;

double hueGap(Color a, Color b) {
  final g = (hue(a) - hue(b)).abs();
  return min(g, 360 - g);
}

/// WCAG contrast ratio: 4.5 for text, 3 for icons and large shapes.
double contrast(Color a, Color b) {
  final hi = max(lum(a), lum(b)), lo = min(lum(a), lum(b));
  return (hi + 0.05) / (lo + 0.05);
}

Color over(Color c, double alpha, Color under) =>
    Color.alphaBlend(c.withValues(alpha: alpha), under);

void main() {
  // (name, day, night)
  final alerts = [
    ('STOP', d.danger, n.danger),
    ('CAUTION', d.warn, n.warn),
    ('INFO', d.info, n.info),
    ('offline', d.offline, n.offline),
    ('animal', d.animal, n.animal),
    ('person', d.person, n.person),
    ('vehicle', d.vehicle, n.vehicle),
    ('obstruction', d.obstruction, n.obstruction),
  ];

  group('night alert colours keep their hue at lower luminance', () {
    for (final (name, day, night) in alerts) {
      test(name, () {
        expect(hueGap(day, night), lessThan(1.5), reason: 'hue ${hue(day)} -> ${hue(night)}');
        expect(lum(night), lessThan(lum(day)));
      });
    }
  });

  group('red is kept for stop', () {
    // Within 20 degrees of STOP's hue, and coloured enough to look it.
    bool looksRed(Color c) => hueGap(c, n.danger) < 20 && saturation(c) > 0.15;

    // Read from the source, so a colour added later is checked too.
    test('no night colour but the three named reds looks red', () {
      final source = File('lib/ui/palette.dart').readAsStringSync();
      final night = source.split('static const night = Palette._(').last.split(');\n').first;
      final all = {
        for (final m in RegExp(r'(\w+): Color\(0x(\w{8})\)').allMatches(night))
          m[1]!: Color(int.parse(m[2]!, radix: 16)),
      };
      expect(all.length, greaterThan(60));
      final red = {for (final e in all.entries) if (looksRed(e.value)) e.key};
      expect(red, {'brand', 'danger', 'bubbleDanger'});
    });
    test('the logo red is the STOP red, as by day', () {
      expect(n.brand, n.danger);
      expect(n.bubbleDanger, n.danger);
      expect(d.brand, d.danger);
    });
  });

  group('night is legible', () {
    test('text on its background, at least 4.5', () {
      for (final (name, fg, bg) in [
        ('text on card', n.text, n.surface),
        ('dim text on card', n.textDim, n.surface),
        ('dim text on chip', n.textDim, n.surfaceHigh),
        ('danger words on card', n.dangerInk, n.surface),
        ('link on card', n.blue, n.surface),
        ('text in a field', n.text, n.field),
        ('pill', n.onPill, n.pill),
        ('STOP', n.onDanger, n.danger),
        ('CAUTION', n.onWarn, n.warn),
        ('INFO', n.onInfo, n.info),
        ('blue button', n.onBlue, n.blue),
        ('on duty', n.onStatus, n.dutyOn),
        ('offline banner', n.onStatus, n.offline),
        ('confirm button', n.onStatus, n.confirm),
        ('not yet sent', n.noticeInk, n.noticeBg),
        ('duplicate unit', n.conflictInk, n.conflictBg),
        ('duplicate unit button', n.onStatus, n.conflict),
        ('section heading', n.textMid, n.surface),
        ('field hint', n.hint, n.field),
        ('INFO words on their tint', n.infoInk, over(n.info, 0.12, n.surface)),
        ('CAUTION words on their tint', n.warn, over(n.warn, 0.12, n.surface)),
        ('CAUTION words on a panel', n.warn, n.surfaceHigh),
        ('danger words on their tint', n.dangerInk, over(n.danger, 0.12, n.surface)),
        ('confirmed words', n.confirmedInk, n.surfaceHigh),
        ('blue words on their tint', n.blue, over(n.blue, 0.12, n.surface)),
        ('mark as cleared', n.onPill, n.quietButton),
        ('tag on STOP', n.onDanger, Color.alphaBlend(n.glass, n.danger)),
        ('tag on CAUTION', n.onWarn, Color.alphaBlend(n.glass, n.warn)),
        ('bubble CLEAR', n.okInk, n.okBg),
        ('bubble CLEAR, old position', n.agingInk, n.noticeBg),
        ('bubble badge, no data', n.textDim, n.chip),
        ('bubble CAUTION', n.onWarn, n.bubbleWarn),
        ('pin badge', n.onPending, n.pendingFill),
        ('splash title', n.splashInk, n.splashBg),
      ]) {
        expect(contrast(fg, bg), greaterThanOrEqualTo(4.5), reason: name);
      }
    });
    test('icons on a card, and on their own 12% tint, at least 3', () {
      for (final c in [n.danger, n.warn, n.info, n.live, n.animal, n.person, n.vehicle,
          n.obstruction]) {
        final tint = Color.alphaBlend(c.withValues(alpha: 0.12), n.surface);
        expect(contrast(c, n.surface), greaterThanOrEqualTo(3), reason: '$c');
        expect(contrast(c, tint), greaterThanOrEqualTo(3), reason: '$c on tint');
      }
    });
    test('every surface is dark', () {
      for (final c in [n.bg, n.surface, n.surfaceHigh, n.field, n.pill, n.noticeBg, n.conflictBg,
          n.chip, n.okBg, n.pendingFill, n.dangerTint, n.warnTint, n.agingTint, n.splashBg]) {
        expect(lum(c), lessThan(0.03), reason: '$c');
      }
    });
  });

  test('day alert colours have not moved', () {
    expect(d.level(AlertLevel.stop), const Color(0xFFE82529));
    expect(d.level(AlertLevel.caution), const Color(0xFFF59E0B));
    expect(d.level(AlertLevel.info), const Color(0xFF64748B));
    expect([for (final t in hazardTypes) d.typeColour(t.id)],
        [d.animal, d.person, d.vehicle, d.obstruction]);
    expect(d.typeColour('manual'), d.info);
  });

  test('the theme carries its palette and brightness', () {
    for (final p in [d, n]) {
      final theme = railGuardTheme(p: p);
      expect(theme.extension<Palette>(), same(p));
      expect(theme.brightness, p.dark ? Brightness.dark : Brightness.light);
      expect(theme.scaffoldBackgroundColor, p.bg);
      expect(theme.bottomSheetTheme.backgroundColor, p.surface);
    }
  });
}
