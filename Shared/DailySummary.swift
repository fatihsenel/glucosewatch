import Foundation
import UserNotifications

/// Once a day, at the hour set in Settings, sums up the day in one notification.
/// It goes out on the first refresh after that hour (background refresh runs
/// about every 15 minutes), so it can arrive a little late.
enum DailySummary {
    private static let sentKey = "summary.lastDay"

    struct Report {
        let inRange: Double
        let average: Double
        let lowEpisodes: [Date]
        let highHours: Double
        let events: [LoggedEvent]
    }

    static func report(for day: Date, readings: [GlucoseReading], low: Double, high: Double,
                       events: [LoggedEvent]) -> Report? {
        let calendar = Calendar.current
        let today = readings.filter { calendar.isDate($0.date, inSameDayAs: day) }.sorted { $0.date < $1.date }
        guard today.count >= 8 else { return nil }
        let values = today.map(\.mgdl)
        let inRange = Double(values.filter { $0 >= low && $0 <= high }.count) / Double(values.count)

        let episodes = GlucoseStats.lowEpisodes(today, low: low)

        // Time above range, by the gap to the next reading (capped at 15 min).
        var highSeconds = 0.0
        for (i, r) in today.enumerated() where r.mgdl > high {
            let next = i + 1 < today.count ? today[i + 1].date : r.date.addingTimeInterval(60)
            highSeconds += min(next.timeIntervalSince(r.date), 15 * 60)
        }

        return Report(
            inRange: inRange,
            average: values.reduce(0, +) / Double(values.count),
            lowEpisodes: episodes,
            highHours: highSeconds / 3600,
            events: events.filter { calendar.isDate($0.date, inSameDayAs: day) }
        )
    }

    static func text(_ r: Report, unit: GlucoseUnit) -> (title: String, body: String) {
        let title = L("Today · \(Int((r.inRange * 100).rounded()))% in range")
        var parts = [L("Avg \(unit.format(r.average)) \(unit.label)")]
        if r.lowEpisodes.isEmpty {
            parts.append(L("no lows"))
        } else {
            let times = r.lowEpisodes.prefix(3).map { $0.formatted(date: .omitted, time: .shortened) }
            parts.append(plural(r.lowEpisodes.count, "1 low", "\(r.lowEpisodes.count) lows") + " (\(times.joined(separator: ", ")))")
        }
        if r.highHours >= 0.25 {
            parts.append(LF("%.1f h high", r.highHours))
        }
        let carbs = r.events.filter { $0.kind == .meal }.compactMap(\.amount).reduce(0, +)
        let insulin = r.events.filter { $0.kind == .insulin }.compactMap(\.amount).reduce(0, +)
        if carbs > 0 { parts.append(L("\(Int(carbs)) g carbs")) }
        if insulin > 0 { parts.append(insulin.rounded() == insulin ? LF("%.0f U insulin", insulin) : LF("%.1f U insulin", insulin)) }
        return (title, parts.joined(separator: " · "))
    }

    /// Posts today's summary if it's past the summary hour and not sent yet.
    static func postIfDue(now: Date = .now) async {
        guard UserSettings.summaryEnabled,
              Calendar.current.component(.hour, from: now) >= UserSettings.summaryHour else { return }
        let dayKey = now.formatted(.iso8601.year().month().day())
        guard AppGroup.defaults.string(forKey: sentKey) != dayKey,
              let snapshot = ReadingCache.load(),
              let report = report(for: now, readings: HistoryStore.load(),
                                  low: snapshot.targetLow, high: snapshot.targetHigh,
                                  events: EventStore.load()) else { return }

        let (title, body) = text(report, unit: AppGroup.unit)
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.threadIdentifier = "summary"
        let request = UNNotificationRequest(identifier: "daily-summary", content: content, trigger: nil)
        do {
            try await UNUserNotificationCenter.current().add(request)
            AppGroup.defaults.set(dayKey, forKey: sentKey)
        } catch {}
    }
}
