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
> Liquid dial, frost when you're low, alerts that break through Focus, and
> controls for treating a low, all on the watch.

**Description:**
> GlucoseWatch shows the glucose readings shared with your LibreLinkUp
> follower account right on your watch, with no phone app needed.
>
> ON THE WRIST
> • A big dial with the reading, trend arrow and change over the last minutes
> • The dial fills with liquid at your level; frost creeps in when you're low
> • Complications for every watch face, Smart Stack, and Control Center controls
> • A low-light wrist-down screen and an optional red-only night look
>
> ALERTS
> • Low, urgent low, high, fast rise or fall, predicted low and no data
> • Low alerts are time-sensitive, so they reach you during a Focus
> • Treat a low in one tap, log the carbs, and get a reminder to recheck
>
> HISTORY AND INSIGHTS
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

`docs/appstore/` holds seven 416 × 496 shots from the 46 mm simulator, an
accepted Apple Watch size. Upload them in order.

## App Review notes

> Sign-in: enter **demo** as the email and anything as the password. That
> shows generated readings, so every screen can be tried without a sensor.
>
> The app reads glucose readings that a FreeStyle Libre wearer shares with
> a LibreLinkUp follower account. It signs in to LibreLinkUp with the
> follower's own credentials, which the user enters. No data goes to the
> developer.
>
> Time-sensitive notifications are used only for low, predicted-low and
> fast-fall glucose alerts, so a Focus can't hide a dangerous low.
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
