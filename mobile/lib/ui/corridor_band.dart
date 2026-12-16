// Elephant corridor band on the status area. Silent by design: a corridor is a
// standing condition of the line, not an event, and a driver who runs the route
// nightly must not be alerted on every trip. No sound, no speech, no alarm,
// and no screen-reader announcement.
//
// It informs and never instructs: where the corridor is, never what speed to
// run at. Speed on Sri Lanka Railways is set by SLR.
//
// It never outranks a hazard: neutral colours (no red, no amber), below the
// status card, and gone while a BRAKE NOW is showing.
//
// Not in the bubble, by decision rather than oversight: the bubble carries one
// kind of message, whether there is something on the line. A corridor would sit
// there for kilometres as a second kind, and dilute the one that needs action.
//
// In English, Sinhala and Tamil (corridor* in lib/l10n). Corridor and place
// names stay as the source gives them.

import 'package:flutter/material.dart';

import '../corridors.dart';
import '../l10n/app_localizations.dart';
import '../locale_store.dart';
import '../warning.dart';
import 'palette.dart';

/// The notice to show, or null. A BRAKE NOW wins outright.
CorridorNotice? corridorNoticeToShow(CorridorNotice? notice, AlertLevel? warning) =>
    warning == AlertLevel.stop ? null : notice;

/// "300 m", "4.2 km", "27 km". Rounded, never more precise than the source.
String corridorDistance(double m) {
  final hundreds = (m / 100).round() * 100;
  if (hundreds < 1000) return '$hundreds m';
  final km = m / 1000;
  if (km >= 10) return '${km.round()} km';
  final one = (km * 10).round() / 10;
  return one == one.roundToDouble() ? '${one.round()} km' : '${one.toStringAsFixed(1)} km';
}

/// The band's main line. [positionLive] false: the last distance is out of
/// date, so none is given; the corridor itself is still there.
String corridorBandText(AppLocalizations l10n, CorridorNotice n, {required bool positionLive}) {
  final m = positionLive ? n.metres : null;
  switch (n.phase) {
    case CorridorPhase.approaching:
      if (m == null) return l10n.corridorAhead;
      if (m < 100) return l10n.corridorStarting;
      return l10n.corridorIn(corridorDistance(m));
    case CorridorPhase.inside:
      if (m == null) return l10n.corridorInside;
      if (m < 100) return l10n.corridorEnding;
      return l10n.corridorNext(corridorDistance(m));
    case CorridorPhase.away:
    case CorridorPhase.left:
      throw ArgumentError('no band for ${n.phase}');
  }
}

/// The small lines under it: which corridor, then whose figures.
String corridorBandDetail(AppLocalizations l10n, ElephantCorridor c) =>
    '${c.name}\n${[c.source, if (c.extentInferred) l10n.corridorExtentEstimated].join('  ·  ')}';

class CorridorBand extends StatelessWidget {
  final CorridorNotice notice;
  final bool positionLive;
  const CorridorBand({super.key, required this.notice, required this.positionLive});

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final l10n = AppLocalizations.of(context)!;
    const font = TextStyle(fontFamily: defaultFontFamily, fontFamilyFallback: scriptFontFallbacks);
    return Container(
      key: const Key('corridor-band'),
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: p.surfaceHigh,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: p.border),
      ),
      child: Row(
        children: [
          Icon(Icons.forest_outlined, size: 22, color: p.textDim),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  corridorBandText(l10n, notice, positionLive: positionLive),
                  style: font.copyWith(fontSize: 15, fontWeight: FontWeight.w600, color: p.text),
                ),
                Text(
                  corridorBandDetail(l10n, notice.corridor),
                  maxLines: 3, // the corridor, then the source and "extent estimated", which may wrap
                  overflow: TextOverflow.ellipsis,
                  style: font.copyWith(fontSize: 12, color: p.textDim),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
