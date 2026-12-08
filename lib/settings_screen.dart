// Programmer: Mark Antonov
// Date: 12/03/2026
// description: settings for both modes: tiktok accounts, photo frame (telegram), sleep/wake, display

import 'dart:async';

import 'package:flutter/material.dart';

import 'config.dart';
import 'login_screen.dart';
import 'photos.dart';
import 'photos_screen.dart';
import 'store.dart';
import 'telegram.dart';

enum SettingsAction { saved, harvestNow, cacheCleared, sleepNow, modeChanged }

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key, required this.store, required this.library});
  final Store store;
  final PhotoLibrary library;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final _input = TextEditingController();
  late final _token = TextEditingController(text: widget.store.botToken);
  late final _wallName = TextEditingController(text: widget.store.wallName);
  late List<String> _accounts = List.of(widget.store.accounts);
  late final String _startMode;
  SettingsAction _result = SettingsAction.saved;
  String _botCheck = '';
  bool _showToken = false;
  Timer? _live;
  bool _polling = false;
  String _lastCheck = '';

  Store get _s => widget.store;

  @override
  void initState() {
    super.initState();
    _startMode = widget.store.mode;
    // keep the senders list live while this screen is open
    _live = Timer.periodic(const Duration(seconds: 5), (_) => _livePoll());
    _livePoll();
  }

  Future<void> _livePoll() async {
    if (_polling || _s.mode != 'photos' || _s.botToken.trim().isEmpty) return;
    _polling = true;
    try {
      final added = await PhotoInbox(_s, widget.library, log: (_) {}).poll();
      final t = TimeOfDay.now();
      _lastCheck = 'Checked ${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
      if (added.isNotEmpty && mounted) {
        _toast('${added.length} new photo${added.length == 1 ? '' : 's'} added');
      }
    } catch (e) {
      _lastCheck = 'Telegram error: $e';
    } finally {
      _polling = false;
      if (mounted) setState(() {});
    }
  }

  Future<void> _setStatus(String id, String name, String status) async {
    await _s.setSender(int.parse(id), name, status);
    setState(() {});
    if (status == 'approved') {
      // in a private chat the chat id is the user id
      TelegramClient(_s.botToken.trim())
          .reply(int.parse(id), "You're approved. Send your photos again and they'll go on the wall.");
    }
  }

  @override
  void dispose() {
    _live?.cancel();
    _input.dispose();
    _token.dispose();
    _wallName.dispose();
    super.dispose();
  }

  void _toast(String msg) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));

  void _close([SettingsAction? action]) {
    Navigator.of(context)
        .pop(_s.mode != _startMode ? SettingsAction.modeChanged : (action ?? _result));
  }

  // ---------- tiktok ----------

  void _saveAccounts() {
    _s.setAccounts(_accounts);
    setState(() {});
  }

  void _add() {
    final a = normalizeAccount(_input.text);
    if (a == null) return _toast('That does not look like a TikTok username');
    if (_accounts.contains(a)) return _toast('@$a is already in rotation');
    _accounts.add(a);
    _input.clear();
    _saveAccounts();
  }

  String _cacheLabel(String a) {
    final n = _s.idsFor(a).length;
    final t = _s.harvestedAt(a);
    if (t == null) return n == 0 ? 'not harvested yet' : '$n videos';
    final ago = DateTime.now().difference(t);
    final when = ago.inMinutes < 60 ? '${ago.inMinutes}m ago' : '${ago.inHours}h ago';
    return '$n videos cached, refreshed $when';
  }

  // ---------- photos ----------

  Future<void> _checkBot() async {
    final token = _token.text.trim();
    _s.botToken = token;
    if (token.isEmpty) {
      setState(() => _botCheck = 'Paste the token from BotFather first.');
      return;
    }
    setState(() => _botCheck = 'Checking...');
    try {
      final name = await TelegramClient(token).username();
      _s.botUsername = name;
      setState(() => _botCheck = 'Connected to @$name');
    } catch (e) {
      setState(() => _botCheck = 'That token did not work: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final photos = _s.mode == 'photos';
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _close();
      },
      child: Scaffold(
        appBar: AppBar(title: const Text('Wall settings')),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            _heading('What the wall shows'),
            SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'tiktok', label: Text('TikTok'), icon: Icon(Icons.movie_outlined)),
                ButtonSegment(value: 'photos', label: Text('Photos'), icon: Icon(Icons.photo_outlined)),
              ],
              selected: {_s.mode},
              onSelectionChanged: (v) => setState(() => _s.mode = v.first),
            ),
            if (_s.mode != _startMode)
              const Padding(
                padding: EdgeInsets.only(top: 8),
                child: Text('Switches when you leave settings.', style: TextStyle(color: Colors.white54)),
              ),
            const Divider(height: 32),
            ...(photos ? _photoSection() : _tiktokSection()),
            const Divider(height: 32),
            ..._sleepSection(),
            const Divider(height: 32),
            _heading('Display'),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Show debug overlay'),
              value: _s.debug,
              onChanged: (v) => setState(() => _s.debug = v),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Orientation (TikTok mode)'),
              trailing: DropdownButton<String>(
                value: _s.orientation,
                items: const [
                  DropdownMenuItem(value: 'auto', child: Text('Auto')),
                  DropdownMenuItem(value: 'portrait', child: Text('Portrait')),
                  DropdownMenuItem(value: 'landscape', child: Text('Landscape')),
                ],
                onChanged: (v) => setState(() => _s.orientation = v ?? 'auto'),
              ),
            ),
            const SizedBox(height: 24),
            const Text('On the wall, hold anywhere for 2 seconds to come back here.',
                style: TextStyle(color: Colors.white54)),
          ],
        ),
      ),
    );
  }

  Widget _heading(String t) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Text(t, style: Theme.of(context).textTheme.titleMedium),
      );

  List<Widget> _tiktokSection() => [
        _heading('Accounts in rotation'),
        const Text('Every video from every account goes into one pool, '
            'so accounts with more posts come up more often.'),
        for (final a in _accounts)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text('@$a'),
            subtitle: Text([_cacheLabel(a), _s.report(a)].where((t) => t.isNotEmpty).join('\n')),
            trailing: IconButton(
              icon: const Icon(Icons.delete_outline),
              tooltip: 'Remove',
              onPressed: _accounts.length > 1
                  ? () {
                      _accounts.remove(a);
                      _saveAccounts();
                    }
                  : null,
            ),
          ),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _input,
                decoration: const InputDecoration(hintText: 'username, @username, or profile link'),
                onSubmitted: (_) => _add(),
              ),
            ),
            const SizedBox(width: 8),
            FilledButton(onPressed: _add, child: const Text('Add')),
          ],
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            onPressed: () {
              _accounts = List.of(defaultAccounts);
              _saveAccounts();
            },
            child: const Text('Reset to Committee of Affairs only'),
          ),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Mute sound'),
          value: _s.muted,
          onChanged: (v) => setState(() => _s.muted = v),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Show harvester window'),
          subtitle: const Text('Watch the profile scraper work (testing only)'),
          value: _s.showHarvester,
          onChanged: (v) => setState(() => _s.showHarvester = v),
        ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Check for new videos every'),
          trailing: DropdownButton<int>(
            value: _s.refreshHours,
            items: [
              for (final h in const [1, 3, 6, 12, 24]) DropdownMenuItem(value: h, child: Text('$h h')),
            ],
            onChanged: (v) => setState(() => _s.refreshHours = v ?? 6),
          ),
        ),
        const SizedBox(height: 8),
        FilledButton.tonal(
          onPressed: () => _close(SettingsAction.harvestNow),
          child: const Text('Refresh video lists now'),
        ),
        const SizedBox(height: 8),
        OutlinedButton(
          onPressed: () =>
              Navigator.of(context).push(MaterialPageRoute(builder: (_) => const LoginScreen())),
          child: const Text('Log in to TikTok (burner account)'),
        ),
        const SizedBox(height: 8),
        OutlinedButton(
          onPressed: () async {
            await _s.clearCache();
            _result = SettingsAction.cacheCleared;
            setState(() {});
            _toast('Cache cleared. Lists rebuild on the next refresh.');
          },
          child: const Text('Clear cached video lists'),
        ),
      ];

  List<Widget> _photoSection() {
    final senders = _s.senders.entries.toList()
      ..sort((a, b) => '${(a.value as Map)['status']}'.compareTo('${(b.value as Map)['status']}'));
    final onWall = widget.library.items.where((p) => !p.hidden).length;
    return [
      _heading('Telegram bot'),
      TextField(
        controller: _token,
        obscureText: !_showToken,
        autocorrect: false,
        enableSuggestions: false,
        decoration: InputDecoration(
          labelText: 'Bot token from BotFather',
          suffixIcon: IconButton(
            icon: Icon(_showToken ? Icons.visibility_off : Icons.visibility),
            onPressed: () => setState(() => _showToken = !_showToken),
          ),
        ),
        onChanged: (v) => _s.botToken = v.trim(),
      ),
      const SizedBox(height: 8),
      Row(
        children: [
          FilledButton.tonal(onPressed: _checkBot, child: const Text('Save and test')),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              _botCheck.isNotEmpty
                  ? _botCheck
                  : _s.botUsername.isNotEmpty
                      ? 'Bot: @${_s.botUsername}'
                      : '',
              style: const TextStyle(color: Colors.white70),
            ),
          ),
        ],
      ),
      const SizedBox(height: 16),
      _heading('Who can send photos'),
      Text(
        [
          if (senders.isEmpty) 'Nobody yet. Message the bot from your phone and you show up here within a few seconds.',
          if (_lastCheck.isNotEmpty) _lastCheck,
        ].join('\n'),
        style: const TextStyle(color: Colors.white54),
      ),
      for (final e in senders)
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: Text('${(e.value as Map)['name']}'),
          subtitle: Text(switch ('${(e.value as Map)['status']}') {
            'approved' => 'Approved: their photos go on the wall',
            'blocked' => 'Blocked: ignored',
            _ => 'Waiting for approval',
          }),
          trailing: Wrap(
            spacing: 4,
            children: [
              if ((e.value as Map)['status'] != 'approved')
                TextButton(
                  onPressed: () => _setStatus(e.key, '${(e.value as Map)['name']}', 'approved'),
                  child: const Text('Approve'),
                ),
              if ((e.value as Map)['status'] != 'blocked')
                TextButton(
                  onPressed: () => _setStatus(e.key, '${(e.value as Map)['name']}', 'blocked'),
                  child: const Text('Block'),
                ),
            ],
          ),
        ),
      const SizedBox(height: 16),
      _heading('Slideshow'),
      ListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('Time per photo'),
        trailing: DropdownButton<int>(
          value: _s.photoSeconds,
          items: const [
            DropdownMenuItem(value: 10, child: Text('10 s')),
            DropdownMenuItem(value: 20, child: Text('20 s')),
            DropdownMenuItem(value: 30, child: Text('30 s')),
            DropdownMenuItem(value: 60, child: Text('1 min')),
            DropdownMenuItem(value: 120, child: Text('2 min')),
            DropdownMenuItem(value: 300, child: Text('5 min')),
          ],
          onChanged: (v) => setState(() => _s.photoSeconds = v ?? 20),
        ),
      ),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('Show who sent each photo'),
        value: _s.showSender,
        onChanged: (v) => setState(() => _s.showSender = v),
      ),
      TextField(
        controller: _wallName,
        decoration: const InputDecoration(
          labelText: 'Name on reactions',
          hintText: 'e.g. the living room wall (default: the wall)',
        ),
        onChanged: (v) => _s.wallName = v.trim(),
      ),
      const SizedBox(height: 8),
      FilledButton.tonal(
        onPressed: () async {
          await Navigator.of(context).push(MaterialPageRoute(
            builder: (_) => PhotosScreen(library: widget.library, botName: _s.botUsername),
          ));
          setState(() {});
        },
        child: Text('Manage photos ($onWall of ${widget.library.items.length} on the wall)'),
      ),
    ];
  }

  // photo timers also allow never (stored as 0)
  static const _delaysOrNever = <DropdownMenuItem<int>>[
    DropdownMenuItem(value: 0, child: Text('Never')),
    ..._delays,
  ];

  static const _delays = <DropdownMenuItem<int>>[
    DropdownMenuItem(value: 30, child: Text('30 s')),
    DropdownMenuItem(value: 60, child: Text('1 min')),
    DropdownMenuItem(value: 120, child: Text('2 min')),
    DropdownMenuItem(value: 300, child: Text('5 min')),
    DropdownMenuItem(value: 600, child: Text('10 min')),
    DropdownMenuItem(value: 900, child: Text('15 min')),
    DropdownMenuItem(value: 1800, child: Text('30 min')),
  ];

  String _clock(int minutes) => TimeOfDay(hour: minutes ~/ 60, minute: minutes % 60).format(context);

  Future<void> _pickTime(int current, void Function(int) save) async {
    final t = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: current ~/ 60, minute: current % 60),
    );
    if (t != null) setState(() => save(t.hour * 60 + t.minute));
  }

  List<Widget> _sleepSection() {
    // photo mode dims first, then goes dark; tiktok goes straight to dark
    final photos = _s.mode == 'photos';
    final neverRests = photos && _s.photoDimAfterSec == 0 && _s.offAfterSec == 0;
    return [
      _heading('Sleep and wake'),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('Sleep when nobody is around'),
        subtitle: Text(photos
            ? 'Front camera watches for motion; the screen dims, then goes black, '
                'until someone walks by or taps it'
            : 'Front camera watches for motion; the screen goes black '
                'until someone walks by or taps it'),
        value: _s.motionSleep,
        onChanged: (v) => setState(() => _s.motionSleep = v),
      ),
      if (!photos)
        ListTile(
          contentPadding: EdgeInsets.zero,
          enabled: _s.motionSleep,
          title: const Text('Sleep after no motion for'),
          trailing: DropdownButton<int>(
            value: _s.sleepAfterSec,
            items: _delays,
            onChanged: _s.motionSleep ? (v) => setState(() => _s.sleepAfterSec = v ?? 300) : null,
          ),
        ),
      if (photos) ...[
        ListTile(
          contentPadding: EdgeInsets.zero,
          enabled: _s.motionSleep,
          title: const Text('Dim after no motion for'),
          trailing: DropdownButton<int>(
            value: _s.photoDimAfterSec,
            items: _delaysOrNever,
            onChanged:
                _s.motionSleep ? (v) => setState(() => _s.photoDimAfterSec = v ?? 300) : null,
          ),
        ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          enabled: _s.motionSleep,
          title: Text(_s.photoDimAfterSec == 0
              ? 'Turn the screen off after no motion for'
              : 'Then turn the screen off after'),
          subtitle: Text(_s.photoDimAfterSec == 0
              ? 'Dimming is off, so this counts from the last motion'
              : 'How long it stays dimmed before going fully dark'),
          trailing: DropdownButton<int>(
            value: _s.offAfterSec,
            items: _delaysOrNever,
            onChanged: _s.motionSleep ? (v) => setState(() => _s.offAfterSec = v ?? 300) : null,
          ),
        ),
      ],
      ListTile(
        contentPadding: EdgeInsets.zero,
        enabled: _s.motionSleep,
        title: const Text('Motion sensitivity'),
        subtitle: const Text('Higher wakes for smaller movements'),
        trailing: DropdownButton<String>(
          value: _s.sensitivity,
          items: const [
            DropdownMenuItem(value: 'low', child: Text('Low')),
            DropdownMenuItem(value: 'medium', child: Text('Medium')),
            DropdownMenuItem(value: 'high', child: Text('High')),
          ],
          onChanged: _s.motionSleep ? (v) => setState(() => _s.sensitivity = v ?? 'medium') : null,
        ),
      ),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('Quiet hours'),
        subtitle: Text('Screen stays off and motion is ignored, so a late-night walk past '
            "doesn't light it up. A tap still wakes it for a minute. "
            '${photos ? 'Afterwards it comes back dimmed.' : 'Afterwards motion wakes it again.'}'),
        value: _s.quietEnabled,
        onChanged: (v) => setState(() => _s.quietEnabled = v),
      ),
      if (_s.quietEnabled)
        Row(
          children: [
            const Text('From'),
            TextButton(
              onPressed: () => _pickTime(_s.quietStart, (m) => _s.quietStart = m),
              child: Text(_clock(_s.quietStart)),
            ),
            const SizedBox(width: 16),
            const Text('until'),
            TextButton(
              onPressed: () => _pickTime(_s.quietEnd, (m) => _s.quietEnd = m),
              child: Text(_clock(_s.quietEnd)),
            ),
          ],
        ),
      Align(
        alignment: Alignment.centerLeft,
        child: TextButton(
          onPressed: _s.motionSleep && !neverRests ? () => _close(SettingsAction.sleepNow) : null,
          child: Text(!photos
              ? 'Test: sleep now'
              : _s.photoDimAfterSec == 0
                  ? 'Test: turn off now'
                  : 'Test: dim now'),
        ),
      ),
    ];
  }
}
