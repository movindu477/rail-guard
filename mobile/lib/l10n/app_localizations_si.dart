// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Sinhala Sinhalese (`si`).
class AppLocalizationsSi extends AppLocalizations {
  AppLocalizationsSi([String locale = 'si']) : super(locale);

  @override
  String get alertStop => 'නවත්වන්න';

  @override
  String get alertCaution => 'අවවාදයයි';

  @override
  String get alertInfo => 'තොරතුරු';

  @override
  String get hazardAnimal => 'සතෙක්';

  @override
  String get hazardPerson => 'පුද්ගලයෙක්';

  @override
  String get hazardVehicle => 'වාහනයක්';

  @override
  String get hazardObstruction => 'බාධකයක්';

  @override
  String get severityBlocked => 'මාර්ගය අවහිරයි';

  @override
  String get severityBlockedHint => 'දුම්රියට ගමන් කළ නොහැක';

  @override
  String get severityNear => 'මාර්ගය අසල';

  @override
  String get severityNearHint => 'ප්‍රවේශමෙන් ගමන් කරන්න';

  @override
  String get stopHeadline => 'නවත්වන්න';

  @override
  String get stopLineBlocked => 'මාර්ගය අවහිරයි';

  @override
  String get stopNearLine => 'මාර්ගය අසල';

  @override
  String get stopAlongLine => 'දුම්රිය මාර්ගය දිගේ';

  @override
  String get stopAhead => 'ඉදිරියෙන්';

  @override
  String get stopDirectionUnknown => 'දිශාව නොදනී';

  @override
  String get btnAcknowledge => 'තහවුරු කරන්න';

  @override
  String get promptStillThereTitle => 'තවමත් එතැනද?';

  @override
  String promptYouJustPassed(String hazard) {
    return 'ඔබ දැන් පසු කළේ: $hazard';
  }

  @override
  String get answerCleared => 'ඉවත් වී ඇත';

  @override
  String get answerStillThere => 'තවමත් ඇත';

  @override
  String get answerDidNotSee => 'නොදුටුවෙමි';

  @override
  String get promptDidNotSeeHint =>
      '“නොදුටුවෙමි” තේරීමෙන් අනතුරු ඇඟවීම ඉවත් නොවේ.';

  @override
  String get btnReport => 'වාර්තා කරන්න';

  @override
  String get reportHazardTitle => 'අනතුරක් වාර්තා කරන්න';

  @override
  String get reportWhatIsIt => 'මාර්ගයේ ඇත්තේ කුමක්ද?';

  @override
  String get reportHowBad => 'තත්ත්වය කෙසේද?';

  @override
  String get btnCancel => 'අවලංගු කරන්න';

  @override
  String get btnClose => 'වසන්න';

  @override
  String get btnFollow => 'අනුගමනය';

  @override
  String get btnMarkCleared => 'ඉවත් කළ බව සලකුණු කරන්න';

  @override
  String get statusNoHazardsAhead => 'ඉදිරියේ අනතුරු නැත';

  @override
  String get statusLineClear3km => 'කි.මී. 3 ක් ඇතුළත මාර්ගය පැහැදිලිය';

  @override
  String get statusClearTag => 'පැහැදිලිය';

  @override
  String get statusCannotCheckNoSignal => 'පරීක්ෂා කළ නොහැක — signal නැත';

  @override
  String statusCachedDataOnly(String age) {
    return 'අවසන් යාවත්කාලීනය $age · පැරණි දත්ත පමණි';
  }

  @override
  String get statusNotChecked => 'අනතුරු පරීක්ෂා කර නැත';

  @override
  String get statusPositionLost => 'ස්ථානය අහිමියි';

  @override
  String get statusNoGpsFix => 'GPS ස්ථානයක් නැත';

  @override
  String statusNoPositionFor(String age) {
    return '$age ක් තිස්සේ ස්ථානයක් නැත';
  }

  @override
  String statusPositionOld(String age) {
    return 'ස්ථානය $age පැරණියි · එතැන් සිට මාර්ගය දැක නැත';
  }

  @override
  String bannerNoSignal(String age) {
    return 'Signal නැත — පෙන්වන අනතුරු අවසන් වරට යාවත්කාලීන කළේ $age.';
  }

  @override
  String get badgeNotYetSent => 'තවම යවා නැත';

  @override
  String get pendingWaitingSingle => 'වාර්තා 1 ක් යැවීමට රැඳී ඇත';

  @override
  String pendingWaitingPlural(int count) {
    return 'වාර්තා $count ක් යැවීමට රැඳී ඇත';
  }

  @override
  String get advisoryTrainConflict => 'දුම්රිය ගැටුම් අවවාදය';

  @override
  String get advisoryOpposingTrain =>
      'ප්‍රතිවිරුද්ධ දුම්රියක් ඔබේ මාර්ගයේ ළඟා වේ';

  @override
  String get advisoryAlongTrackGap => 'මාර්ගය දිගේ දුර';

  @override
  String get advisoryClosingSpeed => 'ඒකාබද්ධ වේගය';

  @override
  String get advisoryTimeToMeet => 'හමුවීමට ඇස්තමේන්තු කාලය';

  @override
  String get advisoryDisclaimer =>
      'මෙය උපදේශන දර්ශනයක් පමණි; token working, signalling හෝ interlocking වෙනුවට නොවේ.';

