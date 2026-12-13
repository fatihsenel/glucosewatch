import Foundation

/// Main sleeps read from Apple Health, so "last night" can follow when you
/// actually slept instead of fixed night hours. Off unless turned on in Settings.
enum SleepLog {
    private static let key = "sleep.log"
    /// Asleep samples closer than this belong to the same sleep.
    static let joinGap: TimeInterval = 60 * 60
    /// Shorter sleeps are naps, not a night.
    static let minimumLength: TimeInterval = 3 * 3600
    /// How long sleeps are kept (night badges look back this far).
    static let keepDays = 120.0

    /// Saved sleeps, oldest first; empty when the setting is off.
    static var sleeps: [DateInterval] {
        #if DEBUG
        if let demo = demo() { return demo }
        #endif
        guard UserSettings.healthSleep else { return [] }
        let pairs = AppGroup.defaults.array(forKey: key) as? [[Double]] ?? []
        return pairs.compactMap { p in
            guard p.count == 2, p[1] > p[0] else { return nil }
            return DateInterval(start: Date(timeIntervalSince1970: p[0]), end: Date(timeIntervalSince1970: p[1]))
        }
    }

    /// Joins asleep samples into sleeps and drops naps.
    static func merge(_ samples: [DateInterval]) -> [DateInterval] {
        var joined: [DateInterval] = []
        for s in samples.sorted(by: { $0.start < $1.start }) {
            if let last = joined.last, s.start.timeIntervalSince(last.end) <= joinGap {
                joined[joined.count - 1] = DateInterval(start: last.start, end: max(last.end, s.end))
            } else {
                joined.append(s)
            }
        }
        return joined.filter { $0.duration >= minimumLength }
    }

    /// Replaces the saved sleeps inside `window` with `fresh`, keeping older ones.
    static func store(_ fresh: [DateInterval], window: DateInterval, now: Date = .now) {
        let cutoff = now.addingTimeInterval(-keepDays * 86_400)
        let pairs = AppGroup.defaults.array(forKey: key) as? [[Double]] ?? []
        let kept = pairs.compactMap { p -> DateInterval? in
            guard p.count == 2, p[1] > p[0] else { return nil }
            return DateInterval(start: Date(timeIntervalSince1970: p[0]), end: Date(timeIntervalSince1970: p[1]))
        }.filter { $0.end < window.start && $0.end > cutoff }
        let all = (kept + fresh).sorted { $0.start < $1.start }
        AppGroup.defaults.set(all.map { [$0.start.timeIntervalSince1970, $0.end.timeIntervalSince1970] }, forKey: key)
    }

    /// The sleep that stands for a fixed night: the one overlapping it most,
    /// covering at least half of the shorter of the two, and already over.
    static func match(_ night: DateInterval, in sleeps: [DateInterval], now: Date) -> DateInterval? {
        sleeps
            .filter { $0.end <= now }
            .map { ($0, $0.intersection(with: night)?.duration ?? 0) }
            .filter { $0.1 >= 0.5 * min($0.0.duration, night.duration) }
            .max { $0.1 < $1.1 }?.0
    }

    static func reset() { AppGroup.defaults.removeObject(forKey: key) }

    #if DEBUG
    /// SLEEP_DEMO=23:40-06:50 (debug builds): last night's sleep, for screenshots.
    private static func demo(now: Date = .now) -> [DateInterval]? {
        guard let value = ProcessInfo.processInfo.environment["SLEEP_DEMO"] else { return nil }
        let parts = value.split(separator: "-").map { $0.split(separator: ":").compactMap { Int($0) } }
        let cal = Calendar.current
        guard parts.count == 2, parts[0].count == 2, parts[1].count == 2,
              var end = cal.date(bySettingHour: parts[1][0], minute: parts[1][1], second: 0, of: now) else { return nil }
        if end > now { end = cal.date(byAdding: .day, value: -1, to: end) ?? end }
        guard var start = cal.date(bySettingHour: parts[0][0], minute: parts[0][1], second: 0, of: end) else { return nil }
        if start >= end { start = cal.date(byAdding: .day, value: -1, to: start) ?? start }
        return [DateInterval(start: start, end: end)]
    }
    #endif
}
