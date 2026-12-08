# COA-Blaster

An Android app that turns a wall-mounted tablet into a TikTok wall (Committee of Affairs by default, any
accounts on demand) or a photo frame fed by a Telegram bot.

Every video from every account goes into one shuffle bag, so accounts with more posts show up more often.

## Setup

```bash
git clone https://github.com/markav003/COA-Blaster.git
cd COA-Blaster
flutter pub get
flutter test
flutter run
```

## How it works

- `lib/player_screen.dart` loads a small host page with TikTok's official embed player
  (`tiktok.com/player/v1/<id>`) in an iframe, listens for `onStateChange == 0` (ended), then loads the next id.
  A watchdog skips videos that never load or stall.
- `lib/harvester.dart` opens `tiktok.com/@account` in a hidden webview and pages through TikTok's own
  item list API from inside the page (falls back to scrolling the grid). Refreshes stop at the first page of
  videos already cached. If TikTok shows a captcha, solve it once in Settings > Log in to TikTok.
- `lib/pool.dart` is the shuffle bag (each item once per round, no back-to-back repeats) and the play history.
- `lib/motion.dart` and `lib/sleep_guard.dart` watch the front camera (a 32x24 brightness grid, about twice a
  second; frames never leave the device). With no motion or touch the wall sleeps; motion or a tap wakes it.
  Photo mode sleeps in two stages (dim, then dark), either of which can be set to never.
  Quiet hours keep the screen dark overnight and ignore motion; a tap still wakes it.
- Controls: tap to pause/resume, swipe for next/previous, hold 2 seconds for settings.
  Everything else is blocked so visitors can't open TikTok links. A pause auto-resumes after 5 minutes.

## Photo frame mode

Settings > "What the wall shows" > Photos. Photos come from a Telegram bot:

1. Create a bot with @BotFather and paste its token in settings (Save and test).
2. Message the bot from your phone, then approve yourself under "Who can send photos".
   Unknown senders get a polite reply and their photos are ignored until approved.
3. Photos sent to the bot are downloaded every 15 seconds, new ones show next, then everything shuffles.
   Each photo has a react button that sends an emoji or a short message back to the sender.
4. Settings > Manage photos: tap to take a photo off the wall or put it back, hold to select several,
   delete for good from the selection bar. Senders are never told.

The token lives only in the app's settings on the tablet, never in this repo.

## Installing on a tablet

1. On the tablet: Settings > About tablet > Software information, tap **Build number** 7 times,
   then Settings > Developer options > turn on **USB debugging**.
2. Plug it into the PC and accept the "Allow USB debugging" prompt.
3. Build and install (replaces the app in place and keeps its photos and settings):

   ```bash
   flutter build apk --release
   adb install -r build/app/outputs/flutter-apk/app-release.apk
   ```

4. Make sure the tablet's clock is set automatically; a wrong date breaks every secure connection.
5. Many Android tablets close background apps aggressively: exempt the app from battery optimization,
   turn on the battery charge limit if the tablet has one (it stays plugged in), and turn on Do Not Disturb.

## Debugging

In debug builds the webviews are inspectable at `chrome://inspect` in Chrome on the PC.
Logs in the `flutter run` console are prefixed with `[wall]` (TikTok) and `[frame]` (photos).

## App icon

Source SVGs are in `assets/icon/` (foreground and background layers of the adaptive icon).
Re-render with `rsvg-convert` if you edit them; the generated PNGs live in `android/app/src/main/res/mipmap-*`.
