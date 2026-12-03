// Programmer: Mark Antonov
// Date: 12/03/2026
// description: loads a profile page in a webview, scrolls it, and collects that account's video ids

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'config.dart';
import 'web.dart';

class HarvestResult {
  HarvestResult(this.ids, {this.captcha = false, this.loginWall = false});
  final Set<String> ids;
  final bool captcha;
  final bool loginWall;
}

// __ACCOUNT__ gets replaced with the json-encoded username
const _probeJs = r'''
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
  var cap = !!document.querySelector('#captcha-verify-container-main-page, .captcha_verify_container, .captcha-verify-container, iframe[src*="captcha"]');
  var login = !!document.querySelector('[data-e2e="login-modal"], #loginContainer');
  return JSON.stringify({ ids: out, cap: cap, login: login, title: document.title, links: links.length });
})()
''';

class Harvester {
  Harvester() : controller = makeController(background: Colors.white) {
    controller.setNavigationDelegate(NavigationDelegate(onPageFinished: (_) {
      final l = _loaded;
      if (l != null && !l.isCompleted) l.complete();
    }));
  }

  final WebViewController controller;
  final _rng = Random();
  Completer<void>? _loaded;
  bool _busy = false;

  Future<HarvestResult> harvest(
    String account, {
    bool desktop = true,
    int maxRounds = 80,
    void Function(String)? log,
  }) async {
    if (_busy) return HarvestResult({});
    _busy = true;
    final ids = <String>{};
    var captcha = false;
    var login = false;
    try {
      await controller.setUserAgent(desktop ? desktopUa : mobileUa);
      _loaded = Completer<void>();
      await controller.loadRequest(Uri.parse('https://www.tiktok.com/@$account'));
      await _loaded!.future.timeout(const Duration(seconds: 30), onTimeout: () {});
      await Future<void>.delayed(const Duration(seconds: 4));

      var stale = 0;
      var empty = 0;
      var title = '';
      var links = 0;
      for (var round = 0; round < maxRounds; round++) {
        final before = ids.length;
        final p = await _probe(account);
        if (p != null) {
          ids.addAll((p['ids'] as List? ?? const []).map((e) => e.toString()));
          captcha = captcha || p['cap'] == true;
          login = login || p['login'] == true;
          title = '${p['title']}';
          links = (p['links'] as num?)?.toInt() ?? 0;
        }
        // stop when the list stops growing (end of profile) or nothing ever shows
        if (ids.isEmpty) {
          if (++empty >= 8) break;
        } else {
          stale = ids.length == before ? stale + 1 : 0;
          if (stale >= 5) break;
        }
        if (round % 5 == 0) {
          log?.call('  @$account r$round: ${ids.length} ids, $links links'
              '${captcha ? ', CAPTCHA' : ''}${login ? ', login wall' : ''}');
        }
        await Future<void>.delayed(Duration(milliseconds: 1400 + _rng.nextInt(900)));
      }
      log?.call('  @$account done: ${ids.length} ids '
          '(${desktop ? 'desktop' : 'mobile'} view, "$title")');
    } catch (e) {
      log?.call('  harvest error @$account: $e');
    } finally {
      _busy = false;
      controller.loadHtmlString('<html><body></body></html>').ignore();
    }
    return HarvestResult(ids, captcha: captcha, loginWall: login);
  }

  Future<Map<String, dynamic>?> _probe(String account) async {
    try {
      final raw = await controller.runJavaScriptReturningResult(
          _probeJs.replaceFirst('__ACCOUNT__', jsonEncode(account)));
      dynamic d = jsonDecode(raw.toString());
      // android hands back the string json-encoded a second time
      if (d is String) d = jsonDecode(d);
      return d is Map<String, dynamic> ? d : null;
    } catch (_) {
      return null;
    }
  }
}
