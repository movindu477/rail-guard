// The status card on the map screen: the most urgent hazard ahead, or how far
// "clear" can be trusted when there is none (line_status.dart, the same rule as
// the bubble). Red at STOP, amber at CAUTION and when hazards cannot be
// checked; a plain card otherwise. Never CLEAR on a position or a feed too old
// to say so. Tap: the active-hazards list.

import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../line_status.dart';
import '../offline.dart' show staleAgeText;
import '../warning.dart';
import 'palette.dart';
import 'theme.dart';

class StatusCard extends StatelessWidget {
  final HazardWarning? warning;
  final LineStatus line;
  final int nearby; // active reports that are not ahead
  final String? gpsProblem; // why there is no fix, and what to do about it
  final (double, double)? position; // last fix, (lat, lon)
  final DateTime now;
  final VoidCallback? onTap;

  const StatusCard({
    super.key,
    required this.warning,
    required this.line,
    required this.now,
    this.nearby = 0,
    this.gpsProblem,
    this.position,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final l10n = AppLocalizations.of(context)!;
    final w = warning;
    var bg = p.surface;
    var filled = false; // red or amber: icon, tag and words are drawn on the fill
    var fg = p.text;
    var dim = p.textDim;
    Color? edge, tagInk;
    IconData icon;
    Color iconColour;
    String title, subtitle;
    var tag = '';

    if (w != null) {
      final typeLabel = localizedHazardType(l10n, w.hazard.objectType);
      final sevLabel = localizedSeverity(l10n, w.hazard);
      icon = typeInfo(w.hazard.objectType).icon;
      iconColour = p.level(w.level);
      tagInk = p.levelInk(w.level);
      if (w.onAnotherLine) {
        title = '$typeLabel  ·  ${formatDistance(w.distanceM)}';
        subtitle = '$sevLabel  ·  on another line';
      } else if (w.alongTrack) {
        title = '$typeLabel  ·  ${formatDistance(w.distanceM)} along the line';
        subtitle = '$sevLabel  ·  ${w.headingKnown ? l10n.stopAhead : l10n.stopDirectionUnknown}';
      } else {
        title = '$typeLabel  ·  ${formatDistance(w.distanceM)}';
        subtitle = '$sevLabel  ·  ${w.headingKnown ? l10n.stopAhead : l10n.stopDirectionUnknown}';
      }
      tag = localizedAlertLevel(l10n, w.level);
      if (w.level == AlertLevel.stop || w.level == AlertLevel.caution) {
        bg = iconColour;
        filled = true;
        fg = p.onLevel(w.level);
        dim = p.soft(fg);
      }
    } else {
      final age = line.age;
      switch (line.state) {
        case LineState.noSignal:
          title = l10n.statusCannotCheckNoSignal;
          subtitle = age == null ? line.detail : l10n.statusCachedDataOnly(staleAgeText(age));
          icon = Icons.signal_wifi_off_rounded;
        case LineState.notChecked:
          title = l10n.statusNotChecked;
          subtitle = line.detail;
          icon = Icons.cloud_off_rounded;
        case LineState.positionLost:
          title = l10n.statusPositionLost;
          subtitle = [
            age == null ? l10n.statusNoGpsFix : l10n.statusNoPositionFor(ageText(age)),
            ?gpsProblem,
          ].join(' · ');
          icon = Icons.gps_off_rounded;
        case LineState.clearOld:
          title = l10n.statusNoHazardsAhead;
          subtitle = l10n.statusPositionOld(ageText(age!));
          tag = l10n.statusClearTag;
          icon = Icons.history_rounded;
        case LineState.clear:
          title = l10n.statusNoHazardsAhead;
          subtitle = [
            l10n.statusLineClear3km,
            if (nearby > 0) '$nearby active report${nearby == 1 ? '' : 's'} nearby',
          ].join(' · ');
          tag = l10n.statusClearTag;
          icon = Icons.verified_user_rounded;
      }
      // The bubble's colours for the two position states.
      switch (line.state) {
        case LineState.noSignal || LineState.notChecked:
          iconColour = bg = p.warn;
          filled = true;
          fg = p.onWarn;
          dim = p.soft(fg, 0.9);
        case LineState.positionLost:
          bg = p.chip;
          edge = p.fieldBorder;
          iconColour = p.textDim;
        case LineState.clearOld:
          bg = p.noticeBg;
          edge = p.agingBorder;
          iconColour = p.agingInk;
        case LineState.clear:
          iconColour = p.blue;
      }
    }
    final lost = line.state == LineState.positionLost;
    final infoColour = filled ? fg : (edge != null ? dim : p.blue);

    return Material(
      color: bg,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: edge == null ? BorderSide.none : BorderSide(color: edge),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 12, 12, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  filled
                      ? Container(
                          width: 40,
                          height: 40,
                          decoration: BoxDecoration(color: p.glass, shape: BoxShape.circle),
                          child: Icon(icon, color: fg, size: 22),
                        )
                      : iconCircle(icon, iconColour, size: 40),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: fg),
                        ),
                        Text(
                          subtitle,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 13, color: dim),
                        ),
                      ],
                    ),
                  ),
                  if (tag.isNotEmpty)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                      decoration: BoxDecoration(
                        color: filled ? p.glass : iconColour.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        tag,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.5,
                          color: filled ? fg : (tagInk ?? iconColour),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Padding(
                padding: const EdgeInsets.only(left: 52),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.calendar_today_rounded, size: 13, color: dim),
                        const SizedBox(width: 5),
                        Text(dayLabel(now), style: TextStyle(fontSize: 12, color: dim)),
                        const SizedBox(width: 14),
                        Icon(Icons.schedule_rounded, size: 14, color: dim),
                        const SizedBox(width: 5),
                        Text(hhmm(now), style: TextStyle(fontSize: 12, color: dim)),
                      ],
                    ),
                    if (position case (final lat, final lon)) ...[
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          Icon(Icons.location_on_outlined, size: 14, color: infoColour),
                          const SizedBox(width: 5),
                          Flexible(
                            child: Text(
                              '${lost ? 'Last known' : 'Coordinates'}: ${lat.toStringAsFixed(5)} N, '
                              '${lon.toStringAsFixed(5)} E',
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 12, color: infoColour),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
