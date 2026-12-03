// Programmer: Mark Antonov
// Date: 12/03/2026
// description: in-app tiktok browser for signing in with the burner account (cookies are shared with the harvester)

import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'web.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  late final WebViewController _c = makeController(background: Colors.white)
    ..loadRequest(Uri.parse('https://www.tiktok.com/login'));

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('TikTok login'),
        actions: [
          IconButton(
            tooltip: 'Open a profile (solve captchas here)',
            icon: const Icon(Icons.person_search),
            onPressed: () => _c.loadRequest(Uri.parse('https://www.tiktok.com/@committee.of.affairs')),
          ),
          IconButton(icon: const Icon(Icons.refresh), onPressed: _c.reload),
        ],
      ),
      body: Column(
        children: [
          const Padding(
            padding: EdgeInsets.all(12),
            child: Text(
              'Sign in with the burner using email or phone plus password. '
              'Google and Apple sign-in usually refuse to run inside an app.',
            ),
          ),
          Expanded(child: WebViewWidget(controller: _c)),
        ],
      ),
    );
  }
}
