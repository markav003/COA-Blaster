// Programmer: Mark Antonov
// Date: 12/03/2026
// description: in-app tiktok browser for the burner login and solving captchas (same cookies and user agent as the harvester)

import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'config.dart';
import 'web.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key, this.account = 'committee.of.affairs'});
  final String account;

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  late final WebViewController _c = makeController(background: Colors.white)
    ..setUserAgent(desktopUa)
    ..setNavigationDelegate(NavigationDelegate(onNavigationRequest: blockAppLinks))
    ..loadRequest(Uri.parse('https://www.tiktok.com/login/phone-or-email/email'));

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('TikTok login'),
        actions: [
          IconButton(
            tooltip: 'Open the profile (solve captchas here)',
            icon: const Icon(Icons.person_search),
            onPressed: () => _c.loadRequest(Uri.parse('https://www.tiktok.com/@${widget.account}')),
          ),
          IconButton(icon: const Icon(Icons.refresh), onPressed: _c.reload),
        ],
      ),
      body: Column(
        children: [
          const Padding(
            padding: EdgeInsets.all(12),
            child: Text(
              '1. Sign in with the burner (email and password).\n'
              '2. Tap the person icon to open the profile. If a captcha shows, solve it.\n'
              '3. Go back and tap "Refresh video lists now".',
            ),
          ),
          Expanded(child: WebViewWidget(controller: _c)),
        ],
      ),
    );
  }
}
