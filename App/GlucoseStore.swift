import Foundation
import WatchKit
import WidgetKit

@MainActor
final class GlucoseStore: ObservableObject {
    @Published private(set) var snapshot: GlucoseSnapshot? = ReadingCache.load()?.applyingUserTargets() {
        didSet { timelineCache = nil }
    }
    /// Up to 14 days of readings collected across refreshes (see HistoryStore).
    @Published private(set) var history: [GlucoseReading] = {
        if let cached = ReadingCache.load() { return HistoryStore.merge(cached) }
        return HistoryStore.load()
    }() {
        didSet { timelineCache = nil }
    }
    /// Meals, insulin, exercise and notes logged on the watch.
    @Published private(set) var events: [LoggedEvent] = EventStore.load()
    @Published private(set) var errorMessage: String?
    /// The last refresh failed because the watch couldn't reach the network.
    @Published private(set) var isOffline = false
    @Published private(set) var isLoading = false
    @Published private(set) var isSignedIn = CredentialStore.credentials != nil
    /// LibreLinkUp refusing the account or failing; see ConnectionHealth.
    @Published private(set) var connectionProblem: ConnectionHealth.Problem? = ConnectionHealth.problem

    // MARK: Settings

    @Published var unit: GlucoseUnit = AppGroup.unit {
        didSet {
            AppGroup.unit = unit
            WidgetCenter.shared.reloadAllTimelines()
        }
    }
    @Published var alertsEnabled = UserSettings.alertsEnabled {
        didSet {
            UserSettings.alertsEnabled = alertsEnabled
            if alertsEnabled { Task { await AlertManager.requestAuthorization() } }
            Task { await RepeatLow.sync(snapshot) }
        }
    }
    @Published var highAlertsEnabled = UserSettings.highAlertsEnabled {
        didSet { UserSettings.highAlertsEnabled = highAlertsEnabled }
    }
    @Published var rateAlertsEnabled = UserSettings.rateAlertsEnabled {
        didSet { UserSettings.rateAlertsEnabled = rateAlertsEnabled }
    }
    @Published var risingAlertsEnabled = UserSettings.risingAlertsEnabled {
        didSet { UserSettings.risingAlertsEnabled = risingAlertsEnabled }
    }
    @Published var rateThreshold = UserSettings.rateThreshold {
        didSet { UserSettings.rateThreshold = rateThreshold }
    }
    @Published var distinctHaptics = UserSettings.distinctHaptics {
        didSet { UserSettings.distinctHaptics = distinctHaptics }
    }
    @Published var onBoardEnabled = UserSettings.onBoardEnabled {
        didSet { UserSettings.onBoardEnabled = onBoardEnabled }
    }
    @Published var insulinHours = UserSettings.insulinHours {
        didSet { UserSettings.insulinHours = insulinHours }
    }
    @Published var carbHours = UserSettings.carbHours {
        didSet { UserSettings.carbHours = carbHours }
    }
    @Published var rangeGoal = UserSettings.rangeGoal {
        didSet {
            UserSettings.rangeGoal = rangeGoal
            if rangeGoal != oldValue { GoalLadder.noteChange() }
            WidgetCenter.shared.reloadAllTimelines()
        }
    }
    @Published var treatmentCarbs = UserSettings.treatmentCarbs {
        didSet {
            UserSettings.treatmentCarbs = treatmentCarbs
            AlertManager.registerCategories()
        }
    }
    @Published var recheckMinutes = UserSettings.recheckMinutes {
        didSet { UserSettings.recheckMinutes = recheckMinutes }
    }
    @Published var sensorReminders = UserSettings.sensorReminders {
        didSet {
            UserSettings.sensorReminders = sensorReminders
            SensorReminder.cancelAll()
            if sensorReminders { Task { await SensorReminder.sync(snapshot) } }
        }
    }
    @Published var sensorDays = UserSettings.sensorDays {
        didSet {
            UserSettings.sensorDays = sensorDays
            // Rewrite the cached sensor so the banner, alerts and widgets use the new end.
            guard var current = snapshot, current.sensor != nil else { return }
            current.sensor?.lifetimeDays = sensorDays
            snapshot = current
            ReadingCache.save(current)
            WidgetCenter.shared.reloadAllTimelines()
            Task { await SensorReminder.sync(current) }
        }
    }

