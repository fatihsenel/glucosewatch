import Foundation
import UserNotifications

/// Every glucose alert sent, and what was done with it, for the weekly review.
struct AlertRecord: Codable, Equatable, Sendable {
    enum Response: String, Codable, Sendable { case snoozed, treated }

    let date: Date
    let alert: String
    let mgdl: Double
    /// The limit it was judged against (low or high).
    let limit: Double
    var response: Response?

    var kind: GlucoseAlert? { GlucoseAlert(rawValue: alert) }
}

enum AlertLog {
    static let key = "alerts.log"
    static let keepDays = 28.0

    static func load(_ defaults: UserDefaults = AppGroup.defaults) -> [AlertRecord] {
        #if DEBUG
        if let demo { return demo }
        #endif
        guard let data = defaults.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([AlertRecord].self, from: data)) ?? []
    }

    static func save(_ records: [AlertRecord], now: Date = .now, defaults: UserDefaults = AppGroup.defaults) {
        let cutoff = now.addingTimeInterval(-keepDays * 86_400)
        defaults.set(try? JSONEncoder().encode(records.filter { $0.date >= cutoff }), forKey: key)
    }

    static func record(_ alert: GlucoseAlert, mgdl: Double, limit: Double, now: Date = .now,
                       defaults: UserDefaults = AppGroup.defaults) {
        save(load(defaults) + [AlertRecord(date: now, alert: alert.rawValue, mgdl: mgdl, limit: limit)],
             now: now, defaults: defaults)
    }

    /// Marks the latest alert of this kind (within the last 2 hours) with what was done.
    static func respond(_ response: AlertRecord.Response, to alert: GlucoseAlert?, now: Date = .now,
                        defaults: UserDefaults = AppGroup.defaults) {
        var records = load(defaults)
        // No kind: a treatment, which answers the latest low-side alert.
        guard let i = records.lastIndex(where: { record in
            let matches = alert.map { record.alert == $0.rawValue } ?? (record.kind?.allowedInQuietHours == true)
            return matches && now.timeIntervalSince(record.date) < 2 * 3600
        }) else { return }
        records[i].response = response
        save(records, now: now, defaults: defaults)
    }

    static func clear(_ defaults: UserDefaults = AppGroup.defaults) { defaults.removeObject(forKey: key) }

    #if DEBUG
    /// ALERTS_DEMO=1: a noisy week: many high alerts in the evening, mostly snoozed,
    /// and predicted lows that mostly didn't happen.
    static var demo: [AlertRecord]? {
        guard ProcessInfo.processInfo.environment["ALERTS_DEMO"] == "1" else { return nil }
        let today = Calendar.current.startOfDay(for: .now)
        var records: [AlertRecord] = []
        for day in 0..<7 {
            let base = today.addingTimeInterval(Double(-day) * 86_400)
            records.append(AlertRecord(date: base.addingTimeInterval(21 * 3600), alert: "high", mgdl: 192, limit: 180,
                                       response: day % 3 == 0 ? nil : .snoozed))
            records.append(AlertRecord(date: base.addingTimeInterval(22.5 * 3600), alert: "high", mgdl: 188, limit: 180,
                                       response: .snoozed))
            if day % 2 == 0 {
                records.append(AlertRecord(date: base.addingTimeInterval(15 * 3600), alert: "predictedLow", mgdl: 92, limit: 70))
            }
            if day == 3 {
                records.append(AlertRecord(date: base.addingTimeInterval(3 * 3600), alert: "low", mgdl: 64, limit: 70,
                                           response: .treated))
            }
        }
        return records.filter { $0.date <= .now }
    }
    #endif
}

/// The last week of alerts: how many, which kind, what was done with them,
/// and suggestions where they look like noise.
struct AlertReview: Equatable {
    struct Count: Equatable {
        let alert: GlucoseAlert
        let sent: Int
        let snoozed: Int
    }

