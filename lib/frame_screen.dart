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

import 'emoji_data.dart';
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
  // dims first (slideshow keeps going), then goes dark and stops advancing
  late final SleepGuard _guard = SleepGuard(
    twoStage: true,
    onSleep: () => _advance?.cancel(),
    onWake: () {
      _schedule();
      _refresh();
    },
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
    var v = _history.back();
    // step past anything hidden or deleted since it was shown
    while (v != null && (_lib.byId(v.id)?.hidden ?? true)) {
      v = _history.back();
    }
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
      if (!mounted) return;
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
    if (action == SettingsAction.sleepNow) {
      if (_s.photoDimAfterSec == 0) {
        _guard.sleep();
      } else {
        _guard.dim();
      }
    }
    _pollNow();
    _refresh();
  }

  // ---------- reactions ----------

  Future<void> _openReact(PhotoItem photo) async {
    _guard.markActivity();
    _guard.suspended = true;
    _advance?.cancel();
    final picked = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _ReactSheet(
        name: photo.fromName,
        quick: {..._s.recentReactions, ...defaultQuickReactions}.take(8).toList(),
      ),
    );
    _guard.suspended = false;
    _guard.markActivity();
    if (picked != null) await _sendReaction(photo, picked);
    _schedule();
  }

  Future<void> _sendReaction(PhotoItem photo, String picked) async {
    final token = _s.botToken.trim();
    if (token.isEmpty) return;
    final isEmoji = picked.startsWith('emoji:');
    final body = picked.substring(picked.indexOf(':') + 1).trim();
    if (body.isEmpty) return;
    final wall = _s.wallName.trim().isEmpty ? 'the wall' : _s.wallName.trim();
    final text = isEmoji ? '$body reaction from $wall' : 'Message from $wall: "$body"';
    // in a private chat the chat id is the user id, which covers photos saved before chat ids were kept
    final chat = photo.chatId != 0 ? photo.chatId : photo.fromId;
    try {
      await TelegramClient(token).send(chat, text, replyTo: photo.messageId);
      if (isEmoji) await _s.addRecentReaction(body);
      _say('sent ${isEmoji ? body : 'a message'} to ${photo.fromName}');
      _toast('Sent to ${photo.fromName}');
    } catch (e) {
      _toast('Could not send: $e');
    }
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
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
                right: 84,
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
            // sits above the gesture layer so its tap doesn't pause the slideshow
            if (photo != null && _s.botToken.trim().isNotEmpty)
              Positioned(
                right: 16,
                bottom: 10,
                child: Material(
                  color: const Color(0x66000000),
                  shape: const CircleBorder(),
                  child: IconButton(
                    tooltip: 'React',
                    icon: const Icon(Icons.add_reaction_outlined, color: Colors.white),
                    onPressed: () => _openReact(photo),
                  ),
                ),
              ),
            // paused badge stays in the corner so it doesn't cover the photo
            if (_paused && !_guard.resting)
              Positioned(
                top: 16,
                right: 16,
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: const Color(0x99000000),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.pause, size: 20, color: Colors.white),
                          SizedBox(width: 6),
                          Text('Paused', style: TextStyle(color: Colors.white, fontSize: 14)),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            if (_flash != null)
              Center(
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: const BoxDecoration(
                      color: Color(0x88000000),
                      shape: BoxShape.circle,
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Icon(_flash, size: 56, color: Colors.white),
                    ),
                  ),
                ),
              ),
            if (_s.debug && !_guard.resting)
              Positioned(
                left: 8,
                right: _paused ? 150 : 8,
                top: 8,
                child: IgnorePointer(child: _debugPanel()),
              ),
            // dimmed: photo still shows at minimum backlight; a tap only wakes it
            if (_guard.dimmed)
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => _guard.wake('tap'),
                  child: const SizedBox.expand(),
                ),
              ),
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

// quick emoji row, a full picker behind "More", and a text reply; returns "emoji:..." or "text:..."
class _ReactSheet extends StatefulWidget {
  const _ReactSheet({required this.name, required this.quick});
  final String name;
  final List<String> quick;

  @override
  State<_ReactSheet> createState() => _ReactSheetState();
}

class _ReactSheetState extends State<_ReactSheet> {
  final _text = TextEditingController();
  bool _writing = false;
  bool _more = false;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _sendText() {
    final t = _text.text.trim();
    if (t.isNotEmpty) Navigator.pop(context, 'text:$t');
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 16, 16, MediaQuery.viewInsetsOf(context).bottom + 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text("React to ${widget.name}'s photo",
              textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 12),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              for (final e in widget.quick)
                InkWell(
                  borderRadius: BorderRadius.circular(32),
                  onTap: () => Navigator.pop(context, 'emoji:$e'),
                  child: Padding(
                    padding: const EdgeInsets.all(10),
                    child: Text(e, style: const TextStyle(fontSize: 36)),
                  ),
                ),
              ActionChip(
                avatar: Icon(_more ? Icons.expand_less : Icons.add_reaction_outlined),
                label: Text(_more ? 'Less' : 'More'),
                onPressed: () => setState(() => _more = !_more),
              ),
            ],
          ),
          if (_more) ...[
            const SizedBox(height: 8),
            SizedBox(
              height: (MediaQuery.sizeOf(context).height * 0.42).clamp(240, 420).toDouble(),
              child: DefaultTabController(
                length: emojiCategories.length,
                child: Column(
                  children: [
                    TabBar(
                      isScrollable: true,
                      tabAlignment: TabAlignment.start,
                      tabs: [for (final c in emojiCategories.keys) Tab(text: c)],
                    ),
                    Expanded(
                      child: TabBarView(
                        children: [
                          for (final list in emojiCategories.values)
                            GridView.builder(
                              padding: const EdgeInsets.only(top: 8),
                              gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                                maxCrossAxisExtent: 56,
                              ),
                              itemCount: list.length,
                              itemBuilder: (_, i) => InkWell(
                                borderRadius: BorderRadius.circular(28),
                                onTap: () => Navigator.pop(context, 'emoji:${list[i]}'),
                                child: Center(
                                  child: Text(list[i], style: const TextStyle(fontSize: 30)),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
          const SizedBox(height: 12),
          if (!_writing)
            OutlinedButton.icon(
              onPressed: () => setState(() => _writing = true),
              icon: const Icon(Icons.chat_bubble_outline),
              label: const Text('Reply with a message'),
            )
          else
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _text,
                    autofocus: true,
                    maxLength: 300,
                    textCapitalization: TextCapitalization.sentences,
                    decoration: InputDecoration(hintText: 'Message to ${widget.name}'),
                    onSubmitted: (_) => _sendText(),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.filled(onPressed: _sendText, icon: const Icon(Icons.send)),
              ],
            ),
        ],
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
