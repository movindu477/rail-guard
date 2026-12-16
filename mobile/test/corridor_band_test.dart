// The elephant corridor band: what it says, when it shows, and that it stays
// silent and below any hazard. The tracker's phases are tested in
// test/corridors_test.dart; this tests the distances it reports and the band.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:railguard_app/corridors.dart';
import 'package:railguard_app/l10n/app_localizations.dart';
import 'package:railguard_app/l10n/app_localizations_en.dart';
import 'package:railguard_app/ui/corridor_band.dart';
import 'package:railguard_app/ui/palette.dart';
import 'package:railguard_app/ui/theme.dart';
import 'package:railguard_app/warning.dart';

final _t0 = DateTime(2026, 12, 13, 10);

/// 60 km to 70 km along r16. A test range, not a real corridor.
ElephantCorridor _corridor({String id = 'test', double from = 60000, double to = 70000}) =>
    ElephantCorridor(
      id: id,
      name: 'Testpur – Samplewa',
      line: 'test',
      routeId: 'r16',
      from: CorridorEnd(chainageM: from),
      to: CorridorEnd(chainageM: to),
      source: 'Karunasena et al. 2024',
    );

TrackPosition _at(double m, {String route = 'r16'}) =>
    TrackPosition(routeId: route, chainageM: m, offsetM: 3);

class _Run {
  _Run([List<ElephantCorridor>? cs]) : tracker = CorridorTracker(cs ?? [_corridor()]);
  final CorridorTracker tracker;
  var now = _t0;

  void fix(TrackPosition? p) {
    now = now.add(const Duration(seconds: 3));
    tracker.update(p, now);
  }

  void drive(double a, double b, {double step = 50}) {
    final n = ((b - a).abs() / step).ceil();
    for (var i = 0; i <= n; i++) {
      fix(_at(a + (b - a) * i / n));
    }
  }

  CorridorNotice? get notice => tracker.notice;
}

