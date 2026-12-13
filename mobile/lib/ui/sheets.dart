// Bottom sheets, cards with rounded tops (after the design reference):
//   showReportSheet   - what is it (4 types), then how bad (2 severities): two taps
//   showHazardList    - active hazards as a timeline, most urgent first
//   showHazardDetail  - everything about one hazard, with "Mark as cleared"
//                       and, for the driver's own fresh report, "Remove my report"
//   confirmRetract    - "Remove your report?" before anything is written
//   showTrainList     - other trains on the line, nearest first
//   showTrainDetail   - driver, train number, service, speed, age and distance

import 'package:flutter/material.dart';

import '../driver.dart';
import '../l10n/app_localizations.dart';
import '../lifecycle.dart';
import '../locale_store.dart';
import '../trains.dart';
import '../warning.dart';
import 'palette.dart';
import 'theme.dart';

Future<T?> _sheet<T>(
  BuildContext context,
  Widget Function(BuildContext) body,
) => showModalBottomSheet<T>(
  context: context,
  isScrollControlled: true,
  shape: const RoundedRectangleBorder(
    borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
  ),
  builder: (ctx) => SafeArea(
    top: false,
    child: ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(ctx).size.height * 0.85,
      ),
      child: body(ctx),
    ),
  ),
);

/// "Cancel    Title" row at the top of each sheet.
class _Header extends StatelessWidget {
  final String left, title;
  final VoidCallback? onLeft; // default: close the sheet
  const _Header(this.left, this.title, {this.onLeft});
  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 10, 8, 2),
      child: Column(
        children: [
          Container(
            width: 36,
            height: 4,
            decoration: BoxDecoration(
              color: p.border,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(height: 6),
          SizedBox(
            height: 44,
            child: Stack(
              alignment: Alignment.center,
              children: [
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                    onPressed: onLeft ?? () => Navigator.pop(context),
                    child: Text(
                      left,
                      style: TextStyle(fontSize: 15, color: p.blue),
                    ),
                  ),
                ),
                Text(title, style: p.title),
              ],
            ),
          ),
          Divider(height: 1, color: p.border),
        ],
      ),
    );
  }
}

Widget _choiceRow(
  Palette p, {
  required Widget lead,
  required String title,
  required String hint,
  required VoidCallback onTap,
}) => InkWell(
  onTap: onTap,
  child: Padding(
    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
    child: Row(
      children: [
        lead,
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: p.bodyStrong),
              Text(hint, style: p.small),
            ],
          ),
        ),
        Icon(Icons.chevron_right_rounded, color: p.textDim, size: 22),
      ],
    ),
  ),
);

/// How bad is it: two large buttons, one tap. Shared by both report paths.
Widget _severityStep(BuildContext ctx, HazardType t, {VoidCallback? onBack}) {
  final l10n = AppLocalizations.of(ctx)!;
  final p = Palette.of(ctx);
  return Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      _Header(
        onBack == null ? l10n.btnCancel : 'Back',
        localizedHazardType(l10n, t.id),
        onLeft: onBack,
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 10),
        child: Row(
          children: [
            iconCircle(t.icon, p.typeColour(t.id), size: 36),
            const SizedBox(width: 10),
            Text(l10n.reportHowBad, style: p.body),
          ],
        ),
      ),
      for (final s in severities)
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
          child: SizedBox(
            width: double.infinity,
            height: 76,
            child: FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: p.severityColour(s.id),
                foregroundColor: p.onSeverity(s.id),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(18),
                ),
              ),
              onPressed: () => Navigator.pop(ctx, (t.id, s.id)),
              child: Row(
                children: [
                  Icon(s.icon, size: 30),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          s.id == 'blocked' ? l10n.severityBlocked : l10n.severityNear,
                          style: const TextStyle(
                            fontFamily: defaultFontFamily,
                            fontSize: 17,
                            fontWeight: FontWeight.w600,
                            fontFamilyFallback: scriptFontFallbacks,
                          ),
                        ),
                        Text(
                          s.id == 'blocked' ? l10n.severityBlockedHint : l10n.severityNearHint,
                          style: const TextStyle(
                            fontFamily: defaultFontFamily,
                            fontSize: 13,
                            fontWeight: FontWeight.w500,
                            fontFamilyFallback: scriptFontFallbacks,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      const SizedBox(height: 4),
    ],
  );
}