    // MARK: Low treatment

    /// The low treatment waiting for its recheck, if any.
    @Published private(set) var treatment: LowTreatment.Active? = LowTreatment.active

    /// "Treated": logs the fast carbs and starts the recheck timer.
    func treatLow() async {
        let event = await LowTreatment.start(carbs: treatmentCarbs)
        reloadEvents()
        treatment = LowTreatment.active
        RelevanceUpdate.refresh(snapshot)
        await HealthSync.save(event)
    }

    /// Undo a mis-tap.
    func cancelTreatment() {
        guard let id = LowTreatment.cancel() else { treatment = nil; return }
        if let event = events.first(where: { $0.id == id }) {
            events.removeAll { $0.id == id }
            Task { await HealthSync.delete(event) }
        }
        treatment = nil
        RelevanceUpdate.refresh(snapshot)
    }

    /// After "Treated" on a notification, which writes the event directly.
    func treatmentLoggedElsewhere(_ event: LoggedEvent) {
        reloadEvents()
        treatment = LowTreatment.active
        RelevanceUpdate.refresh(snapshot)
        Task { await HealthSync.save(event) }
    }
    @Published var mealReminders = UserSettings.mealReminders {
        didSet { UserSettings.mealReminders = mealReminders; Task { await MealReminder.sync() } }
    }
    @Published var insulinAware = UserSettings.insulinAware {
        didSet { UserSettings.insulinAware = insulinAware }
    }
    @Published var exerciseAware = UserSettings.exerciseAware {
        didSet { UserSettings.exerciseAware = exerciseAware }
    }
    @Published var nightSummaryEnabled = UserSettings.nightSummaryEnabled {
        didSet { UserSettings.nightSummaryEnabled = nightSummaryEnabled }
    }
    /// Stored daily time in range, for the goal and streak (kept beyond the 14 days of history).
    @Published private(set) var goalDays: [String: DayResult] = RangeGoal.load()

    /// Logged insulin still active (estimate), units.
    func insulinOnBoard(at date: Date = .now) -> Double {
        OnBoard.insulin(events, at: date, durationHours: insulinHours)
    }

    /// Logged carbs not yet absorbed (estimate), grams.
    func carbsOnBoard(at date: Date = .now) -> Double {
        OnBoard.carbs(events, at: date, durationHours: carbHours)
    }

