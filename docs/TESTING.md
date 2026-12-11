# Testing the SUB/WAVE app on iOS and Android

How to build, run, and test the Expo app on simulators/emulators, physical
devices, and via EAS cloud builds. Read the **Architecture-critical facts**
section first — one wrong toggle and playback crashes on launch.

---

## Architecture-critical facts (read before changing native config)

### Both platforms run the New Architecture — it's mandatory in RN 0.86

RN 0.82+ **removed the ability to opt out** of the New Architecture. Both
platforms run it ON, and this is required (Reanimated 4.5.1 only works under new
arch):

- **iOS** — `Info.plist RCTNewArchEnabled = true`, Pods built `-DRCT_NEW_ARCH_ENABLED=1`.
- **Android** — a generated `android/gradle.properties` may carry a leftover
  `newArchEnabled=false`, but **Gradle ignores it** and prints:
  `Setting newArchEnabled=false … is not supported anymore since React Native 0.82
  … The application will run with the New Architecture enabled by default.`
  The line is a harmless no-op; you can delete it.

`app.json` no longer declares `newArchEnabled` (it used to say `false` — equally
a no-op). Don't rely on such flags anywhere; they do nothing on this RN version.

### Why `react-native-track-player` still works under new arch

RNTP 4.1.2 is not natively New-Architecture-compatible — out of the box, Android
playback crashes with `You should not use ReactNativeHost directly in the New
Architecture` from `MusicService`. **The fix is `patches/react-native-track-player+4.1.2.patch`**,
whose New Architecture half is two source edits (the rest of the patch is the
progress, iOS metadata and Android Auto changes described below):

- `MusicModule.kt` — routes async `@ReactMethod`s through a Unit-returning
  `launch` helper (TurboModule interop requires void-returning async methods).
- `MusicService.kt` — `currentReactContextCompat()` obtains the `ReactContext`
  from `ReactHost` (new arch) instead of the `ReactNativeHost.reactInstanceManager`
  path that throws, with an old-arch fallback.

> Do not delete this patch. Without it, Android RNTP crashes on the first
> playback event. iOS (SwiftAudioEx path) is unaffected by the crash but the
> patch is harmless there. Validated: Android `BUILD SUCCESSFUL` and iOS live
> playback both with the patch applied.