/// Returns (object_type, severity), or null if cancelled. With [type] given
/// (a quick-report button), it opens straight at the severity step.
Future<(String, String)?> showReportSheet(
  BuildContext context, {
  required double accuracyM,
  HazardType? type,
}) {
  if (type != null) {
    return _sheet<(String, String)>(context, (ctx) => _severityStep(ctx, type));
  }
  HazardType? picked;
  return _sheet<(String, String)>(
    context,
    (ctx) => StatefulBuilder(
      builder: (ctx, setSheet) {
        final t = picked;
        if (t != null) {
          return _severityStep(
            ctx,
            t,
            onBack: () => setSheet(() => picked = null),
          );
        }
        // Step 1: what is it.
        final l10n = AppLocalizations.of(ctx)!;
        final p = Palette.of(ctx);
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _Header(l10n.btnCancel, l10n.reportHazardTitle),
            Padding(
              padding: const EdgeInsets.only(top: 10, bottom: 4),
              child: Text(
                '${l10n.reportWhatIsIt}  ·  ±${accuracyM.toStringAsFixed(0)} m',
                style: p.small,
              ),
            ),
            for (final type in hazardTypes)
              _choiceRow(
                p,
                lead: iconCircle(type.icon, p.typeColour(type.id), size: 46),
                title: localizedHazardType(l10n, type.id),
                hint: type.hint,
                onTap: () => setSheet(() => picked = type),
              ),
            const SizedBox(height: 10),
          ],
        );
      },
    ),
  );
}

/// One row of the hazard list: the hazard, plus distance, direction and alert
/// level when the train's position is known.
class HazardRow {
  final Hazard hazard;
  final double? distanceM;
  final bool? ahead; // null: heading unknown
  final bool alongTrack;

  const HazardRow(
    this.hazard,
    this.distanceM,
    this.ahead, {
    this.alongTrack = false,
  });

  /// Alert level this hazard is at for this train (none if behind or no GPS).
  AlertLevel get level => distanceM == null || ahead == false
      ? AlertLevel.none
      : alertLevel(distanceM!, blocked: hazard.blocked);

  /// "5 m" or "?" without GPS.
  String get distance => distanceM == null ? '?' : formatDistance(distanceM!);

  String get direction => distanceM == null
      ? 'Distance unknown (no GPS)'
      : ahead == null
      ? (alongTrack
            ? 'Along the line (direction unknown)'
            : 'Direction unknown (not moving)')
      : (ahead! ? (alongTrack ? 'Ahead along the line' : 'Ahead') : 'Behind');

  /// One line: "1.8 km along the line", "1.8 km ahead", "5 m, direction unknown".
  String get where => distanceM == null
      ? direction
      : alongTrack
      ? '$distance along the line${ahead == null ? '' : (ahead! ? '' : ' (behind)')}'
      : (ahead == null
            ? '$distance, direction unknown'
            : '$distance ${ahead! ? 'ahead' : 'behind'}');
}