    @Published var predictiveAlertsEnabled = UserSettings.predictiveAlertsEnabled {
        didSet { UserSettings.predictiveAlertsEnabled = predictiveAlertsEnabled }
    }
    @Published var holdFallingHighs = UserSettings.holdFallingHighs {
        didSet { UserSettings.holdFallingHighs = holdFallingHighs }
    }
    @Published var repeatLowEnabled = UserSettings.repeatLowEnabled {
        didSet { UserSettings.repeatLowEnabled = repeatLowEnabled; Task { await RepeatLow.sync(snapshot) } }
    }
    @Published var predictedHighAlertsEnabled = UserSettings.predictedHighAlertsEnabled {
        didSet { UserSettings.predictedHighAlertsEnabled = predictedHighAlertsEnabled }
    }
    @Published var othersAlertsEnabled = UserSettings.othersAlertsEnabled {
        didSet { UserSettings.othersAlertsEnabled = othersAlertsEnabled }
    }
    @Published var quietHoursEnabled = UserSettings.quietHoursEnabled {
        didSet { UserSettings.quietHoursEnabled = quietHoursEnabled }
    }
    @Published var quietStart = UserSettings.quietStart {
        didSet { UserSettings.quietStart = quietStart }
    }
    @Published var quietEnd = UserSettings.quietEnd {
        didSet { UserSettings.quietEnd = quietEnd }
    }
    @Published var summaryEnabled = UserSettings.summaryEnabled {
        didSet { UserSettings.summaryEnabled = summaryEnabled }
    }
    @Published var summaryHour = UserSettings.summaryHour {
        didSet { UserSettings.summaryHour = summaryHour }
    }
    @Published var weeklyEnabled = UserSettings.weeklyEnabled {
        didSet { UserSettings.weeklyEnabled = weeklyEnabled }
    }
    @Published var weeklyDay = UserSettings.weeklyDay {
        didSet { UserSettings.weeklyDay = weeklyDay }
    }
    @Published var staleAlertEnabled = UserSettings.staleAlertEnabled {
        didSet { UserSettings.staleAlertEnabled = staleAlertEnabled }
    }
    @Published var theme = UserSettings.theme {
        didSet {
            UserSettings.theme = theme
            WidgetCenter.shared.reloadAllTimelines()
        }
    }
    @Published var nightLook = UserSettings.nightLook {
        didSet { UserSettings.nightLook = nightLook }
    }
    @Published var ecoPolling = UserSettings.ecoPolling {
        didSet { UserSettings.ecoPolling = ecoPolling }
    }
    /// Whether the last poll wait used eco timing (shown on Diagnostics).
    @Published private(set) var ecoActive = false
    @Published var nightRed = UserSettings.nightRed {
        didSet { UserSettings.nightRed = nightRed }
    }
    /// DIAL_STYLE=number (debug builds only) overrides the saved style
    /// without changing it, for Tools/style-check and layout-shots.
    @Published var dialStyle = MockGlucoseService.demoSwitch("DIAL_STYLE").flatMap(DialStyle.init(rawValue:))
        ?? UserSettings.dialStyle {
        didSet { UserSettings.dialStyle = dialStyle }
    }
    @Published var healthGlucose = UserSettings.healthGlucose {
        didSet { UserSettings.healthGlucose = healthGlucose; healthToggled(healthGlucose) }
    }
    @Published var healthEvents = UserSettings.healthEvents {
        didSet { UserSettings.healthEvents = healthEvents; healthToggled(healthEvents) }
    }
    @Published var healthWorkouts = UserSettings.healthWorkouts {
        didSet { UserSettings.healthWorkouts = healthWorkouts; healthToggled(healthWorkouts) }
    }
    @Published var healthSleep = UserSettings.healthSleep {
        didSet { UserSettings.healthSleep = healthSleep; healthToggled(healthSleep) }
    }
    @Published var healthHeartRate = UserSettings.healthHeartRate {
        didSet {
            UserSettings.healthHeartRate = healthHeartRate
            healthToggled(healthHeartRate)
            if !healthHeartRate { heartRate = nil }
        }
    }
    /// The latest heart rate while the reading is low (with the setting on).
    @Published private(set) var heartRate: LowHeartRate.Sample?

    /// Heart rate is only fetched, and shown, during a low.
    func updateHeartRate(_ snapshot: GlucoseSnapshot) async {
        let limits = AlertLimits.limits(snapshot, at: snapshot.current.date)
        guard snapshot.current.mgdl < limits.low, !snapshot.isStale() else { heartRate = nil; return }
        let now = Date.now
        heartRate = LowHeartRate.latest(await HealthSync.heartRates(from: now.addingTimeInterval(-LowHeartRate.maxAge), to: now),
                                        now: now)
    }
    /// Glucose samples in Health today, for the Settings readout.
    @Published private(set) var healthGlucoseToday: Int?

    private func healthToggled(_ on: Bool) {
        guard on else { return }
        Task {
            await HealthSync.requestAuthorization()
            await syncHealth()
        }
    }

    func syncHealth() async {
        await HealthSync.saveGlucose(timeline)
        await HealthSync.loadSleep()
        let workouts = await HealthSync.newWorkouts()
        if !workouts.isEmpty {
            let known = Set(events.map(\.id))
            events.append(contentsOf: workouts.filter { !known.contains($0.id) })
            events.sort { $0.date < $1.date }
            EventStore.save(events)
        }
        // Unauthorized reads come back empty, so only show a count once writing is allowed.
        healthGlucoseToday = healthGlucose && HealthSync.canWriteGlucose ? await HealthSync.glucoseCountToday() : nil
    }

