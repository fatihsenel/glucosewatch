# GlucoseWatch

[![Tests](https://github.com/fatihsenel/glucosewatch/actions/workflows/tests.yml/badge.svg)](https://github.com/fatihsenel/glucosewatch/actions/workflows/tests.yml)

Watch-only SwiftUI app + WidgetKit complications that read a FreeStyle Libre
sensor through a LibreLinkUp follower account (unofficial API).

Not a medical device. Readings can be delayed or wrong.

![Main screen: in range, low, treating a low, wrist down](docs/screens.png)

![History, stats, daily pattern and the red-only night look](docs/screens-more.png)

### Complications

![Rectangular complications: glucose, chart, overview, time in range](docs/complications-rect.png)

![Circular complications: glucose, gauge, forecast, today, sensor, in range](docs/complications-circ.png)

Screenshots are from the demo account on a 46 mm simulator. Regenerate with
`Tools/layout-shots 46`, which writes them to `Tools/.build/shots/`.

## Setup

1. In the LibreLink phone app, invite a separate email as a LibreLinkUp follower
   and accept the invite (and terms) once in the LibreLinkUp app.
2. `xcodegen generate` (the `.xcodeproj` is generated from `project.yml`).
3. In Xcode, set your team on both targets, and change the bundle IDs and the
   App Group (`group.com.fatihsenel.glucosewatch`, also in `Shared/Storage.swift`)
   to ones you own.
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
- `Tools/release` – bumps the build number, archives and uploads to TestFlight,
  then commits and tags `build-N`. With `ASC_KEY_ID`, `ASC_ISSUER_ID` and
  `ASC_KEY_PATH` set (an App Store Connect API key kept outside the repo), it
  also fills in TestFlight's "What to test" from the commits since the last build.