void main() {
  group('what the tracker reports', () {
    test('approaching: the distance to the near end', () {
      final r = _Run()..drive(57000, 58600);
      expect(r.notice!.phase, CorridorPhase.approaching);
      expect(r.notice!.metres, closeTo(1400, 1));
    });

    test('inside, driving up the line: the distance to the far end', () {
      final r = _Run()..drive(57000, 66000);
      expect(r.notice!.phase, CorridorPhase.inside);
      expect(r.notice!.metres, closeTo(4000, 1));
    });

    test('inside, driving down the line: the distance to the near end', () {
      final r = _Run()..drive(73000, 61500);
      expect(r.notice!.phase, CorridorPhase.inside);
      expect(r.notice!.metres, closeTo(1500, 1));
    });

    test('first fix already inside: no distance until the train has moved 100 m', () {
      final r = _Run()..fix(_at(65000));
      expect(r.notice!.phase, CorridorPhase.inside);
      expect(r.notice!.metres, isNull);
      r.fix(_at(64950)); // 50 m: could be GPS
      expect(r.notice!.metres, isNull);
      r.fix(_at(64890)); // 110 m down the line
      expect(r.notice!.metres, closeTo(4890, 1));
    });

    test('reversing inside: the distance follows the new direction', () {
      // Off the midpoint, so the two ends are not the same distance away.
      final r = _Run()..drive(57000, 66000)..drive(66000, 64000);
      expect(r.notice!.metres, closeTo(4000, 1));
    });

    test('past the far end, within the exit margin: zero, never negative', () {
      final r = _Run()..drive(57000, 70060);
      expect(r.notice!.phase, CorridorPhase.inside);
      expect(r.notice!.metres, 0);
    });

    test('leaving clears it', () {
      final r = _Run()..drive(57000, 70300);
      expect(r.tracker.phaseOf('test'), CorridorPhase.left);
      expect(r.notice, isNull);
    });

    test('away: nothing', () {
      final r = _Run()..drive(40000, 45000);
      expect(r.notice, isNull);
    });

    test('inside one beats approaching another, however near', () {
      final r = _Run([
        _corridor(id: 'a', from: 60000, to: 70000),
        _corridor(id: 'b', from: 70500, to: 80000),
      ])..drive(57000, 69800);
      expect(r.notice!.corridor.id, 'a');
      expect(r.notice!.phase, CorridorPhase.inside);
    });

    test('a spell on another line does not leave a stale direction behind', () {
      final r = _Run()..drive(57000, 66000);
      for (var i = 0; i < 12; i++) {
        r.fix(_at(1000, route: 'r99')); // 36 s elsewhere: left
      }
      expect(r.notice, isNull);
      r.fix(_at(65000)); // back, already inside: direction unknown again
      expect(r.notice!.metres, isNull);
    });
  });

  group('the wording informs, never instructs', () {
    final c = _corridor();
    final en = AppLocalizationsEn();
    String say(CorridorPhase ph, double? m, {bool live = true}) =>
        corridorBandText(en, CorridorNotice(c, ph, m), positionLive: live);

    test('the brief\'s example', () {
      expect(say(CorridorPhase.inside, 4000), 'Elephant corridor — next 4 km');
    });

    test('approaching and inside, at several distances', () {
      expect(say(CorridorPhase.approaching, 1640), 'Elephant corridor in 1.6 km');
      expect(say(CorridorPhase.approaching, 640), 'Elephant corridor in 600 m');
      expect(say(CorridorPhase.approaching, 40), 'Elephant corridor starting');
      expect(say(CorridorPhase.inside, 26800), 'Elephant corridor — next 27 km');
      expect(say(CorridorPhase.inside, 960), 'Elephant corridor — next 1 km');
      expect(say(CorridorPhase.inside, 30), 'Elephant corridor ending');
      expect(say(CorridorPhase.inside, null), 'In an elephant corridor');
    });

    test('no distance from a position that is not live', () {
      expect(say(CorridorPhase.inside, 4000, live: false), 'In an elephant corridor');
      expect(say(CorridorPhase.approaching, 1500, live: false), 'Elephant corridor ahead');
    });

    test('no speed advice, no instruction, anywhere in the band', () {
      // Its English words, wherever they live: the band's code and the
      // corridor* strings it reads from app_en.arb.
      final src = File('lib/ui/corridor_band.dart').readAsStringSync();
      final arb = jsonDecode(File('lib/l10n/app_en.arb').readAsStringSync()) as Map<String, dynamic>;
      final strings = [
        ...RegExp(r"'([^']*)'").allMatches(src).map((m) => m.group(1)!.toLowerCase()),
        for (final e in arb.entries)
          if (e.key.startsWith('corridor')) (e.value as String).toLowerCase(),
      ];
      expect(strings.where((s) => s.contains('elephant')), isNotEmpty, reason: 'scanned the real text');
      for (final s in strings) {
        for (final w in ['km/h', 'speed', 'slow', 'reduce', 'brake', 'caution', 'stop']) {
          expect(s, isNot(contains(w)), reason: 'band text "$s"');
        }
      }
    });

    test('the detail line names the corridor and the source', () {
      expect(corridorBandDetail(en, c), 'Testpur – Samplewa\nKarunasena et al. 2024');
      final guessed = ElephantCorridor(
        id: 'g', name: 'Near Testpur', line: 'test', routeId: 'r16',
        from: const CorridorEnd(chainageM: 0), to: const CorridorEnd(chainageM: 5200),
        source: 'Karunasena et al. 2024', extentInferred: true,
      );
      expect(corridorBandDetail(en, guessed), 'Near Testpur\nKarunasena et al. 2024  ·  extent estimated');
    });
  });

  group('never outranks a hazard', () {
    final n = CorridorNotice(_corridor(), CorridorPhase.inside, 4000);

    test('BRAKE NOW wins: no band', () {
      expect(corridorNoticeToShow(n, AlertLevel.stop), isNull);
    });

    test('below BRAKE NOW it shows, under the card', () {
      for (final level in [null, AlertLevel.none, AlertLevel.info, AlertLevel.caution]) {
        expect(corridorNoticeToShow(n, level), same(n), reason: '$level');
      }
    });

    test('the app puts it after the status card and passes the warning level', () {
      final src = File('lib/main.dart').readAsStringSync();
      final card = src.indexOf('StatusCard(');
      final band = src.indexOf('corridorNoticeToShow(_corridors?.notice, _warning?.level)');
      expect(card, greaterThan(0));
      expect(band, greaterThan(card));
    });

    test('not in the bubble, and the code says it is a decision', () {
      final bubble = File('lib/bubble.dart').readAsStringSync();
      expect(bubble, isNot(contains("import 'corridors.dart'")));
      expect(bubble, isNot(contains('CorridorNotice')));
      expect(bubble, contains('Elephant corridors are left out on purpose'));
      expect(File('lib/ui/corridor_band.dart').readAsStringSync(),
          contains('Not in the bubble, by decision rather than oversight'));
    });

    test('silent: the corridor code never reaches the alarm, speech or vibration', () {
      for (final f in ['lib/corridors.dart', 'lib/ui/corridor_band.dart']) {
        final src = File(f).readAsStringSync();
        for (final w in ['alarm', 'speech', 'voice', 'Vibrat', 'HapticFeedback', 'liveRegion']) {
          expect(src.contains("import '../$w") || src.contains("import '$w") || src.contains('$w('),
              isFalse,
              reason: '$f uses $w');
        }
      }
    });

    for (final night in [false, true]) {
      testWidgets('drawn in neutral colours, ${night ? 'night' : 'day'}', (tester) async {
        final p = night ? Palette.night : Palette.day;
        await tester.pumpWidget(MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          theme: railGuardTheme(locale: const Locale('en'), p: p),
          home: Scaffold(body: CorridorBand(notice: n, positionLive: true)),
        ));
        expect(find.text('Elephant corridor — next 4 km'), findsOneWidget);
        final box = tester.widget<Container>(find.byKey(const Key('corridor-band')));
        final colour = (box.decoration! as BoxDecoration).color;
        expect(colour, p.surfaceHigh);
        for (final alert in [p.danger, p.warn, p.dangerInk]) {
          expect(colour, isNot(alert));
        }
        final icon = tester.widget<Icon>(find.byType(Icon));
        expect(icon.color, p.textDim);
      });
    }
  });

  group('in Sinhala and Tamil', () {
    final n = CorridorNotice(_corridor(), CorridorPhase.inside, 4000);
    for (final (lang, script) in [('si', r'[\u0D80-\u0DFF]'), ('ta', r'[\u0B80-\u0BFF]')]) {
      testWidgets(lang, (tester) async {
        await tester.pumpWidget(MaterialApp(
          locale: Locale(lang),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          theme: railGuardTheme(locale: Locale(lang), p: Palette.day),
          home: Scaffold(body: CorridorBand(notice: n, positionLive: true)),
        ));
        final l10n = AppLocalizations.of(tester.element(find.byType(CorridorBand)))!;
        final text = corridorBandText(l10n, n, positionLive: true);
        expect(find.text(text), findsOneWidget);
        expect(text, contains('4 km'), reason: 'the distance survives translation');
        expect(RegExp(script).hasMatch(text), isTrue, reason: '"$text" is not in $lang script');
        expect(text.toLowerCase(), isNot(contains('elephant')));
        // Every phase has its own wording, none of it English.
        final all = [
          l10n.corridorIn('1.6 km'),
          l10n.corridorNext('4 km'),
          l10n.corridorAhead,
          l10n.corridorInside,
          l10n.corridorStarting,
          l10n.corridorEnding,
          l10n.corridorExtentEstimated,
        ];
        expect(all.toSet(), hasLength(all.length));
        for (final s in all) {
          expect(RegExp(script).hasMatch(s), isTrue, reason: s);
        }
      });
    }
  });
}