    let days: Int
    let total: Int
    let counts: [Count]
    /// Predicted lows sent, and how many of those reached the low limit.
    let predictedLows: Int
    let predictedLowsReached: Int
    /// The 3-hour block of the day with the most non-low alerts, and its share.
    let busiest: (start: Int, share: Double)?
    let suggestions: [String]
    /// Alerts per day, oldest first, ending today: low-side and the rest.
    let daily: [(date: Date, lows: Int, others: Int)]
    /// Alerts in each 3-hour block of the day (8 blocks from midnight).
    let blocks: [Int]
    /// Low-side alerts during likely pressure lows: left out of everything above.
    let pressureAlerts: Int

    static func == (a: AlertReview, b: AlertReview) -> Bool {
        a.total == b.total && a.counts == b.counts && a.predictedLows == b.predictedLows
            && a.predictedLowsReached == b.predictedLowsReached && a.suggestions == b.suggestions
            && a.busiest?.start == b.busiest?.start && a.pressureAlerts == b.pressureAlerts
    }

    /// Minutes after a predicted low to look for it actually happening.
    static let reachWindow = 45.0

    /// nil with no alerts in the period.
    init?(records: [AlertRecord], readings: [GlucoseReading], high: Double, unit: GlucoseUnit,
          quietHours: Bool, events: [LoggedEvent] = [], isNight: (Date) -> Bool = PressureLow.isNight,
          now: Date = .now, days: Int = 7, calendar: Calendar = .current) {
        let since = now.addingTimeInterval(-Double(days) * 86_400)
        let all = records.filter { $0.date >= since && $0.date <= now && $0.kind != nil }
        guard !all.isEmpty else { return nil }
        // Low alerts during a likely pressure low are counted apart: they were
        // right to fire, but they're not lows to plan around.
        let lowLimits = Set(all.filter { $0.kind == .low || $0.kind == .urgentLow }.map(\.limit))
        let nearby = readings.filter { $0.date >= since.addingTimeInterval(-3600) }
        let pressure = lowLimits.flatMap { PressureLow.episodes(nearby, low: $0, events: events, isNight: isNight) }
        let week = all.filter { r in !(r.kind?.allowedInQuietHours == true && pressure.contains { $0.contains(r.date) }) }
        pressureAlerts = all.count - week.count
        self.days = days
        total = week.count
        counts = GlucoseAlert.allCases.compactMap { alert in
            let these = week.filter { $0.kind == alert }
            guard !these.isEmpty else { return nil }
            return Count(alert: alert, sent: these.count, snoozed: these.filter { $0.response == .snoozed }.count)
        }
        .sorted { $0.sent > $1.sent }

        let predicted = week.filter { $0.kind == .predictedLow }
        predictedLows = predicted.count
        predictedLowsReached = predicted.filter { r in
            readings.contains { $0.date > r.date && $0.date.timeIntervalSince(r.date) <= Self.reachWindow * 60 && $0.mgdl < r.limit }
        }.count

        let today = calendar.startOfDay(for: now)
        daily = (0..<days).reversed().map { back in
            let day = calendar.date(byAdding: .day, value: -back, to: today)!
            let these = week.filter { calendar.isDate($0.date, inSameDayAs: day) }
            let lows = these.filter { $0.kind?.allowedInQuietHours == true }.count
            return (day, lows, these.count - lows)
        }
        let byBlock = Dictionary(grouping: week) { calendar.component(.hour, from: $0.date) / 3 }
        blocks = (0..<8).map { byBlock[$0]?.count ?? 0 }

        let notLows = week.filter { !($0.kind?.allowedInQuietHours ?? true) }
        let notLowBlocks = Dictionary(grouping: notLows) { calendar.component(.hour, from: $0.date) / 3 }
        if notLows.count >= 5, let top = notLowBlocks.max(by: { $0.value.count < $1.value.count }) {
            busiest = (top.key * 3, Double(top.value.count) / Double(notLows.count))
        } else {
            busiest = nil
        }

        var tips: [String] = []
        let perDay = Double(days)
        if let highs = counts.first(where: { $0.alert == .high }), Double(highs.sent) / perDay >= 1.5,
           Double(highs.snoozed) / Double(highs.sent) >= 0.5 {
            let raised = high + 20
            let fewer = week.filter { $0.kind == .high && $0.mgdl < raised }.count
            tips.append(L("You snoozed \(highs.snoozed) of \(highs.sent) high alerts.")
                        + (fewer > 0 ? (fewer == highs.sent ? L(" A high limit of \(unit.format(raised)) would have skipped all of them.")
                                       : L(" A high limit of \(unit.format(raised)) would have skipped about \(fewer) of them.")) : ""))
        }
        if predictedLows >= 4, Double(predictedLowsReached) / Double(predictedLows) <= 0.4 {
            tips.append(L("\(predictedLows - predictedLowsReached) of \(predictedLows) Low soon alerts didn't reach low. Still worth keeping if they help you act early."))
        }
        if let rising = counts.first(where: { $0.alert == .risingFast }), rising.sent >= 5,
           Double(rising.snoozed) / Double(rising.sent) >= 0.5 {
            tips.append(L("Rising fast went off \(rising.sent) times, mostly snoozed. You can turn off Rises too."))
        }
        if let busiest, busiest.share >= 0.5, !quietHours {
            let end = (busiest.start + 3) % 24
            let lead = busiest.share >= 0.95 ? L("All") : busiest.share >= 0.65 ? L("Most") : L("Half")
            tips.append(L("\(lead) of the non-low alerts came between \(busiest.start):00 and \(end):00. Quiet hours there would hold them; lows still come through."))
        }
        if pressureAlerts > 0 {
            tips.append(plural(pressureAlerts, "1 low alert came during a fast night drop that went straight back up,",
                               "\(pressureAlerts) low alerts came during a fast night drop that went straight back up,")
                        + L(" likely from lying on the sensor. Left out of the counts above. Sleeping off the sensor's arm can help."))
        }
        suggestions = tips
    }

