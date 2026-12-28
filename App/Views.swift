import WidgetKit
import UserNotifications
import SwiftUI
import Charts

struct RootView: View {
    @EnvironmentObject private var store: GlucoseStore
    /// Night look on and inside the night hours. Checked once a minute by a
    /// task: a TimelineView around the whole app kept SwiftUI re-laying out
    /// every page and made launch take 30+ seconds.
    @State private var night = false
    private var redOnly: Bool {
        #if DEBUG
        if ProcessInfo.processInfo.environment["NIGHT_DEMO"] == "red" { return true }
        #endif
        return night && store.nightRed
    }
    @AppStorage(RangePatterns.key) private var patterns = false
    /// Safe mode reset the dial at this launch (see CrashWatch).
    @AppStorage(CrashWatch.safeModeNoticeKey) private var safeModeNotice = false
    /// DIAG_DEMO=1 (debug builds): open straight on Diagnostics, for screenshots.
    /// SIGNIN_DEMO=1 (debug builds): show the sign-in page even when signed in;
    /// =error adds a sample error, for screenshots without the real server.
    static var signInDemo: String? {
        #if DEBUG
        ProcessInfo.processInfo.environment["SIGNIN_DEMO"]
        #else
        nil
        #endif
    }
    /// SETTINGS_DEMO=main|display|alerts|range|treatment|summaries|sensor|health
    /// (debug builds): open on Settings or one of its pages, for screenshots.
    private static var settingsDemo: String? {
        #if DEBUG
        ProcessInfo.processInfo.environment["SETTINGS_DEMO"]
        #else
        nil
        #endif
    }
    private static var alertDemo: String? {
        #if DEBUG
        ProcessInfo.processInfo.environment["ALERT_DEMO"]
        #else
        nil
        #endif
    }
    private static var entryDemo: LoggedEvent.Kind? {
        #if DEBUG
        ProcessInfo.processInfo.environment["ENTRY_DEMO"].flatMap(LoggedEvent.Kind.init(rawValue:))
        #else
        nil
        #endif
    }
    private static var diagnosticsDemo: Bool {
        #if DEBUG
        ProcessInfo.processInfo.environment["DIAG_DEMO"] == "1"
        #else
        false
        #endif
    }

    init() {
        CrashWatch.sceneCreating()
        #if DEBUG
        // LAUNCH_HANG=8: stall opening for 8 s, to check what App health records.
        if let s = Double(ProcessInfo.processInfo.environment["LAUNCH_HANG"] ?? "") { Thread.sleep(forTimeInterval: s) }
        #endif
    }

    var body: some View {
        Group {
            NavigationStack {
                if Self.signInDemo != nil {
                    SignInView()
                } else if store.isSignedIn, let page = Self.settingsDemo {
                    SettingsView(demoPage: page)
                } else if store.isSignedIn && Self.diagnosticsDemo {
                    DiagnosticsView()
                } else if let kind = Self.alertDemo {
                    // ALERT_DEMO=urgentLow|low|high|… (debug builds): the alert long look, for screenshots.
                    ScrollView {
                        AlertChartView(title: "", message: L("Sample alert text for the screenshot."),
                                       snapshot: store.snapshot, history: store.timeline, unit: store.unit,
                                       kind: GlucoseAlert(rawValue: kind))
                    }
                } else if let kind = Self.entryDemo {
                    // ENTRY_DEMO=meal|insulin, ENTRY_AMOUNT=n (debug builds): the log entry page, for screenshots.
                    NavigationStack {
                        EventEntryView(kind: kind, amount: ProcessInfo.processInfo.environment["ENTRY_AMOUNT"].flatMap(Double.init))
                    }
                } else if store.isSignedIn {
                    DashboardView()
                } else {
                    SignInView()
                }
            }
            .environment(\.nightLook, night)
            .environment(\.nightRedOnly, redOnly)
            .environment(\.rangePatterns, patterns)
        }
        .modifier(DebugTypeSize())
        .onAppear { CrashWatch.reached(.drawn) }
        // Red only: every colour becomes a shade of dim red, which keeps the eyes
        // used to the dark. The LOW/HIGH label still says the range.
        .grayscale(redOnly ? 1 : 0)
        .colorMultiply(redOnly ? Color(red: 1, green: 0.22, blue: 0.12) : .white)
        .alert("Dial reset", isPresented: $safeModeNotice) {
            Button("OK") {}
        } message: {
            Text("Glucose closed unexpectedly twice in a row, so the dial style was set back to Ring. You can change it again in Settings.")
        }
        .task(id: store.nightLook) {
            while !Task.isCancelled {
                var now = store.nightLook && AlertLimits.isNight(.now)
                #if DEBUG
                if ["1", "red"].contains(ProcessInfo.processInfo.environment["NIGHT_DEMO"]) { now = true }
                // NIGHT_DEMO=0: the day look even during the night hours.
                if ProcessInfo.processInfo.environment["NIGHT_DEMO"] == "0" { now = false }
                #endif
                if now != night { night = now }
                try? await Task.sleep(for: .seconds(60))
            }
        }
        .task {
            #if DEBUG
            await store.signInFromEnvironmentIfNeeded()
            #endif
            // Covers people who signed in before alerts existed; no-op once answered.
            if store.isSignedIn, store.alertsEnabled { await AlertManager.requestAuthorization() }
        }
    }
}

/// TYPE_SIZE=xxLarge (debug builds): the simulator can't change the watch's
/// text size, so this stands in for it in checks like Tools/style-check.
private struct DebugTypeSize: ViewModifier {
    func body(content: Content) -> some View {
        #if DEBUG
        if let size = Self.size(ProcessInfo.processInfo.environment["TYPE_SIZE"]) {
            content.dynamicTypeSize(size)
        } else {
            content
        }
        #else
        content
        #endif
    }

    static func size(_ name: String?) -> DynamicTypeSize? {
        DynamicTypeSize.allCases.first { "\($0)" == name }
    }
}

// MARK: - Sign in

struct SignInView: View {
    @EnvironmentObject private var store: GlucoseStore
    @State private var email = ""
    @State private var password = ""

    private var error: String? {
        if RootView.signInDemo == "error" {
            return L("Wrong email or password. Use the follower account you invited in the Libre app.")
        }
        return store.errorMessage
    }

    @State private var showHelp = false

    private let green = GlucoseRange.inRange.color

    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                // Who we are, in one line: the app's mark and name.
                HStack(spacing: 8) {
                    AppMark()
                        .frame(width: 38, height: 38)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Glucose")
                            .scaledFont(size: 19, weight: .heavy, design: .rounded)
                        Text("for FreeStyle Libre")
                            .scaledFont(size: 11, weight: .medium, design: .rounded)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 2)

                // The fields first: that's what this page is for.
                VStack(alignment: .leading, spacing: 6) {
                    Text("LIBRELINKUP FOLLOWER")
                        .scaledFont(size: 10, weight: .semibold)
                        .foregroundStyle(.secondary)
                        .padding(.leading, 2)
                    VStack(spacing: 6) {
                        TextField("Email", text: $email)
                            .textContentType(.username)
                            .textInputAutocapitalization(.never)
                        SecureField("Password", text: $password)
                            .textContentType(.password)
                    }
                    .padding(6)
                    .cardSurface(cornerRadius: 16, opacity: 0.08)
                }

