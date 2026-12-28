import AppIntents
import WidgetKit
import WatchKit

// Siri and the Shortcuts app. Everything here works from the cached reading
// and the shared stores, so it behaves the same whether or not the app is open.

extension IntentDialog {
    /// Nothing stored to answer from: not signed in, or signed in and still
    /// waiting for the sensor's first reading.
    static var noSnapshot: IntentDialog {
        IntentDialog(stringLiteral: CredentialStore.credentials == nil
            ? L("Open Glucose on your watch and sign in first.") : L("No data yet"))
    }
}

/// "What's my glucose?", for whoever is on the watch or, with a person picked
/// in Shortcuts, for anyone the account follows.
struct GlucoseNowIntent: AppIntent {
    static let title: LocalizedStringResource = "Get Glucose"
    static let description = IntentDescription("Says the latest glucose reading and its trend, yours or a person you follow.")

    @Parameter(title: "Person", description: "Someone you follow. Leave empty for the person shown in the app.")
    var person: PersonEntity?

    static var parameterSummary: some ParameterSummary {
        Summary("Get glucose for \(\.$person)")
    }

    func perform() async throws -> some IntentResult & ReturnsValue<Double> & ProvidesDialog {
        var snapshot = ReadingCache.load()
        // A reading over a few minutes old: try for a fresh one, but don't keep Siri waiting.
        // The same call brings everyone else's latest reading.
        if let s = snapshot, Date.now.timeIntervalSince(s.fetchedAt) > 120,
           let fresh = try? await GlucoseService.refreshCache(timeout: 6) {
            snapshot = fresh
            WidgetCenter.shared.reloadAllTimelines()
        }
        guard let snapshot else {
            return .result(value: 0, dialog: .noSnapshot)
        }
        if let person, person.id != Following.chosenId {
            guard let followed = Following.people.first(where: { $0.id == person.id }) else {
                return .result(value: 0, dialog: IntentDialog(stringLiteral: L("\(person.name) isn't followed on this account anymore.")))
            }
            guard let reading = followed.reading else {
                return .result(value: 0, dialog: IntentDialog(stringLiteral: L("No reading for \(followed.name) yet.")))
            }
            return .result(value: reading.mgdl, dialog: IntentDialog(stringLiteral: SpokenReading.sentence(
                name: followed.name, reading: reading, low: followed.low ?? 70, high: followed.high ?? 180)))
        }
        // With more than one person followed, say whose reading it is.
        let name = Following.people.count > 1 ? snapshot.patientName : nil
        return .result(value: snapshot.current.mgdl, dialog: IntentDialog(stringLiteral: SpokenReading.sentence(
            name: name, reading: snapshot.current, low: snapshot.targetLow, high: snapshot.targetHigh)))
    }
}

/// Someone the account follows, for the shortcut's Person choice.
struct PersonEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Person"
    static let defaultQuery = PersonQuery()

    let id: String
    let name: String

    init(_ person: FollowedPerson) {
        id = person.id
        name = person.name
    }

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

struct PersonQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [PersonEntity] {
        Following.people.filter { identifiers.contains($0.id) }.map(PersonEntity.init)
    }

    func suggestedEntities() async throws -> [PersonEntity] {
        Following.people.map(PersonEntity.init)
    }
}

/// Starts the 15/15 flow: logs fast carbs and schedules the recheck.
struct TreatLowIntent: AppIntent {
    static let title: LocalizedStringResource = "Treat Low"
    static let description = IntentDescription("Logs your fast carbs and reminds you to recheck. Works from the Action button too.")

    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard ReadingCache.load() != nil else {
            return .result(dialog: .noSnapshot)
        }
        if let active = LowTreatment.active {
            let left = max(1, Int(active.recheckAt.timeIntervalSinceNow / 60))
            return .result(dialog: IntentDialog(stringLiteral: L("You're already treating a low. Recheck in \(left) minutes.")))
        }
        let event = await LowTreatment.start(carbs: UserSettings.treatmentCarbs)
        // The open app shows the countdown and saves to Health; otherwise save here.
        let shown = await MainActor.run { () -> Bool in
            guard let store = NotificationDelegate.shared.store else { return false }
            store.treatmentLoggedElsewhere(event)
            return true
        }
        if !shown { await HealthSync.save(event) }
        // Felt on the wrist: run from the Action button there's often no screen to read.
        await MainActor.run { WKInterfaceDevice.current().play(.success) }
        return .result(dialog: IntentDialog(stringLiteral:
            L("Logged \(Int(UserSettings.treatmentCarbs)) grams. I'll remind you to recheck in \(UserSettings.recheckMinutes) minutes.")))
    }
}