    @Published var nightLimitsEnabled = UserSettings.nightLimitsEnabled {
        didSet { UserSettings.nightLimitsEnabled = nightLimitsEnabled }
    }
    @Published var nightLow = UserSettings.nightLow {
        didSet { UserSettings.nightLow = nightLow }
    }
    @Published var nightHigh = UserSettings.nightHigh {
        didSet { UserSettings.nightHigh = nightHigh }
    }
    @Published var customRangeEnabled = UserSettings.customRangeEnabled {
        didSet { UserSettings.customRangeEnabled = customRangeEnabled; applyTargets() }
    }
    /// mg/dL
    @Published var customLow = UserSettings.customLow {
        didSet { UserSettings.customLow = customLow; applyTargets() }
    }
    /// mg/dL
    @Published var customHigh = UserSettings.customHigh {
        didSet { UserSettings.customHigh = customHigh; applyTargets() }
    }

    private func applyTargets() {
        guard let current = snapshot else { return }
        let updated = current.applyingUserTargets()
        snapshot = updated
        ReadingCache.save(updated)
        WidgetCenter.shared.reloadAllTimelines()
    }

    // MARK: Polling

    /// LibreLinkUp's current value changes about once a minute.
    /// When the open app last asked LibreLinkUp (successfully or not).
    private var lastFetchAt: Date?
    private var pollTask: Task<Void, Never>?

    func startPolling() {
        guard isSignedIn, pollTask == nil else { return }
        pollTask = Task { [weak self] in
            // Flicking the wrist down and up again: don't ask twice within seconds.
            if let last = self?.lastFetchAt, Date.now.timeIntervalSince(last) < PollTiming.fresh,
               let wait = self?.nextPollDelay() {
                try? await Task.sleep(nanoseconds: wait * 1_000_000_000)
            }
            while !Task.isCancelled, let self {
                await self.refresh()
                // A rejected password: stop until the user signs in again.
                if ConnectionHealth.problem == .signIn { break }
                let (wait, usual) = self.pollWait()
                let started = Date.now
                try? await Task.sleep(nanoseconds: wait * 1_000_000_000)
                // Runs when the wait is cut short (app closed) too.
                if let usual { self.recordEcoSaved(usual: usual, waited: Date.now.timeIntervalSince(started)) }
            }
            // Only when the loop ended itself: after stopPolling() a new loop
            // may already own pollTask.
            if !Task.isCancelled { self?.pollTask = nil }
        }
    }

    /// Just after the next reading is due; longer while LibreLinkUp is backing off.
    private func nextPollDelay(now: Date = .now) -> UInt64 {
        pollWait(now: now).seconds
    }

    /// The wait before the next fetch, and the usual (non-eco) wait when eco
    /// timing set it, for counting the fetches eco saved.
    private func pollWait(now: Date = .now) -> (seconds: UInt64, usual: TimeInterval?) {
        let eco = useEco
        if ecoActive != eco { ecoActive = eco }
        let usual = PollTiming.delay(lastReading: snapshot?.current.date, now: now)
        let seconds = eco ? PollTiming.ecoDelay(lastReading: snapshot?.current.date, now: now) : usual
        let timed = UInt64(seconds.rounded(.up))
        guard let next = ConnectionHealth.nextAttempt(ConnectionHealth.state) else {
            return (timed, eco ? usual : nil)
        }
        let backoff = UInt64(min(max(next.timeIntervalSince(now), 0), 3600).rounded(.up))
        // Backing off would have waited anyway: nothing saved by eco.
        return backoff >= timed ? (backoff, nil) : (timed, eco ? max(usual, Double(backoff)) : nil)
    }

    private func recordEcoSaved(usual: TimeInterval, waited: TimeInterval) {
        let saved = PollTiming.ecoSaved(usual: usual, waited: waited)
        guard saved > 0 else { return }
        var record = FetchRecord.load()
        record.ecoSaved(saved, at: .now)
        record.save()
    }

    /// Eco timing only while nothing needs watching: steady, in range, no
    /// low being treated, no alert-worthy forecast.
    private var useEco: Bool {
        guard ecoPolling, treatment == nil, let snapshot else { return false }
        return PollTiming.isSteady(current: snapshot.current, recent: Array(timeline.suffix(30)),
                                   low: snapshot.targetLow, high: snapshot.targetHigh)
    }

