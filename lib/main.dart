// Programmer: Mark Antonov
// Date: 12/03/2026
// description: entry point, loads settings and the photo library, then shows tiktok or photo frame mode

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'frame_screen.dart';
import 'photos.dart';
import 'player_screen.dart';
import 'store.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  final store = await Store.open();
  final library = await PhotoLibrary.open(store.prefs);
  runApp(WallApp(store: store, library: library));
}

class WallApp extends StatelessWidget {
  const WallApp({super.key, required this.store, required this.library});
  final Store store;
  final PhotoLibrary library;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'COA Blaster',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFFFE2C55),
          brightness: Brightness.dark,
        ),
      ),
      home: Home(store: store, library: library),
    );
  }
}

class Home extends StatefulWidget {
  const Home({super.key, required this.store, required this.library});
  final Store store;
  final PhotoLibrary library;

  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> {
  @override
  Widget build(BuildContext context) {
    void switched() => setState(() {});
    return widget.store.mode == 'photos'
        ? FrameScreen(
            key: const ValueKey('photos'),
            store: widget.store,
            library: widget.library,
            onModeChanged: switched,
          )
        : PlayerScreen(
            key: const ValueKey('tiktok'),
            store: widget.store,
            library: widget.library,
            onModeChanged: switched,
          );
  }
}