/// Logs a meal's carbs.
struct LogCarbsIntent: AppIntent {
    static let title: LocalizedStringResource = "Log Carbs"
    static let description = IntentDescription("Adds a meal with its carbs to the glucose chart.")

    @Parameter(title: "Grams", inclusiveRange: (1, 300))
    var grams: Int

    static var parameterSummary: some ParameterSummary { Summary("Log \(\.$grams) g of carbs") }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let event = LoggedEvent(date: .now, kind: .meal, amount: Double(grams))
        let logged = await MainActor.run { () -> Bool in
            guard let store = NotificationDelegate.shared.store else { return false }
            store.log(event)
            return true
        }
        if !logged {
            var events = EventStore.load()
            events.append(event)
            EventStore.save(events)
            await HealthSync.save(event)
        }
        WidgetCenter.shared.reloadAllTimelines()
        return .result(dialog: IntentDialog(stringLiteral: L("Logged \(grams) grams of carbs.")))
    }
}

/// "How was my night?": time in range, lows and average for last night, or
/// for the sleep recorded in Health when that's turned on.
struct NightSummaryIntent: AppIntent {
    static let title: LocalizedStringResource = "How Was My Night"
    static let description = IntentDescription("Says how last night went: time in range, lows and the average.")

    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let snapshot = ReadingCache.load() else {
            return .result(dialog: .noSnapshot)
        }
        guard let night = NightSummary.lastNight() else {
            return .result(dialog: "There aren't enough readings from last night.")
        }
        let report = NightSummary.report(HistoryStore.load(), night: night,
                                         low: snapshot.targetLow, high: snapshot.targetHigh)
        return .result(dialog: IntentDialog(stringLiteral: SpokenSummary.night(report, sleep: NightSummary.isSleep(night))))
    }
}

/// "How's my day going?": today since midnight.
struct DaySummaryIntent: AppIntent {
    static let title: LocalizedStringResource = "How's My Day"
    static let description = IntentDescription("Says how today is going so far: time in range, lows, the highest reading and the average.")

    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let snapshot = ReadingCache.load() else {
            return .result(dialog: .noSnapshot)
        }
        return .result(dialog: IntentDialog(stringLiteral: SpokenSummary.day(
            HistoryStore.load(), low: snapshot.targetLow, high: snapshot.targetHigh)))
    }
}

/// "Can I drive?": the reading, where it's heading, and a plain answer.
struct DriveCheckIntent: AppIntent {
    static let title: LocalizedStringResource = "Drive Check"
    static let description = IntentDescription("Says whether your glucose looks OK for driving, from the latest reading and its trend.")

    func perform() async throws -> some IntentResult & ProvidesDialog {
        var snapshot = ReadingCache.load()
        if let s = snapshot, Date.now.timeIntervalSince(s.fetchedAt) > 120,
           let fresh = try? await GlucoseService.refreshCache(timeout: 6) {
            snapshot = fresh
            WidgetCenter.shared.reloadAllTimelines()
        }
        guard let snapshot else {
            return .result(dialog: .noSnapshot)
        }
        let check = DriveCheck.check(current: snapshot.current, recent: HistoryStore.load(),
                                     risk: LowRisk.at(snapshot.current.date), unit: AppGroup.unit)
        return .result(dialog: IntentDialog(stringLiteral: check.spoken))
    }
}

struct BedtimeCheckIntent: AppIntent {
    static let title: LocalizedStringResource = "Bedtime Check"
    static let description = IntentDescription("Says how likely a low looks tonight, from your glucose now, insulin, exercise and recent nights.")

    func perform() async throws -> some IntentResult & ProvidesDialog {
        var snapshot = ReadingCache.load()
        if let s = snapshot, Date.now.timeIntervalSince(s.fetchedAt) > 120,
           let fresh = try? await GlucoseService.refreshCache(timeout: 6) {
            snapshot = fresh
            WidgetCenter.shared.reloadAllTimelines()
        }
        guard let snapshot else {
            return .result(dialog: .noSnapshot)
        }
        let check = BedtimeCheck.current(snapshot, readings: HistoryStore.load(), events: EventStore.load())
        return .result(dialog: IntentDialog(stringLiteral: check.spoken))
    }
}

/// Logs a lab HbA1c result, so the estimate lines up with it.
struct LogA1cIntent: AppIntent {
    static let title: LocalizedStringResource = "Log A1c"
    static let description = IntentDescription("Adds a lab HbA1c result. The estimated A1c is matched to it.")

    @Parameter(title: "Percent", inclusiveRange: (4, 14))
    var percent: Double