                if let error {
                    Label {
                        Text(error).fixedSize(horizontal: false, vertical: true)
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill")
                    }
                    .scaledFont(size: 12, weight: .medium, design: .rounded)
                    .foregroundStyle(.orange)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 12).fill(Color.orange.opacity(0.15)))
                }

                Button {
                    Task {
                        // A first sign-in here (not a restore) gets the short tour.
                        if await store.signIn(email: email, password: password) { FirstRunTour.pending = true }
                    }
                } label: {
                    Group {
                        if store.isLoading { ProgressView().tint(.black) } else { Text("Sign In").bold() }
                    }
                    .frame(maxWidth: .infinity, minHeight: 30)
                }
                .buttonStyle(.borderedProminent)
                .tint(green)
                .foregroundStyle(.black)
                .disabled(email.isEmpty || store.isLoading)

                // Setup lives one tap away, so the page stays short.
                Button { showHelp = true } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "questionmark")
                            .font(.system(size: 11, weight: .heavy))
                            .foregroundStyle(.black.opacity(0.8))
                            .frame(width: 22, height: 22)
                            .background(Circle().fill(Color.blue.gradient))
                        Text("How to connect")
                            .scaledFont(size: 13, weight: .semibold, design: .rounded)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .cardSurface(cornerRadius: 14, opacity: 0.08)
                }
                .buttonStyle(.plain)

                Text("Email \"demo\" with any password shows sample data.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, 4)
        }
        .containerBackground(for: .navigation) { AppBackground(glow: green.opacity(0.7)) }
        .sheet(isPresented: $showHelp) { connectHelp }
    }

    /// How readings get from the sensor to the watch.
    private var connectHelp: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text("How to connect")
                    .scaledFont(size: 16, weight: .bold, design: .rounded)
                step(1, "sensor.tag.radiowaves.forward.fill", .teal,
                     L("Your sensor sends readings to the Libre app on your phone."))
                step(2, "person.2.fill", .blue,
                     L("In the Libre app, invite a follower by email. Accept the invite in LibreLinkUp."))
                step(3, "applewatch", green,
                     L("Sign in here with that follower account."))
                Text("After that you don't need the LibreLinkUp app: the watch gets readings from LibreLinkUp itself. Keep the Libre app running on the phone.")
                    .scaledFont(size: 11, weight: .medium, design: .rounded)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 4)
        }
    }

    private func step(_ n: Int, _ icon: String, _ color: Color, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.black.opacity(0.8))
                .frame(width: 24, height: 24)
                .background(Circle().fill(color.gradient))
                .accessibilityHidden(true)
            Text(text)
                .scaledFont(size: 12, weight: .medium, design: .rounded)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Step \(n). \(text)")
    }
}

/// The app icon in miniature: dial with low, in-range and high bands, and the drop.
struct AppMark: View {
    var body: some View {
        GeometryReader { geo in
            let size = min(geo.size.width, geo.size.height)
            let line = size * 0.12
            ZStack {
                Group {
                    Circle().trim(from: 0, to: 0.16)
                        .stroke(Color.red.opacity(0.6), style: StrokeStyle(lineWidth: line, lineCap: .round))
                    Circle().trim(from: 0.54, to: 0.75)
                        .stroke(Color.yellow.opacity(0.5), style: StrokeStyle(lineWidth: line, lineCap: .round))
                    Circle().trim(from: 0.17, to: 0.53)
                        .stroke(GlucoseRange.inRange.color, style: StrokeStyle(lineWidth: line))
                }
                .rotationEffect(.degrees(135))
                .padding(line / 2)
                Image(systemName: "drop.fill")
                    .font(.system(size: size * 0.36, weight: .bold))
                    .foregroundStyle(GlucoseRange.inRange.color.gradient)
                    .offset(y: size * 0.04)
            }
            .frame(width: size, height: size)
        }
    }
}

// MARK: - Settings

struct SettingsView: View {
    @EnvironmentObject private var store: GlucoseStore
    @EnvironmentObject private var closeWatch: CloseWatch
    @Environment(\.dismiss) private var dismiss
    @State private var confirmSignOut = false
    @AppStorage(MorningCard.enabledKey) private var morningCard = true
    @AppStorage(DayEnd.enabledKey) private var dayEndCheer = true
    @AppStorage(AwaySummary.enabledKey) private var awaySummary = true
    @AppStorage(RangePatterns.key) private var patterns = false
    /// Debug screenshots only: show this page instead of the main one.
    var demoPage: String? = nil

    var body: some View {
        switch demoPage {
        case "display": displayPage
        case "alerts": alertsPage
        case "range": rangePage
        case "treatment": treatmentPage
        case "summaries": summariesPage
        case "sensor": sensorPage
        case "health": healthPage
        default: mainPage
        }
    }

