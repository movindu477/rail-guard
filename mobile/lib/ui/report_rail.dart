// The one-tap report rail on the left of the map: Animal, Person, Vehicle,
// Obstruction.
//
// Every button must always be reachable. The rail gets whatever height is left
// between the top bar and the status panel, and that changes: the corridor
// band, a banner or a train warning makes the panel taller. A fixed column
// once lost 44 px there and cut off Obstruction. So: one column when it fits,
// two columns of two when it does not, and scaled down rather than cut off if
// even that is too tall. Never clipped.

import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../locale_store.dart';
import 'palette.dart';
import 'theme.dart';

/// Height the single column needs at full size, label included. Below it, the
/// rail goes to two columns.
const double reportRailColumnHeight = 336;

/// Width of one button, label included. The rail is 4 px of padding either
/// side of one or two of these.
const double reportButtonWidth = 72;

class ReportRail extends StatelessWidget {
  final void Function(HazardType type)? onReport; // null while a report is saving
  const ReportRail({super.key, required this.onReport});

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final l10n = AppLocalizations.of(context)!;

    Widget button(HazardType t) => InkWell(
          key: Key('report-${t.id}'),
          borderRadius: BorderRadius.circular(14),
          onTap: onReport == null ? null : () => onReport!(t),
          child: SizedBox(
            width: reportButtonWidth,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 3),
              child: Column(
                children: [
                  iconCircle(t.icon, p.typeColour(t.id), size: 40),
                  const SizedBox(height: 4),
                  // Shrunk to fit, never cut: "Obstruc…" is not a word a
                  // driver should have to guess at.
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(localizedHazardType(l10n, t.id), style: p.label, maxLines: 1, softWrap: false),
                  ),
                ],
              ),
            ),
          ),
        );

    final title = SizedBox(
      width: reportButtonWidth, // a long translation shrinks rather than widening the rail
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(
          l10n.btnReport,
          maxLines: 1,
          style: TextStyle(
            fontSize: 9,
            letterSpacing: 0.6,
            color: p.textDim,
            fontFamilyFallback: scriptFontFallbacks,
          ),
        ),
      ),
    );

    return LayoutBuilder(
      builder: (context, box) {
        final oneColumn = box.maxHeight >= reportRailColumnHeight;
        final rows = oneColumn
            ? [for (final t in hazardTypes) [t]]
            : [
                for (var i = 0; i < hazardTypes.length; i += 2)
                  hazardTypes.sublist(i, i + 2 > hazardTypes.length ? hazardTypes.length : i + 2),
              ];
        final rail = Container(
          key: const Key('report-rail'),
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 1),
          decoration: BoxDecoration(
            color: p.surface,
            borderRadius: BorderRadius.circular(22),
            border: p.cardEdge,
            boxShadow: p.cardShadow,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              title,
              const SizedBox(height: 4),
              for (final row in rows)
                Row(mainAxisSize: MainAxisSize.min, children: [for (final t in row) button(t)]),
            ],
          ),
        );
        // Scaled down, never cut off, if even two columns are too tall.
        return FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: rail);
      },
    );
  }
}
