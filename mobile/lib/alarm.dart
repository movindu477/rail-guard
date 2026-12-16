// Sound and vibration for the alert tiers.
//   caution(): one beep, short vibration
//   startStop(): repeating alarm and long repeating vibration until stopStop()
// Played on the phone's alarm channel, so it is heard even with media volume
// turned down. Failures (no vibrator, audio busy) are logged, never thrown:
// the on-screen alert still shows.

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:vibration/vibration.dart';

/// Testing switch, debug builds only: flutter run --dart-define=RAILGUARD_MUTE=true
/// silences the beep, the STOP alarm, the spoken warning and vibration.
/// On-screen alerts still show. A profile or release build ignores it and
/// always sounds its alarms, whatever it was built with; there is no way to set
/// it from inside the app. Guarded in test/build_flags_test.dart.
const alarmsMuted = bool.fromEnvironment('RAILGUARD_MUTE') && kDebugMode;

class Alarm {
  final _beep = AudioPlayer();
  final _alarm = AudioPlayer();
  bool _ringing = false;
  bool _pausedForSpeech = false;

  bool get ringing => _ringing;

  static final _alarmChannel = AudioContext(
    android: const AudioContextAndroid(
      usageType: AndroidUsageType.alarm,
      contentType: AndroidContentType.sonification,
      audioFocus: AndroidAudioFocus.gainTransient,
    ),
  );

  Future<void> init() async {
    try {
      await _beep.setAudioContext(_alarmChannel);
      await _alarm.setAudioContext(_alarmChannel);
      await _alarm.setReleaseMode(ReleaseMode.loop);
    } catch (e) {
      debugPrint('alarm init: $e');
    }
  }

  Future<void> caution() async {
    if (alarmsMuted) return;
    try {
      await _beep.stop();
      await _beep.play(AssetSource('sounds/beep.wav'));
    } catch (e) {
      debugPrint('beep: $e');
    }
    await _vibrate(() => Vibration.vibrate(duration: 300));
  }

  Future<void> startStop() async {
    if (_ringing) return;
    _ringing = true;
    if (alarmsMuted) return; // screen still shows STOP; no sound or vibration
    if (!_pausedForSpeech) {
      try {
        await _alarm.play(AssetSource('sounds/alarm.wav')); // loops (ReleaseMode.loop)
      } catch (e) {
        debugPrint('alarm: $e');
      }
    }
    // Long pulses, repeating from index 0 until cancelled.
    await _vibrate(() => Vibration.vibrate(pattern: [0, 900, 400], repeat: 0));
  }

  /// Pauses the looping siren audio while a spoken warning plays after the
  /// first alarm cycle — speaking over a siren conveys nothing. Vibration and
  /// [_ringing] stay active, and [resumeAfterSpeech] restarts the siren loop.
  Future<void> pauseForSpeech() async {
    _pausedForSpeech = true;
    if (!_ringing || alarmsMuted) return;
    try {
      await _alarm.stop();
    } catch (e) {
      debugPrint('alarm pause for speech: $e');
    }
  }

  /// Resumes the looping STOP siren as soon as a spoken utterance finishes,
  /// provided the STOP alert is still active and unacknowledged.
  Future<void> resumeAfterSpeech() async {
    if (!_pausedForSpeech) return;
    _pausedForSpeech = false;
    if (!_ringing || alarmsMuted) return;
    try {
      await _alarm.play(AssetSource('sounds/alarm.wav'));
    } catch (e) {
      debugPrint('alarm resume after speech: $e');
    }
  }

  Future<void> stopStop() async {
    _pausedForSpeech = false;
    if (!_ringing) return;
    _ringing = false;
    try {
      await _alarm.stop();
    } catch (e) {
      debugPrint('alarm stop: $e');
    }
    await _vibrate(Vibration.cancel);
  }

  Future<void> _vibrate(Future<void> Function() f) async {
    try {
      if (await Vibration.hasVibrator()) await f();
    } catch (e) {
      debugPrint('vibration: $e');
    }
  }

  void dispose() {
    _beep.dispose();
    _alarm.dispose();
    Vibration.cancel();
  }
}