    private var mainPage: some View {
        ScrollView {
            VStack(spacing: 10) {
                if store.followed.count > 1 {
                    NavigationLink(destination: FollowingView()) { accountCard }
                        .buttonStyle(.plain)
                        .accessibilityHint("Choose who to follow")
                } else {
                    accountCard
                }
                // Everything else on its own page, so this one stays short.
                VStack(spacing: 2) {
                    menuRow("textformat.size", .pink, L("Display"), value: store.unit.label) { displayPage }
                    menuRow("bell.badge.fill", .red, L("Alerts"), value: store.alertsEnabled ? L("On") : L("Off")) { alertsPage }
                    menuRow("target", .green, L("Range & goal"),
                            value: "\(store.unit.format(store.snapshot?.targetLow ?? 70))–\(store.unit.format(store.snapshot?.targetHigh ?? 180))") { rangePage }
                    menuRow("cross.case.fill", .orange, L("Treatment & meals"), value: "\(Int(store.treatmentCarbs)) g") { treatmentPage }
                    menuRow("moon.stars.fill", .indigo, L("Summaries"), value: nil) { summariesPage }
                    menuRow("sensor.fill", .yellow, L("Sensor"), value: nil) { sensorPage }
                    menuRow("heart.fill", .pink, L("Health & battery"), value: nil) { healthPage }
                    menuRow("stethoscope", .gray, L("Diagnostics"), value: nil) { DiagnosticsView() }
                }
                .padding(6)
                .cardSurface(cornerRadius: 14, opacity: 0.08)

                // A quick action, not a setting: one row (what it does is on the Alerts page).
                if store.alertsEnabled {
                    VStack(alignment: .leading, spacing: 8) { closeWatchRow }
                        .padding(10)
                        .cardSurface(cornerRadius: 14, opacity: 0.08)
                }

                Button(role: .destructive) { confirmSignOut = true } label: {
                    Label("Sign Out", systemImage: "rectangle.portrait.and.arrow.right")
                        .frame(maxWidth: .infinity)
                }
                .tint(.red)
                .padding(.top, 4)

                Text("Not a medical device. Readings can be delayed; confirm with your sensor or meter before treating.")
                    .scaledFont(size: 10)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 4)
            }
            .padding(.horizontal, 4)
        }
        .pageTitle(L("Settings"), icon: "gearshape.fill", color: .white, back: true)
        .containerBackground(for: .navigation) { AppBackground() }
        .confirmationDialog("Sign out?", isPresented: $confirmSignOut) {
            Button("Sign Out", role: .destructive) {
                dismiss()
                store.signOut()
            }
        }
    }


    private var displayPage: some View {
        SettingsDetail(title: L("Display"), icon: "textformat.size", color: .pink) {
            SettingsCard(title: "") {
                SettingsLabel(icon: "drop.fill", color: .pink, title: L("Units"))
                HStack(spacing: 4) {
                    ForEach(GlucoseUnit.allCases, id: \.self) { u in
                        let on = store.unit == u
                        Button { withAnimation(.snappy) { store.unit = u } } label: {
                            Text(u.label)
                                .scaledFont(size: 13, weight: on ? .bold : .medium)
                                .foregroundStyle(on ? .black : .white.opacity(0.8))
                                .frame(maxWidth: .infinity, minHeight: 30)
                                .background(Capsule().fill(on ? AnyShapeStyle(Color.pink.gradient) : AnyShapeStyle(.white.opacity(0.1))))
                        }
                        .buttonStyle(.plain)
                    }
                }
                // Live: follows the colour and dial picked below.
                ThemePreview(style: store.dialStyle, theme: store.theme, unit: store.unit,
                             low: store.snapshot?.targetLow ?? 70, high: store.snapshot?.targetHigh ?? 180)
                SettingsLabel(icon: "paintpalette.fill", color: .purple, title: L("Colours"))
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 4), GridItem(.flexible(), spacing: 4)], spacing: 4) {
                    ForEach(ColorTheme.allCases, id: \.self) { theme in
                        ThemeChip(theme: theme, selected: store.theme == theme) {
                            withAnimation(.snappy) { store.theme = theme }
                        }
                    }
                }
                SettingsLabel(icon: "gauge.with.dots.needle.67percent", color: .blue, title: L("Dial"))
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 4), GridItem(.flexible(), spacing: 4)], spacing: 4) {
                    ForEach(DialStyle.allCases, id: \.self) { style in
                        let on = store.dialStyle == style
                        Button { withAnimation(.snappy) { store.dialStyle = style } } label: {
                            Text(style.name)
                                .scaledFont(size: 13, weight: on ? .bold : .medium)
                                .foregroundStyle(on ? .black : .white.opacity(0.8))
                                .frame(maxWidth: .infinity, minHeight: 30)
                                .background(Capsule().fill(on ? AnyShapeStyle(Color.blue.gradient) : AnyShapeStyle(.white.opacity(0.1))))
                        }
                        .buttonStyle(.plain)
                    }
                }
                Toggle(isOn: $patterns) {
                    SettingsLabel(icon: "circle.grid.cross.fill", color: .gray, title: L("Low/high patterns"))
                }
                SettingsNote(L("Stripes on lows and dots on highs in charts and grids, so you can tell them apart without colour."))
                Toggle(isOn: $store.nightLook) {
                    SettingsLabel(icon: "moon.fill", color: .red, title: L("Night look"))
                }
                SettingsNote(L("Dim red pages from \(String(format: "%02d:00", NightSummary.hours.start)) to \(String(format: "%02d:00", NightSummary.hours.end)), easier on the eyes in the dark."))
                if store.nightLook {
                    Toggle(isOn: $store.nightRed) {
                        SettingsLabel(icon: "eye.fill", color: .red, title: L("Red only"))
                    }
                    SettingsNote(L("Everything turns dim red at night, so the screen doesn't spoil your night vision. Range colours go too: read LOW or HIGH next to your name."))
                }
            }
        }
    }

    private var alertsPage: some View {
        SettingsDetail(title: L("Alerts"), icon: "bell.badge.fill", color: .red) {
            NavigationLink(destination: AlertReviewView()) {
                SettingsRow(icon: "chart.bar.doc.horizontal.fill", color: .red, title: L("Last 7 days")) {
                    Image(systemName: "chevron.right").scaledFont(size: 11, weight: .bold).foregroundStyle(.secondary)
                }
                .padding(10)
                .cardSurface(cornerRadius: 14, opacity: 0.08)
            }
            .buttonStyle(.plain)
            SettingsCard(title: "") {
                Toggle(isOn: $store.alertsEnabled.animation(.snappy)) {
                    SettingsLabel(icon: "bell.badge.fill", color: .red, title: L("Low alerts"))
                }
                if store.alertsEnabled {
                    Toggle(isOn: $store.highAlertsEnabled.animation(.snappy)) {
                        SettingsLabel(icon: "arrow.up.circle.fill", color: .yellow, title: L("High alerts"))
                    }
                    if store.highAlertsEnabled {
                        Toggle(isOn: $store.holdFallingHighs) {
                            SettingsLabel(icon: "arrow.down.right.circle.fill", color: .yellow, title: L("Quiet while falling"))
                        }
                        SettingsNote(L("After the first high alert, repeats wait while glucose is coming down. They return if it levels off or climbs, and after \(Int(HighHold.maximum / 3600)) h either way. Off: a high repeats every 30 min."))
                        Toggle(isOn: $store.predictedHighAlertsEnabled) {
                            SettingsLabel(icon: "arrow.up.right.circle.fill", color: .yellow, title: L("High soon"))
                        }
                    }
                    if store.followed.count > 1 {
                        Toggle(isOn: $store.othersAlertsEnabled) {
                            SettingsLabel(icon: "person.2.fill", color: .teal, title: L("Others' lows"))
                        }
                        SettingsNote(L("Lows for the others you follow. Uses each person's own target; tap an alert to show them, and snoozing quiets only that person. Turn one person off in the Following list."))
                    }
                    Toggle(isOn: $store.rateAlertsEnabled.animation(.snappy)) {
                        SettingsLabel(icon: "bolt.fill", color: .orange, title: L("Fast change"))
                    }
                    if store.rateAlertsEnabled {
                        Toggle(isOn: $store.risingAlertsEnabled) {
                            SettingsLabel(icon: "arrow.up.right", color: .orange, title: L("Rises too"))
                        }
                        ValueStepper(label: L("Over"), value: $store.rateThreshold, range: 1.5...3, step: 0.5,
                                     color: .orange) { rate in
                            store.unit == .mgdl
                                ? LF("%.1f/min", rate)
                                : LF("%.2f/min", store.unit.convert(rate))
                        }
                    }
                    Toggle(isOn: $store.predictiveAlertsEnabled.animation(.snappy)) {
                        SettingsLabel(icon: "arrow.down.right.circle.fill", color: .pink, title: L("Low soon"))
                    }
                    if store.predictiveAlertsEnabled {
                        Toggle(isOn: $store.exerciseAware) {
                            SettingsLabel(icon: "figure.run", color: .mint, title: L("After exercise"))
                        }
                        Toggle(isOn: $store.insulinAware) {
                            SettingsLabel(icon: "syringe.fill", color: .blue, title: L("Active insulin"))
                        }
                        SettingsNote(L("With \(Int(InsulinEffect.minimumOnBoard)) U or more of logged insulin still active (over \(String(format: "%g", locale: .current, store.insulinHours)) h), Low soon reacts the same way as after exercise."))
                        SettingsNote(store.healthWorkouts
                             ? L("During exercise and for \(Int(ExerciseEffect.afterHours)) h after, Low soon warns up to 30 min ahead and reacts to gentler falls. Uses exercise you log and workouts from Health.")
                             : L("During exercise and for \(Int(ExerciseEffect.afterHours)) h after, Low soon warns up to 30 min ahead and reacts to gentler falls. Uses exercise you log; turn on Import workouts under Apple Health to include watch workouts."))
                    }
                    Toggle(isOn: $store.repeatLowEnabled) {
                        SettingsLabel(icon: "repeat.circle.fill", color: .pink, title: L("Repeat lows"))
                    }
                    SettingsNote(L("A heads-up \(Int(RepeatLow.lead / 60)) min before a time you've gone low on \(RepeatLow.minimumDays) or more of the last \(RepeatLow.days) days. For lows in the night it comes before your night starts. It stops once the lows do."))
                    Toggle(isOn: $store.nightLimitsEnabled.animation(.snappy)) {
                        SettingsLabel(icon: "moon.fill", color: .indigo, title: L("Night limits"))
                    }
                    if store.nightLimitsEnabled {
                        RangeStepper(label: L("Low"), color: GlucoseRange.low.color,
                                     value: $store.nightLow, bounds: 60...(store.nightHigh - 20), unit: store.unit)
                        RangeStepper(label: L("High"), color: GlucoseRange.high.color,
                                     value: $store.nightHigh, bounds: (store.nightLow + 20)...350, unit: store.unit)
                        SettingsNote(L("From \(String(format: "%02d:00", NightSummary.hours.start)) to \(String(format: "%02d:00", NightSummary.hours.end))\(store.quietHoursEnabled ? L(" (your quiet hours)") : ""), low and high alerts use these instead of your target range. Urgent low stays at \(store.unit.format(AlertManager.urgentLowMgdl)). Stats still use the target range."))
                    }
                    Toggle(isOn: $store.staleAlertEnabled) {
                        SettingsLabel(icon: "antenna.radiowaves.left.and.right.slash", color: .gray, title: L("No data"))
                    }
                    SettingsNote(L("Urgent low (<\(store.unit.format(AlertManager.urgentLowMgdl))) can only be snoozed 15 min. Low soon warns ~20 min ahead; High soon (off by default) does the same for highs, outside quiet hours. Fast change compares the last 15 min of readings with this rate (\(store.unit.label) per minute); with too few readings it follows the sensor's fast arrows. If you log insulin, rising and high alerts mention a meal from the last 2 h with no insulin logged. No data alerts once after \(Int(StaleAlert.after / 60)) min without a reading."))
                    Toggle(isOn: $store.distinctHaptics) {
                        SettingsLabel(icon: "hand.tap.fill", color: .purple, title: L("Distinct haptics"))
                    }
                    if store.distinctHaptics {
                        NavigationLink(destination: HapticPatternsView()) {
                            SettingsLabel(icon: "waveform.path", color: .purple, title: L("Feel the patterns"))
                        }
                    }
                    SettingsNote(L("Each alert taps differently while the app is open, and getting back in range has its own happy tap. Alerts that arrive in the background use the standard watch haptic."))
                }
            }

            if store.alertsEnabled {
                                SettingsCard(title: L("Quiet hours")) {
                                    Toggle(isOn: $store.quietHoursEnabled.animation(.snappy)) {
                                        SettingsLabel(icon: "moon.fill", color: .indigo, title: L("Quiet hours"))
                                    }
                                    if store.quietHoursEnabled {
                                        HourStepper(label: L("From"), hour: $store.quietStart, color: .indigo)
                                        HourStepper(label: L("To"), hour: $store.quietEnd, color: .indigo)
                                    }
                                    SettingsNote(L("Only lows, fast falls and no-data alerts sound during quiet hours. Close watch (on the main Settings page) checks every 2 min for up to 1 hour, even with the screen off, and uses more battery."))
                                }
                                SettingsCard(title: L("Focus and mute")) {
                                    FocusMuteRows()
                                }
            }
        }
    }

    private var rangePage: some View {
        SettingsDetail(title: L("Range"), icon: "target", color: .green) {
            SettingsCard(title: L("Target range")) {
                Toggle(isOn: $store.customRangeEnabled.animation(.snappy)) {
                    SettingsLabel(icon: "scope", color: .green, title: L("Custom range"))
                }
                if let snapshot = store.snapshot {
                    RangePreviewCard(history: store.history,
                                     low: store.customRangeEnabled ? store.customLow : snapshot.targetLow,
                                     high: store.customRangeEnabled ? store.customHigh : snapshot.targetHigh,
                                     unit: store.unit)
                }
                if store.customRangeEnabled {
                    RangeStepper(label: L("Low"), color: GlucoseRange.low.color,
                                 value: $store.customLow, bounds: 55...(store.customHigh - 20), unit: store.unit)
                    RangeStepper(label: L("High"), color: GlucoseRange.high.color,
                                 value: $store.customHigh, bounds: (store.customLow + 20)...350, unit: store.unit)
                } else if let snapshot = store.snapshot {
                    SettingsNote(L("Using account range \(store.unit.format(snapshot.accountTargetLow ?? snapshot.targetLow))–\(store.unit.format(snapshot.accountTargetHigh ?? snapshot.targetHigh)) \(store.unit.label)"))
                }
            }

            SettingsCard(title: L("Goal")) {
                ValueStepper(label: L("Daily"), value: Binding(get: { Double(store.rangeGoal) },
                                                             set: { store.rangeGoal = Int($0) }),
                             range: 50...95, step: 5, color: GlucoseRange.inRange.color) { L("\(Int($0))%") }
                SettingsNote(L("Time in range to aim for each day. The streak counts days that met it; days with under 12 h of data are skipped."))
            }
        }
    }

    private var treatmentPage: some View {
        SettingsDetail(title: L("Treatment"), icon: "cross.case.fill", color: .orange) {
            SettingsCard(title: L("Low treatment")) {
                ValueStepper(label: L("Fast carbs"), value: $store.treatmentCarbs, range: 5...30, step: 5,
                             color: GlucoseRange.low.color) { "\(Int($0)) g" }
                ValueStepper(label: L("Recheck"), value: Binding(get: { Double(store.recheckMinutes) },
                                                                set: { store.recheckMinutes = Int($0) }),
                             range: 10...20, step: 5, color: GlucoseRange.low.color) { L("\(Int($0)) min") }
                SettingsNote(L("While low, \"Treated\" on the main page or on a low alert logs the carbs, quiets low alerts until the recheck (never urgent low) and reminds you to recheck. Tap the countdown to undo."))
                Label("Apple Watch Ultra: in the Settings app, set Action Button to Shortcut › Treat Low. One press then logs the carbs and starts the recheck.", systemImage: "button.angledtop.vertical.left")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            SettingsCard(title: L("Meals")) {
                Toggle(isOn: $store.mealReminders) {
                    SettingsLabel(icon: "fork.knife", color: .orange, title: L("Before-meal reminder"))
                }
                let times = MealReminder.usualTimes(store.events)
                SettingsNote(times.isEmpty
                     ? L("Reminds you \(MealReminder.leadMinutes) min before meals you usually log at the same time. Needs a meal logged around the same time on \(MealReminder.minimumDays) different days.")
                     : L("Usual meal times from your log: \(times.map { String(format: "%02d:%02d", $0 / 60, $0 % 60) }.joined(separator: ", ")). Reminds you \(MealReminder.leadMinutes) min before, unless you've already logged that meal or it's quiet hours."))
            }

            SettingsCard(title: L("On board")) {
                Toggle(isOn: $store.onBoardEnabled.animation(.snappy)) {
                    SettingsLabel(icon: "syringe.fill", color: .cyan, title: L("Show on main page"))
                }
                if store.onBoardEnabled {
                    ValueStepper(label: L("Insulin"), value: $store.insulinHours, range: 3...6, step: 0.5, color: .cyan) {
                        LF("%gh", $0)
                    }
                    ValueStepper(label: L("Carbs"), value: $store.carbHours, range: 2...5, step: 0.5, color: .orange) {
                        LF("%gh", $0)
                    }
                }
                SettingsNote(L("A rough estimate from what you log, not a dosing tool. Every insulin entry is treated as rapid-acting, so long-acting doses will show wrongly."))
            }
        }
    }

    private var summariesPage: some View {
        SettingsDetail(title: L("Summaries"), icon: "moon.stars.fill", color: .indigo) {
            SettingsCard(title: "") {
                Toggle(isOn: $store.nightSummaryEnabled) {
                    SettingsLabel(icon: "moon.stars.fill", color: .indigo, title: L("Night summary"))
                }
                Toggle(isOn: $morningCard) {
                    SettingsLabel(icon: "sun.horizon.fill", color: .orange, title: L("Morning card"))
                }
                Toggle(isOn: $dayEndCheer) {
                    SettingsLabel(icon: "party.popper.fill", color: .yellow, title: L("Good-day cheer"))
                }
                Toggle(isOn: $awaySummary) {
                    SettingsLabel(icon: "clock.arrow.circlepath", color: .teal, title: L("While away"))
                }
                Toggle(isOn: $store.summaryEnabled.animation(.snappy)) {
                    SettingsLabel(icon: "text.badge.checkmark", color: .teal, title: L("Evening recap"))
                }
                Toggle(isOn: $store.weeklyEnabled.animation(.snappy)) {
                    SettingsLabel(icon: "calendar", color: .orange, title: L("Weekly report"))
                }
                if store.weeklyEnabled {
                    DayStepper(day: $store.weeklyDay, color: .orange)
                }
                if store.summaryEnabled || store.weeklyEnabled {
                    HourStepper(label: L("At"), hour: $store.summaryHour, color: .teal)
                }
                SettingsNote(nightCaption)
            }
        }
    }

    private var sensorPage: some View {
        SettingsDetail(title: L("Sensor"), icon: "sensor.fill", color: .yellow) {
            if let sensor = store.snapshot?.sensor {
                SensorLifeCard(sensor: sensor, now: .now)
            }
            SettingsCard(title: "") {
                if let sensor = store.snapshot?.sensor { sensorRows(sensor) }
                Toggle(isOn: $store.sensorReminders) {
                    SettingsLabel(icon: "bell.badge.fill", color: .yellow, title: L("Change reminders"))
                }
                ValueStepper(label: L("Lasts"), value: Binding(get: { Double(store.sensorDays) },
                                                            set: { store.sensorDays = Int($0) }),
                             range: 14...15, step: 1, color: .yellow) { L("\(Int($0)) days") }
                SettingsNote(L("Reminds you the day before and 2 h before the sensor ends, and when a new one starts. Libre 3 Plus lasts 15 days; most others 14."))
            }
        }
    }

    private var healthPage: some View {
        SettingsDetail(title: L("Health"), icon: "heart.fill", color: .pink) {
            SettingsCard(title: L("Apple Health")) {
                Toggle(isOn: $store.healthGlucose) {
                    SettingsLabel(icon: "heart.fill", color: .red, title: L("Save glucose"))
                }
                Toggle(isOn: $store.healthEvents) {
                    SettingsLabel(icon: "fork.knife", color: .orange, title: L("Save carbs & insulin"))
                }
                Toggle(isOn: $store.healthWorkouts) {
                    SettingsLabel(icon: "figure.run", color: .mint, title: L("Import workouts"))
                }
                Toggle(isOn: $store.healthSleep) {
                    SettingsLabel(icon: "bed.double.fill", color: .indigo, title: L("Use my sleep"))
                }
                Toggle(isOn: $store.healthHeartRate) {
                    SettingsLabel(icon: "waveform.path.ecg", color: .pink, title: L("Heart rate in lows"))
                }
                if store.healthGlucose {
                    if let count = store.healthGlucoseToday {
                        SettingsNote(L("\(count) glucose readings in Health today"))
                    } else {
                        Text("Waiting for permission. Allow it in the Health prompt, or in Settings › Health › Data Access.")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                    }
                }
                SettingsNote(L("Only save glucose if this account follows you, and the Libre app isn't already writing to Health."))
                SettingsNote(L("Use my sleep: last night, the night badges and the morning summary follow when you actually slept, from the watch's sleep tracking or a sleep app. Without a recorded sleep they use the night hours."))
                SettingsNote(L("Heart rate in lows: shows your heart rate next to a low reading, and the alert review says whether it tends to rise during lows. Read on the watch only."))
            }

            SettingsCard(title: L("Battery")) {
                Toggle(isOn: $store.ecoPolling) {
                    SettingsLabel(icon: "leaf.fill", color: .green, title: L("Eco checking"))
                }
                SettingsNote(L("While glucose is steady and well inside your range, check every 5 minutes instead of every minute. Goes back to every minute as soon as it moves, nears a limit or a low is being treated. Alerts in the background are not affected."))
            }
        }
    }

    /// One line on the main page: opens its detail page, with the current value on the right.
    private func menuRow<Destination: View>(_ icon: String, _ color: Color, _ title: String, value: String?,
                                            @ViewBuilder destination: @escaping () -> Destination) -> some View {
        NavigationLink(destination: destination) {
            HStack(spacing: 6) {
                SettingsLabel(icon: icon, color: color, title: title)
                Spacer(minLength: 4)
                let chevron = Image(systemName: "chevron.right")
                    .scaledFont(size: 10, weight: .bold)
                    .foregroundStyle(.tertiary)
                // The value only when it fits whole: "70…" says nothing.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) {
                        if let value {
                            Text(value)
                                .scaledFont(size: 12, weight: .medium, design: .rounded)
                                .foregroundStyle(.secondary)
                        }
                        chevron
                    }
                    .fixedSize()
                    chevron
                }
                .layoutPriority(-1)
            }
            .padding(.vertical, 6)
            .padding(.horizontal, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var nightCaption: String {
        let (start, end) = NightSummary.hours
        let window = "\(String(format: "%02d", start)):00–\(String(format: "%02d", end)):00"
        let source = store.quietHoursEnabled ? L("your quiet hours") : L("the default night")
        return L("Night summary covers \(window) (\(source)) and arrives on the first check after it ends. While away shows what happened when you open the app after 3 hours or more.")
    }

    @ViewBuilder
    private var closeWatchRow: some View {
        if let endsAt = closeWatch.endsAt, endsAt > .now {
            HStack {
                SettingsLabel(icon: "eye.fill", color: .cyan, title: L("On"))
                Spacer()
                Text(timerInterval: Date.now...endsAt, countsDown: true)
                    .scaledFont(size: 13, weight: .semibold, design: .rounded)
                    .monospacedDigit()
                    .foregroundStyle(.cyan)
                    .frame(maxWidth: 60, alignment: .trailing)
            }
            Button("Stop", role: .destructive) { closeWatch.stop() }
        } else {
            Button {
                closeWatch.start(store: store)
            } label: {
                HStack {
                    SettingsLabel(icon: "eye.fill", color: .cyan, title: L("Watch for 1 hour"))
                    Spacer()
                    if closeWatch.isStarting { ProgressView().frame(width: 20) }
                }
            }
            .buttonStyle(.plain)
            .disabled(closeWatch.isStarting)
        }
    }

    private var accountCard: some View {
        HStack(spacing: 10) {
            let name = store.snapshot?.patientName ?? "—"
            ZStack {
                Circle().fill(
                    LinearGradient(colors: [GlucoseRange.inRange.color, .teal],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                )
                Text(initials(name))
                    .scaledFont(size: 15, weight: .bold, design: .rounded)
                    .foregroundStyle(.black)
            }
            .frame(width: 36, height: 36)
            VStack(alignment: .leading, spacing: 1) {
                Text(name)
                    .scaledFont(size: 15, weight: .semibold)
                    .lineLimit(1)
                if store.followed.count > 1 {
                    ViewThatFits(in: .horizontal) {
                        Text("Switch person").fixedSize()
                        Text("Switch").fixedSize()
                    }
                    .scaledFont(size: 10, weight: .medium)
                    .foregroundStyle(GlucoseRange.inRange.color)
                } else {
                    Text(store.accountEmail ?? "")
                        .scaledFont(size: 10)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            Spacer(minLength: 0)
            if store.followed.count > 1 {
                Image(systemName: "chevron.right")
                    .scaledFont(size: 12, weight: .semibold)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(10)
        .cardSurface(cornerRadius: 14, opacity: 0.08)
    }

    @ViewBuilder
    private func sensorRows(_ sensor: SensorInfo) -> some View {
        let (label, color, value): (String, Color, String) = {
            switch sensor.status() {
            case .warmingUp(let r): return (L("Warming up"), .yellow, SensorInfo.format(r))
            case .active(let r): return (L("Ends in"), SensorLife.color(.active(remaining: r)), SensorInfo.format(r))
            case .expired: return (L("Status"), .red, L("Ended"))
            }
        }()
        SettingsRow(icon: "sensor.fill", color: color, title: label) {
            HStack(spacing: 5) {
                SensorLifeRing(sensor: sensor, now: .now, size: 18, lineWidth: 3)
                    .accessibilityHidden(true)
                Text(value).scaledFont(size: 13, weight: .semibold, design: .rounded).foregroundStyle(color)
            }
        }
        if let serial = sensor.serial, !serial.isEmpty {
            SettingsRow(icon: "number", color: .gray, title: L("Serial")) {
                Text(serial).scaledFont(size: 11, design: .monospaced).foregroundStyle(.secondary)
            }
        }
        NavigationLink(destination: SensorHistoryView()) {
            SettingsRow(icon: "chart.bar.xaxis", color: .teal, title: L("Sensor history")) {
                Image(systemName: "chevron.right").scaledFont(size: 11, weight: .bold).foregroundStyle(.secondary)
            }
        }
        .buttonStyle(.plain)
    }

    private func initials(_ name: String) -> String {
        name.split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined().uppercased()
    }
}

/// Everyone the account follows; tapping another shows them. Each person's
/// history, logged events and goals are kept on the watch.
struct FollowingView: View {
    @EnvironmentObject private var store: GlucoseStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        SettingsDetail(title: L("Following"), icon: "person.2.fill", color: .teal) {
            SettingsCard(title: L("Everyone you follow")) {
                ForEach(store.followed) { person in
                    let chosen = person.id == store.followedId
                    Button {
                        guard !chosen else { return }
                        dismiss()
                        Task { await store.follow(person.id) }
                    } label: {
                        // Value beside the name when both fit on one line;
                        // under it on small watches and large text.
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 8) {
                                avatar(person, chosen: chosen)
                                VStack(alignment: .leading, spacing: 0) {
                                    name(person, chosen: chosen).lineLimit(1)
                                    if let reading = latest(person) {
                                        ViewThatFits(in: .horizontal) {
                                            status(reading, chosen: chosen, full: true)
                                            status(reading, chosen: chosen, full: false)
                                        }
                                    }
                                }
                                Spacer(minLength: 6)
                                if let reading = latest(person) {
                                    value(reading, person: person)
                                } else if chosen {
                                    checkmark
                                }
                            }
                            HStack(alignment: .top, spacing: 8) {
                                avatar(person, chosen: chosen)
                                VStack(alignment: .leading, spacing: 1) {
                                    name(person, chosen: chosen).lineLimit(2)
                                    if let reading = latest(person) {
                                        value(reading, person: person)
                                        status(reading, chosen: chosen, full: false)
                                    } else if chosen {
                                        checkmark
                                    }
                                }
                                Spacer(minLength: 0)
                            }
                        }
                        .padding(.vertical, 2)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(chosen ? .isSelected : [])
                    // The person shown has the full set of alerts; the others' lows can be turned off one by one.
                    if !chosen, store.alertsEnabled, store.othersAlertsEnabled {
                        alertsButton(person)
                    }
                }
                SettingsNote(L("Each person keeps their own data. History, logged meals and insulin, and goals stay on this watch, so switching back picks up where you left off. A low treatment in progress and sensor reminders stop on switching."))
            }
        }
    }

    private var now: Date { .now }

    @State private var muted = FollowAlert.muted

    /// Their low alerts on or off, under the person, in line with their name.
    private func alertsButton(_ person: FollowedPerson) -> some View {
        let on = !muted.contains(person.id)
        return Button {
            if on { muted.insert(person.id) } else { muted.remove(person.id) }
            FollowAlert.muted = muted
            Haptics.play([.click], gap: 0)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: on ? "bell.fill" : "bell.slash.fill")
                    .contentTransition(.symbolEffect(.replace))
                Text(on ? "Alerts on" : "Alerts off")
            }
            .lineLimit(1)
            .scaledFont(size: 10, weight: .semibold)
            .foregroundStyle(on ? AnyShapeStyle(Color.teal) : AnyShapeStyle(.secondary))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule().fill(on ? Color.teal.opacity(0.18) : Color.white.opacity(0.08)))
            .animation(.snappy, value: on)
        }
        .buttonStyle(.plain)
        .padding(.leading, 36)
        .padding(.bottom, 2)
        .accessibilityLabel("Low alerts for \(person.name)")
        .accessibilityValue(on ? "On" : "Off")
        .accessibilityAddTraits(.isToggle)
    }

    private func avatar(_ person: FollowedPerson, chosen: Bool) -> some View {
        ZStack {
            Circle().fill(chosen ? AnyShapeStyle(GlucoseRange.inRange.color.gradient)
                                 : AnyShapeStyle(.white.opacity(0.15)))
            Text(Self.initials(person.name))
                .scaledFont(size: 11, weight: .bold, design: .rounded)
                .foregroundStyle(chosen ? .black : .white)
        }
        .frame(width: 28, height: 28)
    }

    private func name(_ person: FollowedPerson, chosen: Bool) -> some View {
        Text(person.name)
            .scaledFont(size: 14, weight: chosen ? .semibold : .regular)
    }

    /// "Showing · 3m ago" for the person on the watch face, the age for others.
    private func status(_ reading: GlucoseReading, chosen: Bool, full: Bool) -> some View {
        let age = ReadingAge.short(now.timeIntervalSince(reading.date))
        return Text(chosen ? (full ? L("Showing · \(age)") : L("Showing")) : age)
            .scaledFont(size: 10)
            .foregroundStyle(chosen ? AnyShapeStyle(GlucoseRange.inRange.color) : AnyShapeStyle(.secondary))
            .lineLimit(1)
    }

    private var checkmark: some View {
        Image(systemName: "checkmark")
            .scaledFont(size: 13, weight: .bold)
            .foregroundStyle(GlucoseRange.inRange.color)
    }

    /// The person shown has the freshest reading in the snapshot; the others
    /// come from the list LibreLinkUp sent with it.
    private func latest(_ person: FollowedPerson) -> GlucoseReading? {
        if person.id == store.followedId, let current = store.snapshot?.current { return current }
        return person.reading
    }

    /// Value and arrow in the colour of their range; grey once the reading is old.
    private func value(_ reading: GlucoseReading, person: FollowedPerson) -> some View {
        let low = store.customRangeEnabled ? store.customLow : person.low ?? 70
        let high = store.customRangeEnabled ? store.customHigh : person.high ?? 180
        let stale = now.timeIntervalSince(reading.date) > GlucoseSnapshot.staleAfter
        let color = stale ? Color.gray : GlucoseRange(reading.mgdl, low: low, high: high).color
        return HStack(spacing: 2) {
            Text(store.unit.format(reading.mgdl))
                .scaledFont(size: 17, weight: .heavy, design: .rounded)
                .monospacedDigit()
            if !stale && reading.trend != .unknown {
                Image(systemName: "arrow.right")
                    .scaledFont(size: 11, weight: .bold)
                    .rotationEffect(reading.trend.angle)
            }
        }
        .lineLimit(1)
        .fixedSize()
        .layoutPriority(1)
        .foregroundStyle(color)
        .strikethrough(stale, color: .gray)
    }

    private static func initials(_ name: String) -> String {
        name.split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined().uppercased()
    }
}

/// A settings detail page: the same background and card spacing as the main page.
/// A settings caption: its first sentence, with ⓘ for the rest, so detail pages
/// stay short. A one-sentence note is shown whole.
/// Whether lows can break through a Focus, and the hour-long mute from
/// Control Center (with a way to end it early).
private struct FocusMuteRows: View {
    @State private var timeSensitiveOff = false
    @State private var muted: Date? = AlertMute.until()
    @State private var focusHold = FocusHold.isOn()

    var body: some View {
        TimelineView(.everyMinute) { context in
            VStack(alignment: .leading, spacing: 6) {
                if let until = muted, until > context.date {
                    HStack {
                        SettingsLabel(icon: "bell.slash.fill", color: .orange,
                                      title: L("Muted until \(until.formatted(date: .omitted, time: .shortened))"))
                        Spacer(minLength: 0)
                    }
                    Button("Unmute") {
                        AlertMute.unmute()
                        muted = nil
                        if #available(watchOS 26.0, *) { ControlCenter.shared.reloadAllControls() }
                    }
                    .tint(.orange)
                }
                if focusHold {
                    SettingsLabel(icon: "moon.circle.fill", color: .indigo, title: L("A Focus is holding highs"))
                }
                if timeSensitiveOff {
                    Label("Time Sensitive is off for Glucose, so a Focus can hold back lows. Turn it on in the Settings app under Notifications.",
                          systemImage: "exclamationmark.triangle.fill")
                        .scaledFont(size: 11, weight: .semibold)
                        .foregroundStyle(.orange)
                }
                SettingsNote(L("During a Focus, lows and no-data alerts still come through; highs wait. Low soon and fast falls count as lows. If you let Glucose through a Focus (Sleep, say), add the Glucose Alerts filter to it and turn on Hold high alerts: highs then still wait while lows break through. The Mute alerts button in Control Center does the same for an hour."))
            }
        }
        .task {
            let settings = await UNUserNotificationCenter.current().notificationSettings()
            timeSensitiveOff = settings.timeSensitiveSetting == .disabled
            muted = AlertMute.until()
            focusHold = FocusHold.isOn()
        }
    }
}

private struct SettingsNote: View {
    let text: String
    @State private var showAll = false
    init(_ text: String) { self.text = text }

    private var parts: (first: String, rest: Bool) {
        guard let end = text.range(of: ". ") else { return (text, false) }
        return (String(text[..<end.lowerBound]) + ".", true)
    }

    var body: some View {
        let (first, more) = parts
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(first)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            if more {
                Button { showAll = true } label: {
                    Image(systemName: "info.circle")
                        .font(.system(size: 15))
                        .foregroundStyle(.secondary)
                        .frame(minWidth: 24, minHeight: 24)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("More about this")
            }
        }
        .sheet(isPresented: $showAll) {
            ScrollView {
                Text(text)
                    .font(.footnote)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

private struct SettingsDetail<Content: View>: View {
    let title: String
    let icon: String
    let color: Color
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            VStack(spacing: 10) { content }
                .padding(.horizontal, 4)
        }
        .pageTitle(title, icon: icon, color: color, back: true)
        .containerBackground(for: .navigation) { AppBackground(glow: color.opacity(0.6)) }
    }
}

private struct SettingsCard<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !title.isEmpty {
                Text(title.uppercased(with: .current))
                    .scaledFont(size: 10, weight: .semibold)
                    .foregroundStyle(.secondary)
                    .padding(.leading, 2)
            }
            VStack(alignment: .leading, spacing: 8) { content }
                .padding(10)
                .cardSurface(cornerRadius: 14, opacity: 0.08)
        }
    }
}

