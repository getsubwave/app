# SUB/WAVE App — Screen List for Design (Production Release)

Brief for Claude Design. The app is a native iOS/Android player for SUB/WAVE
stations (self-hosted AI radio). Aesthetic: hi-fi receiver / console — mono
type, hairline borders, station-driven theme tokens (7 themes), cover-art
ambient wash. Every screen must work across all 7 themes, light and dark.

**Deliberately out of scope** (privacy posture — no account, no analytics, no
trackers): login/signup, profile, notification settings, paywall. Do not
design these.

---

## 1. Core screens

### 1.1 Onboarding — Welcome / station entry
First launch. Featured station card ("SUB/WAVE" default) + free-form station
URL input. Needs: hero/brand moment, featured-station card, URL entry field,
connect CTA.
States: default · keyboard-open · invalid URL.

### 1.2 Onboarding — Connecting (health check)
Four-step probe stepper (host → controller → stream → metadata) shown while a
station is verified.
States: steps waiting/running/ok · **failure** (which step failed + human
explanation + retry / go-back) · success hand-off into the player.

### 1.3 Player — LIVE (home)
The heart of the app. Persistent TopBar + FreqBand tuner dial above a
5-page horizontal pager (LIVE dead-centre), TransportBar docked below.
LIVE page: cover art with ambient wash, now-playing metadata, DJ persona,
120-bar waveform, DJ-thinking line, transport controls, volume knob.
States: playing · paused/tuned-out · connecting · **station off-air** ·
first-load skeleton (no feed data yet).

### 1.4 Player — Shows page (pager, left of LIVE)
Weekly schedule: day tabs (default today), collapsed show blocks with persona
avatars, live-now highlight.
States: populated · empty (station has no schedule) · loading.

### 1.5 Player — Timeline page (pager)
Up-next queue + recently played.
States: populated · empty (just tuned in, no history) · loading.

### 1.6 Player — Booth page (pager, right of LIVE)
Live DJ transcript with All / DJ / Tracks filter tabs.
States: populated · empty ("booth is quiet") · loading.

### 1.7 Player — Request page (pager, far right)
Listener request slip: note to the booth, optional name, context-aware
suggestion chips, submit.
States: empty form · submitting · **outcome polling** (pending) · accepted ·
declined/ignored · station rejects requests (feature off).

### 1.8 Stations switcher (modal)
Tuned-in station as accent card, recents as live-dot rows, public directory
section, dashed "Add a station" row. Long-press to forget a recent.
States: single station (first-run) · multiple recents · directory
loaded/unavailable · a recent that is currently offline.

## 2. Bottom sheets

### 2.1 Back panel
The "rear of the receiver": AirPlay route, Cast target, sleep-timer entry,
theme entry. One sheet, four rows.
States: default · casting-active (connected device shown) · basic-auth
station (Cast row hidden).

### 2.2 Sleep timer
Duration rows to arm; when armed, live countdown header + cancel row.
States: idle · armed/counting down.

### 2.3 Themes
"Follow station" row + 2-column grid of tri-tone theme cards (bg/ink/accent
swatch + name bar in the theme's own colours).
States: following station · listener override active.

## 3. System & resilience surfaces (new for production)

### 3.1 Root error screen
Full-screen crash boundary (theme system may be what crashed — hardcoded dark
palette). Minimal: wordmark, "something broke" in the console voice, retry
button. One state.

### 3.2 Connection banner
One-line strip between TopBar and FreqBand, console aesthetic, visible on all
five pager pages. Three variants: `NO CONNECTION` · `STATION OFF AIR` ·
`CONNECTING…`. Plus its appear/disappear transition.

### 3.3 Station off-air (full treatment)
LIVE page when the stream is down mid-listen or on open: keep the receiver
metaphor (static / dead air), last-played info dimmed, banner active.

### 3.4 Splash → player hand-off
Cold-start sequence: splash, then either onboarding (no station) or player
with skeleton until first feed tick. Design the skeleton/loading treatment so
launch never looks broken in a dead zone.

## 4. Store assets (design deliverables, not screens)

- iOS App Store screenshots — 6.9" (mandatory) + 6.7" set: 5–8 framed shots
  telling the story (tune in → live player → shows → request → themes).
- Google Play: ≥2 phone screenshots, **feature graphic 1024×500**, 512px icon.
- App icon refresh pass (verify current icon at all sizes, dark/tinted iOS
  variants).

---

## Priority order

1. §3 resilience surfaces (blockers for store submission QA)
2. §1.3 LIVE player states (off-air, connecting, skeleton)
3. §1.1–1.2 onboarding (first impression, review-critical)
4. Remaining pager pages' empty/loading states
5. Sheets polish
6. Store assets (needs final UI first)
