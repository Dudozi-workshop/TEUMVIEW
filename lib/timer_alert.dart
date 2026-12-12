import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Detects the moment a running timer reaches its end while its card is
/// on screen. Fires exactly once per end time, and never for a timer that
/// already finished before the card was first shown (for example after an
/// app restart), so stale timers do not alert out of nowhere.
class TimerFinishWatcher {
  int? _alertedEnd;
  bool _wasRunning = false;

  /// Returns true only on the running -> finished transition.
  bool check(int end, DateTime now) {
    final running = end > now.millisecondsSinceEpoch;
    final finished = end > 0 && !running;
    final fire = finished && _wasRunning && _alertedEnd != end;
    if (fire) _alertedEnd = end;
    _wasRunning = running;
    return fire;
  }
}

/// In-app finish alert: haptic pulse, system alert sound, and a snackbar.
/// No new package or platform channel; background notifications are out of
/// scope until a notification plugin is adopted deliberately.
void fireTimerFinish(BuildContext context, String label) {
  HapticFeedback.heavyImpact();
  SystemSound.play(SystemSoundType.alert);
  final messenger = ScaffoldMessenger.maybeOf(context);
  messenger?.hideCurrentSnackBar();
  messenger?.showSnackBar(
    SnackBar(content: Text('$label 완료'), duration: const Duration(seconds: 4)),
  );
}