private struct SettingsLabel: View {
    let icon: String
    let color: Color
    let title: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .scaledFont(size: 11, weight: .bold)
                .foregroundStyle(.white)
                .frame(width: 22, height: 22)
                .background(RoundedRectangle(cornerRadius: 6).fill(color.gradient))
            Text(title).scaledFont(size: RingsCard.narrow ? 13 : 14)
        }
    }
}

private struct SettingsRow<Trailing: View>: View {
    let icon: String
    let color: Color
    let title: String
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack {
            SettingsLabel(icon: icon, color: color, title: title)
            Spacer(minLength: 4)
            trailing
        }
    }
}

/// Colour theme option: three dots (low, in range, high) and the name.
private struct ThemeChip: View {
    let theme: ColorTheme
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                HStack(spacing: 3) {
                    ForEach([theme.low, theme.inRange, theme.high], id: \.self) { c in
                        Circle().fill(c).frame(width: 9, height: 9)
                    }
                }
                Text(theme.name)
                    .scaledFont(size: 11, weight: selected ? .bold : .medium)
                    .foregroundStyle(selected ? .white : .white.opacity(0.75))
            }
            .frame(maxWidth: .infinity, minHeight: 40)
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(.white.opacity(selected ? 0.2 : 0.08))
                    .strokeBorder(selected ? theme.inRange : .clear, lineWidth: 1.5)
            )
        }
        .buttonStyle(.plain)
    }
}

