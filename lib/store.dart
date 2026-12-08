// Programmer: Mark Antonov
// Date: 12/03/2026
// description: persisted settings and the per-account video id cache

import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'config.dart';

class Store {
  Store._(this._p);
  final SharedPreferences _p;

  static Future<Store> open() async =>
      Store._(await SharedPreferences.getInstance());

  List<String> get accounts {
    final a = _p.getStringList('accounts');
    return (a == null || a.isEmpty) ? List.of(defaultAccounts) : a;
  }

  Future<void> setAccounts(List<String> v) => _p.setStringList('accounts', v);

  Set<String> idsFor(String account) =>
      (_p.getStringList('ids:$account') ?? const <String>[]).toSet();

  Future<void> saveIds(String account, Set<String> ids) async {
    await _p.setStringList('ids:$account', ids.toList());
    await _p.setInt('harvested:$account', DateTime.now().millisecondsSinceEpoch);
  }

  DateTime? harvestedAt(String account) {
    final t = _p.getInt('harvested:$account');
    return t == null ? null : DateTime.fromMillisecondsSinceEpoch(t);
  }

  // tiktok's internal account id; survives clearing the video cache
  String secUidFor(String account) => _p.getString('sec:$account') ?? '';
  Future<void> setSecUid(String account, String v) => _p.setString('sec:$account', v);

  // one line describing how the last harvest went, shown in settings
  String report(String account) => _p.getString('report:$account') ?? '';
  Future<void> setReport(String account, String v) => _p.setString('report:$account', v);

  Future<void> removeId(String account, String id) {
    final ids = idsFor(account)..remove(id);
    return _p.setStringList('ids:$account', ids.toList());
  }

  Future<void> clearCache() async {
    final keys = _p
        .getKeys()
        .where((k) =>
            k.startsWith('ids:') || k.startsWith('harvested:') || k.startsWith('report:'))
        .toList();
    for (final k in keys) {
      await _p.remove(k);
    }
  }

  bool get muted => _p.getBool('muted') ?? false;
  set muted(bool v) => _p.setBool('muted', v);

  // on by default while we're testing
  bool get debug => _p.getBool('debug') ?? true;
  set debug(bool v) => _p.setBool('debug', v);

  bool get showHarvester => _p.getBool('showHarvester') ?? false;
  set showHarvester(bool v) => _p.setBool('showHarvester', v);

  // auto, portrait, landscape
  String get orientation => _p.getString('orientation') ?? 'auto';
  set orientation(String v) => _p.setString('orientation', v);

  int get refreshHours => _p.getInt('refreshHours') ?? 6;
  set refreshHours(int v) => _p.setInt('refreshHours', v);

  bool get motionSleep => _p.getBool('motionSleep') ?? true;
  set motionSleep(bool v) => _p.setBool('motionSleep', v);

  int get sleepAfterSec => _p.getInt('sleepAfterSec') ?? 300;
  set sleepAfterSec(int v) => _p.setInt('sleepAfterSec', v);

  // photo mode's first stage, kept apart from tiktok's timer; 0 means never.
  // falls back to the shared delay so an existing setup keeps its value
  int get photoDimAfterSec => _p.getInt('photoDimAfterSec') ?? sleepAfterSec;
  set photoDimAfterSec(int v) => _p.setInt('photoDimAfterSec', v);

  // photo mode only: how long the dimmed stage lasts before the screen goes fully dark; 0 means never
  int get offAfterSec => _p.getInt('offAfterSec') ?? 300;
  set offAfterSec(int v) => _p.setInt('offAfterSec', v);

  // nightly window where the screen stays off and motion is ignored; minutes after midnight
  bool get quietEnabled => _p.getBool('quietEnabled') ?? false;
  set quietEnabled(bool v) => _p.setBool('quietEnabled', v);
  int get quietStart => _p.getInt('quietStart') ?? 23 * 60;
  set quietStart(int v) => _p.setInt('quietStart', v);
  int get quietEnd => _p.getInt('quietEnd') ?? 7 * 60;
  set quietEnd(int v) => _p.setInt('quietEnd', v);

  // high, medium, low
  String get sensitivity => _p.getString('sensitivity') ?? 'medium';
  set sensitivity(String v) => _p.setString('sensitivity', v);

  SharedPreferences get prefs => _p;

  // tiktok or photos
  String get mode => _p.getString('mode') ?? 'tiktok';
  set mode(String v) => _p.setString('mode', v);

  // ---------- photo frame ----------

  String get botToken => _p.getString('botToken') ?? '';
  set botToken(String v) => _p.setString('botToken', v);

  String get botUsername => _p.getString('botUsername') ?? '';
  set botUsername(String v) => _p.setString('botUsername', v);

  int get tgOffset => _p.getInt('tgOffset') ?? 0;
  set tgOffset(int v) => _p.setInt('tgOffset', v);

  int get photoSeconds => _p.getInt('photoSeconds') ?? 20;
  set photoSeconds(int v) => _p.setInt('photoSeconds', v);

  bool get showSender => _p.getBool('showSender') ?? true;
  set showSender(bool v) => _p.setBool('showSender', v);

  // last emojis used to react, newest first; they lead the quick row
  List<String> get recentReactions => _p.getStringList('recentReactions') ?? const [];
  Future<void> addRecentReaction(String e) {
    final list = [e, ...recentReactions.where((x) => x != e)].take(8).toList();
    return _p.setStringList('recentReactions', list);
  }

  // how the wall signs reactions, e.g. "the living room wall"
  String get wallName => _p.getString('wallName') ?? '';
  set wallName(String v) => _p.setString('wallName', v);

  // telegram user id -> {name, status: pending | approved | blocked}
  Map<String, dynamic> get senders {
    try {
      return jsonDecode(_p.getString('senders') ?? '{}') as Map<String, dynamic>;
    } catch (_) {
      return {};
    }
  }

  String senderStatus(int id) {
    final s = senders['$id'];
    return s is Map ? '${s['status']}' : 'unknown';
  }

  Future<void> setSender(int id, String name, String status) {
    final all = senders;
    all['$id'] = {'name': name, 'status': status};
    return _p.setString('senders', jsonEncode(all));
  }

  Future<void> removeSender(String id) {
    final all = senders..remove(id);
    return _p.setString('senders', jsonEncode(all));
  }
}
