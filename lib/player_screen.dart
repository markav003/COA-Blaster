// Programmer: Mark Antonov
// Date: 12/03/2026
// description: full screen player that pulls random videos from the shuffle bag, with tap to pause and swipe for next/previous

import 'dart:async';
import 'dart:convert';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'config.dart';
import 'harvester.dart';
import 'motion.dart';
import 'pool.dart';
import 'settings_screen.dart';
import 'store.dart';
import 'web.dart';

// a pause left on the wall shouldn't freeze it forever
const _autoResumeAfter = Duration(minutes: 5);
const _screen = MethodChannel('coa/screen');

class PlayerScreen extends StatefulWidget {
  const PlayerScreen({super.key});

  @override
  State<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends State<PlayerScreen> with WidgetsBindingObserver {
  Store? _store;
  final _bag = ShuffleBag();
  final _history = PlayHistory();
  final _harvester = Harvester();
  final WebViewController _player = makeController();
  final _hostReady = Completer<void>();

  VideoRef? _current;
  int _state = -1;
  bool _ready = false;
  double _time = 0;
  double _duration = 0;
  DateTime _loadedAt = DateTime.now();
  DateTime _lastProgress = DateTime.now();
  bool _triedMuted = false;

  bool _userPaused = false;
  DateTime _pausedAt = DateTime.now();
  double _dragDy = 0;
  IconData? _flash;
  Timer? _flashTimer;

  MotionSensor? _motion;
  bool _asleep = false;
  bool _inSettings = false;
  DateTime _lastActivity = DateTime.now();
  DateTime _scoreUiAt = DateTime.now();

  bool _harvesting = false;
  String _harvestNote = '';
  final List<String> _log = [];
  Timer? _watchdog;
  Timer? _refresh;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _boot();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _watchdog?.cancel();
    _refresh?.cancel();
    _flashTimer?.cancel();
    _motion?.stop();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // only on paused: the camera permission dialog makes the app briefly "inactive"
    if (state == AppLifecycleState.paused) {
      _motion?.stop();
    } else if (state == AppLifecycleState.resumed) {
      WakelockPlus.enable();
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
      _applyMotion();
      if (!_userPaused && !_asleep) _send('play');
    }
  }

  Future<void> _boot() async {
    final store = await Store.open();
    _store = store;
    await WakelockPlus.enable();
    await _applyOrientation();

    await _player.setNavigationDelegate(NavigationDelegate(onPageFinished: (_) {
      if (!_hostReady.isCompleted) _hostReady.complete();
    }));
    await _player.addJavaScriptChannel('Wall', onMessageReceived: _onPlayerMessage);
    await _player.loadHtmlString(playerHostHtml, baseUrl: hostBaseUrl);
    await _hostReady.future
        .timeout(const Duration(seconds: 15), onTimeout: () => _say('host page slow to load'));

    _say('accounts: ${store.accounts.map((a) => '@$a').join(', ')}');
    _rebuildBag();
    _next();
    _watchdog = Timer.periodic(const Duration(seconds: 5), (_) => _checkHealth());
    _scheduleRefresh();
    _harvestAll();
    _applyMotion();
  }

  // ---------- sleep / wake ----------

  Future<void> _applyMotion() async {
    final s = _store;
    if (s == null) return;
    if (!s.motionSleep) {
      if (_motion != null) {
        await _motion!.stop();
        _motion = null;
        _say('motion sleep off');
      }
      if (_asleep) _wake('motion sleep turned off');
      return;
    }
    final m = _motion ??= MotionSensor(onMotion: _onMotion, onScore: _onScore);
    m.threshold = sensitivityThresholds[s.sensitivity] ?? 3;
    if (!m.running) {
      await m.start();
      _lastActivity = DateTime.now();
      _say('motion: ${m.status}');
    }
  }

  void _onMotion() {
    _lastActivity = DateTime.now();
    if (_asleep) _wake('motion');
  }

  void _onScore(double _) {
    // the debug panel doesn't need 2-3 rebuilds a second
    if (DateTime.now().difference(_scoreUiAt).inMilliseconds > 1000) {
      _scoreUiAt = DateTime.now();
      if (_store?.debug ?? false) _refreshUi();
    }
  }

  void _markActivity() => _lastActivity = DateTime.now();

  void _sleep() {
    if (_asleep) return;
    _asleep = true;
    _send('pause');
    _screen.invokeMethod('setBrightness', {'value': 0.0}).catchError((Object _) {});
    _motion?.grace();
    _say('sleeping');
  }