/// A label with its minus, value and plus. The label moves to its own line when
/// both don't fit (small watch, larger text, longer languages), so the value is
/// never the part that gets cut.
private struct StepperRow<Controls: View>: View {
    let label: String
    let labelWidth: CGFloat
    @ViewBuilder let controls: Controls
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if typeSize > .large {
            stacked
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) {
                    title.frame(minWidth: labelWidth, alignment: .leading)
                    controls
                }
                stacked
            }
        }
    }

    private var stacked: some View {
        VStack(alignment: .leading, spacing: 2) {
            title
            HStack(spacing: 6) { controls }
        }
    }

    private var title: some View {
        Text(label)
            .scaledFont(size: 12, weight: .semibold)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
    }
}

/// − value + for a number with fixed steps.
private struct ValueStepper: View {
    let label: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let color: Color
    let format: (Double) -> String

    var body: some View {
        StepperRow(label: label, labelWidth: 44) { controls }
    }

    @ViewBuilder private var controls: some View {
        Button { value = max(range.lowerBound, value - step) } label: {
            Image(systemName: "minus").scaledFont(size: 11, weight: .bold)
        }
        .buttonStyle(.plain)
        .frame(width: 28, height: 28)
        .background(Circle().fill(.white.opacity(0.12)))
        .accessibilityLabel("Less: \(label)")
        Text(format(value))
            .scaledFont(size: 15, weight: .bold, design: .rounded)
            .monospacedDigit()
            .foregroundStyle(color)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .frame(maxWidth: .infinity)
            .accessibilityLabel("\(label) \(format(value))")
        Button { value = min(range.upperBound, value + step) } label: {
            Image(systemName: "plus").scaledFont(size: 11, weight: .bold)
        }
        .buttonStyle(.plain)
        .frame(width: 28, height: 28)
        .background(Circle().fill(.white.opacity(0.12)))
        .accessibilityLabel("More: \(label)")
    }
}

