// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Tamil (`ta`).
class AppLocalizationsTa extends AppLocalizations {
  AppLocalizationsTa([String locale = 'ta']) : super(locale);

  @override
  String get alertStop => 'நிறுத்து';

  @override
  String get alertCaution => 'எச்சரிக்கை';

  @override
  String get alertInfo => 'தகவல்';

  @override
  String get hazardAnimal => 'விலங்கு';

  @override
  String get hazardPerson => 'நபர்';

  @override
  String get hazardVehicle => 'வாகனம்';

  @override
  String get hazardObstruction => 'தடை';

  @override
  String get severityBlocked => 'பாதை தடைப்பட்டுள்ளது';

  @override
  String get severityBlockedHint => 'ரயில் செல்ல முடியாது';

  @override
  String get severityNear => 'பாதைக்கு அருகில்';

  @override
  String get severityNearHint => 'கவனமாக செல்லவும்';

  @override
  String get stopHeadline => 'நிறுத்து';

  @override
  String get stopLineBlocked => 'பாதை தடைப்பட்டுள்ளது';

  @override
  String get stopNearLine => 'பாதைக்கு அருகில்';

  @override
  String get stopAlongLine => 'ரயில் பாதை வழியே';

  @override
  String get stopAhead => 'முன்னால்';

  @override
  String get stopDirectionUnknown => 'திசை தெரியவில்லை';

  @override
  String get btnAcknowledge => 'ஒப்புக்கொள்';

  @override
  String get promptStillThereTitle => 'இன்னும் உள்ளதா?';

  @override
  String promptYouJustPassed(String hazard) {
    return 'நீங்கள் கடந்தது: $hazard';
  }

  @override
  String get answerCleared => 'அகற்றப்பட்டது';

  @override
  String get answerStillThere => 'இன்னும் உள்ளது';

  @override
  String get answerDidNotSee => 'பார்க்கவில்லை';

  @override
  String get promptDidNotSeeHint =>
      '“பார்க்கவில்லை” என்பது எச்சரிக்கையை அகற்றாமல் பதிவாகும்.';

  @override
  String get btnReport => 'புகார்';

  @override
  String get reportHazardTitle => 'ஆபத்தை புகாரளி';

  @override
  String get reportWhatIsIt => 'பாதையில் என்ன உள்ளது?';

  @override
  String get reportHowBad => 'நிலைமை எவ்வாறு உள்ளது?';

  @override
  String get btnCancel => 'ரத்து';

  @override
  String get btnClose => 'மூடு';

  @override
  String get btnFollow => 'பின்தொடர்';

  @override
  String get btnMarkCleared => 'அகற்றப்பட்டதாக குறி';

  @override
  String get statusNoHazardsAhead => 'முன்னால் ஆபத்து இல்லை';

  @override
  String get statusLineClear3km => '3 கி.மீ வரை பாதை தெளிவாக உள்ளது';

  @override
  String get statusClearTag => 'தெளிவு';

  @override
  String get statusCannotCheckNoSignal =>
      'சரிபார்க்க முடியவில்லை — signal இல்லை';

  @override
  String statusCachedDataOnly(String age) {
    return 'கடைசி புதுப்பிப்பு $age · பழைய தரவு மட்டும்';
  }

  @override
  String get statusNotChecked => 'ஆபத்துகள் சரிபார்க்கப்படவில்லை';

  @override
  String get statusPositionLost => 'இருப்பிடம் இழந்தது';

  @override
  String get statusNoGpsFix => 'GPS இருப்பிடம் இல்லை';

  @override
  String statusNoPositionFor(String age) {
    return '$age ஆக இருப்பிடம் இல்லை';
  }

  @override
  String statusPositionOld(String age) {
    return 'இருப்பிடம் $age பழையது · அதன் பின் பாதை பார்க்கப்படவில்லை';
  }

  @override
  String bannerNoSignal(String age) {
    return 'Signal இல்லை — காட்டப்படும் ஆபத்துகள் கடைசியாக புதுப்பிக்கப்பட்டது $age.';
  }

  @override
  String get badgeNotYetSent => 'இன்னும் அனுப்பப்படவில்லை';

  @override
  String get pendingWaitingSingle => '1 புகார் அனுப்ப காத்திருக்கிறது';

  @override
  String pendingWaitingPlural(int count) {
    return '$count புகார்கள் அனுப்ப காத்திருக்கின்றன';
  }

  @override
  String get advisoryTrainConflict => 'ரயில் மோதல் எச்சரிக்கை';

  @override
  String get advisoryOpposingTrain =>
      'எதிர் ரயில் உங்கள் பாதையில் நெருங்குகிறது';

  @override
  String get advisoryAlongTrackGap => 'பாதை வழியே தூரம்';

  @override
  String get advisoryClosingSpeed => 'இணைந்த வேகம்';

  @override
  String get advisoryTimeToMeet => 'சந்திக்கும் மதிப்பீட்டு நேரம்';

  @override
  String get advisoryDisclaimer =>
      'இது ஆலோசனை காட்சி மட்டுமே; token working, signalling அல்லது interlocking-க்கு மாற்று அல்ல.';

