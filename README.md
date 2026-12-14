# GlucoseWatch

[![Tests](https://github.com/fatihsenel/glucosewatch/actions/workflows/tests.yml/badge.svg)](https://github.com/fatihsenel/glucosewatch/actions/workflows/tests.yml)

Watch-only SwiftUI app + WidgetKit complications that read a FreeStyle Libre
sensor through a LibreLinkUp follower account (unofficial API).

Not a medical device. Readings can be delayed or wrong.

![Main screen: in range with the liquid dial, low with frost, high with heat, treating a low, wrist down](docs/screens.png)

![History, stats, new sensor vs last, daily pattern and the red-only night look](docs/screens-more.png)

### Complications

![Rectangular complications: glucose, chart, overview, time in range](docs/complications-rect.png)

![Circular complications: glucose, gauge, forecast, today, sensor, in range](docs/complications-circ.png)

Screenshots are from the demo account on a 46 mm simulator. Regenerate with
`Tools/layout-shots 46`, which writes them to `Tools/.build/shots/`.

## Features

**On the wrist**
- Big dial with the current reading, trend arrow, change over the last minutes
  and how old the reading is. Background turns green / red / amber with the range.
- The dial fills with liquid at the reading's level: it sways when you tilt the
  wrist and ripples on each new reading. Frost creeps in from the edges below
  range and a warm haze rises above it, both fading as the reading comes back.
- Liquid Glass cards and pills on watchOS 26 (flat cards on earlier versions).
- Tap or double tap the dial to open the chart.
- Checks for a new reading right after it is due (about every minute while
  open), with back-off when LibreLinkUp is down and a clear "no signal" state.
- Wrist-down (always-on) screen with few lit pixels: dial outline, last hour
  and today's time in range.
- Night look: dimmed pages at night, optionally red only.
- Dial styles (Ring, Bold, Thin, Number, Glance) and colour themes (Classic,
  Ocean, Clear for colour-blind users, Minimal), custom target range, mg/dL
  or mmol/L.

**Alerts**
- Low, high, urgent low, fast rise or fall, predicted low, optional "high
  soon", no data.
- Low, predicted low and fast-fall alerts are time-sensitive, so they break
  through a Focus. A "Mute alerts" control quiets the rest for an hour.
- Optional "after exercise" and "active insulin" awareness, separate night
  limits, quiet hours, and distinct haptic patterns per alert.
- Treating a low: tap **Treated**, log the carbs, and the app counts down to
  the 15-minute recheck, then shows the recovery and a "back in range" moment.

**History and insights**
- History chart (3 / 6 / 12 h and more) with yesterday's line, lows and highs
  marked, and "Replay day".
- Today's rings (in range, no lows, steady), streaks and badges.
- Daily pattern (AGP-style), week by hour, steadiest hours, low/high patterns.
- Meal response and exercise effect from logged meals and workouts.
- Night summary, morning card, evening recap and a weekly report. Nights use
  real sleep from Apple Health when allowed.
- Lows treated over 7 days: usual carbs, recovery time and each treatment's
  curve. Night badges for calm nights.
- Hourly charts follow the local time when travelling across time zones.

**Logging and sharing**
- Log meals, insulin and exercise; before-meal reminders learned from habits.
- 14-day report, two-page doctor report (PDF), raw data (CSV), share as text
  or image.
- Apple Health: save glucose, carbs and insulin; import workouts. All opt-in.
- Sensor tracking: warm-up, end-of-sensor reminders, and each sensor's
  wear time, gaps and time in range over the last 90 days.
- New sensor vs last: for the first days of a sensor, time in range, average
  and lows compared with the same days of the previous one.

**Following more than one person**
- Pick who to follow; each person's history and logs are kept when switching.
- A list with everyone's latest reading, low alerts for the others (switchable
  per person), and a two-person complication.

**Complications and system**
- Circular, rectangular, inline and corner complications: reading, gauge,
  chart, forecast, today clock, sensor days left, time in range, week mosaic.
- Smart Stack relevance (watchOS 26), so the reading shows up when it matters.
- Siri and Shortcuts ("What's my glucose?", plus spoken night and day
  summaries).
- Control Center controls (watchOS 26): Treat low, Mute alerts, Log carbs,
  Watch closely.
- "Watch closely" mode: keeps checking every 2 minutes for up to an hour in
  the background.
- VoiceOver throughout, with Audio Graphs for the charts; Dynamic Type.
- Diagnostics page: an "all good" status at the top, fetch timing and
  failures, background checks over the last 24 hours, and app health:
  unexpected closes (crashes included) and freezes the app noticed itself.
  MetricKit isn't available on watchOS, and watchOS stops apps that install
  crash-signal handlers, so it can't tell a crash from a system kill.
- Safe mode: if the app closes unexpectedly twice in a row while open or
  opening, the next launch sets the dial style back to Ring and says so once,
  so a display setting can't keep the app from starting. A launch that watchOS
  kills says how far it got ("Closed while opening, building the screen").
- Eco checking (Settings → Battery): while glucose is steady and well inside
  the range, the open app checks every 5 minutes instead of every minute.
  Diagnostics shows how many fetches it saved today.

## Setup

1. In the LibreLink phone app, invite a separate email as a LibreLinkUp follower
   and accept the invite (and terms) once in the LibreLinkUp app.
2. `xcodegen generate` (the `.xcodeproj` is generated from `project.yml`).
3. In Xcode, set your team on both targets, and change the bundle IDs and the
   App Group (`group.com.fatihsenel.glucosewatch`, also in `Shared/Storage.swift`)
   to ones you own. The watch app uses the Time Sensitive Notifications
   capability: turn it on for its App ID.
4. Run on the watch, sign in with the follower account. Email `demo` shows
   generated data.

## Layout

- `Shared/LibreLinkUpClient.swift` – login (region redirect, version retry,
  `Account-Id` header), connections, graph.
- `Shared/GlucoseService.swift` – token caching/re-login, demo data.
- `Shared/Storage.swift` – App Group cache + Keychain.
- `App/` – UI, foreground polling timed to each new reading, 15 min background refresh.
- `Complication/` – circular, rectangular, inline, corner.
- `docs/` – README screenshots.
- `ci_scripts/` – Xcode Cloud: generates the project with XcodeGen after cloning.

## When it breaks

Usually the `version` header (`LibreLinkUpClient.defaultAppVersion`) or a new
required header. Compare with a maintained client such as
`libre-link-up-api-client` or Nightscout's LibreLinkUp bridge.

## Tools

- `Tools/test` – runs the unit tests on a watch simulator (also run by GitHub
  Actions on every push).
- `Tools/layout-shots` – screenshots every main state on every watch size, with
  the rounded corners masked, plus every complication at each size, into
  `Tools/.build/shots/index.html`.
- `Tools/style-check` – launches every dial style in eleven states (normal,
  low, high, treatment, no signal, red night look, warm-up…) on the 40 and 46 mm simulators,
  or the sizes given, and fails if one keeps the CPU busy or quits (build 18
  froze on two styles). Sizes run side by side, each split across two
  simulators. `Tools/release` runs it on 46 and 49 mm first.
- `Tools/crash-logs` – pulls the watch's crash reports from the connected
  iPhone and counts them per build and kind (hang while opening, hang while
  open, crash). `Tools/crash-logs 21` shows build 21 and later.
- `Tools/changelog` – writes `CHANGELOG.md`, one section per TestFlight build
  (`build-N` tags); `Tools/release` runs it after each upload.
- `Tools/release` – checks every dial style, bumps the build number, archives and uploads to TestFlight,
  then commits and tags `build-N`. With `ASC_KEY_ID`, `ASC_ISSUER_ID` and
  `ASC_KEY_PATH` set (an App Store Connect API key kept outside the repo, App
  Manager role), it signs in with the key instead of the Apple Account in Xcode,
  and fills in TestFlight's "What to test" from the commits since the last build.
  An App Manager key can't create a new App Store profile, so after adding a
  capability, upload once with the Apple Account in Xcode (unset the three
  variables) to let Xcode make the profile; the key works again after that.
