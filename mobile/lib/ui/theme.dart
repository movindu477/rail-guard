// Text styles, theme and hazard types for the driver app. The colours are in
// palette.dart, and only there (test/no_raw_colours_test.dart).
//
// Map with floating cards (after the design reference), light by day and dark
// at night; red from the RailGuard logo for the main action and STOP; blue for
// location.
// Built for a moving cab: clear contrast, few elements, large tap targets.

import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../locale_store.dart';
import '../warning.dart';
import 'palette.dart';

/// One text scale for the whole app using Poppins with clear, legible weights.
/// Sizes only: the colours come from the palette, below.
class _Scale {
  static const title = TextStyle(
    fontFamily: defaultFontFamily,
    fontSize: 16,
    fontWeight: FontWeight.w600,
    fontFamilyFallback: scriptFontFallbacks,
  );
  static const body = TextStyle(
    fontFamily: defaultFontFamily,
    fontSize: 14,
    fontWeight: FontWeight.w500,
    fontFamilyFallback: scriptFontFallbacks,
  );
  static const bodyStrong = TextStyle(
    fontFamily: defaultFontFamily,
    fontSize: 15,
    fontWeight: FontWeight.w600,
    fontFamilyFallback: scriptFontFallbacks,
  );
  static const small = TextStyle(
    fontFamily: defaultFontFamily,
    fontSize: 12,
    fontWeight: FontWeight.w500,
    fontFamilyFallback: scriptFontFallbacks,
  );
  static const label = TextStyle(
    fontFamily: defaultFontFamily,
    fontSize: 11,
    fontWeight: FontWeight.w500,
    fontFamilyFallback: scriptFontFallbacks,
  );
  static const button = TextStyle(
    fontFamily: defaultFontFamily,
    fontSize: 16,
    fontWeight: FontWeight.w600,
    fontFamilyFallback: scriptFontFallbacks,
  );
}

/// The text scale in the colours of a palette: Palette.of(context).title.
extension PaletteText on Palette {
  TextStyle get title => _Scale.title.copyWith(color: text);
  TextStyle get body => _Scale.body.copyWith(color: text);
  TextStyle get bodyStrong => _Scale.bodyStrong.copyWith(color: text);
  TextStyle get small => _Scale.small.copyWith(color: textDim);
  TextStyle get label => _Scale.label.copyWith(color: text);

  /// No colour: a button's words take the button's own foreground.
  TextStyle get button => _Scale.button;

  /// Soft drop shadow for the floating cards and buttons.
  List<BoxShadow> get cardShadow => [
    BoxShadow(color: shadow, blurRadius: 14, offset: const Offset(0, 4)),
  ];

  /// Outline of a floating card at night, when a shadow cannot part it from
  /// the dark map. Drawn outside, so it takes no room from the contents.
  BoxBorder? get cardEdge => dark
      ? Border.all(color: border, strokeAlign: BorderSide.strokeAlignOutside)
      : null;

  Color typeColour(String id) => switch (id) {
    'animal' => animal,
    'person' => person,
    'vehicle' => vehicle,
    'obstruction' => obstruction,
    _ => info,
  };

  Color severityColour(String id) => id == 'near' ? warn : danger;
  Color onSeverity(String id) => id == 'near' ? onWarn : onDanger;
  Color severityInk(String id) => id == 'near' ? warn : dangerInk;

  /// The "Mark as cleared" pill: near black by day, which would vanish on a
  /// night card.
  Color get quietButton => dark ? surfaceHigh : pill;

  /// "Confirmed by ..." words in the sheet.
  Color get confirmedInk => dark ? okInk : live;

  /// (fill, on it, words) for another train.
  (Color, Color, Color) train({required bool approaching, required bool live}) => approaching
      ? (conflict, onStatus, conflictInk)
      : live
      ? (blue, onBlue, blue)
      : (info, onInfo, infoInk);

