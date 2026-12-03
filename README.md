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
- `lib/harvester.dart` opens `tiktok.com/@account` in a hidden webview and pages through TikTok's own
  item list API from inside the page (falls back to scrolling the grid). If TikTok shows a captcha, solve it
  once in Settings > Log in to TikTok.
  Results are merged into a per-account cache, so the pool only grows.
- `lib/motion.dart` watches the front camera (a 32x24 brightness grid, about twice a second). After the
  "sleep after" time with no motion or touch, the video pauses and the screen goes black at minimum
  backlight; motion or a tap wakes it. Settings: on/off, sleep delay, sensitivity, and "Test: sleep now".
- `lib/pool.dart` is the shuffle bag (each video once per round, no back-to-back repeats).
- Controls: tap to pause/resume, swipe up for next, swipe down for previous, hold 2 seconds for settings.
  Everything else is blocked so visitors can't open TikTok links. A pause auto-resumes after 5 minutes.

## Photo frame mode

Settings > "What the wall shows" > Photos. Photos come from a Telegram bot:

1. Create a bot with @BotFather and paste its token in settings (Save and test).
2. Message the bot from your phone, then approve yourself under "Who can send photos".
   Unknown senders get a polite reply and their photos are ignored until approved.
3. Photos sent to the bot are downloaded every 15 seconds, new ones show next, then everything shuffles.
4. Settings > Manage photos: tap to take a photo off the wall or put it back, hold to select several,
   delete for good from the selection bar.

The token lives only in the app's settings on the tablet, never in this repo.

## Debugging

The webviews are inspectable: open `chrome://inspect` in Chrome on the PC while the emulator runs.
Logs in the `flutter run` console are prefixed with `[wall]`.

## Putting it on the Tab A7

1. On the tablet: Settings > About tablet > Software information, tap **Build number** 7 times,
   then Settings > Developer options > turn on **USB debugging**.
2. Plug it into the PC, accept the "Allow USB debugging" prompt on the tablet.
3. `flutter devices` should list the SM-T500. Then `flutter run --release -d <its id>`
   (or `flutter build apk --release` and `flutter install -d <its id>`).
4. Samsung kills background apps aggressively: add COA Blaster to the battery
   "Never sleeping apps" list, and turn on battery protection (stop charging at 85%) since it stays plugged in.
5. Turn on Do Not Disturb so notifications don't pop over the wall.

## App icon

Source SVGs are in `assets/icon/` (foreground and background layers of the adaptive icon).
Re-render with `rsvg-convert` if you edit them; the generated PNGs live in `android/app/src/main/res/mipmap-*`.