The patch also fixes live song progress (#857). RNTP 4.1.2's Android bridge
ignores `elapsedTime`; KotlinAudio normally reports ExoPlayer's continuous
stream position. `NowPlayingProgress` wraps only the session-facing player,
retaining the existing remote-control interception. KotlinAudio 2.1.0's private
`NotificationManager.player` and `mediaSessionConnector` fields are pinned by
consumer ProGuard rules. Recheck this adapter when upgrading either dependency.
The iOS metadata patch clears omitted song-clock fields and preserves artwork
on progress-only refreshes, while retaining `isLiveStream` and the LIVE controls.
These changes require a new binary, not an OTA update.

The patch also carries Android Auto's half of the player (see "Android Auto"
below). `MediaBrowserBridge` reads the same two pinned KotlinAudio fields to
give the session a `PlaybackPreparer` and hand its token to the browse service,
and clears that token when `MusicService` is destroyed. `MusicModule.setupPlayer`
skips RNTP's no-activity-in-front refusal while a media browser is bound, a
background-setup bypass that only the car's callers can switch on
(`CarCallers`), and turns a start Android still refuses into a rejection
instead of a crash. Every Android session runs through both. The bridge also
puts the session in an error state for the car (`showError`, through the
connector's `setCustomErrorMessage`), cleared when audio plays.

For a device smoke test, play a track with a known duration and inspect
`adb shell dumpsys media_session`: its duration should be the song's duration
in milliseconds, and position should match the app's elapsed time, including
the advertised listener buffer. Check that artwork remains visible during
progress refreshes and changes with the track/persona. During DJ speech and
on a track with no duration, the previous song's progress must disappear.
Repeat after a track change, screen lock, reconnect, and tune-out/tune-in.
Verify a release build too, so the reflection keep rules are exercised.
On iOS, confirm the LIVE controls, artwork, and Live Activity still work;
Cast should still tear down the local session. Bluetooth display of artwork
and progress must also be checked in the car.

### The app uses the UIScene life cycle

An app built with the **iOS 27 SDK** (Xcode 27) that has no scene manifest is
killed at launch on iOS 27, in
`_UIApplicationEvaluateRuntimeIssueForNoSceneLifecycleAdoption`. The SDK 57
template still starts React Native from the app delegate, so `expo-build-properties`
`ios.enableSceneSupport` (Expo's own SDK 57 opt-in, expo 57.0.23+) does what the
SDK 58 template does: a scene manifest naming Expo's `ExpoAppSceneDelegate` (it
creates the window, starts React Native and forwards URL and lifecycle events to
the app delegate), and an app delegate that only creates the factory. Drop the
option with the SDK 58 upgrade; it warns and does nothing there. `plugins/withCarPlay.js`
edits that manifest when CarPlay is on, so after the upgrade check it still finds one
(`scripts/carplay-plugin.test.ts` builds it through expo-build-properties). Check
`SubwavePhoneSceneDelegate` (`targets/live-activity/_shared/SubwaveCarPlay.swift`) too:
it subclasses `ExpoAppSceneDelegate` and, when it adopts a running window instead
of calling `super`, re-sends the connection's URLs, user activities and quick
action through that class's own `scene(_:openURLContexts:)`, `scene(_:continue:)`
and `windowScene(_:performActionFor:)`. If SDK 58's delegate handles more at
connect time, or renames those, the adopt path must follow.

EAS builds SDK 57 with **Xcode 26.6** (the `sdk-57` image) unless `eas.json`
names another, so a default store build has none of the iOS 27-only code
(`AudioSchemaIntents.swift`). Shipping that needs an Xcode 27 image
(`macos-tahoe-26.6-xcode-27.1`, also `latest`).

### Other load-bearing facts

- **Expo Go does not work** — native modules (RNTP, Skia, Reanimated worklets)
  ship compiled code. You must build a **dev client**.
- **MP3 is the default** (`{base}/stream.mp3`). The SIGNAL picker offers AAC on
  both platforms and Opus/FLAC on Android when the station advertises the mount.
  iOS cannot demux Ogg. Cast always uses MP3.
- **No backend needed for testing** — the app defaults to the public
  `getsubwave.com` station, which is live. Onboarding pre-fills it.
- **Base URL is fully runtime** — there are no hardcoded station URLs in source.
  All API/stream URLs come from `StationContext` → `createApi(baseUrl)`.
- **Cast + AirPlay need physical hardware.** Neither Google Cast discovery nor
  the AirPlay picker works in a simulator/emulator — test with a real phone and
  a Chromecast/Nest (or HomePod/Apple TV) on the **same Wi-Fi**. On iOS the
  first tap of the cast button triggers the Local Network permission prompt
  (deny = no devices found, ever — reset via Settings → Privacy → Local
  Network). Cast hands playback OFF the phone: while a session is connected,
  RNTP is torn down and the phone is a remote — expect no lock-screen media
  controls, and the deck's Signal cell reads `Cast · <device>`.
  `react-native-google-cast` runs under the New Architecture in **compat
  (interop) mode** (v5 will be native); if a Cast API breaks after an RN/Expo
  upgrade, check the library's v5 status before patching.
- **The Android Cast SDK is pinned** (`androidPlayServicesCastFrameworkVersion`
  on the `react-native-google-cast` plugin in `app.json`). The library defaults
  to `play-services-cast-framework:+`, so every build takes Google's newest, and
  23.0.0 pulls `androidx.mediarouter:mediarouter:1.9.0-beta01`, which needs
  compileSdk 37 and AGP 9.1: `:app:checkReleaseAarMetadata` fails the build.
  Raise the pin alongside an Expo SDK upgrade that moves compileSdk/AGP, and
  ship it in a binary for both platforms, because the plugin options are in the
  shared app config, so the pin is in the iOS fingerprint too.
- **The idle skip leans on RNTP's rate** (`src/lib/idle-skip-playback.ts`, #9).
  Tuning in to a woken station plays most of its silent connect burst at 8x
  through `TrackPlayer.setRate`, measured on the media clock. AVFoundation
  honours 8x on a live progressive MP3 even though `canPlayFastForward` is
  false (macOS probe: 17 s of burst in 2.2 s on one connection). RNTP keeps its
  rate across loads on both platforms, so `loadAndPlay` puts it back to 1x
  first: drop that and a reload plays music at 8x. Device check: let a station
  idle (no listeners) for over a minute, tune in, and music should start about
  8 s after Playing instead of 22 s. The playback log shows `idle skip: … shed
  N s`.

---

## Prerequisites

| Tool | Needed for | Notes |
|---|---|---|
| Node 20+ / npm | everything | `npm install` (uses `legacy-peer-deps`, set in `.npmrc`) |
| Xcode 16+ + CocoaPods | iOS sim/device | `xcode-select --install`, `sudo gem install cocoapods` |
| **JDK 17** | Android build | `brew install openjdk@17`. **Not** JDK 21 (Android Studio's JBR) — it fails the Gradle build with a JVM-target mismatch. |
| Android SDK + an AVD | Android emulator | via Android Studio; emulator binary at `$ANDROID_HOME/emulator` |

First-time setup:

```bash
cd app
npm install        # postinstall applies patches/ via patch-package
```

---

## Local testing — iOS simulator

The fast inner loop. No Apple Developer account required.

```bash
cd app

# Build, install, and launch on a booted simulator.
# (Boot one first via: open -a Simulator)
npx expo run:ios

# If run:ios skips the dev server (non-interactive shells do), start Metro
# yourself and open the installed app pointed at localhost:
npx expo start --dev-client --port 8081 &
xcrun simctl openurl <SIM_UDID> \
  "exp+subwave://expo-development-client/?url=http%3A%2F%2Flocalhost%3A8081"
```

**Use `localhost`, not the LAN IP**, in the deep link for simulators — the LAN
IP can time out (`xcrun simctl openurl ... code: 60`).

**Verified working** (2026-06): builds clean (0 errors), bundles 4075 modules,
renders onboarding → health check (all 4 probes OK against live getsubwave.com)
→ player with live audio (NOW PLAYING timer advances), runtime theming, cover
art, and the Skia spectrum.

---

## Local testing — Android emulator

```bash
cd app

# Boot an AVD (list them: $ANDROID_HOME/emulator/emulator -list-avds)
$ANDROID_HOME/emulator/emulator -avd <AVD_NAME> &

# Build with JDK 17 — single connected emulator is auto-selected.
# DO NOT pass `--device <adb-serial>`; expo wants an AVD name, not emulator-5554.
JAVA_HOME=/opt/homebrew/opt/openjdk@17 npx expo run:android
```

If the dev client opens against the LAN IP and can't reach Metro, set the
reverse tunnel and relaunch via localhost:

```bash
adb reverse tcp:8081 tcp:8081
adb shell am start -a android.intent.action.VIEW \
  -d "exp+subwave://expo-development-client/?url=http%3A%2F%2Flocalhost%3A8081" \
  com.getsubwave.app
adb exec-out screencap -p > /tmp/screen.png   # always screenshot to verify
```

**Verified working** (2026-06): `BUILD SUCCESSFUL` with JDK 17 (new arch ON, via
the RNTP patch), debug APK installed on the emulator. (Physical-device run is
covered and proven by the `subwave-app-android` skill — see below.)

---

## Physical devices

### Android phone — use the `subwave-app-android` skill

The repo ships a skill (`.claude/skills/subwave-app-android/`) that automates
getting the app onto a connected Pixel, in two modes:

- **Dev / USB** — dev-client app loads live JS from Metro over `adb reverse`;
  hot-reload while tethered.
- **Release / embedded** — self-contained release APK (`./gradlew assembleRelease`
  with **JDK 17**) that runs unplugged over WiFi/cellular.

It handles the JDK-17 gotcha, the Metro tunnel, the deep link, and screenshots
to verify. The release APK is signed with the **debug keystore** — fine for
sideloading, **not** for Play Store.

### iOS device

Two options:
1. **Local** — open `ios/SUBWAVE.xcworkspace` in Xcode, select your device,
   set a development team (Signing & Capabilities), run. Needs a free or paid
   Apple ID for on-device signing.
2. **EAS** — `eas build --profile development-device --platform ios` (see below).

Background audio (lock screen / CarPlay / headphones) and metadata can only be
properly judged on a **physical device** — the remote-control wiring lives in
`service.ts` (Play/Pause/Stop; Next/Seek intentionally omitted for a live
stream).

On Android, `PlaybackService` must **never resolve**. It runs as RNTP's
headless JS task, and React Native fires JS timers behind a paused activity only
while a headless task is active. Every background poll is a timer, including the
`/now-playing` poll that feeds lock-screen and Bluetooth metadata. RN 0.85 never
registered `HeadlessJsTaskSupport` under bridgeless, so the task never finished.
RN 0.86 (Expo SDK 57) registers it, and app 1.6.0 shipped with metadata frozen
behind the lock screen until the phone was unlocked. Device check: tune in, lock
the phone, and wait through a track change. The notification (or a Bluetooth
head unit) should show the new title without unlocking.

### CarPlay — Now-Playing in the car (iOS only)

**Tier 1**, in every build: control the *already-playing* stream from the dash (metadata,
artwork, play/pause/stop). RNTP feeds the iOS surface (`MPNowPlayingInfoCenter`), so
this needs **no extra app-side wiring**. A build without the CarPlay flag (below) has
only this: no in-car app icon, so start the stream in the phone app first.

- **iOS** — run on a device, or use the **CarPlay Simulator** (Simulator app →
  **I/O → External Displays → CarPlay**). Start the stream, open the CarPlay
  screen → SUB/WAVE shows under **Now Playing** with title/artist/album + artwork;
  Play/Pause work; no scrubber (the `isLiveStream` track hides it). On iOS 26+
  the Live Activity's `.small` card also appears on the CarPlay Dashboard.

**Tier 2, the CarPlay app, is on in every EAS iOS build.** It puts SUB/WAVE in the
car's app grid: the saved stations as a list, tap one to tune in, then the system
Now Playing screen with a heart. It needs Apple's `com.apple.developer.carplay-audio`
entitlement, which Apple grants on request (developer.apple.com/carplay), and a
device build cannot be signed with it unless the grant is on the App ID. Apple
granted it to team BU9RD766GN on 2026-11-27, and "CarPlay Audio App (CarPlay
framework)" is on for `com.getsubwave.app`. `plugins/withCarPlay.js` still does
nothing unless `SUBWAVE_CARPLAY=1` is set at prebuild, so a build can leave CarPlay
out: unset, the Info.plist and entitlements are what they were without it.
`eas.json` sets it in each profile's `ios.env`, never at profile level, where it
would reach Android builds too (`npm test` checks). A plain local
`npx expo prebuild -p ios` has no CarPlay; add the flag to get it.

- **Swift draws, JS decides.** `targets/live-activity/_shared/SubwaveCarPlay.swift`
  reads the stations the app already mirrors for Siri (`SavedStations`, App Group),
  and a tap goes through the App Intents bridge as `tuneIn`, so switching and tuning
  in are `src/intents/tune.ts` (`tune-flow.ts` decides): handed to the mounted player
  when there is one, and cut to the bridge's deadline like any Siri tune-in. The heart is the bridge's `like`, and a failed like
  shows the bridge's message in an alert. The list redraws on `SubwaveStationsChanged`
  and `SubwaveOnAirChanged` (posted by the module's `setStations` and `setOnAir`); the
  on-air flag is read through `OnAirFlag` (`_shared/OnAirFlag.swift`), shared with the
  tune control.
- **The car can launch the app with no phone screen.** Under the scene life cycle
  React Native starts when the phone's window scene connects, and a car launch
  connects only the CarPlay scene. So the CarPlay delegate starts React Native into a
  window with no scene (`ReactBoot`), and the plugin swaps the phone role's delegate
  for `SubwavePhoneSceneDelegate`, which moves that window onto the phone's scene
  (sized to it) when it connects instead of starting a second copy. A process the
  car started has played nothing, so `ReactBoot` clears an on-air flag a killed app
  left set.
- **JS timers behind a dark phone.** React Native fires timers from a display link
  while the app is active and from an NSTimer in the background (`RCTTiming`). A
  display link follows the iPhone's own display and stops when it is off, and with
  SUB/WAVE on the car's screen the app stays active behind a locked phone. So every
  `setTimeout` and `setInterval` stopped: 1.7.0's Now Playing in the car kept the
  track it had until the phone was unlocked (Discord, 2026-12-08), and the stream
  watchdog was stopped with it. `ScreenOffTimers` (same Swift file) tells `RCTTiming`
  the app is in the background whenever no phone window is in the foreground, and
  the opposite when one comes back. React Native core is prebuilt, so it reaches
  `RCTTiming` by selector strings instead of a patch;
  `scripts/carplay-timers.test.ts` fails if an upgrade renames one. JS still reads
  `AppState` as `active` there, so the feed polls at its foreground rate.
- **Multiple scenes are on with the flag.** Apple's CarPlay manifest sets
  `UIApplicationSupportsMultipleScenes` (the app declares a phone scene and a CarPlay
  one) and names `CPTemplateApplicationScene` as the CarPlay scene class, so the plugin
  does both. On iPad that also lets the system open a second window of the app;
  `SubwavePhoneSceneDelegate` asks for that session's destruction, because one React
  tree plays one stream. Unset, the manifest stays `false`.
- **Testing it.** Xcode 27 has no Simulator.app, and DeviceHub offers no CarPlay
  display for a simulator (FB24785359). The routes are Xcode 26's Simulator.app,
  DeviceHub's CarPlay Simulator with a USB iPhone (needs the entitlement in the
  profile), or the third-party NeoSimulator (needs Full Disk Access to switch the
  display host; the iOS 27.0 runtime has no CarPlay mode, so use iOS 18 or 26).
  Build with `SUBWAVE_CARPLAY=1 npx expo prebuild -p ios`, then check: the list shows
  each saved station with its host and marks the playing one; a tap spins, then
  plays and pushes Now Playing; a failure shows the bridge's message in an alert;
  a heart with nothing on air shows the bridge's message too; adding a station on
  the phone updates the list. Then cold: play a station, kill the app, connect
  CarPlay, open SUB/WAVE from the car (no station is marked playing), tap a station
  (it must play), then open the phone app (it must fill the screen and show the same
  playback, tuned in, with no second player). On an iPad build with the flag, a
  second window (drag the app from the Dock) must close rather than open a player.
  Then locked, which only a real iPhone shows (a simulator's display never turns
  off): with SUB/WAVE's Now Playing on the car's screen, lock the phone and wait
  through two track changes. The car must show each new title and cover without the
  phone being unlocked. Repeat after a car-first launch with the phone never unlocked.
- **Verified so far (2026-11):** it builds with Xcode 27, a normal phone launch
  goes through `SubwavePhoneSceneDelegate` (2026-10), and the plugin's plist edits
  are under `npm test`. A signed Release device build (automatic signing,
  `-allowProvisioningUpdates`) carries `com.apple.developer.carplay-audio` in its
  profile and the app's entitlements (2026-11-27). The CarPlay screens, the
  car-first launch and the iPad second window are not yet run, and neither is
  `ScreenOffTimers` behind a locked phone (it builds for the simulator, 2026-12-11).

### Android Auto — the station list in the car (Android only)

SUB/WAVE lists in Android Auto as a media app: a Stations tab of the saved
stations, tap one to tune in, then Auto's own Now Playing screen with play and
pause. "Hey Google, play Night Shift on SUB/WAVE" tunes in by name.

> **Play history.** A manifest-only declaration (#444) was **enforced against by
> Google Play** (20 Jun 2026): *media apps that use a TTS engine to read out
> content aren't permitted*, which is what the AI DJ does, and #477 removed it.
> This is a second attempt, now with a real browse tree, **behind a build flag**
> so the Play build can ship without it. A browse tree doesn't answer that
> policy: the review notes do (`docs/RELEASE.md` → Android Auto has the plan).

**Off unless `SUBWAVE_ANDROID_AUTO=1` is set at prebuild** (`plugins/withAndroidAuto.js`).
The module's own manifest declares nothing; the plugin adds `SubwaveBrowseService`
with its `android.media.browse.MediaBrowserService` intent filter, the
`com.google.android.gms.car.application` meta-data and
`res/xml/subwave_automotive_app_desc.xml`. Unset, or any other value, the merged
manifest has none of it, so Android Auto never lists the app, and
`scripts/android-auto-plugin.test.ts` checks both states. The Kotlin, the RNTP
patch and the JS ship in every Android build either way, and do nothing without
the service: nothing binds to browse, so the car-connect task never runs and
the background-setup bypass never switches on. `eas.json`'s `production-auto`
(Play closed testing) and `apk` (sideload) profiles set it; `production` doesn't.

The pieces, all in a new binary (none of it reaches a phone over the air):

- **`modules/android-auto`** holds `SubwaveBrowseService`, a
  `MediaBrowserServiceCompat`. It lists the stations JS mirrors into
  SharedPreferences (`setStations`, from StationContext beside the Siri mirror),
  names and bases only, the one listened to last first.
- **The browse tree is one browsable Stations tab.** Google's root hints default
  to browsable-only root children, at most four, shown as tabs, and Android
  Automotive must be assumed to need that. A caller whose hints allow only
  playable root children gets the stations at its root instead (`rootFor`).
  With no station saved, the tab holds one item that is neither browsable nor
  playable: *No stations yet — When it's safe, add one in SUB/WAVE on your
  phone*. The strings are in `res/values/subwave_android_auto.xml`.
- **The browse session is the player's own.** The RNTP patch's
  `MediaBrowserBridge` hands the service KotlinAudio's session token, and gives
  the session a `PlaybackPreparer`: Auto's play-from-id and voice search become
  RNTP's `remote-play-id` and `remote-play-search` events, which 4.1.2 declares
  but never fires. `service.ts` answers them with `tuneIn` / `tuneInByName`
  (`src/intents/tune.ts`), the tune-in Siri uses, so a pick goes through
  `tune-flow.ts` like an App Intent's: with the player mounted it is handed to
  it, and so to StreamRecovery, and a pick of another station switches through
  it; only with none mounted does it load the stream itself. Play on an idle player still
  takes the connector's own path (`onPrepare` just prepares).
- **A failed pick shows the car why** (`src/intents/car-errors.ts`). The bridge's
  `showError` calls ExoPlayer's `MediaSessionConnector.setCustomErrorMessage`,
  which puts the session in `STATE_ERROR` with the message, and Auto shows it in
  place of Now Playing. `tune-flow.ts` replies carry a `reason` (the Swift bridge
  reads only `ok` and `message`): *not-saved* and *no-station* send the driver to
  the phone "when it's safe" (Google's guideline VI-1); a stream that never
  started is *locked* when the station needs a password none is saved for (one
  `/state` read through `readJson`, never a stream probe, `activeStationLocked`),
  else *unreachable*. The kinds map to `PlaybackStateCompat` error codes in
  `SubwaveAndroidAutoModule.kt` (`npm test` checks the two lists match). The next
  pick clears it, and so does audio playing (the bridge listens for it); only the
  latest pick's failure is ever shown.
- **The car can launch the app with no screen.** The session exists only once JS
  has set the player up, so the first connection starts React Native and runs the
  `SubwaveCarConnect` headless task (`src/intents/car.ts`), which calls
  `setupPlayer()` and nothing else: Auto forbids autoplay on launch. RNTP refuses
  `setupPlayer` with no activity in front; the patch lets it through while a
  media browser is bound (Android allows the foreground service then), and turns
  a refused start into a rejection instead of a crash.
- **A cold start that never gets a session fails in 8 s, not never.** If no
  token arrives within `CONNECT_TIMEOUT_MS`, or the car-connect task reports
  that `setupPlayer` rejected (`carSetupFailed`), the service hands the car a
  session of its own whose only state is the error *SUB/WAVE couldn't start.
  When it's safe, open SUB/WAVE on your phone.*, and `CarConnectTask.reset()`
  drops the pending React Native start so the next connection starts over. That
  instance can't take the player's session afterwards; if the player comes up
  late it releases the error session so the car reconnects to a fresh one.
- **System UI's resumption query is refused** (`EXTRA_RECENT` → no root): it
  would otherwise start the app in the background on every boot.
- **Only the car, the Assistant and the system get a root** (`CarCallers`,
  after Google's media sample): this app, the system UID, a platform-signed
  caller or one holding `MEDIA_CONTENT_CONTROL`, or Android Auto, Automotive's
  media centre, the Google app or the Gemini app when the package owns the
  calling UID and is a system app or installed by Play. Gemini's package
  (`com.google.android.apps.bard`) is unconfirmed as the one that binds in the
  car: check logcat on the Desktop Head Unit. Google's Media Controller Test app
  (`com.example.android.mediacontroller`) passes in a debuggable build only. Any
  other app gets no root, so it can't read the saved stations or start the
  player in the background.
- **A session token is taken once.** `MediaBrowserServiceCompat` accepts one,
  so the bridge clears its token when `MusicService` is destroyed, and a browse
  service still holding the dead one answers no root until its clients unbind;
  the car's next bind gets a fresh service that waits for the next session.
  In practice that is rare: swiping the app away runs RNTP's `onTaskRemoved`,
  which ends the process (`exitProcess`), so the car rebinds to a new one; and a
  JS reload keeps the same `MusicService` and session. A destroyed
  `MusicService` in a live process is left as it was: the car recovers on its
  next connection, since no API can hand a bound client a second token.
- **A prepare doesn't play.** A pick with `playWhenReady` false (the
  Assistant's prepare-then-play) is held in JS (`src/intents/car-picks.ts`) and
  the next Play tunes in to it; pause or stop drops it. A refused or failed
  pick is a line in the playback log, as is the error the car was shown.
- **A spoken name that matches nothing plays the station listened to last**,
  as Siri does: a generic word ("play radio") names no station.

#### Testing on a phone with the Desktop Head Unit

You need the Android Auto app on a phone, signed in to Play, and Google's
**Desktop Head Unit** (DHU). Install it from Android Studio → Settings →
Languages & Frameworks → Android SDK → SDK Tools → *Android Auto Desktop Head
Unit Emulator*, or `sdkmanager "extras;google;auto"`. It lands in
`~/Library/Android/sdk/extras/google/auto/`. In Android Auto's settings tap
*Version and permission info* 10 times for developer mode, then ⋮ → **Start
head unit server** (and check *Add new cars to Android Auto* is on). Then:

```bash
export JAVA_HOME=/opt/homebrew/opt/openjdk@17
SUBWAVE_ANDROID_AUTO=1 npx expo prebuild -p android --clean
npx expo run:android --device
adb forward tcp:5277 tcp:5277
~/Library/Android/sdk/extras/google/auto/desktop-head-unit     # or --usb
adb logcat | grep -iE "SubwaveBrowse|MediaBrowser|gearhead|TrackPlayer|ForegroundService"
```

In the DHU console, `mic begin` (or M) takes a voice command, `day` / `night`
switch themes, `restrict all` turns on driving restrictions. Check:

- The root shows one Stations tab; in it each saved station with its host,
  the one listened to last first. Adding a station on the phone updates it.
- A tap plays and opens Now Playing, with the DJ's title and artwork; play and
  pause work; "play <station name>" by voice switches station; "play SUB/WAVE"
  with no name plays the last station.
- **Gemini:** ask Gemini to play a station and note which package binds in
  logcat (`onGetRoot` / `CarCallers`); if it isn't `com.google.android.apps.bard`,
  fix `CarCallers.GOOGLE_CALLERS`.
- **Errors:** pick a station on a dead stream (stop its controller) → *Couldn't
  reach … Try again in a moment.*; a private station with no saved password → *…
  needs its password. When it's safe, unlock it…*; ask by voice with no station
  saved → *No station yet…*. Each clears on the next pick and when audio plays.
  `adb shell dumpsys media_session` shows the SUB/WAVE session's state as 7
  (`STATE_ERROR`) with the message while one shows.
- **Empty state:** `adb shell pm clear com.getsubwave.app`, connect: the
  Stations tab shows *No stations yet*, and a tap does nothing.
- **Cold start:** force-stop the app (`adb shell am force-stop com.getsubwave.app`),
  connect, pick a station (it must play), then open the phone app (it must show
  the same playback). If the car shows *SUB/WAVE couldn't start*, the log says
  why (`car setup failed: …`, or nothing: the 8 s timeout): that is the
  background-start refusal this design was worried about.
- **Mounted player:** with the phone app open, pick another station in the car,
  then the playing one again: the playback log shows `intent station switch:
  handed to the player` and `intent tune-in: handed to the player`, never a
  direct load.
- **Session restart:** with the car connected, swipe the app away (the process
  exits), reconnect if the car doesn't, and pick a station; it must play, not
  show a dead session. Reload JS in a dev build too: the session stays and the
  car keeps working. `adb shell dumpsys media_session` should list one SUB/WAVE
  session.
- **Media Controller Test:** in a debug build it gets a root and can browse and
  play; in a release build it gets none.
- **Flag off:** `npx expo prebuild -p android --clean` without the variable, then
  install: SUB/WAVE must not appear in the car at all, and the merged manifest
  (`android/app/build/intermediates/merged_manifests/debug/processDebugManifest/AndroidManifest.xml`)
  has no `SubwaveBrowseService` or `gms.car.application`.
- Finally a **release build** (`eas build --profile apk` or
  `SUBWAVE_ANDROID_AUTO=1 npx expo prebuild -p android --clean && (cd android &&
  ./gradlew :app:assembleRelease)`): the bridge reads KotlinAudio's fields by
  reflection, so only R8's output proves the keep rules still pin them, and the
  car's list, a pick, play/pause and an error message must all work there too.

An Android emulator works only with a Google Play system image (Android Auto
comes from Play), e.g. `sdkmanager "system-images;android-35;google_apis_playstore;arm64-v8a"`,
then the same Android Auto steps inside it; it is less reliable than a phone.

### iPad — every orientation, Split View, Stage Manager

The app is a native iPad app (`ios.supportsTablet`). iPhone stays portrait-only
(`orientation`), while iPad takes every orientation through
`UISupportedInterfaceOrientations~ipad`, which Apple needs for multitasking.
Both are native, so changing either ships only in a new binary.

- **The layout keys on window width, never the device** (`src/lib/layout.ts`).
  A Split View or Stage Manager window can be phone-narrow, so at 700 pt and up
  the player switches to its wide sizing (bigger cover and type), and every
  screen keeps its content in a centred column.
- **The pager re-snaps when its width changes.** A rotation or window resize
  leaves the scroll offset measured in the old page width, so
  `PlayerScreen` returns to the page it was on.
- **Every `Modal` passes `supportedOrientations={ALL_ORIENTATIONS}`.** RN's
  Modal defaults to portrait only, which rotates or breaks a sheet opened in
  landscape on iPad.
- **No Live Activity on iPad.** iPadOS reports `areActivitiesEnabled` false, and
  `isSupported` already reads that.

Check on an iPad simulator (`npx expo run:ios --device <iPad UDID>`): rotate on
each pager page (⌘← / ⌘→), open every sheet in landscape, and drag a Split View
divider through the 700 pt line.

### Live Activity — Lock Screen, Dynamic Island, Apple Watch (iOS only)

The on-air card. A **widget extension target** (`targets/live-activity/`, wired by
`@bacons/apple-targets`) plus a **local Expo module** (`modules/live-activity/`)
that drives ActivityKit, started and stopped by `src/hooks/useLiveActivity.ts`.

The reason it exists is the **Apple Watch**: React Native does not run on watchOS,
so a real watch app is a second, Swift-only codebase. iOS 18+ mirrors an iPhone
Live Activity into the **watch Smart Stack** for free, and iOS 26 puts it on the
**CarPlay Dashboard** too, with no CarPlay entitlement. One target, no watchOS
project, no second release path.

Both of those surfaces draw the **`.small` activity family** (`SmallView`), not
the lock-screen view. Without the opt-in they fall back to the Dynamic Island's
compact views, an 18pt cover and a clock. The opt-in,
`supplementalActivityFamilies([.small])`, is iOS 18 API on a 17.0 target, so it
lives on its own widget (`SubwaveLiveActivityWithSmall`) and `index.swift`
registers exactly one of the two. CarPlay renders Live Activities
non-interactive, which is why `SmallView` has no heart.

**The floor is iOS 17** (the widget target builds at 17.0 for the interactive
heart). `isLiveActivitySupported()` is the only gate; below it the app behaves
exactly as it did before and the OS Now Playing card is untouched.

What is easy to get wrong:

- **`SubwaveLiveAttributes.swift` is compiled twice** — once into the widget, once
  into the Expo module — because the two are different Swift modules and neither
  can import the other. ActivityKit matches an activity to its widget by the type
  NAME, not its module, which is why two copies work; it is the same split Apple's
  own app/extension template has. `npm test` fails if they drift. A mismatched
  `ContentState` does **not** fail the build — the card just silently stops
  rendering on device, which is a miserable thing to debug.
- **`_shared/` is load-bearing.** `LikeTrackIntent.swift` must compile into the
  **main app target** as well as the widget — that is what `_shared/` means to
  `@bacons/apple-targets`, and it is what makes the heart work at all, because a
  `LiveActivityIntent` runs in the app's process (waking it if suspended). If the
  intent ends up in the widget target only, the button does nothing. Confirm the
  generated project lists it under the app target after a prebuild.
- **The widget gets no network turn.** Cover art is downloaded by the app into the
  `group.com.getsubwave.app` container and handed to the widget as a *filename*.
  Miss the App Group entitlement on either side and every cover silently falls
  back to the drawn disc mark.
- **Version lockstep.** App Store Connect rejects an upload whose extension
  `CFBundleShortVersionString` differs from the app's. `eas.json` uses
  `autoIncrement` with remote `appVersionSource`; check the widget target picks up
  the same version on the first production build rather than at submit time.
- **The heart fills on the next feed poll (≤5s), not instantly.** Deliberate: the
  intent hands the tap back to JS so the like goes out through the app's own
  `StationApi` — no station URL and no SecureStore credential in an app extension —
  and the controller rejects a stale tap, so a heart that fills and then un-fills
  would be worse than one that fills a beat late.

Iterate on it like any other native change: `npx expo prebuild -p ios --clean`,
then `xed ios` and pick the **SUB/WAVE Live** scheme — `SubwaveLiveActivity.swift`
carries a `#Preview` so the layout can be worked on without a device. It cannot
run in Expo Go, and the Dynamic Island needs a Pro-class device or the matching
simulator.

### Apple Watch app — tune, heart, requests, and listening with no iPhone (iOS only)

The Live Activity above puts a card on the wrist. This is the app behind it: tune
in and out, switch station, heart the track, dictate a request, and play the
stream **on the watch itself** with the iPhone left at home.

React Native does not run on watchOS, so it is a second, Swift-only codebase that
shares nothing with `src/`, and **OTA cannot reach it**: every change ships in a
new binary.

| Where | What |
| --- | --- |
| `targets/watch/` | The watch app (SwiftUI). `WatchModel` is the state, `StationClient` the station's API, `WatchPlayer` the stream, `PhoneLink` the iPhone. |
| `targets/watch/_shared/` | Compiled into the watch app **and** the iPhone app: `WatchWire` (the keys both ends use) and `SubwaveWatchLink` (the iPhone's end, inside `#if os(iOS)`). |
| `targets/watch-widget/` | The watch face complication and Smart Stack widget. A launcher: it shows the mark, never a track. |
| `modules/watch-link/` | A pod with one app delegate subscriber, which starts the iPhone's end at launch. |
| `src/intents/watch-sync.ts` | What the iPhone hands the watch when it syncs. |

**The watch reads the station itself.** Now playing, the heart and requests go
straight to the station's API from the watch, in reach of the iPhone or not. Only
the audio has two homes, picked on the watch (`WatchOutput`):

- **iPhone**: the watch asks over WatchConnectivity, and the iPhone app plays.
  The message goes to JS through the App Intents bridge
  (`SubwaveIntentBridge`), so a tune-in from the wrist is `src/intents/tune.ts`
  like Siri's: handed to the mounted player when there is one, and through
  `stream-recovery.ts`. The Digital Crown turns the iPhone's volume.
- **Apple Watch**: `WatchPlayer`, an `AVPlayer` on the station's stream.
  watchOS plays long audio only to Bluetooth headphones (or the speaker, on the
  watches that allow it) and shows its own route picker when none is connected.
  Headphones connected to the **iPhone** are another matter: watchOS activates
  the session, then interrupts it at once and never ends the interruption, so
  an interruption before any audio stops the play and tells the listener to
  choose the headphones in the watch's Control Center. The app cannot bring
  them over itself.
  It asks for the AAC mount on a station whose feed says it serves one (fewer
  bits, for a watch on cellular) with MP3 behind it: a load that never plays
  gives way to MP3 for as long as that stream is wanted. Elsewhere it is MP3.
  The mount is chosen when the stream starts and never changed under it.

**How the stations get there.** Two channels, and the split is the point:

- The **application context**, iPhone to watch: the saved stations by name and
  credential-free base, the active one, and whether the iPhone is on air. It is
  the list Siri and CarPlay already get (`SavedStations`, `OnAirFlag`), pushed
  whenever either changes. No login and no password, because the system keeps a
  context on disk on both devices.
- A **sync message**, watch to iPhone, answered with `watch-sync.ts`'s JSON: the
  same stations with each one's Station login (as its `Authorization` header) and
  station password. A message lives in memory only, and the watch files the
  answer in its **keychain** (`WatchKeychain`, this device only). The watch asks
  when the list changes, and otherwise at most every ten minutes, since asking
  wakes the iPhone app.

Until the first sync the watch has one station, the featured one, so the app
plays something the first time it is opened.

What is easy to get wrong:

- **`_shared/` compiles into both apps.** Anything there that is not for the
  watch goes inside `#if os(iOS)`. The iPhone's end lives there, not in a pod,
  because only the app target can call `SubwaveIntentBridge`.
- **The link starts at launch, by name.** The watch can launch the iPhone app
  into the background to deliver a message, and WatchConnectivity hands it over
  only once the session has a delegate. So `modules/watch-link` starts it from
  `didFinishLaunching`, reaching the app-target class as `SubwaveWatchLink`, a
  STRING (`npm test` checks the two agree).
- **A background launch has no screen, so React Native may not be running.**
  `SubwaveWatchLink` starts it the way the CarPlay scene does (`ReactBoot`), and
  only when the phone's scene delegate is `SubwavePhoneSceneDelegate`, which
  adopts that window instead of starting a second copy. That delegate is the
  CarPlay build's (`SUBWAVE_CARPLAY=1`, set in every EAS iOS profile). A local
  prebuild without it answers the watch "didn't respond" until the app has been
  opened once.
- **The watch never checks a station password.** `POST /station-auth` and its
  rate limit stay the iPhone's (CLAUDE.md). The watch uses the password the
  iPhone verified, and with none it says to unlock the station on the iPhone.
- **`targets/watch/Info.plist` is written by hand, and tracked.** Every other
  target's Info.plist is generated at prebuild and gitignored, and the plugin's
  default for a watch app is empty. Background audio, plain-HTTP stations
  (`NSAllowsArbitraryLoads`, as the iPhone app has) and the Live Activity link
  live only in this file, so `.gitignore` excepts it (`npm test` checks).
  `Assets.xcassets` in a target folder is generated from its config and ignored.
- **Do not add a `PrivacyInfo.xcprivacy` to `targets/watch/`.** React Native's
  `pod install` already copies the app's aggregated manifest into the watch app
  (it covers `UserDefaults`), and a second one fails the build with "Multiple
  commands produce".
- **The player keeps `stream-recovery.ts`'s rules in small.** It reloads only
  when the media clock has stood still (6 s once playing, 15 s for a first
  connection), never on a state event alone, never during an interruption, and
  backs off to a minute while a station is down. Stopping closes the
  connection: a live stream has no pause. No skip.
- **A Live Activity tap opens the watch app** only because its bundle id is the
  iPhone app's plus `.watchkitapp` and its Info.plist lists
  `SubwaveLiveAttributes` under `WKSupportsLiveActivityLaunchAttributeTypes`
  (watchOS 11.1+).
- **Version lockstep, twice more.** App Store Connect rejects a watch app or
  watch extension whose version or build number differs from the iPhone app's.
  The marketing version follows `app.json` at prebuild; the build number is
  written by EAS into each target's Info.plist. Check both new targets on the
  first production build, as for the Live Activity.

Iterate on it without the rest of the app:

```bash
npx expo prebuild -p ios --clean          # after any change to a target's config or _shared/

# The watch app alone, for the watch simulator (needs no pods):
cd ios && xcodebuild -project SUBWAVE.xcodeproj -target SUBWAVEWatch \
  -sdk watchsimulator -configuration Debug build CODE_SIGNING_ALLOWED=NO SYMROOT=/tmp/subwave-watch

xcrun simctl boot "<a watch simulator>"
xcrun simctl install booted /tmp/subwave-watch/Debug-watchsimulator/SUBWAVEWatch.app
xcrun simctl launch booted com.getsubwave.app.watchkitapp
```

Nothing scripted can tap a watch simulator, so a **debug** build takes two launch
arguments: `-subwave.watch.output watch` picks the watch as the output for that
launch, and `-subwaveAutoplay` presses play. A third, `-subwaveForceAAC`, asks
for the AAC mount whatever the station says, which against a station with none
shows the fall back to MP3.

To see both ends talk, pair a watch simulator with an iPhone one
(`xcrun simctl pair <watch> <phone>`), then build and run the **SUBWAVE** scheme,
which embeds the watch app (it lands in `SUBWAVE.app/Watch/`; install that copy
on the watch simulator). Two things cost time the first time round:

- **Do not build with `CODE_SIGNING_ALLOWED=NO` for this.** An unsigned
  simulator build has no keychain, so the iPhone app cannot read a station login
  ("Couldn't read this station login from secure storage") and the watch cannot
  keep its secrets. The simulator's default ad-hoc signing is enough.
- **The simulator's WatchConnectivity daemon can stall.** A message was once
  delivered 80 s late there, with `Failed to allocate AVSystemController` in
  `wcd`'s log, and the watch waited on its spinner meanwhile. Read
  `xcrun simctl spawn <device> log show --predicate 'subsystem == "com.apple.wcd"'`
  on both simulators before suspecting the code.

Checked on paired simulators (watchOS 27.2, iOS 27.0, 2026-12-05): the station
list reaches the watch; play on the watch tunes the iPhone in and the answer
comes back; a tune-in made on the iPhone turns the watch's status on by itself;
and the watch plays the MP3 mount by itself, `TUNING IN` then `ON AIR`.

Checked on a real watch (Apple Watch Ultra 2, a signed Release build, 2026-12-11):
the watch plays the 192 kbps MP3 mount to AirPods with its network going
through the iPhone over Bluetooth, at about 425 kbps observed, and over Wi-Fi.
With the AirPods connected to the iPhone, play on the watch stops and says so
within a second or two, where it used to show `TUNING IN` for good. A dev-signed
watch app needs **Developer Mode** on the watch (Settings → Privacy & Security),
and when the Mac cannot reach the watch (`devicectl` "rejected the Bluetooth
connection"), install the iPhone app and turn **Show App on Apple Watch** off
and on in the iPhone's Watch app to move a new build across.

**Not checked:** the AAC mount (no station in reach serves one), playback with
the wrist down and the iPhone out of reach, the Digital Crown, a watch launching
an iPhone app that is not running, the Live Activity tap, the complication on a
face, and signing on EAS.

### App Intents — Siri, Shortcuts, Spotlight (iOS only)

"Tune in" and "Tune out" are `AudioPlaybackIntent`s with Siri phrases
("Tune in to SUB/WAVE", "Play SUB/WAVE"). The system runs an audio intent in the
**app's** process without bringing it forward, launching it into the background
when it is not running. iOS 18 adds the **tune control** (`TuneControl.swift`),
a toggle for Control Center, the Lock Screen and the Action button, driven by
`ToggleTuneIntent` through the same bridge. **Request a song** ("Request a song
on SUB/WAVE") has Siri ask what to play, sends it through the request drawer's
own `POST /request` and polling, and reads back the DJ's answer. It waits up to
10 s for the match, less when the bridge's deadline is nearer, then says the
request is in; a POST still unanswered at the deadline is said as sent too,
since "try again" would queue it twice. **What's playing** and **Like
this song** both mean the track the listener is hearing: while the app is
playing, that is the previous track for the stream buffer's length after a
change, less whatever the idle skip shed (`src/lib/heard-track.ts`, the rule
`useStationFeed` promotes tracks by).
The like goes through `POST /like`, which refuses a song that has ended, and
the in-app heart and the Live Activity fill straight away (`like-events.ts`).
The Live Activity's own heart is `LikeTrackIntent`, hidden from Shortcuts so
there is one "like" action there.

**Saved stations** reach Siri, Shortcuts and Spotlight (iOS 18) as entities
(`StationEntities.swift`): "Play Night Shift on SUB/WAVE", Tune in's Station
parameter, and a Spotlight result that opens the app tuned to it. Swift cannot
read the station store, so `StationContext` mirrors names and credential-free
bases into the App Group (`setStations`), and the module then calls the
app-target `SubwaveStationIndex.reindex` by class name to refresh Spotlight and
the Siri phrases. A switch away from the active station is JS
(`src/intents/tune-flow.ts`). With the player mounted it writes the store, arms
a tune-in for the new base (`tuneInOnArrival`, `src/lib/remote-play.ts`) and
tells `StationContext`; `usePlayer`, seeing its base change, takes it and tunes
in through `StreamRecovery` in place of the stop a switch makes. With none
mounted it stops the old stream, starts the new one, and only then tells
`StationContext`, so a player mounting mid-switch finds the playing stream
already belongs to the new base (`streamBelongsTo`) and keeps it. On iOS 27, `AudioSchemaIntents.swift` exposes the same stations to Siri's
audio search.

The intents are thin. Each hands its action to JS and waits for the answer:

- `targets/live-activity/_shared/`: the intents, and the Siri phrases in
  `SubwaveShortcuts.swift`.
- `targets/live-activity/_shared/SubwaveIntentBridge.swift`: posts the request,
  re-posts until acknowledged, waits for the reply.
- `modules/app-intents/`: the Expo module that acknowledges, holds requests
  until JS subscribes, and posts JS's reply back.
- `src/intents/`: the JS that does the work, registered from `index.ts` beside
  the playback service, not from a screen.

What is easy to get wrong:

- **The two Swift halves meet on NotificationCenter names, matched by string.**
  `_shared/` also compiles into the widget extension, which cannot import the
  module's pod. Change a name on one side, change it on the other.
- **The Siri phrases must not compile into the widget.** A second
  `AppShortcutsProvider` in the extension made Shortcuts fail a shortcut with a
  parameter to ask for ("Couldn't find AppShortcutsProvider"), though Tune in
  still ran. `SubwaveShortcuts.swift` and `RequestSongIntent.swift` sit inside
  `#if canImport(ExpoModulesCore)`, true only in the app target, because only it
  links the Expo pods. Check the widget's `Metadata.appintents` lists no
  shortcuts after a change there.
- **Intents must compile into the app target**, which is what `_shared/` does.
  App Intents metadata is extracted per target, and an intent the system cannot
  find in the app does not exist to Siri or Shortcuts.
- **A cold start depends on JS booting in the background.** The app uses the
  UIScene life cycle (`ios.enableSceneSupport`), so React Native starts
  when a scene connects. iOS connects one for an intent launch even though the
  app is never shown, so JS boots (checked on iOS 18.5 and 27). If an intent
  ever times out cold, look there first.
- **An intent loads only when no player is mounted.** With one mounted, every
  tune-in is handed to it over `service.ts`'s own claim (`playOnMountedPlayer`),
  so it goes through `stream-recovery.ts` like any listener's load: one at a
  time, with the idle skip, never beside a backoff's reload (CLAUDE.md).
  `scripts/intent-tune.test.ts` holds the routing.
- **`usePlayer` must adopt audio it did not start.** A cold tune-in can reach
  Playing before any screen mounts, so the hook reads the player's state on
  mount. A tune-out goes through `externalTuneOut()`, or the hook reads the
  Stopped event as a dead stream and reconnects.
- **Every answer must beat the bridge's 20 s window**, or Siri says the app
  didn't respond for work that went through, and the listener asks again.
  The bridge sends its deadline with each request and JS cuts every wait to it
  (`src/intents/deadline.ts`): the tune-in's wait for audio and the card, the
  song request's POST and polling, the reads behind "what's playing" and the
  like, and `POST /like`. The reads and the like are cancelled at the deadline
  (their signal reaches `readJson`); reads still out are said as the station
  being slow. A request still out at the deadline is said as sent, since a
  repeat queues it twice; a like is said as unconfirmed, since a repeat counts
  once.
- **ActivityKit refuses a background app.** `liveactivitiesd` logs "Requester
  is not foreground" and the card never appears, though the audio plays.
  Inside a `LiveActivityIntent`'s run the request is allowed, which is why
  `TuneInIntent` is one and `tune.ts` holds its answer (up to 2 s, inside the
  deadline) until the
  card has been asked for. `useLiveActivity` also retries when the app comes
  forward, for a tune-in that missed the window.
- **The control cannot ask the player.** It reads an on-air flag in the App
  Group that `usePlayer` writes through `setOnAir`, which also reloads the
  control; an intent's tune-in and tune-out write it too, for when no player
  is mounted. An app killed mid-song leaves the flag on until the next tap or
  launch. The flag key and the control kind are matched by string between
  `TuneControl.swift` and the app-intents module.
- **A control never resolves parameters.** `ToggleTuneIntent` is built with
  `init(turningOn:)`; an instance with `value` unset installs and renders, then
  does nothing when tapped.

Test it cold, in a **Release** build: a Debug dev client loads its bundle from
Metro and the dev launcher, which a background launch does not exercise the way
the shipped app does. Kill the app, run **Tune in** from the Shortcuts app, and
confirm audio starts with the app still in the background; then open the app
and check the transport shows it as on air.

Test **Request a song** and **Like this song** against a local stand-in, never
a live station: a test request really queues and the DJ may announce it, and a
like stars the song in the station's Navidrome. Any server answering
`/api/health`, `POST /api/request`, `GET /api/request/:id`, `/api/now-playing`,
`/api/state` and `POST /api/like` will do; add it in onboarding as
`http://localhost:<port>`. **What's playing** only reads, so a live station is
fine, and the place to check the lag: tune in, wait for `/api/now-playing` to
change, and ask at once; it should name the previous track. Keep test files
out of `ios/build/`, which `expo prebuild` wipes.


---

## EAS cloud builds (for distributing to testers)

Use EAS when testers can't build locally — TestFlight (iOS) or a shareable
internal APK (Android). `eas.json` already defines the profiles, and the
project is already linked (`extra.eas.projectId` is set in `app.json`); the only
interactive piece left is **auth**, which must be done by the project owner.

### One-time setup (owner runs these)

```bash
npm i -g eas-cli
eas login                 # your Expo account
cd app                    # project is already linked — `eas init` is only
                          # needed again if the owner/projectId ever changes
```

`eas.json` uses `appVersionSource: remote`, so build/version numbers are managed
on the EAS servers (`production` auto-increments) — you don't hand-edit
`ios.buildNumber` / `android.versionCode`.

### Build profiles (already configured in `eas.json`)

| Profile | Output | Account needs |
|---|---|---|
| `development` | dev client, iOS **simulator** | EAS only |
| `development-device` | dev client, physical device | iOS: Apple Developer ($99/yr) for device provisioning |
| `preview` | internal: Android **APK**, iOS non-simulator | Android: none (EAS-managed keystore). iOS: Apple Developer |
| `production` | store builds, auto-incremented | Apple Developer + Play Console |

### Example: shareable Android APK for testers (no Apple account)

```bash
eas build --profile preview --platform android
# EAS returns a URL; testers download + sideload the APK.
```

### Example: iOS TestFlight

```bash
eas build --profile production --platform ios     # needs Apple Developer
eas submit --profile production --platform ios     # uploads to App Store Connect
```

> **OTA is wired up.** `expo-updates` is installed, `app.json` has the `updates`
> block + `runtimeVersion.policy = "fingerprint"`, and `eas.json` gives `preview`
> and `production` a `channel`. JS-only changes ship over-the-air with
> `eas update --channel <channel>` — no new build. Native changes (deps,
> `patches/`, config plugins, `app.json` native sections) still need a store
> build; the fingerprint runtime version guarantees an OTA can't land on a binary
> with mismatched native code. Full decision table + commands: [`RELEASE.md`](./RELEASE.md).

---

## A listener's playback log

A store build prints nothing a listener can reach, so it keeps the last 300
`plog` lines (`src/hooks/usePlayer.ts`) in memory instead: the playback state
events and errors, iOS route changes, and every hold and reload
`src/lib/stream-recovery.ts` decides, with its reason. Ask a listener with a
playback problem for **About SUB/WAVE → Share playback log** (the share sheet
has Copy on iOS and Android 10+; older Android sends it to a mail or notes app)
before they kill the app, which empties it.

The first line names the app version, the JS bundle (`OTA <id>` or
`built-in <id>`, and the channel) and the OS. Times are the phone's clock in
UTC. Each `reload [reason] #n` line should match one new stream request (its
`t=` cache-buster) in the station's Icecast access log; a `skipped` line loads
nothing. `(failure n)` on an automatic reload is its place on the backoff: it
climbs while loads fail or items fail within 4 s of playing, and it starts over
at 1 once an item stays up or stalls. A playback error reads `event playback-error code=<code> msg=<text>`:
Android sends both, and its code is the part that tells a refused stream
(`android-io-bad-http-status`) from a dead link
(`android-io-network-connection-failed`); iOS sends only the text, AVPlayer's
own description. Lines are redacted before they are stored
(`src/lib/playback-log.ts`): URLs keep only scheme, host and path, the station
password, Station login and `Authorization` values are gone, and a route lists
port types without device names, with `Other` for a word that isn't a known port.

---

## Known issues / gotchas

- **`patches/react-native-track-player+4.1.2.patch`** contains the RNTP new-arch
  and media-session progress fixes and Android Auto's `MediaBrowserBridge` (see
  "Architecture-critical facts"). It was previously bloated
  to 229 files with accidental Gradle build artifacts; slimmed in 2026-06 and
  re-verified with a clean `BUILD SUCCESSFUL` before the progress fix was added.
  Keep it lean — never run `patch-package` after a Gradle build has populated
  `node_modules/react-native-track-player/android/build/`, or it recaptures the
  junk.
- **JDK 21 fails the Android build.** Always `JAVA_HOME=/opt/homebrew/opt/openjdk@17`.
- **`LegacySurfaceTexture is not attached!`** in Android logcat is **noise** from
  the Skia visualizer surface, not a crash.
- **Gradle is pinned to 8.14.3** via `plugins/withGradleVersion.js` — RN's
  bundled Gradle plugins reference an API removed in Gradle 9.
- **`expo run:ios` non-interactively prints "Skipping dev server"** and then
  fails the final deep-link open — the build/install still succeeded; just start
  Metro and open via `localhost` (above).

---

## Validation status (2026-06)

| Check | iOS | Android |
|---|---|---|
| `tsc --noEmit` | ✅ | ✅ |
| Native build | ✅ simulator (new arch ON) | ✅ emulator + APK (new arch ON, JDK 17) |
| RNTP New Architecture patch | ✅ live playback | ✅ `BUILD SUCCESSFUL` after slim |
| Install + launch | ✅ | ✅ (emulator install) |
| JS bundle | ✅ 4075 modules | ✅ build path |
| Onboarding → health check | ✅ all 4 probes OK | (same JS; via skill on device) |
| Player + **live audio** | ✅ timer advances | proven on device via skill |
| Runtime theming, cover art, spectrum | ✅ | — |
| Background audio / lock screen | ⏳ device-only — not yet validated | ⏳ device-only |