/// Timeline of active hazards. Returns the one tapped, or null.
Future<Hazard?> showHazardList(
  BuildContext context, {
  required List<HazardRow> rows,
}) {
  final now = DateTime.now();
  return _sheet<Hazard>(context, (ctx) {
    final p = Palette.of(ctx);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const _Header('Close', 'Active hazards'),
        if (rows.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 24, 24, 36),
            child: Text('No reports in the last 30 minutes.', style: p.body),
          )
        else
          Flexible(
            child: ListView.builder(
              shrinkWrap: true,
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 16),
              itemCount: rows.length,
              itemBuilder: (_, i) {
                final r = rows[i];
                final t = typeInfo(r.hazard.objectType);
                final s = severityInfo(r.hazard);
                final time = r.hazard.time;
                return InkWell(
                  onTap: () => Navigator.pop(ctx, r.hazard),
                  child: IntrinsicHeight(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // Timeline: icon, with a line down to the next one.
                        Column(
                          children: [
                            iconCircle(
                              t.icon,
                              r.level == AlertLevel.none ? p.typeColour(t.id) : p.level(r.level),
                              size: 40,
                              on: r.level != AlertLevel.none ? p.onLevel(r.level) : null,
                            ),
                            if (i < rows.length - 1)
                              Expanded(
                                child: Container(width: 2, color: p.border),
                              ),
                          ],
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.only(top: 1, bottom: 18),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        '${t.label}  ·  ${r.distance}',
                                        style: p.bodyStrong,
                                      ),
                                    ),
                                    if (r.hazard.pendingSend)
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 7,
                                          vertical: 2,
                                        ),
                                        decoration: BoxDecoration(
                                          color: p.noticeBg,
                                          borderRadius: BorderRadius.circular(
                                            8,
                                          ),
                                          border: Border.all(
                                            color: p.noticeBorder,
                                          ),
                                        ),
                                        child: Text(
                                          'not yet sent',
                                          style: TextStyle(
                                            color: p.noticeInk,
                                            fontSize: 10,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                                Text(
                                  '${t.label}  ·  ${r.distance}',
                                  style: p.bodyStrong,
                                ),
                                Text(
                                  '${s.label}  ·  ${r.direction}',
                                  style: p.small.copyWith(
                                    color: p.levelInk(r.level),
                                  ),
                                ),
                                Text(
                                  time == null
                                      ? 'Reported: time unknown'
                                      : 'Reported ${hhmm(time)}  ·  ${ago(time, now)}'
                                            '${r.hazard.reportedBy == 'auto' ? '  ·  camera' : ''}',
                                  style: p.small,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
      ],
    );
  });
}

Widget _fact(Palette p, IconData icon, String text, {Color? colour}) => Padding(
  padding: const EdgeInsets.symmetric(vertical: 6),
  child: Row(
    children: [
      Icon(icon, size: 18, color: p.blue),
      const SizedBox(width: 12),
      Expanded(
        child: Text(text, style: p.body.copyWith(color: colour ?? p.text)),
      ),
    ],
  ),
);

/// What the driver chose in [showHazardDetail].
///
/// Deliberately two separate acts. [cleared] says the line is safe and needs
/// votes; [retract] says "I was wrong" and claims nothing about the line.
enum HazardDetailAction { cleared, retract }

/// Everything the driver needs about one hazard. Returns the action chosen,
/// or null if the sheet was closed. "Remove my report" is offered only when
/// [canRetract] is true (lifecycle.dart decides; firestore.rules enforces).
Future<HazardDetailAction?> showHazardDetail(
  BuildContext context, {
  required HazardRow row,
  bool canRetract = false,
}) async {
  final h = row.hazard;
  final t = typeInfo(h.objectType);
  final s = severityInfo(h);
  final time = h.time;
  return _sheet<HazardDetailAction>(context, (ctx) {
    final p = Palette.of(ctx);
    final none = row.level == AlertLevel.none;
    final colour = none ? p.typeColour(t.id) : p.level(row.level);
    final on = none ? p.onStatus : p.onLevel(row.level);
    return SingleChildScrollView(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const _Header('Close', 'Hazard'),
          const SizedBox(height: 16),
          iconCircle(t.icon, colour, size: 68, on: on),
          const SizedBox(height: 10),
          Text(t.label, style: p.title.copyWith(fontSize: 18)),
          const SizedBox(height: 6),
          // Severity chip.
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
            decoration: BoxDecoration(
              color: p.severityColour(s.id).withValues(alpha: 0.10),
              borderRadius: BorderRadius.circular(20),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(s.icon, size: 15, color: p.severityColour(s.id)),
                const SizedBox(width: 6),
                Text(
                  '${s.label}  ·  ${s.hint}',
                  style: p.small.copyWith(color: p.severityInk(s.id)),
                ),
              ],
            ),
          ),
          if (h.pendingSend) ...[
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
              decoration: BoxDecoration(
                color: p.noticeBg,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: p.noticeBorder),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.cloud_upload_outlined,
                    size: 15,
                    color: p.noticeInk,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    'not yet sent  ·  waiting for signal',
                    style: TextStyle(
                      color: p.noticeInk,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
          ],
          Container(
            margin: const EdgeInsets.fromLTRB(20, 16, 20, 4),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            decoration: BoxDecoration(
              color: p.surfaceHigh,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Column(
              children: [
                _fact(
                  p,
                  Icons.near_me_rounded,
                  row.where,
                  colour: none ? p.text : p.levelInk(row.level),
                ),
                _fact(
                  p,
                  Icons.schedule_rounded,
                  time == null
                      ? 'Time unknown'
                      : 'Reported ${ago(time, DateTime.now())}  (${hhmm(time)})',
                ),
                _fact(
                  p,
                  h.reportedBy == 'auto'
                      ? Icons.videocam_rounded
                      : Icons.person_rounded,
                  reporterText(h),
                ),
                if (h.cameraDistanceM != null)
                  _fact(
                  p,
                    Icons.straighten_rounded,
                    'Camera measured ${formatDistance(h.cameraDistanceM!)} to it',
                  ),
                _fact(
                  p,
                  Icons.verified_rounded,
                  confirmedCountLabel(h.confirmedCount),
                  colour: h.confirmedCount > 0 ? p.confirmedInk : p.textDim,
                ),
                _fact(
                  p,
                  Icons.visibility_off_rounded,
                  notSeenCountLabel(h.notSeenCount),
                  colour: p.textDim,
                ),
                if (h.isAutoReport && h.clearedVotesCount > 0)
                  _fact(
                  p,
                    Icons.how_to_vote_rounded,
                    '${h.clearedVotesCount} of $autoClearRequiredDrivers drivers marked cleared',
                    colour: p.blue,
                  ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(28, 10, 28, 14),
            child: Text(
              h.isAutoReport
                  ? 'Camera-reported hazards need $autoClearRequiredDrivers independent drivers to clear before leaving the map.'
                  : 'Clearing removes this warning for every train. Only clear it once the line is clear.',
              textAlign: TextAlign.center,
              style: p.small,
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: SizedBox(
              width: double.infinity,
              height: 52,
              child: FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: p.quietButton,
                  foregroundColor: p.onPill,
                  shape: const StadiumBorder(),
                ),
                onPressed: () => Navigator.pop(ctx, HazardDetailAction.cleared),
                child: Text(AppLocalizations.of(ctx)!.btnMarkCleared, style: p.button),
              ),
            ),
          ),
          // Retraction must not look like clearing: one says the line is
          // safe, the other says the report was wrong. A hurried tap on the
          // wrong one must not assert safety, so this is a quiet text button
          // set apart below the filled pill, with a different icon and colour,
          // and it confirms before anything is written.
          if (canRetract) ...[
            const SizedBox(height: 18),
            const Divider(height: 1, indent: 40, endIndent: 40),
            const SizedBox(height: 8),
            TextButton.icon(
              style: TextButton.styleFrom(
                foregroundColor: p.textDim,
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
              ),
              onPressed: () => Navigator.pop(ctx, HazardDetailAction.retract),
              icon: const Icon(Icons.undo_rounded, size: 20),
              label: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    AppLocalizations.of(ctx)!.retractRemoveMyReport,
                    style: p.body.copyWith(
                      color: p.textDim,
                      fontWeight: FontWeight.w600,
                      decoration: TextDecoration.underline,
                    ),
                  ),
                  Text(AppLocalizations.of(ctx)!.retractReportedByMistake, style: p.small),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  });
}

/// Asks before withdrawing the driver's own report. Returns true only on an
/// explicit "Remove report"; dismissing the dialogue keeps the report.
Future<bool> confirmRetract(BuildContext context, {required Hazard hazard}) async {
  final l10n = AppLocalizations.of(context)!;
  final label = localizedHazardType(l10n, hazard.objectType);
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(l10n.retractConfirmTitle),
      content: Text(l10n.retractConfirmBody(label)),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: Text(l10n.retractKeep),
        ),
        TextButton(
          style: TextButton.styleFrom(foregroundColor: Palette.of(ctx).dangerInk),
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(l10n.retractConfirm),
        ),
      ],
    ),
  );
  return ok ?? false;
}

/// Prompt shown after passing a hazard along the track: "Still there?"
/// with three answers: Cleared, Still there, Did not see.
Future<HazardPassAnswer?> showStillTherePrompt(
  BuildContext context, {
  required Hazard hazard,
}) {
  final l10n = AppLocalizations.of(context)!;
  final t = typeInfo(hazard.objectType);
  final s = severityInfo(hazard);
  final typeLabel = localizedHazardType(l10n, hazard.objectType);
  final sevLabel = localizedSeverity(l10n, hazard);
  return _sheet<HazardPassAnswer>(context, (ctx) {
    final p = Palette.of(ctx);
    return SingleChildScrollView(
      padding: const EdgeInsets.only(bottom: 18),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _Header(l10n.btnClose, l10n.promptStillThereTitle),
          const SizedBox(height: 12),
          iconCircle(t.icon, p.typeColour(t.id), size: 60, on: p.onStatus),
          const SizedBox(height: 10),
          Text(
            l10n.promptYouJustPassed(typeLabel),
            style: p.title.copyWith(fontSize: 18),
          ),
          const SizedBox(height: 6),
          Container(
            margin: const EdgeInsets.symmetric(horizontal: 20),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
            decoration: BoxDecoration(
              color: p.severityColour(s.id).withValues(alpha: 0.10),
              borderRadius: BorderRadius.circular(20),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(s.icon, size: 15, color: p.severityColour(s.id)),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    '$sevLabel  ·  ${hazard.isAutoReport ? 'Camera' : 'Driver'}${hazard.unitId != null ? ' (${hazard.unitId})' : ''}',
                    overflow: TextOverflow.ellipsis,
                    style: p.small.copyWith(color: p.severityInk(s.id)),
                  ),
                ),
              ],
            ),
          ),
          if (hazard.isAutoReport)
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 10, 24, 0),
              child: Text(
                hazard.clearedVotesCount > 0
                    ? '${hazard.clearedVotesCount} of $autoClearRequiredDrivers drivers marked cleared — your clear will remove it.'
                    : 'Camera report — needs $autoClearRequiredDrivers independent drivers to clear.',
                textAlign: TextAlign.center,
                style: p.small.copyWith(
                  color: p.blue,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          const SizedBox(height: 18),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Column(
              children: [
                SizedBox(
                  width: double.infinity,
                  height: 52,
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: p.confirm,
                      foregroundColor: p.onStatus,
                      shape: const StadiumBorder(),
                    ),
                    onPressed: () =>
                        Navigator.pop(ctx, HazardPassAnswer.cleared),
                    icon: const Icon(Icons.check_circle_rounded),
                    label: Text(l10n.answerCleared, style: p.button),
                  ),
                ),
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  height: 52,
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: p.warn,
                      foregroundColor: p.onWarn,
                      shape: const StadiumBorder(),
                    ),
                    onPressed: () =>
                        Navigator.pop(ctx, HazardPassAnswer.stillThere),
                    icon: const Icon(Icons.warning_amber_rounded),
                    label: Text(l10n.answerStillThere, style: p.button),
                  ),
                ),
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  height: 52,
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: p.text,
                      side: BorderSide(color: p.border, width: 1.5),
                      shape: const StadiumBorder(),
                    ),
                    onPressed: () =>
                        Navigator.pop(ctx, HazardPassAnswer.didNotSee),
                    icon: Icon(
                      Icons.visibility_off_rounded,
                      color: p.textDim,
                    ),
                    label: Text(l10n.answerDidNotSee, style: p.button),
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(28, 12, 28, 0),
            child: Text(
              l10n.promptDidNotSeeHint,
              textAlign: TextAlign.center,
              style: p.small,
            ),
          ),
        ],
      ),
    );
  });
}

