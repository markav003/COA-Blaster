// Programmer: Mark Antonov
// Date: 12/03/2026
// description: shared sleep/wake logic for both modes, driven by the front camera and touches

import 'dart:async';

import 'package:flutter/services.dart';

import 'motion.dart';
import 'store.dart';

const _screen = MethodChannel('coa/screen');

class SleepGuard {
  SleepGuard({
    required this.onSleep,
    required this.onWake,
    required this.onLog,
    required this.onTick,
  });

  final void Function() onSleep;
  final void Function() onWake;
  final void Function(String) onLog;
  // asks the screen to repaint the debug panel
  final void Function() onTick;

  Store? _store;
  MotionSensor? _motion;
  Timer? _timer;
  bool asleep = false;
  // true while settings are open so the wall doesn't sleep under them
  bool suspended = false;
  DateTime _lastActivity = DateTime.now();
  DateTime _tickAt = DateTime.now();

  void attach(Store store) {
    _store = store;
    _timer ??= Timer.periodic(const Duration(seconds: 5), (_) => _check());
    apply();
  }

  Future<void> apply() async {
    final s = _store;
    if (s == null) return;
    if (!s.motionSleep) {
      if (_motion != null) {
        await _motion!.stop();
        _motion = null;
        onLog('motion sleep off');
      }
      if (asleep) wake('motion sleep turned off');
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

  void sleep() {
    if (asleep) return;
    asleep = true;
    _screen.invokeMethod('setBrightness', {'value': 0.0}).catchError((Object _) {});
    _motion?.grace();
    onSleep();
    onLog('sleeping');
  }

  void wake(String why) {
    if (!asleep) return;
    asleep = false;
    _lastActivity = DateTime.now();
    _screen.invokeMethod('setBrightness', {'value': -1.0}).catchError((Object _) {});
    _motion?.grace();
    onWake();
    onLog('awake ($why)');
  }

  void dispose() {
    _timer?.cancel();
    _motion?.stop();
    if (asleep) {
      _screen.invokeMethod('setBrightness', {'value': -1.0}).catchError((Object _) {});
    }
  }

  String get debugLine {
    final m = _motion;
    final s = _store;
    if (m == null || s == null || !s.motionSleep) return 'motion sleep off';
    if (!m.running) return 'motion: ${m.status}';
    return 'motion ${m.lastScore.toStringAsFixed(1)}% (wakes over ${m.threshold}%)  '
        'idle ${DateTime.now().difference(_lastActivity).inSeconds}s, sleeps at ${s.sleepAfterSec}s';
  }

  void _check() {
    final s = _store;
    if (asleep || suspended || s == null || !s.motionSleep) return;
    if (!(_motion?.running ?? false)) return;
    if (DateTime.now().difference(_lastActivity).inSeconds >= s.sleepAfterSec) sleep();
  }

  void _onMotion() {
    _lastActivity = DateTime.now();
    if (asleep) wake('motion');
  }

  void _onScore(double _) {
    // the debug panel doesn't need 2-3 repaints a second
    if (DateTime.now().difference(_tickAt).inMilliseconds > 1000) {
      _tickAt = DateTime.now();
      onTick();
    }
  }
}
