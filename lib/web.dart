// Programmer: Mark Antonov
// Date: 12/03/2026
// description: shared webview setup (autoplay without a tap, third party cookies, chrome://inspect debugging)

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

WebViewController makeController({Color background = Colors.black}) {
  final c = WebViewController()
    ..setJavaScriptMode(JavaScriptMode.unrestricted)
    ..setBackgroundColor(background);
  final p = c.platform;
  if (p is AndroidWebViewController) {
    // chrome://inspect would expose the pages and their cookies to anyone with a usb cable
    AndroidWebViewController.enableDebugging(kDebugMode);
    p.setMediaPlaybackRequiresUserGesture(false);
    final cookies = WebViewCookieManager().platform;
    if (cookies is AndroidWebViewCookieManager) {
      cookies.setAcceptThirdPartyCookies(p, true);
    }
  }
  return c;
}

// tiktok tries to bounce into the app (intent://, snssdk1233://), which breaks the page
NavigationDecision blockAppLinks(NavigationRequest req) {
  final u = req.url;
  final ok = u.startsWith('http') || u.startsWith('about:') || u.startsWith('data:');
  return ok ? NavigationDecision.navigate : NavigationDecision.prevent;
}