/// Details of another train on the line when its marker or list row is tapped.
Future<void> showTrainDetail(
  BuildContext context, {
  required OtherTrain train,
  required double? distanceM,
  double? alongTrackM,
  TrainConflictInfo? conflictInfo,
}) {
  final now = DateTime.now();
  final live = train.isLive(now);
  final isApproaching = conflictInfo?.conflict == TrainConflict.approaching;
  final isOtherLine = conflictInfo?.conflict == TrainConflict.otherLine;
  final kmh = train.speedKmh;
  final distText = isOtherLine
      ? (distanceM == null
            ? 'Distance unknown (other line)'
            : '${formatDistance(distanceM)} (other line)')
      : (alongTrackM != null
            ? '${formatDistance(alongTrackM)} along the line from your train'
            : (distanceM == null
                  ? 'Distance unknown (no GPS)'
                  : '${formatDistance(distanceM)} (straight-line) from your train'));
  return _sheet<void>(context, (ctx) {
    final p = Palette.of(ctx);
    final (colour, on, ink) = p.train(approaching: isApproaching, live: live);
    return SingleChildScrollView(
      padding: const EdgeInsets.only(bottom: 18),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const _Header('Close', 'Train on the line'),
          if (isApproaching) ...[
            Container(
              margin: const EdgeInsets.fromLTRB(20, 10, 20, 4),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: p.conflictBg,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: p.conflictBorder, width: 1.5),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        Icons.warning_amber_rounded,
                        color: p.conflictIcon,
                        size: 22,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          AppLocalizations.of(ctx)!.advisoryTrainConflict,
                          style: p.title.copyWith(
                            color: p.conflictInk,
                            fontSize: 13,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.5,
                          ),
                        ),
                      ),
                      if (conflictInfo!.isDirectionUnknown)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: p.conflictIcon.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            'direction unknown',
                            style: TextStyle(
                              color: p.conflictInk,
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    AppLocalizations.of(ctx)!.advisoryOpposingTrain,
                    style: p.bodyStrong.copyWith(
                      color: p.conflictInk,
                      fontSize: 13,
                    ),
                  ),
                  const SizedBox(height: 8),
                  _conflictDetailRow(
                    p,
                    AppLocalizations.of(ctx)!.advisoryAlongTrackGap,
                    formatDistance(
                      conflictInfo.alongTrackGapM ?? alongTrackM ?? 0,
                    ),
                  ),
                  _conflictDetailRow(
                    p,
                    AppLocalizations.of(ctx)!.advisoryClosingSpeed,
                    conflictInfo.closingSpeedKmh == null
                        ? 'unknown'
                        : '${conflictInfo.closingSpeedKmh} km/h',
                  ),
                  _conflictDetailRow(
                    p,
                    AppLocalizations.of(ctx)!.advisoryTimeToMeet,
                    conflictInfo.timeToMeetText,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    AppLocalizations.of(ctx)!.advisoryDisclaimer,
                    style: p.small.copyWith(
                      color: p.conflictIcon,
                      fontSize: 11,
                      fontStyle: FontStyle.italic,
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 12),
          iconCircle(Icons.train_rounded, colour, size: 68, on: on),
          const SizedBox(height: 10),
          Text(
            train.trainNo.isEmpty ? train.unitId : 'Train ${train.trainNo}',
            style: p.title.copyWith(fontSize: 18),
          ),
          const SizedBox(height: 6),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
            decoration: BoxDecoration(
              color: colour.withValues(alpha: 0.10),
              borderRadius: BorderRadius.circular(20),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  train.service == Service.up
                      ? Icons.north_east
                      : Icons.south_west,
                  size: 15,
                  color: ink,
                ),
                const SizedBox(width: 6),
                Text(
                  '${train.service.short}  ·  ${train.service.label}',
                  style: p.small.copyWith(color: ink),
                ),
              ],
            ),
          ),
          Container(
            margin: const EdgeInsets.fromLTRB(20, 16, 20, 4),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            decoration: BoxDecoration(
              color: p.surfaceHigh,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Column(
              children: [
                _fact(
                  p,
                  Icons.person_rounded,
                  train.driverName.isEmpty
                      ? 'Driver not given'
                      : train.driverName,
                ),
                _fact(
                  p,
                  Icons.confirmation_number_outlined,
                  'Train ${train.trainNo.isEmpty ? '—' : train.trainNo}  ·  ${train.unitId}',
                ),
                _fact(
                  p,
                  train.service == Service.up
                      ? Icons.north_east
                      : Icons.south_west,
                  'Direction: ${train.service.short} (${train.service.label})',
                ),
                _fact(
                  p,
                  Icons.speed_rounded,
                  kmh == null ? 'Speed unknown' : '$kmh km/h',
                ),
                _fact(
                  p,
                  Icons.schedule_rounded,
                  '${trainUpdatedAgo(train.lastSeen, now)}${live ? '' : '  ·  stale'}',
                  colour: live ? p.text : p.textDim,
                ),
                _fact(p, Icons.straighten_rounded, distText),
              ],
            ),
          ),
        ],
      ),
    );
  });
}

