// Programmer: Mark Antonov
// Date: 12/03/2026
// description: full screen player that pulls random videos from the shuffle bag and advances when each one ends

import 'dart:async';
import 'dart:convert';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'config.dart';
import 'harvester.dart';
import 'pool.dart';
import 'settings_screen.dart';
import 'store.dart';
import 'web.dart';

class PlayerScreen extends StatefulWidget {
  const PlayerScreen({super.key});

  @override
  State<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends State<PlayerScreen> with WidgetsBindingObserver {
  Store? _store;
  final _bag = ShuffleBag();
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
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      WakelockPlus.enable();
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
      _send('play');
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
    _playNext();
    _watchdog = Timer.periodic(const Duration(seconds: 5), (_) => _checkHealth());
    _scheduleRefresh();
    _harvestAll();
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

  Future<void> _playNext([String? why]) async {
    if (why != null) _say('next: $why');
    final v = _bag.next();
    _current = v;
    _state = -1;
    _ready = false;
    _time = 0;
    _duration = 0;
    _triedMuted = false;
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
        _send('play');
      case 'onStateChange':
        final s = (value as num?)?.toInt() ?? -1;
        if (s != _state) _say('state ${_stateName(s)}');
        _state = s;
        if (s == 1) _lastProgress = now;
        // ignore stray "ended" from the previous video right after a switch
        if (s == 0 && now.difference(_loadedAt).inSeconds >= 2) {
          _playNext();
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
      _playNext('invalid video removed');
    } else if (code == 3002 && !_triedMuted) {
      _triedMuted = true;
      _say('autoplay blocked, retrying muted');
      _send('mute');
      _send('play');
    } else {
      Future<void>.delayed(const Duration(seconds: 2), () {
        if (_current == v) _playNext('error $code');
      });
    }
  }

  void _checkHealth() {
    final v = _current;
    if (v == null) {
      if (_bag.size > 0) _playNext();
      return;
    }
    final now = DateTime.now();
    final sinceLoad = now.difference(_loadedAt).inSeconds;
    final idle = now.difference(_lastProgress).inSeconds;
    if (!_ready && sinceLoad > 25) {
      _playNext('never became ready');
    } else if (_duration > 0 && _time >= _duration - 0.4 && idle >= 3) {
      _playNext('ended (no event)');
    } else if (_state == 2 && idle > 5) {
      _send('play');
    } else if (_ready && idle > 30) {
      _playNext('stalled ${idle}s');
    } else if (sinceLoad > 900) {
      _playNext('over 15 min');
    }
  }

  // ---------- harvesting ----------

  void _scheduleRefresh() {
    _refresh?.cancel();
    _refresh = Timer.periodic(Duration(hours: _store!.refreshHours), (_) => _harvestAll());
  }

  Future<void> _harvestAll({List<String>? only}) async {
    final s = _store;
    if (s == null || _harvesting) return;
    _harvesting = true;
    _refreshUi();
    final notes = <String>[];
    for (final a in only ?? s.accounts) {
      _say('harvesting @$a');
      var r = await _harvester.harvest(a, desktop: true, log: _say);
      if (r.ids.isEmpty) {
        _say('desktop view got 0, trying mobile view');
        r = await _harvester.harvest(a, desktop: false, log: _say);
      }
      if (!s.accounts.contains(a)) continue;
      final cached = s.idsFor(a);
      final merged = {...cached, ...r.ids};
      await s.saveIds(a, merged);
      notes.add('@$a ${r.ids.length} found/${merged.length - cached.length} new'
          '${r.captcha ? ' CAPTCHA' : ''}${r.loginWall ? ' LOGIN' : ''}');
      _rebuildBag();
    }
    _harvestNote = notes.join(' · ');
    _say('harvest done: $_harvestNote');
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
    final action = await Navigator.of(context).push<SettingsAction>(
      MaterialPageRoute(builder: (_) => SettingsScreen(store: s)),
    );
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    await _applyOrientation();
    _scheduleRefresh();
    _rebuildBag();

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
      _playNext('settings changed');
    } else {
      _send(s.muted ? 'mute' : 'unMute');
      _send('play');
    }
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
            // swallows every touch so visitors can't poke tiktok; hold 2s for settings
            Positioned.fill(
              child: RawGestureDetector(
                behavior: HitTestBehavior.opaque,
                gestures: {
                  LongPressGestureRecognizer:
                      GestureRecognizerFactoryWithHandlers<LongPressGestureRecognizer>(
                    () => LongPressGestureRecognizer(duration: const Duration(seconds: 2)),
                    (r) => r.onLongPress = _openSettings,
                  ),
                },
                child: const SizedBox.expand(),
              ),
            ),
            if (s?.debug ?? true)
              Positioned(left: 8, right: 8, bottom: 8, child: IgnorePointer(child: _debugPanel())),
          ],
        ),
      ),
    );
  }

  Widget _debugPanel() {
    final c = _current;
    final head = c == null
        ? 'no video'
        : '@${c.account}  ${c.id}  ${_stateName(_state)}  '
            '${_time.toStringAsFixed(0)}/${_duration.toStringAsFixed(0)}s';
    final pool = 'pool ${_bag.size} (left this round ${_bag.remaining})  '
        '${_harvesting ? 'harvesting...' : _harvestNote}';
    return DecoratedBox(
      decoration: BoxDecoration(
        color: const Color(0xB3000000),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Text(
          [head, pool, ..._log, 'hold anywhere 2s for settings'].join('\n'),
          style: const TextStyle(color: Colors.white, fontSize: 11, fontFamily: 'monospace'),
        ),
      ),
    );
  }
}