    func stopPolling() {
        pollTask?.cancel()
        pollTask = nil
    }

    /// `force`: the user asked (a tap), so skip any back-off wait.
    func refresh(force: Bool = false) async {
        TimeZoneLog.record()
        guard isSignedIn, !isLoading else { return }
        isLoading = true
        defer {
            isLoading = false
            connectionProblem = ConnectionHealth.problem
        }
        let started = Date.now
        var record = FetchRecord.load()
        defer { lastFetchAt = .now }
        var alertSent = false
        do {
            let previous = snapshot?.current.date
            let fresh = try await GlucoseService.refreshCache(force: force)
            record.success(at: .now, duration: Date.now.timeIntervalSince(started), readingDate: fresh.current.date)
            record.save()
            snapshot = fresh
            history = HistoryStore.load()
            if followed != Following.people { followed = Following.people }
            errorMessage = nil
            isOffline = false
            if fresh.current.date != previous {
                WidgetCenter.shared.reloadAllTimelines()
            }
            let alert = await AlertManager.evaluate(fresh)
            let othersAlerted = await FollowAlert.check()
            if let alert {
                alertSent = true
                Haptics.play(alert)
            } else if othersAlerted {
                Haptics.play(.low)
            }
            await LowTreatment.check(fresh)
            treatment = LowTreatment.active
            RelevanceUpdate.refresh(fresh)
            await MealReminder.sync()
            await RepeatLow.sync(fresh)
            await SensorReminder.sync(fresh)
            await DailySummary.postIfDue()
            await NightSummary.postIfDue()
            await WeeklyReport.postIfDue()
            await AlertReview.postIfDue()
            await syncHealth()
            goalDays = RangeGoal.record(history, low: fresh.targetLow, high: fresh.targetHigh)
            InRangeRecord.update(history, low: fresh.targetLow, high: fresh.targetHigh)
            await updateHeartRate(fresh)
        } catch LLUError.badCredentials {
            // Keep history and logs: the user signs in again from the banner.
            Diagnostics.log(.refreshError, Diagnostics.describe(LLUError.badCredentials))
            record.failure(at: .now, reason: Diagnostics.describe(LLUError.badCredentials)); record.save()
            errorMessage = ConnectionHealth.Problem.signIn.message
            isOffline = false
        } catch let waiting as ConnectionHealth.Waiting {
            // Backing off; nothing was sent (Diagnostics shows the wait).
            errorMessage = waiting.problem.message
            isOffline = waiting.problem == .network
        } catch let error as URLError where error.code == .cancelled {
            // The app went inactive mid-request (e.g. a system prompt); not a network problem.
            return
        } catch is CancellationError {
            return
        } catch let error as URLError {
            Diagnostics.log(.refreshError, Diagnostics.describe(error))
            record.failure(at: .now, reason: Diagnostics.describe(error)); record.save()
            isOffline = true
            errorMessage = LLUError.message(for: error)
        } catch {
            Diagnostics.log(.refreshError, Diagnostics.describe(error))
            record.failure(at: .now, reason: Diagnostics.describe(error)); record.save()
            isOffline = false
            errorMessage = LLUError.message(for: error)
            // Known even without a reading: Settings can switch to someone else.
            if followed != Following.people { followed = Following.people }
        }
        // Runs after failures too: no data because the watch is offline still counts.
        await StaleAlert.check(snapshot, watchOffline: isOffline, alertSent: alertSent)
    }

    // MARK: Account