  @override
  String get signInTitle => 'கணக்கில் உள்நுழைக';

  @override
  String get signInSubtitle => 'மின்னஞ்சல் மற்றும் கடவுச்சொல்லை உள்ளிடவும்';

  @override
  String get btnSignIn => 'உள்நுழை';

  @override
  String get driverDetailsTitle => 'ஓட்டுநர் விவரங்கள்';

  @override
  String get createAccountTitle => 'கணக்கு உருவாக்கு';

  @override
  String get labelDriverDetails => 'ஓட்டுநர் விவரங்கள்';

  @override
  String get labelTrainAssignment => 'ரயில் ஒதுக்கீடு';

  @override
  String get labelDirection => 'பயண திசை';

  @override
  String get serviceUpDesc => 'கொழும்பு நோக்கி';

  @override
  String get serviceDownDesc => 'கொழும்பில் இருந்து';

  @override
  String get btnSaveChanges => 'மாற்றங்களை சேமி';

  @override
  String get btnStartDuty => 'பதிவு செய்து பணியை தொடங்கு';

  @override
  String get labelLanguage => 'மொழி';

  @override
  String get unreviewedTranslationNotice =>
      'Sinhala and Tamil text has not yet been checked by a native speaker.';

  @override
  String get retractRemoveMyReport => 'எனது புகாரை நீக்கு';

  @override
  String get retractReportedByMistake => 'தவறுதலாக புகாரளிக்கப்பட்டது';

  @override
  String get retractConfirmTitle => 'உங்கள் புகாரை நீக்கவா?';

  @override
  String retractConfirmBody(String hazard) {
    return 'தவறுதலாகச் செய்யப்பட்ட உங்கள் \"$hazard\" புகாரை இது திரும்பப் பெறுகிறது. பாதை தெளிவாக உள்ளது என்று இது கூறவில்லை.\n\nமற்ற ரயில்களுக்கு இது பற்றி இனி எச்சரிக்கை வழங்கப்படாது. பாதையில் ஏதேனும் இருந்தால், புகாரை வைத்திருங்கள்.';
  }

  @override
  String get retractKeep => 'புகாரை வைத்திரு';

  @override
  String get retractConfirm => 'புகாரை நீக்கு';

  @override
  String get retractDone => 'உங்கள் புகார் நீக்கப்பட்டது';

  @override
  String get retractQueued =>
      'நீக்கம் தொலைபேசியில் சேமிக்கப்பட்டது; சிக்னல் கிடைத்ததும் அனுப்பப்படும். அது மறுக்கப்பட்டால் உங்களுக்குத் தெரிவிக்கப்படும்.';

  @override
  String get retractNotAllowed =>
      'நீக்க முடியாது: மற்றொரு ஓட்டுநர் இதை உறுதிப்படுத்தியுள்ளார், அல்லது 5 நிமிடங்களுக்கு மேல் ஆகிவிட்டது. எதுவும் மாற்றப்படவில்லை.';

  @override
  String get retractRefusedBanner =>
      'உங்கள் புகாரை நீக்க முடியவில்லை. இது இன்னும் மற்ற ஓட்டுநர்களுக்குக் காட்டப்படுகிறது.';

  @override
  String retractRefusedWhich(String hazard, String time) {
    return '$hazard, $time இல் புகாரளிக்கப்பட்டது. மூட தட்டவும்.';
  }

  @override
  String ttsBrakeDistance(String type, String distance) {
    return 'உடனே பிரேக் போடவும். $type. $distance முன்னால்.';
  }

  @override
  String ttsBrakeAhead(String type) {
    return 'உடனே பிரேக் போடவும். முன்னால் $type.';
  }

  @override
  String ttsCautionDistance(String type, String distance) {
    return 'எச்சரிக்கை. $type. $distance முன்னால்.';
  }

  @override
  String ttsCautionAhead(String type) {
    return 'எச்சரிக்கை. முன்னால் $type.';
  }

  @override
  String ttsMetres(int count) {
    return '$count மீட்டர்';
  }

  @override
  String ttsKilometres(String km) {
    return '$km கிலோமீட்டர்';
  }

  @override
  String ttsFallbackNotice(String language) {
    return 'இந்த தொலைபேசியில் $language குரல் எச்சரிக்கைகள் இல்லை. குரல் எச்சரிக்கைகள் ஆங்கிலத்தில் ஒலிக்கும்.';
  }

  @override
  String corridorIn(String distance) {
    return '$distance தொலைவில் யானை வழித்தடம்';
  }

  @override
  String corridorNext(String distance) {
    return 'யானை வழித்தடம் — அடுத்த $distance';
  }

  @override
  String get corridorAhead => 'முன்னால் யானை வழித்தடம்';

  @override
  String get corridorInside => 'யானை வழித்தடத்தினுள்';

  @override
  String get corridorStarting => 'யானை வழித்தடம் தொடங்குகிறது';

  @override
  String get corridorEnding => 'யானை வழித்தடம் முடிகிறது';

  @override
  String get corridorExtentEstimated => 'எல்லை மதிப்பிடப்பட்டது';
}
