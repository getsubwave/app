# Release runbook — SUB/WAVE app

How to ship the app: when a change can go out as an over-the-air (OTA) JS update
vs. when it needs a new store binary, the channels involved, and the exact
commands. For the step-by-step store-submission flows see the skills:

- **iOS** → `subwave-app-ios-release` (EAS build → TestFlight/App Store)
- **Android** → `subwave-app-android-release` (EAS build → internal link / Play)
- **Local Android phone over USB** → `subwave-app-android`

The bring-up plan that wired OTA + the store tracks is
[`PRODUCTION-READINESS.md`](./PRODUCTION-READINESS.md).

---

## The one decision: OTA or new binary?

Every change is one of two kinds. Get this wrong and you either ship a broken
OTA (JS that needs native code the installed binary doesn't have) or do a slow
store round-trip for a one-line fix.

| Change touches… | Ship via | Command |
|---|---|---|
| **JS / TS only** — components, hooks, styles, copy, business logic, assets bundled by Metro | **OTA** | `eas update --channel <channel>` |
| **Native** — a dependency add/upgrade, `patches/`, a config plugin, Swift under `targets/` or `modules/*/ios`, `app.json` `ios`/`android`/`infoPlist`/`plugins`, `expo-build-properties` | **New store build** | `eas build --profile production --platform <ios\|android>` then submit |

Rule of thumb: **if you ran `npx expo install <something>` or edited anything
under `patches/`, `plugins/`, `targets/` or `modules/*/ios`, it's a new binary.** Pure `src/**` edits are OTA.

### Why the runtime version protects you

`app.json` sets `runtimeVersion.policy = "fingerprint"`. EAS computes the runtime
version by **hashing the native inputs** — native deps, config plugins, the
`app.json` native sections, **and `patches/`**. An OTA only installs on a binary
whose runtime version matches. So:

- A JS-only `eas update` keeps the same fingerprint → it reaches the existing
  binaries. ✅
- The moment you change a native input (e.g. edit the RNTP patch), the
  fingerprint changes → old binaries stop receiving new OTAs, and the next store
  build carries the new native code + a new fingerprint. OTAs after that target
  only the new binary. This makes it **impossible to OTA mismatched native
  code** — the failure mode the `appVersion` policy invites (relies on a human
  remembering to bump).

Inspect / debug fingerprints:

```bash
npx expo-updates fingerprint:generate --platform ios       # or android
eas update:view                                            # what's live per branch
```

If an OTA "isn't applying," 90% of the time the device's binary has a different
fingerprint than the update — confirm with `fingerprint:generate` against the
commit the binary was built from.

---

## Channels ↔ build profiles

Channels are set in `eas.json` (`build.<profile>.channel`); EAS maps a channel to
a branch at update time.

| Profile (`eas.json`) | Channel | Output | Use |
|---|---|---|---|
| `development` / `development-device` | — | dev client | local Metro, no OTA |
| `preview` | `preview` | internal (Android APK, iOS non-sim) | tester builds; OTA test bed |
| `production` | `production` | store builds (Android AAB, iOS) | App Store / Play, **no Android Auto** |
| `production-auto` | `production` | Android AAB with `SUBWAVE_ANDROID_AUTO=1` | Play **closed testing** with Android Auto (below) |
| `apk` | `production` | Android APK with `SUBWAVE_ANDROID_AUTO=1` | the sideloaded build with Android Auto (below) |

`cli.appVersionSource = "remote"`, so build/version numbers live on EAS
(`production` auto-increments). Don't hand-edit `ios.buildNumber` /
`android.versionCode`.

Every iOS profile pins `ios.image` to an **Xcode 27** image. EAS builds SDK 57
with Xcode 26.6 by default, and the iOS 27 Siri support
(`targets/live-activity/_shared/AudioSchemaIntents.swift`) compiles only under
Xcode 27, so a default build would ship without it. Building with the iOS 27
SDK in turn needs the UIScene life cycle (`ios.enableSceneSupport` in
`app.json`; TESTING.md). Move the pin forward with an Expo SDK upgrade.

---

## OTA workflow

```bash
# 1. Make JS-only changes, verify locally.
npm run typecheck                                   # tsc --noEmit (the gate)

# 2. Push to testers first.
eas update --channel preview --message "fix: …"

# 3. Validate on a preview binary: kill the app, relaunch TWICE
#    (fallbackToCacheTimeout=0 means it fetches in the background and applies on
#    the *next* cold start — so the first relaunch downloads, the second shows it).

# 4. Promote the same bits to production.
eas update --channel production --message "fix: …"
```

`fallbackToCacheTimeout: 0` is deliberate — launch never blocks on the update
fetch (critical for a radio app opened in a car/dead zone). The trade-off is the
two-relaunch apply, which is why the QA step kills + relaunches twice.

> First-time only: `eas update` needs an authenticated EAS session and creates
> the `preview`/`production` branches on first push. Run `eas login` as the
> project owner (`pinku1`).

---

## Store build + submit

### iOS (App Store / TestFlight)

```bash
eas build  --profile production --platform ios
eas submit --profile production --platform ios       # submit config already in eas.json
```

The CarPlay app ships in every iOS profile: `eas.json` sets `SUBWAVE_CARPLAY=1`
under each profile's `ios.env` (never for Android), since Apple granted team
BU9RD766GN the CarPlay Audio entitlement on 2026-11-27. The flag drives
`plugins/withCarPlay.js`, so this is a binary change, not an OTA one. To cut a
build without CarPlay, drop it from that profile's `ios.env`. Signing needs
"CarPlay Audio App (CarPlay framework)" on the `com.getsubwave.app` App ID; EAS
regenerates the provisioning profile to include it. Details: [`TESTING.md`](./TESTING.md)
"CarPlay".

The Apple Watch app ships inside the iOS binary: two more targets, each with its
own App ID and provisioning profile, `com.getsubwave.app.watchkitapp` (the watch
app) and `com.getsubwave.app.watchkitapp.widget` (its complication). The first
build after they were added has to be an interactive `eas build`, so EAS can
register both and create their profiles; later builds reuse them. On that first
build also check, before submitting, that both carry the iPhone app's version and
build number (`TESTING.md`, "Apple Watch app": App Store Connect rejects a
mismatch), and add **Apple Watch screenshots** to the version in App Store
Connect, which it requires once a binary contains a watch app.

Optional metadata push (name/subtitle/description/keywords/review notes live in
[`store.config.json`](../store.config.json), owner-editable):

```bash
eas metadata:push
```

`eas metadata` replaces each field it sends, so `store.config.json` must hold
every field App Review requires. Three rules came out of the 1.7.0 push:

- `keywords` is a list, not a comma-separated string (the push fails on
  `info.keywords?.join`).
- Keep `supportUrl` in it. Left out, the push clears the field and Add for
  Review refuses the version.
- No `apple.review` block. It needs the reviewer contact's name, email and
  phone, and this repo is public. App Review contact and notes live only in
  App Store Connect; the notes for each version are in its
  `docs/store/RELEASE-NOTES-*.md`.

Full flow + App Store Connect checklist: `subwave-app-ios-release` skill and
`PRODUCTION-READINESS.md` Phase C.

### Android (Play)

```bash
eas build  --profile production --platform android   # AAB (EAS-managed keystore)
# First AAB upload is MANUAL via Play Console UI (Play requires it before the API
# works). After production access is granted:
eas submit --profile production --platform android   # uses secrets/play-service-account.json
```

For the Android Auto build, see [Android Auto](#android-auto-closed-testing-first)
below: `production-auto` builds it and submits it to closed testing.

`eas submit` Android config (`eas.json` → `submit.production.android`) points at
`secrets/play-service-account.json` (gitignored). Data-safety form answers:
[`docs/store/PLAY-DATA-SAFETY.md`](./store/PLAY-DATA-SAFETY.md). Full flow +
Play Console checklist: `subwave-app-android-release` skill and
`PRODUCTION-READINESS.md` Phase D.

### Android Auto: closed testing first

Android Auto is behind `SUBWAVE_ANDROID_AUTO=1` at prebuild
(`plugins/withAndroidAuto.js`, TESTING.md → Android Auto). Play enforced against
the app's first car listing (#477, 20 Jun 2026): *media apps that use a TTS
engine to read out content aren't permitted*. A browse tree doesn't change
that, so whether the car listing survives a second review is a **decision, not
code**. The plan:

1. **No opt-in.** Play Console's Form factors menu offers Android TV, Wear OS
   and Android Automotive OS, not Android Auto (Automotive OS is cars with
   Android built in, which this app doesn't target). Play recognises an
   Android Auto app from the bundle: one that declares
   `com.google.android.gms.car.application` goes through Google's extra
   manual car review.
2. **Closed testing with Android Auto:**

   ```bash
   eas build  --profile production-auto --platform android
   eas submit --profile production-auto --platform android   # track "alpha" = closed testing, as a draft
   ```

   Without `secrets/play-service-account.json` (gitignored; the key is for the
   Zeiq developer account that owns the app), `eas submit` can't upload, so
   upload by hand: Play Console → Test and release → Closed testing → Alpha →
   Create new release, drop in the `.aab` from the build's artifact link, add
   the Play release notes from `docs/store/RELEASE-NOTES-*.md`, save, then
   Publishing overview → Send changes for review. The 1.7.0 release
   (versionCode 25) went this way on 30 Nov 2026, to the Internal Testers list.

   Why closed testing (`alpha`) and not `internal`: Google's car review is
   *none* on internal testing, *non-blocking* on closed testing and
   *blocking* on open testing and production
   (developer.android.com/training/cars/distribute). Internal would never tell
   us whether the listing passes; closed testing gets the verdict without
   holding the build back. The release lands as a draft, so a person sends it
   for review in Play Console.
3. **Review notes.** Play has no free-text field for them on an app with no
   restricted access: App content → Sign-in details only takes instructions
   when you answer that part of the app is restricted, which this app isn't, so
   don't answer Yes to make room. Keep the note ready and send it in a reply
   in the Policy inbox if Google raises #477 again. It should say plainly
   that the DJ voice is generated on the station's server and mixed into the
   Icecast audio stream with the music, like a broadcast radio presenter; **the
   app runs no TTS engine and reads no text aloud**, it plays one live audio
   stream. Give the reviewer a station to play: the featured SUB/WAVE station
   (`extra.featuredStation`, offered in onboarding) or a test station's address
   and password, and say a station must be added on the phone once, after which
   the car lists it.
4. **If the car review passes**, promote the same build towards production
   (`production-auto` stays the Play profile from then on).
5. **If it is rejected**, ship Play with the flag off:
   `eas build --profile production --platform android` and the usual `eas submit
   --profile production`, same JS, no car listing. Don't argue the build past
   the policy with a variant that hides the DJ.
6. **Separately, either way: the sideloaded APK.** `eas build --profile apk
   --platform android` builds a release APK with Android Auto on. Publish it on
   GitHub Releases and the website, by hand (nothing here uploads it), with
   these notes for listeners:
   - Android Auto lists only apps installed from Play unless developer mode
     allows others: in Android Auto's settings tap *Version and permission
     info* 10 times, then ⋮ → **Developer settings** → turn on **Unknown
     sources**. Without that, SUB/WAVE doesn't appear in the car.
   - The APK is signed with the upload key and Play's copy with Play's app
     signing key, so one can't update the other: uninstall the Play version
     before installing the APK, and the other way round.

OTA updates reach all three Android builds alike: the flag changes only the
generated manifest, not the fingerprint's inputs (`npx expo-updates
fingerprint:generate --platform android` gives the same hash with and
without it), so the `production` channel serves `production`, `production-auto`
and `apk` binaries from one `eas update`.

---

## Pre-release gate

Before any store submit or production OTA:

1. `npm run typecheck` clean.
2. `npx expo-doctor` — only the known patch-version drift may show; no new failures.
3. Run [`QA-CHECKLIST.md`](./QA-CHECKLIST.md) on a physical iPhone **and** Android.
4. For a binary: build `preview` first, OTA a visible JS change to it, confirm it
   applies (two relaunches) before cutting `production`.

## Privacy-manifest watch-item (iOS)

The app declares no `ios.privacyManifests` in `app.json` — it collects nothing,
and the libraries that touch required-reason APIs ship their own
`PrivacyInfo.xcprivacy` (React Native core, `expo-constants`, and AsyncStorage
2.2.0 → declares `FileTimestamp`/`C617.1`), which EAS aggregates at build time.
If an App Store submission is ever rejected for a missing privacy-manifest
reason, add an `ios.privacyManifests` block to `app.json` for the flagged API
category and rebuild — don't add it speculatively.