    /// Stores the credentials only if LibreLinkUp accepts them and the account
    /// follows someone. Without a current reading (new or ended sensor) the
    /// sign-in still counts, and the dashboard waits for the first one.
    func signIn(email: String, password: String) async -> Bool {
        let credentials = Credentials(email: email.trimmingCharacters(in: .whitespaces), password: password)
        let previous = CredentialStore.credentials
        let previousHealth = ConnectionHealth.state
        let previousPatient = AppGroup.defaults.string(forKey: AppGroup.Keys.patientId)
        let sameAccount = previous?.email.caseInsensitiveCompare(credentials.email) == .orderedSame
        CredentialStore.credentials = credentials
        CredentialStore.session = nil
        ConnectionHealth.state = nil
        // Signing in again to the same account keeps following the same person.
        if !sameAccount { AppGroup.defaults.removeObject(forKey: AppGroup.Keys.patientId) }

        isLoading = true
        defer { isLoading = false }
        do {
            var waiting: String?
            do {
                snapshot = try await GlucoseService.refreshCache(force: true, track: false)
            } catch LLUError.noReadings {
                // A different account: what's stored belongs to someone else.
                if !sameAccount { clearPersonData() }
                if snapshot == nil { waiting = LLUError.noReadings.localizedDescription }
            }
            followed = Following.people
            if !sameAccount {
                // A different account: the old history belongs to someone else.
                history = HistoryStore.load()
                PersonData.removeAll()
            }
            ConnectionHealth.reset()
            connectionProblem = nil
            errorMessage = waiting
            isOffline = false
            isSignedIn = true
            WidgetCenter.shared.reloadAllTimelines()
            if alertsEnabled { await AlertManager.requestAuthorization() }
            startPolling()
            return true
        } catch {
            CredentialStore.credentials = previous
            ConnectionHealth.state = previousHealth
            if let previousPatient { AppGroup.defaults.set(previousPatient, forKey: AppGroup.Keys.patientId) }
            errorMessage = LLUError.message(for: error)
            return false
        }
    }

    /// Stored history plus the latest snapshot, oldest first, one reading per minute.
    /// Built once per change of history or snapshot: with 14 days of history it
    /// merges ~20,000 readings, and views read it many times per redraw. Rebuilding
    /// it on every read made the first screen take over 10 s on a watch, which
    /// watchOS kills as a hang.
    var timeline: [GlucoseReading] {
        if let timelineCache { return timelineCache }
        let built = Self.merged(history: history, snapshot: snapshot)
        timelineCache = built
        return built
    }
    private var timelineCache: [GlucoseReading]?

    static func merged(history: [GlucoseReading], snapshot: GlucoseSnapshot?) -> [GlucoseReading] {
        guard let snapshot else { return history }
        var byMinute: [Int: GlucoseReading] = [:]
        for r in history + snapshot.allReadings { byMinute[Int(r.date.timeIntervalSince1970 / 60)] = r }
        return byMinute.values.sorted { $0.date < $1.date }
    }

    // MARK: Events

    /// Background refresh can add imported workouts to the file while the app
    /// is suspended; pick them up so the next save doesn't drop them.
    func reloadEvents() {
        // A Siri shortcut or notification button may have started a treatment.
        if treatment != LowTreatment.active { treatment = LowTreatment.active }
        let onDisk = EventStore.load()
        let known = Set(events.map(\.id))
        let added = onDisk.filter { !known.contains($0.id) }
        guard !added.isEmpty else { return }
        events = (events + added).sorted { $0.date < $1.date }
    }

    func log(_ event: LoggedEvent) {
        events.append(event)
        events.sort { $0.date < $1.date }
        EventStore.save(events)
        RelevanceUpdate.refresh(snapshot)
        Task {
            await HealthSync.save(event)
            if event.kind == .meal { await MealReminder.sync() }
        }
    }

    func delete(_ event: LoggedEvent) {
        events.removeAll { $0.id == event.id }
        EventStore.save(events)
        Task { await HealthSync.delete(event) }
    }

    /// Minutes until a predicted low, for the banner on the main page.
    var minutesToLow: Int? {
        guard let snapshot, !snapshot.isStale() else { return nil }
        return LowPrediction.minutesToLow(current: snapshot.current, recent: history,
                                          low: AlertLimits.limits(snapshot, at: snapshot.current.date).low,
                                          exercise: LowRisk.at(snapshot.current.date, events: events).sensitive)
    }

    /// Minutes until a predicted high, for the banner on the main page.
    var minutesToHigh: Int? {
        guard let snapshot, !snapshot.isStale() else { return nil }
        return LowPrediction.minutesToHigh(current: snapshot.current, recent: history,
                                           high: AlertLimits.limits(snapshot, at: snapshot.current.date).high)
    }