  void _wake(String why) {
    if (!_asleep) return;
    _asleep = false;
    _lastActivity = _lastProgress = DateTime.now();
    _screen.invokeMethod('setBrightness', {'value': -1.0}).catchError((Object _) {});
    _motion?.grace();
    if (!_userPaused) _send('play');
    _say('awake ($why)');
  }

  // ---------- playback ----------

  void _rebuildBag() {
    final s = _store!;
    final refs = <VideoRef>[];
    for (final a in s.accounts) {
      var ids = s.idsFor(a);
      if (ids.isEmpty) ids = (seedIds[a] ?? const <String>[]).toSet();
      refs.addAll(ids.map((id) => VideoRef(a, id)));
    }
    _bag.setAll(refs);
  }

  // replays forward through history first, then draws something new
  Future<void> _next([String? why]) async {
    if (why != null) _say('next: $why');
    var v = _history.forward();
    if (v == null) {
      v = _bag.next();
      if (v != null) _history.push(v);
    }
    await _load(v);
  }

  Future<void> _prev() async {
    final v = _history.back();
    if (v != null) await _load(v);
  }

  Future<void> _load(VideoRef? v) async {
    _current = v;
    _state = -1;
    _ready = false;
    _time = 0;
    _duration = 0;
    _triedMuted = false;
    _userPaused = false;
    _loadedAt = _lastProgress = DateTime.now();
    if (v == null) {
      _say('no videos in the pool yet');
      return;
    }
    try {
      await _player.runJavaScript('setSrc(${jsonEncode(playerUrl(v.id, muted: _store!.muted))})');
    } catch (e) {
      _say('could not load video: $e');
    }
    _refreshUi();
  }

  void _send(String type, [Object? value]) {
    _player
        .runJavaScript('send(${jsonEncode(type)}, ${jsonEncode(value)})')
        .catchError((Object _) {});
  }

  void _onPlayerMessage(JavaScriptMessage m) {
    Map<String, dynamic> msg;
    try {
      msg = jsonDecode(m.message) as Map<String, dynamic>;
    } catch (_) {
      return;
    }
    final type = msg['type'];
    final value = msg['value'];
    final now = DateTime.now();

    switch (type) {
      case 'onPlayerReady':
        _ready = true;
        _lastProgress = now;
        _say('ready ${_current?.id}');
        _send(_store!.muted ? 'mute' : 'unMute');
        _send(_userPaused || _asleep ? 'pause' : 'play');
      case 'onStateChange':
        final s = (value as num?)?.toInt() ?? -1;
        if (s != _state) _say('state ${_stateName(s)}');
        _state = s;
        if (s == 1) _lastProgress = now;
        // ignore a stray "ended" from the previous video right after a switch
        if (s == 0 && now.difference(_loadedAt).inSeconds >= 2) {
          _next();
          return;
        }
      case 'onCurrentTime':
        if (value is Map) {
          final t = (value['currentTime'] as num?)?.toDouble() ?? 0;
          if (t != _time) {
            _time = t;
            _lastProgress = now;
          }
          _duration = (value['duration'] as num?)?.toDouble() ?? _duration;
        }
      case 'onPlayerError':
        final code = value is Map ? (value['errorCode'] as num?)?.toInt() : null;
        final kind = value is Map ? '${value['errorType']}' : '$value';
        _onPlayerError(code, kind);
        return;
      case 'onMute':
        _say('muted: $value');
    }
    _refreshUi();
  }

  void _onPlayerError(int? code, String kind) {
    _say('player error $code $kind');
    final v = _current;
    if (v == null) return;
    if (code == 1001) {
      // deleted or private video, drop it for good
      _store!.removeId(v.account, v.id);
      _bag.remove(v);
      _next('invalid video removed');
    } else if (code == 3002 && !_triedMuted) {
      _triedMuted = true;
      _say('autoplay blocked, retrying muted');
      _send('mute');
      _send('play');
    } else {
      Future<void>.delayed(const Duration(seconds: 2), () {
        if (_current == v) _next('error $code');
      });
    }
  }

