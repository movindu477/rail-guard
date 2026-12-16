// Every colour lives in lib/ui/palette.dart, where it has a day and a night
// value. One written straight into a widget has no night value, and ships as a
// white card in a dark cab.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

const palette = 'lib/ui/palette.dart';

/// Ways to write a fixed colour. Transparent is no colour, so it is allowed.
final rawColour = RegExp(
  r'\bColor\s*\('
  r'|\bColor\.(from|getAlpha)\w*\s*\('
  r'|\b(HSLColor|HSVColor)\b'
  r'|\b(Colors|CupertinoColors|MaterialColor|ColorSwatch)\.(?!transparent\b)\w+',
);

/// Reaching past the theme to one palette by name is the same mistake. Only
/// main.dart (the app) and bubble.dart (its own engine) choose between them.
/// splash.dart has no night mode: it is the day palette at every hour.
final namedPalette = RegExp(r'\bPalette\.(day|night)\b');
const choosers = {
  'lib/main.dart',
  'lib/bubble.dart',
  'lib/ui/theme.dart',
  'lib/ui/splash.dart',
};

/// Blanks // comments, so a comment may mention a colour. Lines are kept.
String withoutComments(String source) =>
    source.split('\n').map((l) => l.replaceFirst(RegExp(r'(^|\s)//.*$'), '')).join('\n');

List<String> offences(String path, String source) {
  final code = withoutComments(source);
  int line(int at) => '\n'.allMatches(code.substring(0, at)).length + 1;
  return [
    for (final m in rawColour.allMatches(code)) '$path:${line(m.start)}: ${m[0]}',
    if (!choosers.contains(path))
      for (final m in namedPalette.allMatches(code)) '$path:${line(m.start)}: ${m[0]}',
  ];
}

void main() {
  test('no colour is written outside palette.dart', () {
    final files = [
      for (final f in Directory('lib').listSync(recursive: true).whereType<File>())
        if (f.path.endsWith('.dart')) f,
    ];
    expect(files.length, greaterThan(20), reason: 'the scan must find the app');
    final found = <String>[];
    for (final f in files) {
      final path = f.path.replaceAll(r'\', '/');
      if (path != palette) found.addAll(offences(path, f.readAsStringSync()));
    }
    expect(found, isEmpty, reason: 'give it a name in $palette:\n${found.join('\n')}');
  });

  test('the check catches each way of writing one', () {
    for (final bad in [
      'color: Color(0xFFFFFFFF)',
      'color: const Color(\n  0xFFFFFFFF,\n)',
      'color: Color.fromARGB(255, 1, 2, 3)',
      'color: Color.fromRGBO(1, 2, 3, 1)',
      'color: Colors.white',
      'color: Colors.grey.shade200',
      'color: CupertinoColors.white',
      'HSLColor.fromAHSL(1, 0, 0, 1)',
      'final p = Palette.day;',
    ]) {
      expect(offences('lib/ui/x.dart', bad), isNotEmpty, reason: bad);
    }
    for (final good in [
      'color: p.surface',
      'color: Colors.transparent',
      'final Color colour;',
      'Color level(AlertLevel l) => danger;',
      '// was Color(0xFFFFFFFF)',
      'Palette.of(context)',
    ]) {
      expect(offences('lib/ui/x.dart', good), isEmpty, reason: good);
    }
  });

  test('night map style: the same rules as the day one, all dark, none red', () {
    List<dynamic> load(String f) => jsonDecode(File('assets/$f').readAsStringSync()) as List;
    final day = load('map_style.json'), night = load('map_style_night.json');
    String rule(dynamic r) => '${r['featureType']}/${r['elementType']}';
    expect(night.map(rule), day.map(rule));
    for (final r in night) {
      for (final s in r['stylers'] as List) {
        final hex = s['color'] as String?;
        if (hex == null) continue;
        final [red, green, blue] = [
          for (final i in [1, 3, 5]) int.parse(hex.substring(i, i + 2), radix: 16),
        ];
        expect(red, lessThanOrEqualTo(blue > green ? blue : green), reason: '${rule(r)} $hex');
        if (r['elementType'] != 'labels.text.fill') {
          expect([red, green, blue].every((c) => c < 0x50), isTrue, reason: '${rule(r)} $hex');
        }
      }
    }
  });
}