/// Plays each alert's haptic pattern on tap.
struct HapticPatternsView: View {
    var body: some View {
        ScrollView {
            VStack(spacing: 6) {
                ForEach(GlucoseAlert.allCases, id: \.self) { alert in
                    Button { Haptics.play(alert.haptic, gap: alert.hapticGap) } label: {
                        HStack {
                            Text(alert.name).scaledFont(size: 14, weight: .semibold)
                            Spacer()
                            Image(systemName: "play.fill").scaledFont(size: 11)
                        }
                        .padding(10)
                        .cardSurface()
                    }
                    .buttonStyle(.plain)
                }
                Button { Haptics.play(BackInRange.haptic, gap: BackInRange.hapticGap) } label: {
                    HStack {
                        Text("Back in range").scaledFont(size: 14, weight: .semibold)
                        Spacer()
                        Image(systemName: "play.fill").scaledFont(size: 11)
                    }
                    .padding(10)
                    .cardSurface()
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 4)
        }
        .pageTitle(L("Haptics"), icon: "hand.tap.fill", color: .purple, back: true)
    }
}

/// Picks a weekday (1 = Sunday … 7 = Saturday).
private struct DayStepper: View {
    @Binding var day: Int
    let color: Color

    var body: some View {
        StepperRow(label: String(localized: "On (weekday)", defaultValue: "On", bundle: Localized.bundle), labelWidth: 34) {
            Button { day = (day + 5) % 7 + 1 } label: {
                Image(systemName: "minus").scaledFont(size: 11, weight: .bold)
            }
            .buttonStyle(.plain)
            .frame(width: 28, height: 28)
            .background(Circle().fill(.white.opacity(0.12)))
            Text(Calendar.current.weekdaySymbols[day - 1])
                .scaledFont(size: 15, weight: .bold, design: .rounded)
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity)
            Button { day = day % 7 + 1 } label: {
                Image(systemName: "plus").scaledFont(size: 11, weight: .bold)
            }
            .buttonStyle(.plain)
            .frame(width: 28, height: 28)
            .background(Circle().fill(.white.opacity(0.12)))
        }
    }
}

