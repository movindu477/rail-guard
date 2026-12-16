// The mute switch can never reach a driver. Release builds cannot be run from
// flutter test (kDebugMode is always true here), so this reads the source: the
// switch is read in one place only, and there it is anded with kDebugMode.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Source without comments, so a guard in a comment does not count.
String _code(File f) => f
    .readAsStringSync()
    .replaceAll(RegExp(r'/\*[\s\S]*?\*/'), '')
    .replaceAll(RegExp(r'//[^\n]*'), '');

void main() {
  final lib = Directory('lib')
      .listSync(recursive: true)
      .whereType<File>()
      .where((f) => f.path.endsWith('.dart'))
      .toList();

  test('RAILGUARD_MUTE is read once, by alarmsMuted, and only in a debug build', () {
    final reads = [
      for (final f in lib)
        for (final m in RegExp(r"""fromEnvironment\(\s*['"]RAILGUARD_MUTE['"]""").allMatches(_code(f)))
          '${f.path}@${m.start}',
    ];
    expect(reads, hasLength(1), reason: 'every read of the define must carry the guard');

    final decl = RegExp(r'alarmsMuted\s*=\s*([^;]*);')
        .firstMatch(_code(File('lib/alarm.dart')))
        ?.group(1)
        ?.replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    expect(decl, "bool.fromEnvironment('RAILGUARD_MUTE') && kDebugMode");
  });

  test('alarmsMuted is a const, set in one place, so the app cannot switch it on', () {
    final sets = [
      for (final f in lib)
        for (final _ in RegExp(r'alarmsMuted\s*=(?!=)').allMatches(_code(f))) f.path,
    ];
    expect(sets, hasLength(1));
    expect(_code(File('lib/alarm.dart')), contains('const alarmsMuted ='));
  });
}