  void _checkHealth() {
    if (_asleep || _inSettings) return;
    final st = _store;
    if (st != null &&
        st.motionSleep &&
        (_motion?.running ?? false) &&
        DateTime.now().difference(_lastActivity).inSeconds >= st.sleepAfterSec) {
      _sleep();
      return;
    }
    final v = _current;
    if (v == null) {
      if (_bag.size > 0) _next();
      return;
    }
    final now = DateTime.now();
    if (_userPaused) {
      if (now.difference(_pausedAt) > _autoResumeAfter) {
        _say('auto-resume after pause');
        _togglePause();
      }
      return;
    }
    final sinceLoad = now.difference(_loadedAt).inSeconds;
    final idle = now.difference(_lastProgress).inSeconds;
    if (!_ready && sinceLoad > 25) {
      _next('never became ready');
    } else if (_duration > 0 && _time >= _duration - 0.4 && idle >= 3) {
      _next('ended (no event)');
    } else if (_state == 2 && idle > 5) {
      _send('play');
    } else if (_ready && idle > 30) {
      _next('stalled ${idle}s');
    } else if (sinceLoad > 900) {
      _next('over 15 min');
    }
  }

  // ---------- touch controls ----------

  void _togglePause() {
    _markActivity();
    if (_current == null) return;
    _userPaused = !_userPaused;
    _pausedAt = DateTime.now();
    _lastProgress = DateTime.now();
    _send(_userPaused ? 'pause' : 'play');
    _refreshUi();
  }

  void _onSwipeEnd(DragEndDetails d) {
    _markActivity();
    final v = d.primaryVelocity ?? 0;
    if (_dragDy < -60 || v < -500) {
      _flashIcon(Icons.keyboard_arrow_up);
      _next();
    } else if ((_dragDy > 60 || v > 500) && _history.canGoBack) {
      _flashIcon(Icons.keyboard_arrow_down);
      _prev();
    }
    _dragDy = 0;
  }

  void _flashIcon(IconData icon) {
    _flashTimer?.cancel();
    setState(() => _flash = icon);
    _flashTimer = Timer(const Duration(milliseconds: 600), () {
      if (mounted) setState(() => _flash = null);
    });
  }

  // ---------- harvesting ----------

  void _scheduleRefresh() {
    _refresh?.cancel();
    _refresh = Timer.periodic(Duration(hours: _store!.refreshHours), (_) => _harvestAll());
  }

  Future<void> _harvestAll({List<String>? only}) async {
    final s = _store;
    if (s == null) return;
    if (_harvesting) {
      _say('harvest already running');
      return;
    }
    _harvesting = true;
    _refreshUi();
    final notes = <String>[];
    var captcha = false;
    for (final a in only ?? s.accounts) {
      _say('harvesting @$a');
      final r = await _harvester.harvest(a, knownSecUid: knownSecUids[a], log: _say);
      captcha = captcha || r.captcha;
      if (!s.accounts.contains(a)) continue;
      final cached = s.idsFor(a);
      final merged = {...cached, ...r.ids};
      await s.saveIds(a, merged);
      await s.setReport(a, r.report);
      _say('@$a: ${r.report}');
      notes.add('@$a ${merged.length} (+${merged.length - cached.length})');
      _rebuildBag();
    }
    _harvestNote = notes.join(' · ');
    _say('harvest done: $_harvestNote');
    if (captcha) {
      _say('CAPTCHA: hold 2s > Log in to TikTok > person icon, solve it, then Refresh video lists now');
    }
    _harvesting = false;
    _refreshUi();
  }

  // ---------- settings ----------

  Future<void> _applyOrientation() async {
    final o = switch (_store?.orientation) {
      'portrait' => [DeviceOrientation.portraitUp, DeviceOrientation.portraitDown],
      'landscape' => [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight],
      _ => <DeviceOrientation>[],
    };
    await SystemChrome.setPreferredOrientations(o);
  }

  Future<void> _openSettings() async {
    final s = _store;
    if (s == null) return;
    _send('pause');
    final before = List.of(s.accounts);
    _inSettings = true;
    final action = await Navigator.of(context).push<SettingsAction>(
      MaterialPageRoute(builder: (_) => SettingsScreen(store: s)),
    );
    _inSettings = false;
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    await _applyOrientation();
    _markActivity();
    _scheduleRefresh();
    _rebuildBag();
    await _applyMotion();

    final added = s.accounts.where((a) => !before.contains(a)).toList();
    if (action == SettingsAction.harvestNow) {
      _harvestAll();
    } else if (added.isNotEmpty) {
      _harvestAll(only: added);
    }

    final cur = _current;
    if (action == SettingsAction.cacheCleared ||
        cur == null ||
        !s.accounts.contains(cur.account)) {
      _next('settings changed');
    } else {
      _send(s.muted ? 'mute' : 'unMute');
      if (!_userPaused) _send('play');
    }
    if (action == SettingsAction.sleepNow) _sleep();
    _refreshUi();
  }