  @override
  String get signInTitle => 'ගිණුමට පිවිසෙන්න';

  @override
  String get signInSubtitle => 'විද්‍යුත් තැපෑල සහ මුරපදය ඇතුළත් කරන්න';

  @override
  String get btnSignIn => 'පිවිසෙන්න';

  @override
  String get driverDetailsTitle => 'රියදුරු විස්තර';

  @override
  String get createAccountTitle => 'ගිණුමක් සාදන්න';

  @override
  String get labelDriverDetails => 'රියදුරු විස්තර';

  @override
  String get labelTrainAssignment => 'දුම්රිය පැවරුම';

  @override
  String get labelDirection => 'ගමන් දිශාව';

  @override
  String get serviceUpDesc => 'කොළඹ දෙසට';

  @override
  String get serviceDownDesc => 'කොළඹ සිට';

  @override
  String get btnSaveChanges => 'වෙනස්කම් සුරකින්න';

  @override
  String get btnStartDuty => 'ලියාපදිංචි වී රාජකාරිය අරඹන්න';

  @override
  String get labelLanguage => 'භාෂාව';

  @override
  String get unreviewedTranslationNotice =>
      'Sinhala and Tamil text has not yet been checked by a native speaker.';

  @override
  String get retractRemoveMyReport => 'මගේ වාර්තාව ඉවත් කරන්න';

  @override
  String get retractReportedByMistake => 'වැරදීමකින් වාර්තා කළේ';

  @override
  String get retractConfirmTitle => 'ඔබේ වාර්තාව ඉවත් කරන්නද?';

  @override
  String retractConfirmBody(String hazard) {
    return 'මෙය වැරදීමකින් කළ ඔබේ \"$hazard\" වාර්තාව ආපසු ගනී. මාර්ගය පැහැදිලි බව මින් නොකියයි.\n\nවෙනත් දුම්රියවලට මේ ගැන තවදුරටත් අනතුරු ඇඟවීම් නොලැබේ. මාර්ගයේ යමක් ඇත්නම්, වාර්තාව තබා ගන්න.';
  }

  @override
  String get retractKeep => 'වාර්තාව තබා ගන්න';

  @override
  String get retractConfirm => 'වාර්තාව ඉවත් කරන්න';

  @override
  String get retractDone => 'ඔබේ වාර්තාව ඉවත් කරන ලදී';

  @override
  String get retractQueued =>
      'ඉවත් කිරීම දුරකථනයේ සුරකින ලදී; සංඥා ලැබුණු විට යවනු ලැබේ. එය ප්‍රතික්ෂේප වුවහොත් ඔබට දන්වනු ලැබේ.';

  @override
  String get retractNotAllowed =>
      'ඉවත් කළ නොහැක: වෙනත් රියදුරෙකු එය තහවුරු කර ඇත, නැතහොත් මිනිත්තු 5කට වඩා ගත වී ඇත. කිසිවක් වෙනස් නොකෙරිණි.';

  @override
  String get retractRefusedBanner =>
      'ඔබේ වාර්තාව ඉවත් කළ නොහැකි විය. එය තවමත් වෙනත් රියදුරන්ට පෙන්වයි.';

  @override
  String retractRefusedWhich(String hazard, String time) {
    return '$hazard, $time ට වාර්තා කළේ. වැසීමට තට්ටු කරන්න.';
  }

  @override
  String ttsBrakeDistance(String type, String distance) {
    return 'දැන් තිරිංග යොදන්න. $type. ඉදිරියෙන් $distance.';
  }

  @override
  String ttsBrakeAhead(String type) {
    return 'දැන් තිරිංග යොදන්න. ඉදිරියෙන් $type.';
  }

  @override
  String ttsCautionDistance(String type, String distance) {
    return 'අවවාදයයි. $type. ඉදිරියෙන් $distance.';
  }

  @override
  String ttsCautionAhead(String type) {
    return 'අවවාදයයි. ඉදිරියෙන් $type.';
  }

  @override
  String ttsMetres(int count) {
    return 'මීටර් $countක්';
  }

  @override
  String ttsKilometres(String km) {
    return 'කිලෝමීටර් $kmක්';
  }

  @override
  String ttsFallbackNotice(String language) {
    return 'මෙම දුරකථනයේ $language හඬ අනතුරු ඇඟවීම් නොමැත. හඬ අනතුරු ඇඟවීම් ඉංග්‍රීසියෙන් ඇසෙනු ඇත.';
  }

  @override
  String corridorIn(String distance) {
    return 'අලි ගමන් කලාපය $distance කින්';
  }

  @override
  String corridorNext(String distance) {
    return 'අලි ගමන් කලාපය — ඉදිරි $distance';
  }

  @override
  String get corridorAhead => 'ඉදිරියෙන් අලි ගමන් කලාපයක්';

  @override
  String get corridorInside => 'අලි ගමන් කලාපයක් තුළ';

  @override
  String get corridorStarting => 'අලි ගමන් කලාපය ආරම්භ වේ';

  @override
  String get corridorEnding => 'අලි ගමන් කලාපය අවසන් වේ';

  @override
  String get corridorExtentEstimated => 'සීමාව ඇස්තමේන්තුගතයි';
}
