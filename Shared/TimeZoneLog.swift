import Foundation

/// The time zones the watch has been in, so the hourly charts put each reading
/// at the local time where it was taken: breakfast stays at 8 after a flight.
enum TimeZoneLog {
    struct Change: Equatable { let since: Date; let zone: TimeZone }

    private static let key = "timeZone.log"
    /// Changes older than this no longer matter to any chart.
    static let keepDays = 120.0
    nonisolated(unsafe) private static var cached: [Change]?

    /// Notes the current zone when it differs from the last one seen.
    static func record(now: Date = .now, zone: TimeZone = .current) {
        var log = load()
        guard log.last?.zone.identifier != zone.identifier else { return }
        // The first entry covers everything before it.
        log.append(Change(since: log.isEmpty ? .distantPast : now, zone: zone))
        let cutoff = now.addingTimeInterval(-keepDays * 86_400)
        while log.count > 1, log[1].since < cutoff { log.removeFirst() }
        if !log.isEmpty, log[0].since > .distantPast { log[0] = Change(since: .distantPast, zone: log[0].zone) }
        AppGroup.defaults.set(log.map { [String($0.since.timeIntervalSince1970), $0.zone.identifier] }, forKey: key)
        cached = log
    }

    static var changes: [Change] {
        #if DEBUG
        if let demo = demo() { return demo }
        #endif
        if let cached { return cached }
        cached = load()
        return cached ?? []
    }

    private static func load() -> [Change] {
        let rows = AppGroup.defaults.array(forKey: key) as? [[String]] ?? []
        return rows.compactMap { row in
            guard row.count == 2, let t = Double(row[0]), let zone = TimeZone(identifier: row[1]) else { return nil }
            return Change(since: Date(timeIntervalSince1970: t), zone: zone)
        }
    }

    /// The zone at `date`, from `log`; nil when there has never been a change.
    static func zone(at date: Date, in log: [Change]) -> TimeZone? {
        guard log.count > 1 else { return nil }
        return log.last { $0.since <= date }?.zone ?? log.first?.zone
    }

    /// Distinct zones the readings in `interval` came from (1 when no travel).
    static func zoneCount(in interval: DateInterval, log: [Change] = changes) -> Int {
        guard log.count > 1 else { return 1 }
        let inside = log.enumerated().filter { i, c in
            let end = i + 1 < log.count ? log[i + 1].since : .distantFuture
            return c.since < interval.end && end > interval.start
        }
        return Set(inside.map(\.element.zone.identifier)).count
    }

    static func reset() {
        AppGroup.defaults.removeObject(forKey: key)
        cached = nil
    }

    #if DEBUG
    /// TZ_DEMO=America/New_York@3 (debug builds): in that zone until 3 days ago.
    private static func demo(now: Date = .now) -> [Change]? {
        guard let value = ProcessInfo.processInfo.environment["TZ_DEMO"] else { return nil }
        let parts = value.split(separator: "@")
        guard parts.count == 2, let zone = TimeZone(identifier: String(parts[0])), let days = Double(parts[1]) else { return nil }
        return [Change(since: .distantPast, zone: zone),
                Change(since: now.addingTimeInterval(-days * 86_400), zone: .current)]
    }
    #endif
}

extension Calendar {
    /// Hour and minute of `date` on the clock where it happened. Only the
    /// device's own calendar follows the zone log; one with a set zone (tests)
    /// is used as it is.
    func localClock(_ date: Date, log: [TimeZoneLog.Change]? = nil) -> (hour: Int, minute: Int) {
        var calendar = self
        if timeZone == .current || log != nil,
           let zone = TimeZoneLog.zone(at: date, in: log ?? TimeZoneLog.changes) {
            calendar.timeZone = zone
        }
        let c = calendar.dateComponents([.hour, .minute], from: date)
        return (c.hour ?? 0, c.minute ?? 0)
    }
}
