import Foundation
import UserNotifications

/// Multi-day summary: the weekly notification and the 14-day report page.
/// Stats run on 15-minute slots (see `GlucoseStats.bucketed`).
struct PeriodReport {
    let start: Date
    let end: Date
    let days: Int
    let stats: GlucoseStats
    /// Calendar days in the period with any data.
    let daysWithData: Int
    /// Share of the period's 15-minute slots that have a reading.
    let coverage: Double
    let lowEpisodes: Int
    let carbsPerDay: Double?
    let insulinPerDay: Double?

    /// At least 12 hours of data, so a report isn't built from a handful of points.
    static let minimumSlots = 48

    init?(days: Int, end: Date, readings: [GlucoseReading], low: Double, high: Double, events: [LoggedEvent]) {
        let start = end.addingTimeInterval(-Double(days) * 86_400)
        let slots = GlucoseStats.bucketed(readings.filter { $0.date > start && $0.date <= end })
        guard slots.count >= Self.minimumSlots,
              let stats = GlucoseStats(slots, low: low, high: high) else { return nil }
        self.start = start
        self.end = end
        self.days = days
        self.stats = stats
        let calendar = Calendar.current
        daysWithData = Set(slots.map { calendar.startOfDay(for: $0.date) }).count
        coverage = min(1, Double(slots.count) / Double(days * 96))
        lowEpisodes = GlucoseStats.lowEpisodes(slots, low: low).count
        let inPeriod = events.filter { $0.date > start && $0.date <= end }
        let carbs = inPeriod.filter { $0.kind == .meal }.compactMap(\.amount).reduce(0, +)
        let insulin = inPeriod.filter { $0.kind == .insulin }.compactMap(\.amount).reduce(0, +)
        let loggedDays = Double(max(daysWithData, 1))
        carbsPerDay = carbs > 0 ? carbs / loggedDays : nil
        insulinPerDay = insulin > 0 ? insulin / loggedDays : nil
    }

    var inRangePercent: Int { Int((stats.share(.inRange) * 100).rounded()) }

    /// Plain-text version for sharing (Messages, Mail).
    func shareText(unit: GlucoseUnit, name: String) -> String {
        func pct(_ band: RangeBand) -> String { L("\(Int((stats.share(band) * 100).rounded()))%") }
        let range = "\(start.formatted(date: .abbreviated, time: .omitted)) – \(end.formatted(date: .abbreviated, time: .omitted))"
        var lines = [
            L("Glucose report") + (name.isEmpty ? "" : " · \(name)"),
            L("\(range) (\(days) days, data on \(daysWithData), \(Int((coverage * 100).rounded()))% coverage)"),
            "",
            L("Time in range: \(pct(.inRange))"),
            L("Very high \(pct(.veryHigh)) · High \(pct(.high)) · Low \(pct(.low)) · Very low \(pct(.veryLow))"),
            L("Average: \(unit.format(stats.mean)) \(unit.label)"),
            LF("GMI: %.1f%%", stats.gmi),
            LF("Variability (CV): %.0f%%", stats.cv),
            L("Low episodes: \(lowEpisodes)"),
        ]
        if let carbsPerDay { lines.append(L("Carbs logged: \(Int(carbsPerDay.rounded())) g/day")) }
        if let insulinPerDay { lines.append(LF("Insulin logged: %.1f U/day", insulinPerDay)) }
        lines.append("")
        lines.append(L("From LibreLinkUp follower data (15-min slots). Not a medical device."))
        return lines.joined(separator: "\n")
    }
}

enum WeeklyReport {
    private static let sentKey = "weekly.lastWeek"
    static let userInfoKey = "weeklyReport"
    /// The notification was tapped; the dashboard opens the recap.
    static let pendingKey = "weekly.openPending"

    static func text(_ r: PeriodReport, previous: PeriodReport?, unit: GlucoseUnit, a1c: Double? = nil,
                     best: WeekRecap.Day? = nil, streak: Int = 0) -> (title: String, body: String) {
        var title = L("This week · \(r.inRangePercent)% in range")
        if let previous {
            let change = r.inRangePercent - previous.inRangePercent
            if change != 0 { title += " (\(change > 0 ? "+" : "−")\(abs(change)))" }
        }
        var parts = [
            L("Avg \(unit.format(r.stats.mean)) \(unit.label)"),
            a1c.map { String(format: "A1c ~%.1f%%", $0) } ?? LF("GMI %.1f%%", r.stats.gmi),
            r.lowEpisodes == 0 ? L("no lows") : plural(r.lowEpisodes, "1 low", "\(r.lowEpisodes) lows"),
        ]
        if let best { parts.append(L("best \(best.date.formatted(.dateTime.weekday(.wide))) \(best.percent)%")) }
        if streak >= 2 { parts.append(L("\(streak)-day streak")) }
        if r.daysWithData < r.days { parts.append(L("data on \(r.daysWithData) of \(r.days) days")) }
        return (title, parts.joined(separator: " · "))
    }

