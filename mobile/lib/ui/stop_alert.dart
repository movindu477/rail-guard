// STOP tier: takes over the whole screen until the driver acknowledges.
// Acknowledging silences the alarm and drops back to the status card; it does
// not clear the hazard (only "Mark as cleared" does).

import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../locale_store.dart';
import '../warning.dart';
import 'palette.dart';
import 'theme.dart';

class StopAlert extends StatelessWidget {
  final HazardWarning warning;
  final VoidCallback onAcknowledge;
  final bool simulated; // demo build: say so on the alert too
  const StopAlert({
    super.key,
    required this.warning,
    required this.onAcknowledge,
    this.simulated = false,
  });

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final l10n = AppLocalizations.of(context)!;
    final h = warning.hazard;
    final t = typeInfo(h.objectType);
    final time = h.time;
    final words = TextStyle(
      fontFamily: defaultFontFamily,
      fontWeight: FontWeight.w500,
      color: p.onDanger,
      fontFamilyFallback: scriptFontFallbacks,
    );
    return Material(
      color: p.danger,
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 20, 24, 20),
          child: Column(
            children: [
              if (simulated)
                Text(
                  'SIMULATED GPS  ·  demo',
                  style: words.copyWith(
                    fontSize: 12,
                    letterSpacing: 1.5,
                    color: p.soft(p.onDanger, 0.8),
                  ),
                ),
              const Spacer(),
              // Hazard icon in a circle, with a soft ring. The circle and the button
              // are card-coloured: at night dark on red, not a white glare.
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: p.onDanger.withValues(alpha: 0.2),
                ),
                child: Container(
                  width: 104,
                  height: 104,
                  decoration: BoxDecoration(shape: BoxShape.circle, color: p.surface),
                  child: Icon(t.icon, size: 56, color: p.danger),
                ),
              ),
              const SizedBox(height: 18),
              Text(
                h.blocked ? l10n.stopLineBlocked : l10n.stopNearLine,
                textAlign: TextAlign.center,
                style: words.copyWith(fontSize: 22, fontWeight: FontWeight.w600, letterSpacing: 1),
              ),
              Text(localizedHazardType(l10n, h.objectType), style: words.copyWith(fontSize: 16)),
              const SizedBox(height: 24),
              Text(
                formatDistance(warning.distanceM),
                style: words.copyWith(fontSize: 60, fontWeight: FontWeight.w700, height: 1),
              ),
              const SizedBox(height: 6),
              Text(
                warning.alongTrack
                    ? l10n.stopAlongLine
                    : (warning.onAnotherLine
                        ? 'ON ANOTHER LINE'
                        : (warning.headingKnown ? l10n.stopAhead : l10n.stopDirectionUnknown)),
                style: words.copyWith(fontSize: 16, fontWeight: FontWeight.w600, letterSpacing: 1.5),
              ),
              const SizedBox(height: 24),
              if (time != null)
                Text('Reported ${ago(time, DateTime.now())}', style: words.copyWith(fontSize: 15)),
              Text(
                reporterText(h),
                textAlign: TextAlign.center,
                style: words.copyWith(fontSize: 13, color: p.soft(p.onDanger)),
              ),
              const Spacer(),
              SizedBox(
                width: double.infinity,
                height: 60,
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: p.surface,
                    foregroundColor: p.dangerInk,
                    shape: const StadiumBorder(),
                  ),
                  onPressed: onAcknowledge,
                  child: Text(
                    l10n.btnAcknowledge,
                    style: const TextStyle(
                      fontFamily: defaultFontFamily,
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1,
                      fontFamilyFallback: scriptFontFallbacks,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
