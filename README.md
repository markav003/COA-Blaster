# COA-Blaster
An android app that blasts Committee of Affairs from my Samsung Tablet but can do other tiktoks on demand.

Wall-mounted tablet that plays random TikToks from a set of accounts (Committee of Affairs by default).
Every video from every account goes into one shuffle bag, so accounts with more posts show up more often.

## First-time setup (Windows, PowerShell)

```powershell
git clone https://github.com/markav003/COA-Blaster.git
cd COA-Blaster
flutter create --org com.antomark --project-name tiktok_wall_art --platforms android .
flutter test
flutter run
```

`flutter create` only adds the missing scaffolding (gradle, MainActivity, icons). It skips files that
already exist, so `lib/`, `pubspec.yaml`, the test, and `AndroidManifest.xml` stay as written.

## How it works

- `lib/player_screen.dart` loads a small host page with TikTok's official embed player
  (`tiktok.com/player/v1/<id>`) in an iframe, listens for `onStateChange == 0` (ended), then loads the next id.
  A watchdog skips videos that never load or stall.
- `lib/harvester.dart` opens `tiktok.com/@account` in a hidden webview, scrolls, and collects video ids.
  Results are merged into a per-account cache, so the pool only grows.
- `lib/pool.dart` is the shuffle bag (each video once per round, no back-to-back repeats).
- Hold anywhere on the screen for 2 seconds to open settings.

## Debugging

The webviews are inspectable: open `chrome://inspect` in Chrome on the PC while the emulator runs.
Logs in the `flutter run` console are prefixed with `[wall]`.
