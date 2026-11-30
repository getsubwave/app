# SUB/WAVE 1.7.0 — store release notes

Drafts for the three surfaces. Copy the block you need.

The iOS and Android notes differ on purpose: Siri, Shortcuts, Control Center,
Spotlight, CarPlay and the iPad layout are iOS changes. Android Auto is built
only with `SUBWAVE_ANDROID_AUTO=1` (`production-auto`), so the Play notes
mention it only for a build made with that profile.

---

## App Store — "What's New" (iOS, public)

Siri, CarPlay and iPad.

• Siri and Shortcuts: say "Hey Siri, play SUB/WAVE" to tune in, or ask what's
  playing, like the song, or request one, all without opening the app. Name a
  saved station to switch to it.
• CarPlay: pick a station on your car's screen.
• Control Center, the Lock Screen and the Action button get a SUB/WAVE on/off
  control, and your saved stations show up in Spotlight.
• SUB/WAVE now runs natively on iPad, in portrait, landscape and Split View.

Also in this release:

• When you tune in to a station that's just waking up, the app skips its
  leftover silence so the music starts sooner.
• The Shows page now has each show's description.
• Edit or remove a saved station login, and see when a station rejects it.
• If the stream misbehaves, share a playback log from the About sheet. It
  leaves out your passwords and logins.
• Steadier playback on a flaky connection: the stream reloads only when it has
  really stalled, so you no longer hear the same few seconds twice.

---

## TestFlight — "What to Test"

New in this build: Siri, Shortcuts, Control Center, Spotlight and CarPlay.

• With the app closed, say "Hey Siri, play SUB/WAVE", then "What's playing on
  SUB/WAVE", "Like this song on SUB/WAVE" and "Stop SUB/WAVE".
• Say "Play <a saved station> on SUB/WAVE". It should switch station and play.
• Add the SUB/WAVE control to Control Center and toggle it.
• Connect to CarPlay, pick a station from the list, and check the Now Playing
  screen and its Play/Pause.
• On iPad, rotate and open Split View. A narrow window keeps the phone layout.

---

## Play Store — "Release notes" (500 char limit)

When you tune in to a station that's just waking up, the app skips its leftover
silence so the music starts sooner. The Shows page has each show's description,
you can edit or remove a saved station login, and you can share a playback log
from the About sheet. Steadier playback on a flaky connection.

With the Android Auto build (`production-auto`), add: "Android Auto: pick a
station on your car's screen."
