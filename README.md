# GlucoseWatch

Watch-only SwiftUI app + WidgetKit complication that reads a FreeStyle Libre
sensor through a LibreLinkUp follower account (unofficial API).

Not a medical device. Readings can be delayed or wrong.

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

## When it breaks

Usually the `version` header (`LibreLinkUpClient.defaultAppVersion`) or a new
required header. Compare with a maintained client such as
`libre-link-up-api-client` or Nightscout's LibreLinkUp bridge.

## Tools

- `Tools/test` – runs the unit tests on a watch simulator.
- `Tools/layout-shots` – screenshots every main state on every watch size, with
  the rounded corners masked, into `Tools/.build/shots/index.html`.
- `Tools/release` – bumps the build number, archives and uploads to TestFlight.