    @Parameter(title: "Date", description: "When the blood was taken. Leave empty for today.")
    var date: Date?

    static var parameterSummary: some ParameterSummary { Summary("Log A1c of \(\.$percent)% taken \(\.$date)") }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let day = min(date ?? .now, .now)
        let slots = HistoryStore.slots(days: A1cEstimate.days)
        let lab = A1cPlan.addLab(percent: (percent * 10).rounded() / 10, date: day, slots: slots)
        await MainActor.run { A1cSource.changed() }
        await A1cReminder.sync()
        return .result(dialog: IntentDialog(stringLiteral: LogA1cIntent.reply(lab)))
    }

    static func reply(_ lab: A1cLab) -> String {
        let logged = LF("Logged A1c %.1f%%.", lab.percent)
        guard let offset = lab.offset else {
            return logged + L(" There isn't enough glucose data before it to match the estimate yet.")
        }
        if abs(offset) < 0.05 { return logged + L(" It matches the estimate from your glucose.") }
        return logged + LF(" It's %.1f points %@ than your glucose suggests, so the estimate now allows for that.",
                               abs(offset), offset > 0 ? L("higher") : L("lower"))
    }
}

struct GlucoseShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: GlucoseNowIntent(), phrases: [
            "What's my glucose in \(.applicationName)",
            "Check my \(.applicationName)",
            "\(.applicationName) reading",
        ], shortTitle: "Glucose", systemImageName: "drop.fill")
        AppShortcut(intent: TreatLowIntent(), phrases: [
            "Treat low in \(.applicationName)",
            "I treated a low in \(.applicationName)",
        ], shortTitle: "Treat Low", systemImageName: "cross.case.fill")
        AppShortcut(intent: LogCarbsIntent(), phrases: [
            "Log carbs in \(.applicationName)",
        ], shortTitle: "Log Carbs", systemImageName: "fork.knife")
        AppShortcut(intent: NightSummaryIntent(), phrases: [
            "How was my night in \(.applicationName)",
            "\(.applicationName) last night",
        ], shortTitle: "Last Night", systemImageName: "moon.stars.fill")
        AppShortcut(intent: DaySummaryIntent(), phrases: [
            "How's my day in \(.applicationName)",
            "\(.applicationName) today",
        ], shortTitle: "Today", systemImageName: "sun.max.fill")
        AppShortcut(intent: DriveCheckIntent(), phrases: [
            "Can I drive in \(.applicationName)",
            "Drive check in \(.applicationName)",
        ], shortTitle: "Drive Check", systemImageName: "car.fill")
        AppShortcut(intent: BedtimeCheckIntent(), phrases: [
            "Bedtime check in \(.applicationName)",
            "Will I go low tonight in \(.applicationName)",
        ], shortTitle: "Bedtime Check", systemImageName: "moon.zzz.fill")
        AppShortcut(intent: LogA1cIntent(), phrases: [
            "Log my A1c in \(.applicationName)",
            "Add A1c result in \(.applicationName)",
        ], shortTitle: "Log A1c", systemImageName: "drop.circle.fill")
    }
}

/// Tells the system when the Smart Stack moments change (watchOS 26+).
enum RelevanceUpdate {
    static func refresh(_ snapshot: GlucoseSnapshot?) {
        guard #available(watchOS 26.0, *) else { return }
        let windows = RelevantMoments.windows(
            snapshot: snapshot, recent: HistoryStore.load(), events: EventStore.load(),
            treatment: LowTreatment.active,
            exercise: snapshot.map { LowRisk.at($0.current.date).sensitive } ?? false,
            closeWatchUntil: CloseWatchState.endsAt, sensor: snapshot?.sensor)
        if RelevantMoments.changed(windows) {
            WidgetCenter.shared.invalidateRelevance(ofKind: "GlucoseMoment")
        }
    }
}

// MARK: - Focus filter

/// Added to a Focus in the Focus settings: holds high and rising alerts while
/// that Focus is on. When the Focus ends the system runs it again without a
/// value, which turns the hold off.
struct GlucoseFocusFilter: SetFocusFilterIntent {
    static let title: LocalizedStringResource = "Glucose Alerts"
    static let description = IntentDescription("Hold high and rising alerts while this Focus is on. Lows, low soon, fast falls and no-data alerts always come through.")

    @Parameter(title: "Hold high alerts")
    var holdHighs: Bool?

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: holdHighs == true ? "Holding high alerts" : "All alerts on",
                              subtitle: "Lows always alert")
    }

    func perform() async throws -> some IntentResult {
        FocusHold.set(holdHighs == true)
        return .result()
    }
}
