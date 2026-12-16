/// Closing RailGuard from the bubble: the question, the answer, and what is
/// shown if it fails.
///
/// Both or neither: the bubble must never go while the app runs on, because a
/// driver with no bubble believes they have closed an app that is still
/// reporting them, and one who wanted warnings gets none. So this side never
/// closes the overlay itself. It asks Android, in one call, to stop the whole
/// app (AppCloser.kt), and the bubble goes with the process it lives in. If
/// that call fails, the bubble stays and says so.
///
/// Nothing is saved or cleared here: sign-in and duty are as they were when
/// the app is next opened.
///
/// No widgets: tested in test/bubble_close_test.dart.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Answered by AppCloser.kt on the bubble's own engine. Not shareData(): that
/// goes by way of the app's engine, and lost the bubble's tap without an error.
const appControlChannel = MethodChannel('railguard/app_control');

const closeQuestion = 'Close RailGuard?';
const closeConsequence =
    'You will stop receiving warnings, and other drivers will stop seeing this train.';
const closeFailedText = 'Could not close. RailGuard is still running.';

/// An unanswered question goes away by itself: it covers the hazard line.
const closeQuestionTimeout = Duration(seconds: 10);

/// Still alive this long after asking Android to stop: it did not work.
const closeLimit = Duration(seconds: 3);

enum ClosePhase { idle, asking, closing, failed }

/// Asks Android to stop the app. True = it is stopping.
Future<bool> stopApp() async => await appControlChannel.invokeMethod<bool>('closeApp') ?? false;

class BubbleCloser extends ChangeNotifier {
  BubbleCloser({this._stop = stopApp});

  final Future<bool> Function() _stop;
  Timer? _timeout;
  bool _disposed = false;
  int _rank = 0;

  ClosePhase _phase = ClosePhase.idle;
  ClosePhase get phase => _phase;

  void _set(ClosePhase p) {
    _timeout?.cancel();
    _timeout = null;
    if (_disposed || p == _phase) return;
    _phase = p;
    notifyListeners();
  }

  /// The ✕. Only asks.
  void ask() {
    if (_phase != ClosePhase.idle) return;
    _set(ClosePhase.asking);
    _timeout = Timer(closeQuestionTimeout, cancel);
  }

  /// "Cancel", no answer in time, or the failure message read.
  void cancel() {
    if (_phase == ClosePhase.asking || _phase == ClosePhase.failed) _set(ClosePhase.idle);
  }

  /// "Close". Does nothing unless the question is on screen.
  Future<void> confirm() async {
    if (_phase != ClosePhase.asking) return;
    _set(ClosePhase.closing);
    try {
      if (await _stop().timeout(closeLimit)) {
        // The process ends about now, and this with it.
        await Future<void>.delayed(closeLimit);
      }
    } catch (e) {
      debugPrint('RG_CLOSE: failed: $e');
    }
    if (_phase != ClosePhase.closing) return;
    _set(ClosePhase.failed);
    if (!_disposed) _timeout = Timer(closeQuestionTimeout, cancel);
  }

  /// Every snapshot's warning level. A new or worse warning takes the question
  /// off the screen: the driver must see it.
  void warningLevel(String? level) {
    final rank = switch (level) { 'BRAKE NOW' => 2, 'CAUTION' => 1, _ => 0 };
    if (rank > _rank) cancel();
    _rank = rank;
  }

  @override
  void dispose() {
    _disposed = true;
    _timeout?.cancel();
    super.dispose();
  }
}
