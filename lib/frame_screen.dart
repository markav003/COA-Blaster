// Programmer: Mark Antonov
// Date: 12/03/2026
// description: picture frame mode, shuffles photos sent to the telegram bot with a crossfade

import 'dart:async';
import 'dart:io';
import 'dart:ui' show ImageFilter;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import 'photos.dart';
import 'pool.dart';
import 'settings_screen.dart';
import 'sleep_guard.dart';
import 'store.dart';
import 'telegram.dart';

const _autoResumeAfter = Duration(minutes: 5);

class FrameScreen extends StatefulWidget {
  const FrameScreen({
    super.key,
    required this.store,
    required this.library,
    required this.onModeChanged,
  });
  final Store store;
  final PhotoLibrary library;
  final VoidCallback onModeChanged;

  @override
  State<FrameScreen> createState() => _FrameScreenState();
}

class _FrameScreenState extends State<FrameScreen> with WidgetsBindingObserver {
  late final SleepGuard _guard = SleepGuard(
    onSleep: () => _advance?.cancel(),
    onWake: _schedule,
    onLog: _say,
    onTick: () {
      if (widget.store.debug) _refresh();
    },
  );
  late final PhotoInbox _inbox = PhotoInbox(widget.store, widget.library, log: _say);

  final _bag = ShuffleBag();
  final _history = PlayHistory();
  // just-arrived photos jump the line
  final List<VideoRef> _fresh = [];
  VideoRef? _current;

  bool _paused = false;
  DateTime _pausedAt = DateTime.now();
  Timer? _advance;
  Timer? _poller;
  bool _polling = false;
  String _pollNote = '';

  Offset _drag = Offset.zero;
  IconData? _flash;
  Timer? _flashTimer;
  final List<String> _log = [];