  Color level(AlertLevel l) => switch (l) {
    AlertLevel.stop => danger,
    AlertLevel.caution => warn,
    AlertLevel.info => info,
    AlertLevel.none => stale,
  };

  /// What is drawn on a [level] fill.
  Color onLevel(AlertLevel l) => switch (l) {
    AlertLevel.stop => onDanger,
    AlertLevel.caution => onWarn,
    AlertLevel.info => onInfo,
    AlertLevel.none => surface,
  };

  /// Words in the colour of a level, on a card.
  Color levelInk(AlertLevel l) => switch (l) {
    AlertLevel.stop => dangerInk,
    AlertLevel.caution => warn,
    AlertLevel.info => infoInk,
    AlertLevel.none => textDim,
  };
}

ThemeData railGuardTheme({Locale? locale, Palette p = Palette.day}) {
  final primaryFont = fontFamilyForLocale(locale) ?? defaultFontFamily;
  final baseMedium = TextStyle(
    fontFamily: defaultFontFamily,
    fontWeight: FontWeight.w500,
    color: p.text,
    fontFamilyFallback: scriptFontFallbacks,
  );
  return ThemeData(
    useMaterial3: true,
    brightness: p.dark ? Brightness.dark : Brightness.light,
    extensions: [p],
    fontFamily: primaryFont,
    fontFamilyFallback: scriptFontFallbacks,
    scaffoldBackgroundColor: p.bg,
    textTheme: TextTheme(
      displayLarge: baseMedium,
      displayMedium: baseMedium,
      displaySmall: baseMedium,
      headlineLarge: baseMedium,
      headlineMedium: baseMedium,
      headlineSmall: baseMedium,
      titleLarge: baseMedium,
      titleMedium: baseMedium,
      titleSmall: baseMedium,
      bodyLarge: baseMedium,
      bodyMedium: baseMedium,
      bodySmall: baseMedium,
      labelLarge: baseMedium,
      labelMedium: baseMedium,
      labelSmall: baseMedium,
    ),
    colorScheme: p.dark
        ? ColorScheme.dark(
            primary: p.blue,
            onPrimary: p.onBlue,
            surface: p.surface,
            onSurface: p.text,
            error: p.danger,
            onError: p.onDanger,
          )
        : ColorScheme.light(
            primary: p.blue,
            onPrimary: p.onBlue,
            surface: p.surface,
            error: p.danger,
          ),
    bottomSheetTheme: BottomSheetThemeData(backgroundColor: p.surface),
    // Small words in red are too dim at night: palette rule 3.
    inputDecorationTheme: p.dark
        ? InputDecorationTheme(errorStyle: TextStyle(color: p.dangerInk))
        : null,
    dividerTheme: p.dark ? DividerThemeData(color: p.border) : null,
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: p.pill,
      contentTextStyle: TextStyle(
        fontFamily: defaultFontFamily,
        fontWeight: FontWeight.w500,
        color: p.onPill,
        fontSize: 14,
        fontFamilyFallback: scriptFontFallbacks,
      ),
    ),
  );
}

/// What the driver can report. [id] is the Firestore object_type. Its colour
/// is Palette.typeColour.
class HazardType {
  final String id, label, hint;
  final IconData icon;
  const HazardType(this.id, this.label, this.hint, this.icon);
}

const hazardTypes = [
  HazardType('animal', 'Animal', 'Elephant, cattle, dog', Icons.pets),
  HazardType('person', 'Person', 'On or beside the track', Icons.directions_walk),
  HazardType('vehicle', 'Vehicle', 'Car, tuk-tuk, lorry at a crossing', Icons.directions_car),
  HazardType('obstruction', 'Obstruction', 'Fallen tree, rocks, debris', Icons.landslide),
];

