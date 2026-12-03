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
  HarvestResult(this.ids, {this.captcha = false, this.report = '', this.secUid = ''});
  final Set<String> ids;
  final bool captcha;
  final String report;
  // the account's internal id, saved so a later captcha page can't block the lookup
  final String secUid;
}

// runs inside tiktok.com so the page's own sdk signs the requests and cookies apply.
// __ACCOUNT__, __FALLBACK_SECUID__, __KNOWN__ and __MAX__ are filled in from dart
const _apiJs = r'''
(function () {
  if (window.__coa && !window.__coa.done) return 'running';
  var st = window.__coa = { done: false, ids: [], pages: 0, mode: '', err: [], secUid: '', secFrom: '', upToDate: false };
  var want = __ACCOUNT__;
  var fallback = __FALLBACK_SECUID__;
  // ids already cached; once a whole page is old news, the rest is too (lists run newest first)
  var known = __KNOWN__;
  var incremental = Object.keys(known).length > 0;
  var seen = {};
  var base = null;
  function fromData(d) {
    try {
      var u = d.__DEFAULT_SCOPE__['webapp.user-detail'].userInfo.user;
      if (u && u.secUid && String(u.uniqueId).toLowerCase() === want) return u.secUid;
    } catch (e) {}
    return '';
  }
  function fromPage() {
    try {
      return fromData(JSON.parse(document.getElementById('__UNIVERSAL_DATA_FOR_REHYDRATION__').textContent));
    } catch (e) { return ''; }
  }
  // the visible page can be a captcha screen, but the raw profile html still carries the data
  async function fromFetch() {
    try {
      var html = await (await fetch('/@' + encodeURIComponent(want), { credentials: 'include' })).text();
      var m = html.match(/<script id="__UNIVERSAL_DATA_FOR_REHYDRATION__"[^>]*>([\s\S]*?)<\/script>/);
      return m ? fromData(JSON.parse(m[1])) : '';
    } catch (e) { return ''; }
  }
  function url(path, extra) {
    var p = {}, k;
    for (k in base) p[k] = base[k];
    for (k in extra) p[k] = String(extra[k]);
    return path + '?' + new URLSearchParams(p).toString();
  }
  // returns how many items on the page were not cached before
  function take(items) {
    var fresh = 0;
    for (var i = 0; i < items.length; i++) {
      var it = items[i];
      if (!it || !it.id) continue;
      if (!known[it.id]) fresh++;
      if (it.imagePost || seen[it.id]) continue;
      seen[it.id] = 1;
      st.ids.push(String(it.id));
    }
    return fresh;
  }
  function caughtUp(items, fresh) {
    if (incremental && items.length && fresh === 0) { st.upToDate = true; return true; }
    return false;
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
      if (caughtUp(items, take(items))) break;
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
      if (caughtUp(j.itemList, take(j.itemList))) break;
      if (!j.hasMore || !j.cursor || String(j.cursor) === cursor) break;
      cursor = String(j.cursor);
      await pause();
    }
  }
  (async function () {
    var sec = fromPage();
    st.secFrom = 'page';
    if (!sec) { sec = await fromFetch(); st.secFrom = 'fetched page'; }
    if (!sec && fallback) { sec = fallback; st.secFrom = 'saved'; }
    if (!sec) { st.err.push('no secUid'); st.done = true; return; }
    st.secUid = sec;
    base = {
      aid: '1988', app_language: 'en', app_name: 'tiktok_web', browser_language: 'en-US',
      browser_name: 'Mozilla', browser_online: 'true', browser_platform: 'Win32',
      browser_version: '5.0 (Windows)', channel: 'tiktok_web', cookie_enabled: 'true',
      device_platform: 'web_pc', focus_state: 'true', from_page: 'user', history_len: '2',
      is_fullscreen: 'false', is_page_visible: 'true', language: 'en', os: 'windows',
      region: 'US', screen_height: '1080', screen_width: '1920', secUid: sec,
      tz_name: 'America/Los_Angeles', webcast_language: 'en'
    };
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
  mode: window.__coa.mode, err: window.__coa.err.join('; '),
  secUid: window.__coa.secUid, secFrom: window.__coa.secFrom, upToDate: window.__coa.upToDate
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
    Set<String> known = const {},
    void Function(String)? log,
  }) async {
    if (_busy) return HarvestResult({}, report: 'skipped, already harvesting');
    _busy = true;
    final ids = <String>{};
    final notes = <String>[];
    var captcha = false;
    var secUid = '';
    try {
      _loaded = Completer<void>();
      await controller.loadRequest(Uri.parse('https://www.tiktok.com/@$account'));
      await _loaded!.future.timeout(const Duration(seconds: 30), onTimeout: () {});
      await Future<void>.delayed(const Duration(seconds: 3));

      final api = await _viaApi(account, knownSecUid, known, log);
      ids.addAll(api.ids);
      notes.add(api.note);
      secUid = api.secUid;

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
    return HarvestResult(ids, captcha: captcha, report: notes.join(' | '), secUid: secUid);
  }

  Future<({Set<String> ids, String note, String secUid})> _viaApi(String account,
      String? knownSecUid, Set<String> known, void Function(String)? log) async {
    final js = _apiJs
        .replaceFirst('__ACCOUNT__', jsonEncode(account.toLowerCase()))
        .replaceFirst('__FALLBACK_SECUID__', jsonEncode(knownSecUid ?? ''))
        .replaceFirst('__KNOWN__', jsonEncode({for (final id in known) id: 1}))
        .replaceAll('__MAX__', '200');
    final start = await _evalJson(js);
    if (start != 'started' && start != 'running') {
      return (ids: <String>{}, note: 'api: did not start ($start)', secUid: '');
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
        final sec = '${s['secUid'] ?? ''}';
        if (sec.isEmpty) return (ids: ids, note: 'api: could not find the account id ($err)', secUid: '');
        return (
          ids: ids,
          note: 'api ${s['mode']}: ${ids.length} ids in $pages pages'
              '${s['upToDate'] == true ? ', caught up' : ''}, id from ${s['secFrom']}'
              '${err.isEmpty ? '' : ' ($err)'}',
          secUid: sec,
        );
      }
    }
    return (ids: <String>{}, note: 'api: timed out', secUid: '');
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