  Store get _s => widget.store;
  PhotoLibrary get _lib => widget.library;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WakelockPlus.enable();
    SystemChrome.setPreferredOrientations(const []);
    _rebuildBag();
    // setState isn't allowed until the first frame is built
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _next();
      _guard.attach(_s);
      _poller = Timer.periodic(const Duration(seconds: 15), (_) => _tick());
      _pollNow();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _advance?.cancel();
    _poller?.cancel();
    _flashTimer?.cancel();
    _guard.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      _guard.pauseCamera();
    } else if (state == AppLifecycleState.resumed) {
      WakelockPlus.enable();
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
      _guard.apply();
    }
  }

  // ---------- slideshow ----------

  void _rebuildBag() {
    _bag.setAll(_lib.visible.map((p) => VideoRef(p.fromName, p.id)));
    _fresh.removeWhere((v) => _lib.byId(v.id)?.hidden ?? true);
  }

  void _next() {
    VideoRef? v;
    if (_fresh.isNotEmpty) {
      v = _fresh.removeAt(0);
      _history.push(v);
    } else {
      v = _history.forward();
      if (v == null) {
        v = _bag.next();
        if (v != null) _history.push(v);
      }
    }
    // skip anything hidden or deleted since it was queued
    final p = v == null ? null : _lib.byId(v.id);
    if (v != null && (p == null || p.hidden) && _bag.size > 0) {
      _bag.remove(v);
      return _next();
    }
    setState(() => _current = p == null || p.hidden ? null : v);
    _schedule();
  }

  void _prev() {
    final v = _history.back();
    if (v == null) return;
    setState(() => _current = v);
    _schedule();
  }

  void _schedule() {
    _advance?.cancel();
    if (_paused || _guard.asleep || _guard.suspended) return;
    _advance = Timer(Duration(seconds: _s.photoSeconds), _next);
  }

  // ---------- telegram ----------

  void _tick() {
    if (_paused && DateTime.now().difference(_pausedAt) > _autoResumeAfter) {
      _say('auto-resume after pause');
      _togglePause();
    }
    _pollNow();
  }

  Future<void> _pollNow() async {
    if (_polling || _s.botToken.trim().isEmpty) {
      if (_s.botToken.trim().isEmpty) _pollNote = 'no bot token set';
      return;
    }
    _polling = true;
    try {
      final added = await _inbox.poll();
      _pollNote = 'telegram ok ${TimeOfDay.now().format(context)}';
      if (added.isNotEmpty) {
        _rebuildBag();
        _fresh.addAll(added.map((id) => VideoRef(_lib.byId(id)?.fromName ?? '', id)));
        // show the first new photo right away if nothing is up yet
        if (_current == null) _next();
      }
    } catch (e) {
      _pollNote = 'telegram error: $e';
      _say(_pollNote);
    } finally {
      _polling = false;
      _refresh();
    }
  }

  // ---------- touch ----------

  void _togglePause() {
    _guard.markActivity();
    _paused = !_paused;
    _pausedAt = DateTime.now();
    if (_paused) {
      _advance?.cancel();
    } else {
      _schedule();
    }
    _refresh();
  }

  void _onDragEnd() {
    _guard.markActivity();
    final d = _drag;
    _drag = Offset.zero;
    final horizontal = d.dx.abs() > d.dy.abs();
    final amount = horizontal ? d.dx : d.dy;
    if (amount.abs() < 50) return;
    // swipe left or up = next, right or down = previous
    if (amount < 0) {
      _flashIcon(horizontal ? Icons.chevron_left : Icons.keyboard_arrow_up);
      _paused = false;
      _next();
    } else if (_history.canGoBack) {
      _flashIcon(horizontal ? Icons.chevron_right : Icons.keyboard_arrow_down);
      _paused = false;
      _prev();
    }
  }

  void _flashIcon(IconData icon) {
    _flashTimer?.cancel();
    setState(() => _flash = icon);
    _flashTimer = Timer(const Duration(milliseconds: 600), () {
      if (mounted) setState(() => _flash = null);
    });
  }

  Future<void> _openSettings() async {
    _advance?.cancel();
    _guard.suspended = true;
    final action = await Navigator.of(context).push<SettingsAction>(
      MaterialPageRoute(builder: (_) => SettingsScreen(store: _s, library: _lib)),
    );
    _guard.suspended = false;
    if (action == SettingsAction.modeChanged) {
      widget.onModeChanged();
      return;
    }
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    _guard.markActivity();
    await _guard.apply();
    _rebuildBag();
    final cur = _current;
    if (cur == null || (_lib.byId(cur.id)?.hidden ?? true)) {
      _next();
    } else {
      _schedule();
    }
    if (action == SettingsAction.sleepNow) _guard.sleep();
    _pollNow();
    _refresh();
  }

  // ---------- ui ----------

  void _say(String msg) {
    debugPrint('[frame] $msg');
    final t = TimeOfDay.now();
    _log.add('${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')} $msg');
    if (_log.length > 6) _log.removeAt(0);
    _refresh();
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final cur = _current;
    final photo = cur == null ? null : _lib.byId(cur.id);
    final file = photo == null ? null : _lib.fileFor(photo);

    return PopScope(
      canPop: false,
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Stack(
          children: [
            Positioned.fill(
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 900),
                child: file == null
                    ? _empty()
                    : _PhotoView(key: ValueKey(photo!.id), file: file),
              ),
            ),
            if (photo != null && _s.showSender)
              Positioned(
                left: 20,
                bottom: 16,
                right: 20,
                child: IgnorePointer(
                  child: Text(
                    [
                      'from ${photo.fromName}',
                      if (photo.caption.isNotEmpty) photo.caption,
                    ].join('  ·  '),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white70,
                      fontSize: 14,
                      shadows: [Shadow(blurRadius: 6, color: Colors.black)],
                    ),
                  ),
                ),
              ),
            Positioned.fill(
              child: RawGestureDetector(
                behavior: HitTestBehavior.opaque,
                gestures: {
                  TapGestureRecognizer:
                      GestureRecognizerFactoryWithHandlers<TapGestureRecognizer>(
                    TapGestureRecognizer.new,
                    (r) => r.onTap = _togglePause,
                  ),
                  PanGestureRecognizer:
                      GestureRecognizerFactoryWithHandlers<PanGestureRecognizer>(
                    PanGestureRecognizer.new,
                    (r) {
                      r.onStart = (_) => _drag = Offset.zero;
                      r.onUpdate = (d) => _drag += d.delta;
                      r.onEnd = (_) => _onDragEnd();
                    },
                  ),
                  LongPressGestureRecognizer:
                      GestureRecognizerFactoryWithHandlers<LongPressGestureRecognizer>(
                    () => LongPressGestureRecognizer(duration: const Duration(seconds: 2)),
                    (r) => r.onLongPress = _openSettings,
                  ),
                },
                child: const SizedBox.expand(),
              ),
            ),
            if (_paused || _flash != null)
              Center(
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: const BoxDecoration(
                      color: Color(0x88000000),
                      shape: BoxShape.circle,
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Icon(_flash ?? Icons.pause, size: 56, color: Colors.white),
                    ),
                  ),
                ),
              ),
            if (_s.debug && !_guard.asleep)
              Positioned(left: 8, right: 8, top: 8, child: IgnorePointer(child: _debugPanel())),
            if (_guard.asleep)
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => _guard.wake('tap'),
                  child: const ColoredBox(color: Colors.black),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _empty() {
    final bot = _s.botUsername.isEmpty ? 'the wall bot' : '@${_s.botUsername}';
    final msg = _s.botToken.trim().isEmpty
        ? 'No photos yet.\nHold anywhere for 2 seconds, open settings, and paste the bot token.'
        : _lib.items.isEmpty
            ? 'No photos yet.\nSend some to $bot on Telegram.'
            : 'Every photo is hidden.\nTurn some back on in settings > Manage photos.';
    return Center(
      key: const ValueKey('empty'),
      child: Text(
        msg,
        textAlign: TextAlign.center,
        style: const TextStyle(color: Colors.white54, fontSize: 18, height: 1.5),
      ),
    );
  }

  Widget _debugPanel() {
    final cur = _current;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: const Color(0xB3000000),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Text(
          [
            '${cur == null ? 'no photo' : 'photo ${cur.id} from ${cur.account}'}'
                '${_paused ? '  PAUSED' : ''}',
            'on wall ${_bag.size} of ${_lib.items.length}  ·  queued new ${_fresh.length}  ·  $_pollNote',
            _guard.debugLine,
            ..._log,
            'tap pause · swipe next/back · hold 2s settings',
          ].join('\n'),
          style: const TextStyle(color: Colors.white, fontSize: 11, fontFamily: 'monospace'),
        ),
      ),
    );
  }
}

// the photo fit to the screen over a blurred, dimmed copy of itself
class _PhotoView extends StatelessWidget {
  const _PhotoView({super.key, required this.file});
  final File file;

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final sharp = ResizeImage(
      FileImage(file),
      width: (size.width * dpr).round(),
      height: (size.height * dpr).round(),
      policy: ResizeImagePolicy.fit,
    );
    final soft = ResizeImage(FileImage(file), width: 48);
    return Stack(
      fit: StackFit.expand,
      children: [
        ImageFiltered(
          imageFilter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
          child: Image(image: soft, fit: BoxFit.cover),
        ),
        const ColoredBox(color: Color(0x80000000)),
        Image(
          image: sharp,
          fit: BoxFit.contain,
          errorBuilder: (_, __, ___) => const SizedBox.shrink(),
        ),
      ],
    );
  }
}