/// Type info for any object_type, including ones written by hand or by the
/// train unit (e.g. "manual", "test").
HazardType typeInfo(String id) => hazardTypes.firstWhere(
  (t) => t.id == id,
  orElse: () => HazardType(
    id,
    id.isEmpty ? 'Hazard' : id[0].toUpperCase() + id.substring(1),
    '',
    Icons.warning_amber_rounded,
  ),
);

/// How bad it is, chosen after the type. [id] is the Firestore severity.
class Severity {
  final String id, label, hint;
  final IconData icon;
  const Severity(this.id, this.label, this.hint, this.icon);
}

const severities = [
  Severity('blocked', 'Line blocked', 'Train cannot pass', Icons.do_not_disturb_on),
  Severity('near', 'Near the line', 'Pass with caution', Icons.warning_amber_rounded),
];

/// Missing or unknown severity is shown, and treated, as blocked (fail-safe).
Severity severityInfo(Hazard h) => h.blocked
    ? (h.severity == 'blocked'
          ? severities[0]
          : const Severity(
              'blocked',
              'Line blocked (assumed)',
              'Severity not given',
              Icons.do_not_disturb_on,
            ))
    : severities[1];

/// Who reported it: a camera detection and a driver's eyes carry different confidence.
String reporterText(Hazard h) {
  final unit = h.unitId == null ? '' : ' · ${h.unitId}';
  switch (h.reportedBy) {
    case 'auto':
      final conf = h.confidence == null ? '' : ', ${(h.confidence! * 100).round()}% confidence';
      return 'Train camera (automatic$conf)$unit';
    case 'driver':
      return 'Driver report$unit';
    default:
      return 'Source unknown$unit';
  }
}

String levelName(AlertLevel l) => switch (l) {
  AlertLevel.stop => 'STOP',
  AlertLevel.caution => 'CAUTION',
  AlertLevel.info => 'INFO',
  AlertLevel.none => '',
};

/// Localized alert tier label (STOP / CAUTION / INFO).
String localizedAlertLevel(AppLocalizations l10n, AlertLevel l) => switch (l) {
  AlertLevel.stop => l10n.alertStop,
  AlertLevel.caution => l10n.alertCaution,
  AlertLevel.info => l10n.alertInfo,
  AlertLevel.none => '',
};

/// Localized hazard type label for the 4 operational types.
String localizedHazardType(AppLocalizations l10n, String id) => switch (id) {
  'animal' => l10n.hazardAnimal,
  'person' => l10n.hazardPerson,
  'vehicle' => l10n.hazardVehicle,
  'obstruction' => l10n.hazardObstruction,
  _ => typeInfo(id).label,
};

/// Localized severity label (Line blocked / Near the line).
String localizedSeverity(AppLocalizations l10n, Hazard h) =>
    h.blocked ? l10n.severityBlocked : l10n.severityNear;

/// Localized severity hint (Train cannot pass / Pass with caution).
String localizedSeverityHint(AppLocalizations l10n, Hazard h) =>
    h.blocked ? l10n.severityBlockedHint : l10n.severityNearHint;

String hhmm(DateTime t) {
  final l = t.toLocal();
  return '${l.hour.toString().padLeft(2, '0')}:${l.minute.toString().padLeft(2, '0')}';
}

String ago(DateTime t, DateTime now) {
  final m = now.difference(t).inMinutes;
  return m < 1 ? 'just now' : '$m min ago';
}

const _days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

/// "Mon 10" for the status card.
String dayLabel(DateTime t) => '${_days[t.weekday - 1]} ${t.day}';

/// Round icon in a tinted circle: hazard types, severities, list rows. With
/// [on], the circle is filled with [colour] and the icon is drawn in [on].
Widget iconCircle(IconData icon, Color colour, {double size = 44, Color? on}) =>
    Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: on != null ? colour : colour.withValues(alpha: 0.12),
        shape: BoxShape.circle,
      ),
      child: Icon(icon, color: on ?? colour, size: size * 0.5),
    );
