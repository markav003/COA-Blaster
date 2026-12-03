// Programmer: Mark Antonov
// Date: 12/03/2026
// description: collects an account's video ids, first through tiktok's own list api from inside the page, then by scrolling the grid

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'config.dart';
import 'web.dart';

class HarvestResult {
  HarvestResult(this.ids, {this.captcha = false, this.report = ''});
  final Set<String> ids;
  final bool captcha;
  final String report;
}

// runs inside tiktok.com so the page's own sdk signs the requests and cookies apply.
// __FALLBACK_SECUID__ and __MAX__ are filled in from dart
const _apiJs = r'''
(function () {
  if (window.__coa && !window.__coa.done) return 'running';
  var st = window.__coa = { done: false, ids: [], pages: 0, mode: '', err: [] };
  var seen = {};
  function findSecUid() {
    try {
      var el = document.getElementById('__UNIVERSAL_DATA_FOR_REHYDRATION__');
      var u = JSON.parse(el.textContent).__DEFAULT_SCOPE__['webapp.user-detail'].userInfo.user;
      if (u && u.secUid) return u.secUid;
    } catch (e) {}
    return __FALLBACK_SECUID__;
  }
  var secUid = findSecUid();
  if (!secUid) { st.err.push('no secUid'); st.done = true; return 'nosec'; }
  var base = {
    aid: '1988', app_language: 'en', app_name: 'tiktok_web', browser_language: 'en-US',
    browser_name: 'Mozilla', browser_online: 'true', browser_platform: 'Win32',
    browser_version: '5.0 (Windows)', channel: 'tiktok_web', cookie_enabled: 'true',
    device_platform: 'web_pc', focus_state: 'true', from_page: 'user', history_len: '2',
    is_fullscreen: 'false', is_page_visible: 'true', language: 'en', os: 'windows',
    region: 'US', screen_height: '1080', screen_width: '1920', secUid: secUid,
    tz_name: 'America/Los_Angeles', webcast_language: 'en'
  };
  function url(path, extra) {
    var p = {}, k;
    for (k in base) p[k] = base[k];
    for (k in extra) p[k] = String(extra[k]);
    return path + '?' + new URLSearchParams(p).toString();
  }
  function take(items) {
    for (var i = 0; i < items.length; i++) {
      var it = items[i];
      if (!it || !it.id || it.imagePost || seen[it.id]) continue;
      seen[it.id] = 1;
      st.ids.push(String(it.id));
    }
  }
  async function getJson(u) {
    var r = await fetch(u, { credentials: 'include' });
    var t = await r.text();
    if (!t) throw new Error('empty body, http ' + r.status);
    var j = JSON.parse(t);
    if (j.statusCode && j.statusCode !== 0) throw new Error('status ' + j.statusCode + ' ' + (j.statusMsg || ''));
    return j;
  }
  function pause() { return new Promise(function (res) { setTimeout(res, 700 + Math.random() * 700); }); }
  // newest to oldest by timestamp cursor, same approach yt-dlp uses
  async function creator() {
    var cursor = Date.now();
    while (st.pages < __MAX__) {
      var j = await getJson(url('/api/creator/item_list/', { count: 15, cursor: cursor, type: 1 }));
      st.pages++;
      var items = j.itemList || [];
      take(items);
      var old = cursor;
      var last = items.length ? items[items.length - 1].createTime : 0;
      cursor = last ? last * 1000 : 0;
      if (!cursor || cursor === old) cursor = old - 7 * 86400000;
      if (cursor < 1472706000000 || !j.hasMorePrevious) break;
      await pause();
    }
  }
  // the endpoint the profile grid itself uses
  async function post() {
    var cursor = '0';
    while (st.pages < __MAX__) {
      var j = await getJson(url('/api/post/item_list/', { count: 35, cursor: cursor, coverFormat: 2 }));
      st.pages++;
      if (!j.itemList) { if (st.pages === 1) throw new Error('no itemList'); break; }
      take(j.itemList);
      if (!j.hasMore || !j.cursor || String(j.cursor) === cursor) break;
      cursor = String(j.cursor);
      await pause();
    }
  }
  (async function () {
    try { st.mode = 'creator'; await creator(); }
    catch (e) { st.err.push('creator: ' + String(e && e.message || e).slice(0, 80)); }
    if (!st.ids.length) {
      st.pages = 0;
      try { st.mode = 'post'; await post(); }
      catch (e) { st.err.push('post: ' + String(e && e.message || e).slice(0, 80)); }
    }
    st.done = true;
  })();
  return 'started';
})()
''';

const _pollJs = '''
JSON.stringify(window.__coa ? {
  done: window.__coa.done, n: window.__coa.ids.length, pages: window.__coa.pages,
  mode: window.__coa.mode, err: window.__coa.err.join('; ')
} : null)
''';

const _captchaJs = '''
JSON.stringify(!!document.querySelector('#captcha-verify-container-main-page, .captcha_verify_container, .captcha-verify-container, iframe[src*="captcha"]'))
''';

