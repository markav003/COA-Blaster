// Programmer: Mark Antonov
// Date: 12/03/2026
// description: shared sleep/wake logic for both modes, driven by the front camera and touches

import 'dart:async';

import 'package:flutter/services.dart';

import 'motion.dart';
import 'store.dart';

const _screen = MethodChannel('coa/screen');

// start and end are minutes after midnight; a window like 23:00-07:00 wraps past midnight
bool inQuietHours(DateTime now, int start, int end) {
  if (start == end) return false;
  final m = now.hour * 60 + now.minute;
  return start < end ? (m >= start && m < end) : (m >= start || m < end);
}

// after a tap during quiet hours, how long it stays on before going dark again
const _quietTapSeconds = 60;

class SleepGuard {
  SleepGuard({
    required this.onSleep,
    required this.onWake,
    required this.onLog,
    required this.onTick,
    this.twoStage = false,
    this.onDim,
  });

  final void Function() onSleep;
  final void Function() onWake;
  final void Function(String) onLog;
  // asks the screen to repaint the debug panel
  final void Function() onTick;
  // photo mode: dim to minimum first, then go fully dark after store.offAfterSec more
  final bool twoStage;
  final void Function()? onDim;

  Store? _store;
  MotionSensor? _motion;
  Timer? _timer;
  bool asleep = false;
  bool dimmed = false;
  // inside the quiet hours window: camera off, motion ignored
  bool quiet = false;
  // true while settings are open so the wall doesn't sleep under them
  bool suspended = false;
  DateTime _lastActivity = DateTime.now();
  DateTime _dimmedAt = DateTime.now();
  DateTime _tickAt = DateTime.now();

  bool get resting => asleep || dimmed;

  void attach(Store store) {
    _store = store;
    _timer ??= Timer.periodic(const Duration(seconds: 5), (_) => _check());
    apply();
  }

  // photo mode with both stages set to never has nothing to do, so the camera can rest
  bool get _neverRests {
    final s = _store;
    return s != null && twoStage && s.photoDimAfterSec == 0 && s.offAfterSec == 0;
  }

  Future<void> apply() async {
    final s = _store;
    if (s == null) return;
    if (quiet) {
      await _motion?.stop();
      return;
    }
    if (!s.motionSleep || _neverRests) {
      if (_motion != null) {
        await _motion!.stop();
        _motion = null;
        onLog('motion sleep off');
      }
      if (resting) wake('motion sleep turned off');
      return;
    }
    final m = _motion ??= MotionSensor(onMotion: _onMotion, onScore: _onScore);
    m.threshold = sensitivityThresholds[s.sensitivity] ?? 3;
    if (!m.running) {
      await m.start();
      _lastActivity = DateTime.now();
      onLog('motion: ${m.status}');
    }
  }

  // camera has to be released when the app goes to the background
  Future<void> pauseCamera() async => _motion?.stop();

  void markActivity() => _lastActivity = DateTime.now();

  // stage one: backlight to minimum, picture still showing
  void dim() {
    if (resting) return;
    dimmed = true;
    _dimmedAt = DateTime.now();
    _screen.invokeMethod('setBrightness', {'value': 0.0}).catchError((Object _) {});
    _motion?.grace();
    onDim?.call();
    onLog('dimmed');
  }

  // fully dark: black screen at minimum backlight
  void sleep() {
    if (asleep) return;
    asleep = true;
    dimmed = false;
    _screen.invokeMethod('setBrightness', {'value': 0.0}).catchError((Object _) {});
    _motion?.grace();
    onSleep();
    onLog('sleeping');
  }

  void wake(String why) {
    if (!resting) return;
    asleep = false;
    dimmed = false;
    _lastActivity = DateTime.now();
    _screen.invokeMethod('setBrightness', {'value': -1.0}).catchError((Object _) {});
    _motion?.grace();
    onWake();
    onLog('awake ($why)');
  }

  void dispose() {
    _timer?.cancel();
    _motion?.stop();
    if (resting) {
      _screen.invokeMethod('setBrightness', {'value': -1.0}).catchError((Object _) {});
    }
  }

  String get debugLine {
    final m = _motion;
    final s = _store;
    if (quiet && s != null) {
      final h = (s.quietEnd ~/ 60).toString().padLeft(2, '0');
      final mm = (s.quietEnd % 60).toString().padLeft(2, '0');
      return 'quiet hours until $h:$mm, motion ignored';
    }
    if (s != null && _neverRests) return 'dim and off are both set to never';
    if (m == null || s == null || !s.motionSleep) return 'motion sleep off';
    if (!m.running) return 'motion: ${m.status}';
    String secs(int v) => v == 0 ? 'never' : '${v}s';
    final stage = twoStage
        ? (s.photoDimAfterSec == 0
            ? 'no dimming, off at ${secs(s.offAfterSec)}'
            : 'dims at ${secs(s.photoDimAfterSec)}, off ${secs(s.offAfterSec)} after that')
        : 'sleeps at ${s.sleepAfterSec}s';
    return 'motion ${m.lastScore.toStringAsFixed(1)}% (wakes over ${m.threshold}%)  '
        'idle ${DateTime.now().difference(_lastActivity).inSeconds}s, $stage';
  }

  void _check() {
    final s = _store;
    if (s == null || suspended) return;
    final now0 = DateTime.now();
    final q = s.quietEnabled && inQuietHours(now0, s.quietStart, s.quietEnd);
    if (q != quiet) {
      quiet = q;
      if (q) {
        _enterQuiet();
      } else {
        _exitQuiet();
      }
      return;
    }
    if (quiet) {
      // a tap woke it on purpose; go dark again once it's left alone
      if (!asleep && now0.difference(_lastActivity).inSeconds >= _quietTapSeconds) sleep();
      return;
    }
    if (asleep || !s.motionSleep) return;
    if (!(_motion?.running ?? false)) return;
    final now = DateTime.now();
    final idle = now.difference(_lastActivity).inSeconds;
    if (!twoStage) {
      if (idle >= s.sleepAfterSec) sleep();
      return;
    }
    final dimAfter = s.photoDimAfterSec;
    final offAfter = s.offAfterSec;
    if (dimmed) {
      // off set to never: stay dimmed until someone comes by
      if (offAfter > 0 && now.difference(_dimmedAt).inSeconds >= offAfter) sleep();
    } else if (dimAfter > 0) {
      if (idle >= dimAfter) dim();
    } else if (offAfter > 0 && idle >= offAfter) {
      // dimming set to never: skip straight to dark, counted from the last motion
      sleep();
    }
  }

  void _enterQuiet() {
    onLog('quiet hours: screen off, motion ignored');
    _motion?.stop();
    sleep();
  }

  Future<void> _exitQuiet() async {
    final s = _store!;
    onLog('quiet hours over');
    _lastActivity = DateTime.now();
    if (!s.motionSleep || _neverRests) {
      // nothing would wake it later, so come back fully on
      wake('quiet hours over');
    } else if (twoStage && s.photoDimAfterSec > 0 && asleep) {
      // photo mode comes back dimmed; motion brings it the rest of the way
      asleep = false;
      dimmed = true;
      _dimmedAt = DateTime.now();
      onWake();
    }
    await apply();
  }

  void _onMotion() {
    _lastActivity = DateTime.now();
    if (resting) wake('motion');
  }

  void _onScore(double _) {
    // the debug panel doesn't need 2-3 repaints a second
    if (DateTime.now().difference(_tickAt).inMilliseconds > 1000) {
      _tickAt = DateTime.now();
      onTick();
    }
  }
}