Widget _conflictDetailRow(Palette p, String label, String value) => Padding(
  padding: const EdgeInsets.symmetric(vertical: 2),
  child: Row(
    mainAxisAlignment: MainAxisAlignment.spaceBetween,
    children: [
      Text(
        label,
        style: TextStyle(color: p.conflictInk, fontSize: 12),
      ),
      Text(
        value,
        style: TextStyle(
          color: p.conflictInk,
          fontSize: 12,
          fontWeight: FontWeight.w700,
        ),
      ),
    ],
  ),
);

/// Lists active trains on the line, nearest first. Returns the one tapped, or null.
Future<OtherTrain?> showTrainList(
  BuildContext context, {
  required List<OtherTrain> trains,
  required double? fromLat,
  required double? fromLon,
  Map<String, double>? alongTrackDistances,
  Map<String, TrainConflictInfo>? conflicts,
}) {
  final now = DateTime.now();
  return _sheet<OtherTrain>(context, (ctx) {
    final p = Palette.of(ctx);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const _Header('Close', 'Trains on the line'),
        if (trains.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 24, 24, 36),
            child: Text(
              'No other trains active in the last 5 minutes.',
              style: p.body,
            ),
          )
        else
          Flexible(
            child: ListView.separated(
              shrinkWrap: true,
              padding: const EdgeInsets.fromLTRB(20, 10, 20, 18),
              itemCount: trains.length,
              separatorBuilder: (_, _) =>
                  Divider(height: 1, color: p.border),
              itemBuilder: (_, i) {
                final t = trains[i];
                final live = t.isLive(now);
                final conflict = conflicts?[t.unitId];
                final isApproaching =
                    conflict?.conflict == TrainConflict.approaching;
                final isOtherLine =
                    conflict?.conflict == TrainConflict.otherLine;
                final alongDist = alongTrackDistances?[t.unitId];
                final dist = t.distanceFrom(fromLat, fromLon);

                String distLabel;
                if (isOtherLine) {
                  distLabel = dist == null
                      ? 'other line'
                      : '${formatDistance(dist)} (other line)';
                } else if (alongDist != null) {
                  distLabel = '${formatDistance(alongDist)} along line';
                } else {
                  distLabel = dist == null ? '? away' : formatDistance(dist);
                }

                final kmh = t.speedKmh;
                final speedLabel = kmh == null ? '' : '  ·  $kmh km/h';
                final driverLabel = t.driverName.isEmpty
                    ? t.unitId
                    : '${t.driverName} (${t.unitId})';
                final (circleColor, on, _) = p.train(approaching: isApproaching, live: live);

                return InkWell(
                  onTap: () => Navigator.pop(ctx, t),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Row(
                      children: [
                        iconCircle(
                          Icons.train_rounded,
                          circleColor,
                          size: 42,
                          on: live ? on : null,
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '${t.trainLabel}  ·  $distLabel$speedLabel',
                                style: p.bodyStrong,
                              ),
                              if (isApproaching)
                                Padding(
                                  padding: const EdgeInsets.only(
                                    top: 2,
                                    bottom: 2,
                                  ),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                      vertical: 2,
                                    ),
                                    decoration: BoxDecoration(
                                      color: p.conflictBg,
                                      borderRadius: BorderRadius.circular(4),
                                    ),
                                    child: Text(
                                      'APPROACHING · ${formatDistance(conflict!.alongTrackGapM ?? 0)} · ${conflict.timeToMeetText}'
                                      '${conflict.isDirectionUnknown ? ' (dir unknown)' : ''}',
                                      style: TextStyle(
                                        color: p.conflictInk,
                                        fontSize: 10,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                ),
                              Text(driverLabel, style: p.small),
                              Text(
                                '${trainUpdatedAgo(t.lastSeen, now)}${live ? '' : '  ·  stale'}',
                                style: p.small,
                              ),
                            ],
                          ),
                        ),
                        Icon(
                          Icons.chevron_right_rounded,
                          color: p.textDim,
                          size: 22,
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
      ],
    );
  });
}
