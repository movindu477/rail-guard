// Day and night colours by role, so a screen asks for "danger" or "surface"
// and never for a particular colour. Day is exactly what the app shows now.
//
// Night rules, held by test/palette_test.dart:
//
// 1. Alert colours keep their hue and drop in luminance. STOP is the same red,
//    dimmer. It never becomes a lighter, pinker red.
// 2. The interface is never tinted red. Red means stop; a red interface would
//    spend the one colour that says so. Night surfaces are neutral blue-grey.
// 3. Red carries no small text at night. At this hue and no brighter than day
//    it reaches about 4:1 on a dark card, under the 4.5:1 small text needs. So
//    red is a fill or an icon, and words that are red by day use [dangerInk].

import 'package:flutter/material.dart';

@immutable
class Palette extends ThemeExtension<Palette> {
  // Interface.
  final Color bg, surface, surfaceHigh, border, field, fieldBorder, shadow;
  final Color text, textDim;

  /// The dark "GPS live" strip and snackbars, with their text.
  final Color pill, onPill;

  /// Logo red for the Report button. Same red as [danger], as by day.
  final Color brand;

  /// Location, railway line, links, and what is drawn on it. Not an alert
  /// colour, so it may lighten at night to stay legible.
  final Color blue, onBlue;

  // Alert tiers: fills and icons, and what is drawn on them.
  final Color danger, onDanger, warn, onWarn, info, onInfo;

  /// Words about danger on a card, e.g. the distance in the hazard list.
  final Color dangerInk;

  // Status: GPS dot, On duty, offline banner, "Still clear" button.
  final Color live, dutyOn, offline, confirm, onStatus;

  // "Not yet sent" chips and the duplicate-unit warning.
  final Color noticeBg, noticeBorder, noticeInk;
  final Color conflictBg, conflictBorder, conflictInk, conflict;

  // Hazard types.
  final Color animal, person, vehicle, obstruction;

  /// Section headings and unselected choices.
  final Color textMid;

  /// Field hints and the icons inside fields.
  final Color hint;

  /// Words in the INFO colour.
  final Color infoInk;

  /// Dividers and quiet outlines, softer than [border] by day.
  final Color line;

  /// Neutral badge background.
  final Color chip;

  /// An old position: dot, outline.
  final Color stale;

  /// Circle or tag laid over a filled alert colour.
  final Color glass;

  /// CLEAR badge in the bubble.
  final Color okBg;
  final Color okBorder;
  final Color okInk;

  /// The bubble's own red and amber by day; at night the app's.
  final Color bubbleDanger;
  final Color bubbleWarn;

  /// Wash behind the bubble's words. None at night: rule 2.
  final Color dangerTint;
  final Color warnTint;
  final Color agingTint;

  /// CLEAR on an old position.
  final Color agingBorder, agingInk;

  /// Drawn map: other tracks, grid, range rings, shine on the line.
  final Color trackMuted;
  final Color mapGrid;
  final Color mapRing;
  final Color trackShine;
  final Color pointerShadow;

  /// Map pins: ring, shadow, and the "not yet sent" badge.
  final Color pinRing;
  final Color pinShadow;
  final Color pendingFill;
  final Color onPending;
  final Color conflictIcon;

  /// Behind the logo, which is red on white.
  final Color logoDisc;

  /// Shadows on photographs, used with an alpha.
  final Color shade;

  /// Photographs are multiplied by this: untouched by day, dim at night.
  final Color photo;
  final Color onPhoto;
  final Color splashBg;
  final Color splashInk;

  final bool dark;