// __ACCOUNT__ gets replaced with the json-encoded username
const _scrollJs = r'''
(function () {
  var want = __ACCOUNT__;
  var out = [];
  var links = document.querySelectorAll('a[href*="/video/"]');
  for (var i = 0; i < links.length; i++) {
    var h = links[i].getAttribute('href') || '';
    var m = h.match(/\/@([^\/?#]+)\/video\/(\d+)/);
    if (m && decodeURIComponent(m[1]).toLowerCase() === want) out.push(m[2]);
  }
  var close = document.querySelector('[data-e2e="modal-close-inner-button"]');
  if (close) close.click();
  if (links.length) links[links.length - 1].scrollIntoView({ block: 'end' });
  window.scrollBy(0, Math.max(window.innerHeight * 2, 1500));
  return JSON.stringify({ ids: out, links: links.length });
})()
''';

class Harvester {
  Harvester() : controller = makeController(background: Colors.white) {
    controller.setUserAgent(desktopUa);
    controller.setNavigationDelegate(NavigationDelegate(
      onNavigationRequest: blockAppLinks,
      onPageFinished: (_) {
        final l = _loaded;
        if (l != null && !l.isCompleted) l.complete();
      },
    ));
  }

  final WebViewController controller;
  final _rng = Random();
  Completer<void>? _loaded;
  bool _busy = false;

  Future<HarvestResult> harvest(
    String account, {
    String? knownSecUid,
    void Function(String)? log,
  }) async {
    if (_busy) return HarvestResult({}, report: 'skipped, already harvesting');
    _busy = true;
    final ids = <String>{};
    final notes = <String>[];
    var captcha = false;
    try {
      _loaded = Completer<void>();
      await controller.loadRequest(Uri.parse('https://www.tiktok.com/@$account'));
      await _loaded!.future.timeout(const Duration(seconds: 30), onTimeout: () {});
      await Future<void>.delayed(const Duration(seconds: 3));

      final api = await _viaApi(account, knownSecUid, log);
      ids.addAll(api.ids);
      notes.add(api.note);

      if (ids.isEmpty) {
        final dom = await _viaScroll(account, log);
        ids.addAll(dom.ids);
        notes.add(dom.note);
      }
      captcha = await _evalJson(_captchaJs) == true;
      if (captcha) notes.add('CAPTCHA showing');
    } catch (e) {
      notes.add('error: $e');
    } finally {
      _busy = false;
      controller.loadHtmlString('<html><body></body></html>').ignore();
    }
    return HarvestResult(ids, captcha: captcha, report: notes.join(' | '));
  }

  Future<({Set<String> ids, String note})> _viaApi(
      String account, String? knownSecUid, void Function(String)? log) async {
    final js = _apiJs
        .replaceFirst('__FALLBACK_SECUID__', jsonEncode(knownSecUid ?? ''))
        .replaceAll('__MAX__', '200');
    final start = await _evalJson(js);
    if (start == 'nosec') return (ids: <String>{}, note: 'api: no secUid on page');
    if (start != 'started' && start != 'running') {
      return (ids: <String>{}, note: 'api: did not start ($start)');
    }

    final deadline = DateTime.now().add(const Duration(minutes: 6));
    var lastLogged = -1;
    while (DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 1500));
      final s = await _evalJson(_pollJs);
      if (s is! Map) continue;
      final pages = (s['pages'] as num?)?.toInt() ?? 0;
      final n = (s['n'] as num?)?.toInt() ?? 0;
      if (pages ~/ 5 != lastLogged) {
        lastLogged = pages ~/ 5;
        log?.call('  @$account api ${s['mode']} page $pages: $n ids');
      }
      if (s['done'] == true) {
        final list = await _evalJson('JSON.stringify(window.__coa.ids)');
        final ids = list is List ? list.map((e) => '$e').toSet() : <String>{};
        final err = '${s['err'] ?? ''}';
        return (
          ids: ids,
          note: 'api ${s['mode']}: ${ids.length} ids in $pages pages${err.isEmpty ? '' : ' ($err)'}',
        );
      }
    }
    return (ids: <String>{}, note: 'api: timed out');
  }

  Future<({Set<String> ids, String note})> _viaScroll(
      String account, void Function(String)? log) async {
    final ids = <String>{};
    var stale = 0;
    var empty = 0;
    var links = 0;
    for (var round = 0; round < 80; round++) {
      final before = ids.length;
      final p = await _evalJson(_scrollJs.replaceFirst('__ACCOUNT__', jsonEncode(account)));
      if (p is Map) {
        ids.addAll((p['ids'] as List? ?? const []).map((e) => '$e'));
        links = (p['links'] as num?)?.toInt() ?? links;
      }
      // stop when the list stops growing or nothing ever shows up
      if (ids.isEmpty) {
        if (++empty >= 8) break;
      } else {
        stale = ids.length == before ? stale + 1 : 0;
        if (stale >= 5) break;
      }
      if (round % 5 == 0) log?.call('  @$account scroll r$round: ${ids.length} ids, $links links');
      await Future<void>.delayed(Duration(milliseconds: 1400 + _rng.nextInt(900)));
    }
    return (ids: ids, note: 'scroll: ${ids.length} ids, $links links');
  }

  // android returns js strings json-encoded, so decode up to twice
  Future<Object?> _evalJson(String js) async {
    try {
      final raw = (await controller.runJavaScriptReturningResult(js)).toString();
      Object? d = jsonDecode(raw);
      if (d is String) {
        try {
          d = jsonDecode(d);
        } catch (_) {}
      }
      return d;
    } catch (_) {
      return null;
    }
  }
}