    /// The weekly notification: a count, and the first suggestion if there is one.
    var text: (title: String, body: String) {
        let title = L("Alerts this week: \(total)")
        let mix = counts.prefix(3).map { "\($0.sent) \($0.alert.shortName)" }.joined(separator: " · ")
        return (title, suggestions.first ?? mix)
    }

    static let sentKey = "alertReview.sentWeek"

    /// Posts alongside the weekly report, once a week, only when there were alerts.
    static func postIfDue(now: Date = .now) async {
        let calendar = Calendar.current
        guard UserSettings.weeklyEnabled, UserSettings.alertsEnabled,
              calendar.component(.weekday, from: now) == UserSettings.weeklyDay,
              calendar.component(.hour, from: now) >= UserSettings.summaryHour else { return }
        let week = calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: now)
        let weekKey = "\(week.yearForWeekOfYear ?? 0)-W\(week.weekOfYear ?? 0)"
        guard AppGroup.defaults.string(forKey: sentKey) != weekKey, let snapshot = ReadingCache.load(),
              let review = AlertReview(records: AlertLog.load(), readings: HistoryStore.load(), high: snapshot.targetHigh,
                                       unit: AppGroup.unit, quietHours: UserSettings.quietHoursEnabled,
                                       events: EventStore.load(), now: now)
        else { return }
        let content = UNMutableNotificationContent()
        (content.title, content.body) = review.text
        content.threadIdentifier = "summary"
        content.interruptionLevel = .passive
        try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "alert-review", content: content, trigger: nil))
        AppGroup.defaults.set(weekKey, forKey: sentKey)
    }
}

extension GlucoseAlert {
    /// Short plural-friendly name for counts: "5 high", "2 low soon".
    var shortName: String {
        switch self {
        case .urgentLow: return L("urgent low")
        case .low: return L("low")
        case .predictedLow: return L("low soon")
        case .high: return L("high")
        case .predictedHigh: return L("high soon")
        case .fallingFast: return L("falling fast")
        case .risingFast: return L("rising fast")
        }
    }

    /// Sentence-case label for lists: "Low soon".
    var listName: String { shortName.prefix(1).uppercased(with: .current) + shortName.dropFirst() }
}