  const Palette._({
    required this.bg,
    required this.surface,
    required this.surfaceHigh,
    required this.border,
    required this.field,
    required this.fieldBorder,
    required this.shadow,
    required this.text,
    required this.textDim,
    required this.pill,
    required this.onPill,
    required this.brand,
    required this.blue,
    required this.onBlue,
    required this.danger,
    required this.onDanger,
    required this.warn,
    required this.onWarn,
    required this.info,
    required this.onInfo,
    required this.dangerInk,
    required this.live,
    required this.dutyOn,
    required this.offline,
    required this.confirm,
    required this.onStatus,
    required this.noticeBg,
    required this.noticeBorder,
    required this.noticeInk,
    required this.conflictBg,
    required this.conflictBorder,
    required this.conflictInk,
    required this.conflict,
    required this.animal,
    required this.person,
    required this.vehicle,
    required this.obstruction,
    required this.textMid,
    required this.hint,
    required this.infoInk,
    required this.line,
    required this.chip,
    required this.stale,
    required this.glass,
    required this.okBg,
    required this.okBorder,
    required this.okInk,
    required this.bubbleDanger,
    required this.bubbleWarn,
    required this.dangerTint,
    required this.warnTint,
    required this.agingTint,
    required this.agingBorder,
    required this.agingInk,
    required this.trackMuted,
    required this.mapGrid,
    required this.mapRing,
    required this.trackShine,
    required this.pointerShadow,
    required this.pinRing,
    required this.pinShadow,
    required this.pendingFill,
    required this.onPending,
    required this.conflictIcon,
    required this.logoDisc,
    required this.shade,
    required this.photo,
    required this.onPhoto,
    required this.splashBg,
    required this.splashInk,
    required this.dark,
  });

  static const day = Palette._(
    bg: Color(0xFFF3F4F6),
    surface: Color(0xFFFFFFFF),
    surfaceHigh: Color(0xFFF1F3F6),
    border: Color(0xFFE4E7EC),
    field: Color(0xFFF8FAFC),
    fieldBorder: Color(0xFFCBD5E1),
    shadow: Color(0x22000000),
    text: Color(0xFF0F172A),
    textDim: Color(0xFF475569),
    pill: Color(0xFF1E2023),
    onPill: Color(0xFFFFFFFF),
    brand: Color(0xFFE82529),
    blue: Color(0xFF2F6BFF),
    onBlue: Color(0xFFFFFFFF),
    danger: Color(0xFFE82529),
    onDanger: Color(0xFFFFFFFF),
    warn: Color(0xFFF59E0B),
    onWarn: Color(0xFFFFFFFF),
    info: Color(0xFF64748B),
    onInfo: Color(0xFFFFFFFF),
    dangerInk: Color(0xFFE82529),
    live: Color(0xFF22C55E),
    dutyOn: Color(0xFF15803D),
    offline: Color(0xFFB45309),
    confirm: Color(0xFF16A34A),
    onStatus: Color(0xFFFFFFFF),
    noticeBg: Color(0xFFFEF3C7),
    noticeBorder: Color(0xFFD97706),
    noticeInk: Color(0xFF92400E),
    conflictBg: Color(0xFFEDE7F6),
    conflictBorder: Color(0xFF7E57C2),
    conflictInk: Color(0xFF311B92),
    conflict: Color(0xFF5E35B1),
    animal: Color(0xFF8B5CF6),
    person: Color(0xFF2F6BFF),
    vehicle: Color(0xFF0EA5E9),
    obstruction: Color(0xFFD97706),
      textMid: Color(0xFF334155),
    hint: Color(0xFF64748B),
    infoInk: Color(0xFF64748B),
    line: Color(0xFFE2E8F0),
    chip: Color(0xFFF1F5F9),
    stale: Color(0xFF94A3B8),
    glass: Color(0x38FFFFFF),
    okBg: Color(0xFFDCFCE7),
    okBorder: Color(0xFF86EFAC),
    okInk: Color(0xFF15803D),
    bubbleDanger: Color(0xFFDC2626),
    bubbleWarn: Color(0xFFD97706),
    dangerTint: Color(0xFFFEF2F2),
    warnTint: Color(0xFFFFFBEB),
    agingTint: Color(0xFFFFFDF7),
    agingBorder: Color(0xFFFCD34D),
    agingInk: Color(0xFFB45309),
    trackMuted: Color(0xFFCBD5E1),
    mapGrid: Color(0xFFF1F5F9),
    mapRing: Color(0xFFE8EEF5),
    trackShine: Color(0xFF93C5FD),
    pointerShadow: Color(0x330F172A),
    pinRing: Color(0xFFFFFFFF),
    pinShadow: Color(0x33000000),
    pendingFill: Color(0xFFD97706),
    onPending: Color(0xFFFFFFFF),
    conflictIcon: Color(0xFF512DA8),
    logoDisc: Color(0xFFFFFFFF),
    shade: Color(0xFF000000),
    photo: Color(0xFFFFFFFF),
    onPhoto: Color(0xFFFFFFFF),
    splashBg: Color(0xFFB5DDF0),
    splashInk: Color(0xFF0A0C10),
    dark: false,
  );

