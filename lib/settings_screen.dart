// Programmer: Mark Antonov
// Date: 12/03/2026
// description: pick which accounts are in rotation (committee of affairs by default) plus wall options

import 'package:flutter/material.dart';

import 'config.dart';
import 'login_screen.dart';
import 'store.dart';

enum SettingsAction { saved, harvestNow, cacheCleared, sleepNow }

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key, required this.store});
  final Store store;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final _input = TextEditingController();
  late List<String> _accounts = List.of(widget.store.accounts);
  SettingsAction _result = SettingsAction.saved;

  Store get _s => widget.store;

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  void _toast(String msg) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));

  void _save() {
    _s.setAccounts(_accounts);
    setState(() {});
  }

  void _add() {
    final a = normalizeAccount(_input.text);
    if (a == null) return _toast('That does not look like a TikTok username');
    if (_accounts.contains(a)) return _toast('@$a is already in rotation');
    _accounts.add(a);
    _input.clear();
    _save();
  }

  String _cacheLabel(String a) {
    final n = _s.idsFor(a).length;
    final t = _s.harvestedAt(a);
    if (t == null) return n == 0 ? 'not harvested yet' : '$n videos';
    final ago = DateTime.now().difference(t);
    final when = ago.inMinutes < 60 ? '${ago.inMinutes}m ago' : '${ago.inHours}h ago';
    return '$n videos cached, refreshed $when';
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) Navigator.of(context).pop(_result);
      },
      child: Scaffold(
        appBar: AppBar(title: const Text('Wall settings')),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text('Accounts in rotation', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 4),
            const Text('Every video from every account goes into one pool, '
                'so accounts with more posts come up more often.'),
            for (final a in _accounts)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text('@$a'),
                subtitle: Text([_cacheLabel(a), _s.report(a)]
                    .where((t) => t.isNotEmpty)
                    .join('\n')),
                trailing: IconButton(
                  icon: const Icon(Icons.delete_outline),
                  tooltip: 'Remove',
                  onPressed: _accounts.length > 1
                      ? () {
                          _accounts.remove(a);
                          _save();
                        }
                      : null,
                ),
              ),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _input,
                    decoration: const InputDecoration(
                      hintText: 'username, @username, or profile link',
                    ),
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
                  _save();
                },
                child: const Text('Reset to Committee of Affairs only'),
              ),
            ),
            const Divider(height: 32),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Mute sound'),
              value: _s.muted,
              onChanged: (v) => setState(() => _s.muted = v),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Show debug overlay'),
              value: _s.debug,
              onChanged: (v) => setState(() => _s.debug = v),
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
              title: const Text('Orientation'),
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
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Check for new videos every'),
              trailing: DropdownButton<int>(
                value: _s.refreshHours,
                items: [
                  for (final h in const [1, 3, 6, 12, 24])
                    DropdownMenuItem(value: h, child: Text('$h h')),
                ],
                onChanged: (v) => setState(() => _s.refreshHours = v ?? 6),
              ),
            ),
            const Divider(height: 32),
            Text('Sleep and wake', style: Theme.of(context).textTheme.titleMedium),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Sleep when nobody is around'),
              subtitle: const Text('Front camera watches for motion; screen goes black '
                  'and the video pauses until someone walks by or taps it'),
              value: _s.motionSleep,
              onChanged: (v) => setState(() => _s.motionSleep = v),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              enabled: _s.motionSleep,
              title: const Text('Sleep after no motion for'),
              trailing: DropdownButton<int>(
                value: _s.sleepAfterSec,
                items: const [
                  DropdownMenuItem(value: 30, child: Text('30 s')),
                  DropdownMenuItem(value: 60, child: Text('1 min')),
                  DropdownMenuItem(value: 120, child: Text('2 min')),
                  DropdownMenuItem(value: 300, child: Text('5 min')),
                  DropdownMenuItem(value: 600, child: Text('10 min')),
                  DropdownMenuItem(value: 900, child: Text('15 min')),
                  DropdownMenuItem(value: 1800, child: Text('30 min')),
                ],
                onChanged: _s.motionSleep
                    ? (v) => setState(() => _s.sleepAfterSec = v ?? 300)
                    : null,
              ),
            ),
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
                onChanged: _s.motionSleep
                    ? (v) => setState(() => _s.sensitivity = v ?? 'medium')
                    : null,
              ),
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: _s.motionSleep
                    ? () => Navigator.of(context).pop(SettingsAction.sleepNow)
                    : null,
                child: const Text('Test: sleep now'),
              ),
            ),
            const Divider(height: 32),
            FilledButton.tonal(
              onPressed: () => Navigator.of(context).pop(SettingsAction.harvestNow),
              child: const Text('Refresh video lists now'),
            ),
            const SizedBox(height: 8),
            OutlinedButton(
              onPressed: () => Navigator.of(context)
                  .push(MaterialPageRoute(builder: (_) => const LoginScreen())),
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
            const SizedBox(height: 24),
            const Text('On the wall, hold anywhere for 2 seconds to come back here.',
                style: TextStyle(color: Colors.white54)),
          ],
        ),
      ),
    );
  }
}