/// Picks an hour of the day, wrapping 23 → 0.
private struct HourStepper: View {
    let label: String
    @Binding var hour: Int
    let color: Color

    var body: some View {
        StepperRow(label: label, labelWidth: 34) {
            Button { hour = (hour + 23) % 24 } label: {
                Image(systemName: "minus").scaledFont(size: 11, weight: .bold)
            }
            .buttonStyle(.plain)
            .frame(width: 28, height: 28)
            .background(Circle().fill(.white.opacity(0.12)))
            Text(String(format: "%02d:00", hour))
                .scaledFont(size: 17, weight: .bold, design: .rounded)
                .monospacedDigit()
                .foregroundStyle(color)
                .frame(maxWidth: .infinity)
            Button { hour = (hour + 1) % 24 } label: {
                Image(systemName: "plus").scaledFont(size: 11, weight: .bold)
            }
            .buttonStyle(.plain)
            .frame(width: 28, height: 28)
            .background(Circle().fill(.white.opacity(0.12)))
        }
    }
}

private struct RangeStepper: View {
    let label: String
    let color: Color
    @Binding var value: Double
    let bounds: ClosedRange<Double>
    let unit: GlucoseUnit

    var body: some View {
        HStack(spacing: 6) {
            Button { value = max(bounds.lowerBound, value - 5) } label: {
                Image(systemName: "minus").scaledFont(size: 12, weight: .bold)
            }
            .buttonStyle(.plain)
            .frame(width: 30, height: 30)
            .background(Circle().fill(.white.opacity(0.12)))

            VStack(spacing: 0) {
                Text(label.uppercased(with: .current))
                    .scaledFont(size: 9, weight: .semibold)
                    .foregroundStyle(.secondary)
                Text(unit.format(value))
                    .scaledFont(size: 20, weight: .bold, design: .rounded)
                    .foregroundStyle(color)
                    .contentTransition(.numericText(value: value))
                    .animation(.snappy, value: value)
            }
            .frame(maxWidth: .infinity)

            Button { value = min(bounds.upperBound, value + 5) } label: {
                Image(systemName: "plus").scaledFont(size: 12, weight: .bold)
            }
            .buttonStyle(.plain)
            .frame(width: 30, height: 30)
            .background(Circle().fill(.white.opacity(0.12)))
        }
    }
}