    /// Posts the weekly report on the chosen weekday, on the first refresh after
    /// the summary hour, once per week.
    static func postIfDue(now: Date = .now) async {
        let calendar = Calendar.current
        guard UserSettings.weeklyEnabled,
              calendar.component(.weekday, from: now) == UserSettings.weeklyDay,
              calendar.component(.hour, from: now) >= UserSettings.summaryHour else { return }
        let week = calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: now)
        let weekKey = "\(week.yearForWeekOfYear ?? 0)-W\(week.weekOfYear ?? 0)"
        guard AppGroup.defaults.string(forKey: sentKey) != weekKey,
              let snapshot = ReadingCache.load() else { return }
        let readings = HistoryStore.load()
        let events = EventStore.load()
        guard let report = PeriodReport(days: 7, end: now, readings: readings,
                                        low: snapshot.targetLow, high: snapshot.targetHigh, events: events) else { return }
        let previous = PeriodReport(days: 7, end: now.addingTimeInterval(-7 * 86_400), readings: readings,
                                    low: snapshot.targetLow, high: snapshot.targetHigh, events: events)

        let (title, body) = text(report, previous: previous, unit: AppGroup.unit, a1c: A1cSummary.current(now: now)?.percent,
                                 best: WeekRecap(readings, low: snapshot.targetLow, high: snapshot.targetHigh, now: now)?.best,
                                 streak: RangeGoal.streak(RangeGoal.load(), goal: UserSettings.rangeGoal, today: now))
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.threadIdentifier = "summary"
        content.userInfo = [userInfoKey: true]
        let request = UNNotificationRequest(identifier: "weekly-report", content: content, trigger: nil)
        do {
            try await UNUserNotificationCenter.current().add(request)
            AppGroup.defaults.set(weekKey, forKey: sentKey)
        } catch {}
    }
}

/// This period against the one before it, for "better or worse?".
struct PeriodComparison {
    let current: PeriodReport
    let previous: PeriodReport

    /// nil when either period lacks data (see `PeriodReport`).
    init?(days: Int, end: Date, readings: [GlucoseReading], low: Double, high: Double, events: [LoggedEvent]) {
        guard let current = PeriodReport(days: days, end: end, readings: readings, low: low, high: high, events: events),
              let previous = PeriodReport(days: days, end: end.addingTimeInterval(-Double(days) * 86_400),
                                          readings: readings, low: low, high: high, events: events)
        else { return nil }
        self.current = current
        self.previous = previous
    }

    struct Change: Identifiable {
        enum Direction { case better, worse, same }
        let title: String
        let now: String
        let before: String
        let direction: Direction
        var id: String { title }
    }

    /// Time in range, below range, average, CV and low episodes, each marked
    /// better / worse / about the same. Small differences count as the same.
    func changes(unit: GlucoseUnit) -> [Change] {
        let (a, b) = (current.stats, previous.stats)
        func direction(_ now: Double, _ before: Double, higherIsBetter: Bool, margin: Double) -> Change.Direction {
            if abs(now - before) < margin { return .same }
            return (now > before) == higherIsBetter ? .better : .worse
        }
        let below = { (s: GlucoseStats) in (s.share(.low) + s.share(.veryLow)) * 100 }
        let inRange = { (s: GlucoseStats) in s.share(.inRange) * 100 }
        // Lows per week, so a short previous period compares fairly.
        let lowRate = { (r: PeriodReport) in Double(r.lowEpisodes) / Double(max(r.daysWithData, 1)) * 7 }
        return [
            Change(title: L("In range"), now: L("\(Int(inRange(a).rounded()))%"), before: L("\(Int(inRange(b).rounded()))%"),
                   direction: direction(inRange(a), inRange(b), higherIsBetter: true, margin: 3)),
            Change(title: L("Below range"), now: L("\(Int(below(a).rounded()))%"), before: L("\(Int(below(b).rounded()))%"),
                   direction: direction(below(a), below(b), higherIsBetter: false, margin: 1)),
            Change(title: L("Average"), now: unit.format(a.mean), before: unit.format(b.mean),
                   direction: direction(a.mean, b.mean, higherIsBetter: false, margin: 5)),
            Change(title: L("Variability (CV)"), now: L("\(Int(a.cv.rounded()))%"), before: L("\(Int(b.cv.rounded()))%"),
                   direction: direction(a.cv, b.cv, higherIsBetter: false, margin: 2)),
            Change(title: L("Lows per week"), now: String(format: "%.1f", locale: .current, lowRate(current)),
                   before: String(format: "%.1f", locale: .current, lowRate(previous)),
                   direction: direction(lowRate(current), lowRate(previous), higherIsBetter: false, margin: 0.5)),
        ]
    }

    /// One line for notifications and the PDF.
    func summary(unit: GlucoseUnit) -> String {
        let c = changes(unit: unit)
        let better = c.filter { $0.direction == .better }.map { $0.title.lowercasedStart }
        let worse = c.filter { $0.direction == .worse }.map { $0.title.lowercasedStart }
        switch (better.isEmpty, worse.isEmpty) {
        case (true, true): return L("About the same as the previous \(current.days) days.")
        case (false, true): return L("Better than the previous \(current.days) days: \(better.joined(separator: ", ")).")
        case (true, false): return L("Worse than the previous \(current.days) days: \(worse.joined(separator: ", ")).")
        case (false, false):
            return L("Better: \(better.joined(separator: ", ")). Worse: \(worse.joined(separator: ", ")).")
        }
    }
}
