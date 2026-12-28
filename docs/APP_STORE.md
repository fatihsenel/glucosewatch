# App Store submission kit

Draft listing and answers for App Store Connect. Nothing here is submitted
automatically; paste and adjust.

## URLs

- Privacy policy: https://github.com/fatihsenel/glucosewatch/blob/main/docs/PRIVACY.md
- Support: https://github.com/fatihsenel/glucosewatch/issues

## Listing

**Name** (30 chars max, must be unique on the store; keep Libre, FreeStyle,
Abbott and Apple Watch out of it): `GlucoseWatch FS`

Other languages: [APP_STORE_LANGUAGES.md](APP_STORE_LANGUAGES.md)

**Subtitle** (30): `Your glucose, on your wrist`

**Category:** Medical (secondary: Health & Fitness)

**Promotional text** (170):
> Your glucose at a glance, estimated A1c and a bedtime check for lows.
> Repeat high alerts stay quiet while you're coming down. All on the watch.

**Description:**
> GlucoseWatch shows the glucose readings shared with your LibreLinkUp
> follower account right on your watch, with no phone app needed.
>
> The app is available in English, French, German, Italian, Spanish and
> Turkish.
>
> ON THE WRIST
> • A big dial with the reading, trend arrow and change over the last minutes
> • The dial fills with liquid at your level; frost creeps in when you're low
> • Complications for every watch face, Smart Stack, and Control Center controls
> • A low-light wrist-down screen and an optional red-only night look
>
> ALERTS
> • Low, urgent low, high, fast rise or fall, predicted low and no data
> • Low, predicted low and fast-fall alerts are time-sensitive, so they can
>   reach you during a Focus
> • After the first high alert, repeats stay quiet while your glucose is coming
>   down, and return if it levels off or climbs
> • A heads-up before a time you've gone low on several recent days
> • Treat a low in one tap, log the carbs, and get a reminder to recheck
>
> HISTORY AND INSIGHTS
> • Estimated A1c from up to 90 days of readings: add your lab results to match
>   it, set a goal and see a forecast for your next lab. An estimate, not a
>   lab test
> • Bedtime check: how likely a low looks tonight, and why, from your reading,
>   its trend, what you've logged and your recent nights
> • History with yesterday's line, daily pattern, week by hour
> • Time in range, streaks, night summaries and a weekly report
> • New sensor vs last: how the first days of a sensor compare
> • A two-page report to share with your care team
>
> FOLLOW MORE THAN ONE PERSON
> • See everyone you follow at a glance, with alerts for each
>
> APPLE HEALTH
> • Optionally save glucose, carbs and insulin to Health, and read
>   workouts and sleep to add them to your charts
>
> Requires a LibreLinkUp follower account invited from the sensor wearer's
> app. GlucoseWatch is not a medical device and isn't affiliated with
> Abbott. Readings can be delayed; confirm with your sensor or meter before
> treating.

**Keywords** (100, no brand names):
`glucose,cgm,diabetes,blood sugar,follower,complication,low alert,time in range,insulin,carbs`

## Screenshots

`docs/appstore/` still holds the seven 416 × 496 shots taken for build 42
(46 mm simulator, an accepted Apple Watch size). They don't show the newer
features.

**Proposed order for 1.1, not captured yet.** The first three do the most work,
so they show what the app is, what it does in a low, and what's new. Take all
nine from one build, so they match.

| # | Screen | Shows | How to get it |
|---|---|---|---|
| 1 | Main dial, in range | Reading, trend, liquid dial | `main` |
| 2 | Main dial, low | Frost, low state | `low` |
| 3 | A1c page | Estimate, lab match, next lab | by hand, see below |
| 4 | Bedtime check | Tonight's answer and its reasons | by hand, see below |
| 5 | Treating a low | Recheck countdown | `treatment` |
| 6 | History | Chart with yesterday's line | `history` |
| 7 | Stats | Rings, goal and streak | `stats` |
| 8 | Daily pattern | Usual day, when lows come | `patterns` |
| 9 | Main dial, high | High state | `high` |

A name in the last column is a state of `Tools/layout-shots`. On a Mac:

```
ONLY=main,low,treatment,history,stats,patterns,high NO_COMPLICATIONS=1 Tools/layout-shots 46
```

The shots land in `Tools/.build/shots/46/`. The other two aren't states of
that script. With the app it built still installed, boot the 46 mm simulator
and launch it with these switches:

```
# 3: scroll down on Stats, then tap the Estimated A1c card
SIMCTL_CHILD_LLU_EMAIL=demo SIMCTL_CHILD_LLU_PASSWORD=demo SIMCTL_CHILD_NO_PROMPT=1 \
SIMCTL_CHILD_TREATMENT_DEMO=0 SIMCTL_CHILD_DEMO_VALUE=120 SIMCTL_CHILD_START_PAGE=2 SIMCTL_CHILD_A1C_DEMO=1 \
  xcrun simctl launch --terminate-running-process booted com.fatihsenel.glucosewatch.watchkitapp

# 4: opens by itself after a second
SIMCTL_CHILD_LLU_EMAIL=demo SIMCTL_CHILD_LLU_PASSWORD=demo SIMCTL_CHILD_NO_PROMPT=1 \
SIMCTL_CHILD_TREATMENT_DEMO=0 SIMCTL_CHILD_DEMO_VALUE=120 SIMCTL_CHILD_OPEN_LINK=glucosewatch://bedtime \
  xcrun simctl launch --terminate-running-process booted com.fatihsenel.glucosewatch.watchkitapp

xcrun simctl io booted screenshot --mask=black shot.png
```

Before using them, check that:

- History has no spikes. Each state shifts the demo curve and the simulator
  keeps the old readings, which is likely what caused the spike in the current
  `5-history.png`.
- The bedtime check's answer suits a store page. It follows the demo trend,
  which changes with the time of day.

## App Review notes

> Sign-in: enter **demo** as the email and anything as the password. That
> shows generated readings, so every screen can be tried without a sensor.
>
> The app reads glucose readings that a FreeStyle Libre wearer shares with
> a LibreLinkUp follower account. It signs in to LibreLinkUp with the
> follower's own credentials, which the user enters. No data goes to the
> developer.
>
> Time-sensitive notifications are used only where a low could otherwise be
> missed during a Focus:
> • Low, urgent-low, predicted-low and fast-fall glucose alerts, including
>   low alerts for other people the user follows
> • The no-data alert, because a low can go unseen while readings are missing
> • After the user logs a low as treated: the reminder to recheck, and the
>   alert if glucose is still low
> • The notice that readings are back and still low
> High, high-soon and fast-rise alerts, summaries and all other notifications
> are not time-sensitive.
>
> "Watch closely" starts an extended runtime session for up to an hour
> when the user turns it on, to check readings every 2 minutes while
> glucose is unstable.

## App Privacy (nutrition label)

The developer receives nothing, so the answer is **Data Not Collected**.
Apple counts data as collected when it leaves the device for the developer
or its partners. Here, sign-in and readings only go between the user and
their own LibreLinkUp account, and Health data stays on the watch.

## Age rating

Answer the questionnaire yourself. The relevant item is "Medical or
Treatment Information". Comparable apps (LibreLinkUp, FLwatch) are rated
17+.

## Export compliance

Already answered in the build (`ITSAppUsesNonExemptEncryption = NO`): HTTPS
only.
