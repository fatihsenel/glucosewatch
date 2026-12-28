import Foundation
import UserNotifications

/// How the last night went: time in range, lowest value, lows and stability.
/// The night is the quiet hours when they're on, otherwise 23:00–07:00; with
/// sleep from Health on, the sleep that matches it instead.
struct NightReport: Equatable, Sendable {
    let start: Date
    let end: Date
    let inRange: Double
    let average: Double
    let lowest: GlucoseReading
    let highest: GlucoseReading
    let lowEpisodes: [Date]
    let highHours: Double
    /// Coefficient of variation, percent.
    let cv: Double
    /// Share of the night's 15-minute slots that have a reading.
    let coverage: Double
    /// 15-minute averages, for the card's chart.
    let slots: [GlucoseReading]
    /// Lows that looked like lying on the sensor: not in `lowEpisodes`, the
    /// stats or the lowest value.
    var pressureLows: [PressureLow.Episode] = []

    enum Stability: String {
        case steady, moderate, variable
        /// "Steady", for the badge.
        var name: String {
            switch self {
            case .steady: return L("Steady")
            case .moderate: return L("Moderate")
            case .variable: return L("Variable")
            }
        }
        /// "steady", inside a line of text.
        var inLine: String {
            switch self {
            case .steady: return L("steady")
            case .moderate: return L("moderate")
            case .variable: return L("variable")
            }
        }
    }

    var stability: Stability { cv <= 20 ? .steady : cv <= 36 ? .moderate : .variable }
}

enum NightSummary {
    static let defaultStart = 23
    static let defaultEnd = 7
    /// Below this share of 15-minute slots with data, there's no report.
    static let minimumCoverage = 0.5
    /// The morning notification goes out at most this long after the night ends.
    static let sendWithin: TimeInterval = 6 * 3600
    private static let sentKey = "nightSummary.lastNight"

    static var hours: (start: Int, end: Int) {
        if UserSettings.quietHoursEnabled, UserSettings.quietStart != UserSettings.quietEnd {
            return (UserSettings.quietStart, UserSettings.quietEnd)
        }
        return (defaultStart, defaultEnd)
    }

    /// The last night that has ended by `now`: the matching sleep from
    /// `sleeps` when there is one, otherwise the fixed hours.
    static func lastNight(before now: Date, start: Int, end: Int,
                          calendar: Calendar = .current, sleeps: [DateInterval] = []) -> DateInterval? {
        guard let fixed = fixedNight(before: now, start: start, end: end, calendar: calendar) else { return nil }
        return SleepLog.match(fixed, in: sleeps, now: now) ?? fixed
    }

    /// Last night for the app: the night hours, or the sleep from Health.
    static func lastNight(before now: Date = .now) -> DateInterval? {
        let (start, end) = hours
        return lastNight(before: now, start: start, end: end, sleeps: SleepLog.sleeps)
    }

    /// True when the night came from Health rather than the fixed hours.
    static func isSleep(_ night: DateInterval) -> Bool { SleepLog.sleeps.contains(night) }

    private static func fixedNight(before now: Date, start: Int, end: Int,
                                   calendar: Calendar) -> DateInterval? {
        guard start != end,
              var endDate = calendar.date(bySettingHour: end, minute: 0, second: 0, of: now) else { return nil }
        if endDate > now {
            guard let previous = calendar.date(byAdding: .day, value: -1, to: endDate) else { return nil }
            endDate = previous
        }
        let length = (end - start + 24) % 24
        guard let startDate = calendar.date(byAdding: .hour, value: -length, to: endDate) else { return nil }
        return DateInterval(start: startDate, end: endDate)
    }

    static func report(_ readings: [GlucoseReading], night: DateInterval,
                       low: Double, high: Double, events: [LoggedEvent] = EventStore.load()) -> NightReport? {
        let all = readings.filter { $0.date >= night.start && $0.date < night.end }.sorted { $0.date < $1.date }
        // The bounce can come after the night ends, so look a little past it.
        let around = readings.filter { $0.date >= night.start.addingTimeInterval(-PressureLow.baselineFrom)
            && $0.date < night.end.addingTimeInterval(PressureLow.bounceWithin) }
        let pressure = PressureLow.episodes(around, low: low, events: events, isNight: { night.contains($0) })
        let raw = PressureLow.removing(pressure, from: all)
        let slots = GlucoseStats.bucketed(raw)
        let expected = night.duration / (15 * 60)
        guard expected > 0, Double(slots.count) / expected >= minimumCoverage,
              let stats = GlucoseStats(slots, low: low, high: high),
              let lowest = raw.min(by: { $0.mgdl < $1.mgdl }),
              let highest = raw.max(by: { $0.mgdl < $1.mgdl }) else { return nil }
        return NightReport(
            start: night.start, end: night.end,
            inRange: stats.share(.inRange),
            average: stats.mean,
            lowest: lowest, highest: highest,
            lowEpisodes: GlucoseStats.lowEpisodes(raw, low: low),
            highHours: Double(slots.filter { $0.mgdl > high }.count) * 0.25,
            cv: stats.cv,
            coverage: min(1, Double(slots.count) / expected),
            slots: slots,
            pressureLows: pressure
        )
    }

    static func text(_ r: NightReport, unit: GlucoseUnit) -> (title: String, body: String) {
        let title = (isSleep(.init(start: r.start, end: r.end)) ? L("Your sleep") : L("Last night"))
            + L(" · \(Int((r.inRange * 100).rounded()))% in range")
        let time = { (d: Date) in d.formatted(date: .omitted, time: .shortened) }
        var parts = [L("Avg \(unit.format(r.average)) \(unit.label)")]
        if r.lowEpisodes.isEmpty {
            parts.append(L("no lows"))
            parts.append(L("lowest \(unit.format(r.lowest.mgdl)) at \(time(r.lowest.date))"))
        } else {
            let n = r.lowEpisodes.count
            parts.append(plural(n, "1 low", "\(n) lows") + L(", lowest \(unit.format(r.lowest.mgdl)) at \(time(r.lowest.date))"))
        }
        if !r.pressureLows.isEmpty {
            let n = r.pressureLows.count
            parts.append(plural(n, "1 likely pressure low", "\(n) likely pressure lows"))
        }
        if r.highHours >= 0.5 { parts.append(LF("%.1f h high", r.highHours)) }
        parts.append(r.stability.inLine)
        return (title, parts.joined(separator: " · "))
    }

    /// Posts last night's summary once, in the hours after the night ends.
    static func postIfDue(now: Date = .now) async {
        guard UserSettings.nightSummaryEnabled else { return }
        guard let night = lastNight(before: now),
              now.timeIntervalSince(night.end) < sendWithin else { return }
        let nightKey = night.end.formatted(.iso8601.year().month().day())
        guard AppGroup.defaults.string(forKey: sentKey) != nightKey,
              let snapshot = ReadingCache.load(),
              let report = report(HistoryStore.load(), night: night,
                                  low: snapshot.targetLow, high: snapshot.targetHigh) else { return }

        let (title, body) = text(report, unit: AppGroup.unit)
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.threadIdentifier = "summary"
        let request = UNNotificationRequest(identifier: "night-summary", content: content, trigger: nil)
        do {
            try await UNUserNotificationCenter.current().add(request)
            AppGroup.defaults.set(nightKey, forKey: sentKey)
            Diagnostics.log(.info, L("Night summary sent"))
        } catch {}
    }
}