/// A small working copy of the main page for the Colours and Dial settings:
/// the reading steps through low, in range and high so every colour shows,
/// drawn in the chosen theme and dial style.
struct ThemePreview: View {
    let style: DialStyle
    let theme: ColorTheme
    let unit: GlucoseUnit
    var low = 70.0
    var high = 180.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var step = 1

    private static let values: [Double] = [62, 118, 156, 214, 132]

    var body: some View {
        let mgdl = Self.values[step % Self.values.count]
        let range = GlucoseRange(mgdl, low: low, high: high)
        let tint = theme.color(range)
        let snapshot = GlucoseSnapshot(
            current: GlucoseReading(mgdl: mgdl, trend: step % 2 == 0 ? .rising : .falling, date: .now,
                                    isHigh: false, isLow: false),
            history: [], targetLow: low, targetHigh: high, patientName: "", fetchedAt: .now)
        let glance = style == .glance
        let plain = style == .number || glance
        ZStack {
            // The page's colour wash, as on the main page.
            RoundedRectangle(cornerRadius: 14)
                .fill(glance ? AnyShapeStyle(tint.gradient)
                             : AnyShapeStyle(LinearGradient(colors: [tint.opacity(0.4), .black],
                                                            startPoint: .top, endPoint: .bottom)))
            if !plain {
                // The dial's strokes and marker are sized for the main page,
                // so draw it at that size and shrink the whole thing.
                GlucoseDial(snapshot: snapshot, tint: tint, style: style, limits: false)
                    .frame(width: 170, height: 170)
                    .scaleEffect(84 / 170)
                    .frame(width: 84, height: 84)
            }
            VStack(spacing: -2) {
                Text(unit.format(mgdl))
                    .scaledFont(size: plain ? 34 : style == .bold ? 18 : 22, weight: .heavy, design: .rounded)
                    .monospacedDigit()
                    .contentTransition(.numericText(value: mgdl))
                    .foregroundStyle(glance ? AnyShapeStyle(.black) : AnyShapeStyle(tint.gradient))
                Text(range.label)
                    .scaledFont(size: 7, weight: .heavy, design: .rounded)
                    .foregroundStyle(glance ? .black.opacity(0.6) : tint)
            }
            .offset(y: plain ? 0 : 3)
        }
        .frame(height: 96)
        .animation(.snappy, value: theme)
        .task(id: reduceMotion) {
            guard !reduceMotion else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1.6))
                withAnimation(.spring(response: 0.7, dampingFraction: 0.75)) { step += 1 }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Preview of the \(theme.name) colours with the \(style.name) dial")
    }
}