  // ---------- ui ----------

  void _say(String msg) {
    debugPrint('[wall] $msg');
    final t = DateTime.now();
    String two(int n) => n.toString().padLeft(2, '0');
    _log.add('${two(t.hour)}:${two(t.minute)}:${two(t.second)} $msg');
    if (_log.length > 10) _log.removeAt(0);
    _refreshUi();
  }

  void _refreshUi() {
    if (mounted) setState(() {});
  }

  String _stateName(int s) => switch (s) {
        0 => 'ended',
        1 => 'playing',
        2 => 'paused',
        3 => 'buffering',
        _ => 'init',
      };

  @override
  Widget build(BuildContext context) {
    final s = _store;
    final size = MediaQuery.sizeOf(context);
    final peek = s?.showHarvester ?? false;

    // keyed so swapping order keeps both webviews alive
    final harvesterView = peek
        ? Positioned(
            key: const ValueKey('harvester'),
            right: 12,
            top: 12,
            width: size.width * 0.45,
            height: size.height * 0.45,
            child: WebViewWidget(controller: _harvester.controller),
          )
        : Positioned(
            key: const ValueKey('harvester'),
            left: 0,
            top: 0,
            width: size.width,
            height: size.height,
            child: WebViewWidget(controller: _harvester.controller),
          );
    final playerView = Positioned(
      key: const ValueKey('player'),
      left: 0,
      top: 0,
      width: size.width,
      height: size.height,
      child: WebViewWidget(controller: _player),
    );

    return PopScope(
      canPop: false,
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Stack(
          children: [
            if (peek) ...[playerView, harvesterView] else ...[harvesterView, playerView],
            // only these gestures reach the app; nothing passes through to tiktok
            Positioned.fill(
              child: RawGestureDetector(
                behavior: HitTestBehavior.opaque,
                gestures: {
                  TapGestureRecognizer:
                      GestureRecognizerFactoryWithHandlers<TapGestureRecognizer>(
                    TapGestureRecognizer.new,
                    (r) => r.onTap = _togglePause,
                  ),
                  VerticalDragGestureRecognizer:
                      GestureRecognizerFactoryWithHandlers<VerticalDragGestureRecognizer>(
                    VerticalDragGestureRecognizer.new,
                    (r) {
                      r.onStart = (_) => _dragDy = 0;
                      r.onUpdate = (d) => _dragDy += d.delta.dy;
                      r.onEnd = _onSwipeEnd;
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
            if (_userPaused || _flash != null)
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
            if ((s?.debug ?? true) && !_asleep)
              Positioned(left: 8, right: 8, bottom: 8, child: IgnorePointer(child: _debugPanel())),
            // asleep: black screen at minimum backlight, any tap wakes it
            if (_asleep)
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => _wake('tap'),
                  child: const ColoredBox(color: Colors.black),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _debugPanel() {
    final c = _current;
    final head = c == null
        ? 'no video'
        : '@${c.account}  ${c.id}  ${_userPaused ? 'PAUSED' : _stateName(_state)}  '
            '${_time.toStringAsFixed(0)}/${_duration.toStringAsFixed(0)}s';
    final pool = 'pool ${_bag.size} (left this round ${_bag.remaining})  '
        '${_harvesting ? 'harvesting...' : _harvestNote}';
    final m = _motion;
    final st = _store;
    final motion = (m == null || st == null || !st.motionSleep)
        ? 'motion sleep off'
        : !m.running
            ? 'motion: ${m.status}'
            : 'motion ${m.lastScore.toStringAsFixed(1)}% (wakes over ${m.threshold}%)  '
                'idle ${DateTime.now().difference(_lastActivity).inSeconds}s, sleeps at ${st.sleepAfterSec}s';
    return DecoratedBox(
      decoration: BoxDecoration(
        color: const Color(0xB3000000),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Text(
          [head, pool, motion, ..._log, 'tap pause · swipe up next · swipe down back · hold 2s settings']
              .join('\n'),
          style: const TextStyle(color: Colors.white, fontSize: 11, fontFamily: 'monospace'),
        ),
      ),
    );
  }
}