    /// Logged or imported exercise is making low prediction more sensitive right now.
    var exerciseActive: Bool {
        guard let snapshot, !snapshot.isStale() else { return false }
        return ExerciseEffect.isActive(at: snapshot.current.date, events: events)
    }

    var accountEmail: String? { CredentialStore.credentials?.email }

    #if DEBUG
    /// Debug builds only: sign in from LLU_EMAIL / LLU_PASSWORD passed at launch
    /// (see Tools/sim-launch), so you don't have to type on the watch keyboard.
    /// Does nothing if already signed in with that email.
    func signInFromEnvironmentIfNeeded() async {
        let env = ProcessInfo.processInfo.environment
        // LOWS_DEMO=1: a week of sample low treatments, for the Stats card.
        if env["LOWS_DEMO"] == "1" {
            let day = 86_400.0
            let samples: [(TimeInterval, Double)] = [(-6 * day + 3600, 15), (-4 * day, 20), (-4 * day + 7200, 15),
                                                     (-2 * day, 15), (-3 * 3600, 15), (-50 * 60, 10)]
            var kept = events.filter { $0.text != LowTreatment.eventText }
            kept += samples.map { LoggedEvent(date: .now.addingTimeInterval($0.0), kind: .meal, amount: $0.1,
                                              text: LowTreatment.eventText) }
            events = kept.sorted { $0.date < $1.date }
            EventStore.save(events)
        }
        guard let email = env["LLU_EMAIL"], !email.isEmpty,
              let password = env["LLU_PASSWORD"], !password.isEmpty,
              !(isSignedIn && CredentialStore.credentials?.email == email) else { return }
        _ = await signIn(email: email, password: password)
    }
    #endif

    func signOut() {
        stopPolling()
        CredentialStore.credentials = nil
        CredentialStore.session = nil
        clearPersonData()
        PersonData.removeAll()
        Diagnostics.clear()
        AppGroup.defaults.removeObject(forKey: AppGroup.Keys.patientId)
        Following.people = []
        followed = []
        ConnectionHealth.reset()
        connectionProblem = nil
        isSignedIn = false
        isOffline = false
        errorMessage = nil
        WidgetCenter.shared.reloadAllTimelines()
    }

    // MARK: Following

    /// Everyone the account follows (from the last fetch); the picker shows with two or more.
    @Published private(set) var followed: [FollowedPerson] = Following.people
    var followedId: String? { Following.chosenId }

    /// Shows another followed person. The last person's history, logged
    /// events and goals are kept aside and come back on switching back.
    func follow(_ id: String) async {
        guard id != Following.chosenId, followed.contains(where: { $0.id == id }) else { return }
        stopPolling()
        // A fetch already under way would merge the last person's readings back in.
        while isLoading { try? await Task.sleep(for: .milliseconds(200)) }
        if let previous = Following.chosenId {
            PersonData.stash(previous)
        } else {
            clearPersonData()
        }
        // Tied to the last person's alerts and notifications: not carried over.
        LowTreatment.clear()
        treatment = nil
        SensorReminder.cancelAll()
        RepeatLow.cancel()
        HighHold.clear()
        HealthSync.reset()
        Task { await MealReminder.sync() }

        PersonData.restore(id)
        Following.chosenId = id
        // What was kept shows at once; fresh readings follow.
        snapshot = ReadingCache.load()
        history = HistoryStore.load()
        events = EventStore.load()
        goalDays = RangeGoal.load()
        await A1cReminder.sync()
        WidgetCenter.shared.reloadAllTimelines()
        await refresh(force: true)
        startPolling()
    }

    /// Everything on the watch that belongs to the person followed.
    private func clearPersonData() {
        ReadingCache.clear()
        HistoryStore.clear()
        EventStore.clear()
        HealthSync.reset()
        RangeGoal.clear()
        A1cPlan.clear()
        Fingersticks.clear()
        AlertLog.clear()
        Task { await A1cReminder.sync() }
        LowTreatment.clear()
        treatment = nil
        SensorReminder.clear()
        SensorLog.clear()
        RepeatLow.cancel()
        HighHold.clear()
        Task { await MealReminder.sync() }
        goalDays = [:]
        events = []
        snapshot = nil
        history = []
    }
}