  static const night = Palette._(
    bg: Color(0xFF0E1115),
    surface: Color(0xFF14181D),
    surfaceHigh: Color(0xFF222830),
    border: Color(0xFF343C47),
    field: Color(0xFF1C2127),
    fieldBorder: Color(0xFF66717F),
    shadow: Color(0x66000000),
    text: Color(0xFFE6EAEF), // off-white: pure white glares in a dark cab
    textDim: Color(0xFFA3ADBA),
    pill: Color(0xFF0B0D10),
    onPill: Color(0xFFE6EAEF),
    brand: Color(0xFFD62226),
    blue: Color(0xFF6A97FF),
    onBlue: Color(0xFF101317),
    danger: Color(0xFFD62226),
    onDanger: Color(0xFFF5F7F9),
    warn: Color(0xFFCB8309),
    onWarn: Color(0xFF101317),
    info: Color(0xFF5E6E84),
    onInfo: Color(0xFFF5F7F9),
    dangerInk: Color(0xFFE6EAEF),
    live: Color(0xFF1CA34E),
    dutyOn: Color(0xFF136F36),
    offline: Color(0xFFA04A08),
    confirm: Color(0xFF128039),
    onStatus: Color(0xFFF5F7F9),
    noticeBg: Color(0xFF2A2313),
    noticeBorder: Color(0xFFB86505),
    noticeInk: Color(0xFFF3C76A),
    conflictBg: Color(0xFF231C36),
    conflictBorder: Color(0xFF7E57C2),
    conflictInk: Color(0xFFC9B8F5),
    conflict: Color(0xFF5E35B1),
    animal: Color(0xFF7E4DF0),
    person: Color(0xFF2460F5),
    vehicle: Color(0xFF0B84BA),
    obstruction: Color(0xFFB86505),
    textMid: Color(0xFFC3CAD3),
    hint: Color(0xFFA3ADBA),
    infoInk: Color(0xFFA3ADBA),
    line: Color(0xFF2A313A),
    chip: Color(0xFF222830),
    stale: Color(0xFF7C8796),
    glass: Color(0x24000000),
    okBg: Color(0xFF12261A),
    okBorder: Color(0xFF2F6B45),
    okInk: Color(0xFF6CCB8B),
    bubbleDanger: Color(0xFFD62226),
    bubbleWarn: Color(0xFFCB8309),
    dangerTint: Color(0xFF14181D),
    warnTint: Color(0xFF14181D),
    agingTint: Color(0xFF14181D),
    agingBorder: Color(0xFFB86505),
    agingInk: Color(0xFFF3C76A),
    trackMuted: Color(0xFF4A5563),
    mapGrid: Color(0xFF1B2026),
    mapRing: Color(0xFF252C35),
    trackShine: Color(0xFFA9C4FF),
    pointerShadow: Color(0x66000000),
    pinRing: Color(0xFFC3CAD3),
    pinShadow: Color(0x66000000),
    pendingFill: Color(0xFF2A2313),
    onPending: Color(0xFFF3C76A),
    conflictIcon: Color(0xFFA992EA),
    logoDisc: Color(0xFFB4BBC5),
    shade: Color(0xFF000000),
    photo: Color(0xFF454B54),
    onPhoto: Color(0xFFE6EAEF),
    splashBg: Color(0xFF0E1115),
    splashInk: Color(0xFFE6EAEF),
    dark: true,
  );

  /// The palette of the theme around [context].
  static Palette of(BuildContext context) {
    final theme = Theme.of(context);
    return theme.extension<Palette>() ?? (theme.brightness == Brightness.dark ? night : day);
  }

  /// Second-line words on a filled alert colour: [on], softened by day. Not at
  /// night, where the fills are too dim to spare the contrast.
  Color soft(Color on, [double dayAlpha = 0.85]) => dark ? on : on.withValues(alpha: dayAlpha);

  @override
  Palette copyWith() => this;

  /// Day and night switch at once: nothing on screen fades or moves.
  @override
  Palette lerp(Palette? other, double t) => t < 0.5 ? this : other ?? this;
}
