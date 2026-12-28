import Foundation

/// The sensors this watch has seen, for the sensor history strip. Kept from
/// the first time each sensor shows up; nothing from before this existed.
struct SensorRecord: Codable, Equatable, Sendable {
    var serial: String?
    var activated: Date
    var lifetimeDays: Int
    /// Last time a refresh still reported this sensor.
    var lastSeen: Date
    /// Which arm, when the user said. Missing in logs from before 1.1.
    var site: SensorSite? = nil

    var expires: Date { activated.addingTimeInterval(Double(lifetimeDays) * 86_400) }
}

enum SensorLog {
    static let key = "sensor.log"
    static let keep = 12

    static func load(_ defaults: UserDefaults = AppGroup.defaults) -> [SensorRecord] {
        guard let data = defaults.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([SensorRecord].self, from: data)) ?? []
    }

    /// Notes the sensor on each refresh. Writes only when something changed
    /// (a new sensor, or the last-seen time moved by 30 minutes or more).
    static func record(_ sensor: SensorInfo, now: Date = .now, defaults: UserDefaults = AppGroup.defaults) {
        let log = load(defaults)
        let merged = merge(log, sensor, now: now)
        guard merged != log else { return }
        if let data = try? JSONEncoder().encode(merged) { defaults.set(data, forKey: key) }
    }

    /// Notes (or clears) the arm for the sensor that started at `activated`.
    static func setSite(_ site: SensorSite?, activated: Date, defaults: UserDefaults = AppGroup.defaults) {
        let log = load(defaults)
        let changed = withSite(site, activated: activated, in: log)
        guard changed != log, let data = try? JSONEncoder().encode(changed) else { return }
        defaults.set(data, forKey: key)
    }

    static func withSite(_ site: SensorSite?, activated: Date, in log: [SensorRecord]) -> [SensorRecord] {
        log.map { r in
            guard abs(r.activated.timeIntervalSince(activated)) < 60 else { return r }
            var r = r
            r.site = site
            return r
        }
    }

    static func clear(_ defaults: UserDefaults = AppGroup.defaults) { defaults.removeObject(forKey: key) }

    static func merge(_ log: [SensorRecord], _ sensor: SensorInfo, now: Date) -> [SensorRecord] {
        var log = log
        // Same sensor: same serial, or (without one) the same activation time.
        let serial = sensor.serial.flatMap { $0.isEmpty ? nil : $0 }
        if let i = log.firstIndex(where: { r in
            if let serial, let other = r.serial, !other.isEmpty { return serial == other }
            return abs(r.activated.timeIntervalSince(sensor.activated)) < 60
        }) {
            if now.timeIntervalSince(log[i].lastSeen) >= 30 * 60 { log[i].lastSeen = now }
            if abs(log[i].activated.timeIntervalSince(sensor.activated)) >= 60 { log[i].activated = sensor.activated }
            log[i].lifetimeDays = sensor.lifetimeDays
            log[i].serial = sensor.serial ?? log[i].serial
        } else {
            log.append(SensorRecord(serial: sensor.serial, activated: sensor.activated,
                                    lifetimeDays: sensor.lifetimeDays, lastSeen: now))
        }
        log.sort { $0.activated < $1.activated }
        return Array(log.suffix(keep))
    }

    struct Bar: Equatable, Identifiable {
        var id: Date { start }
        let serial: String?
        let start: Date
        /// When it stopped (or `now` for the current sensor).
        let end: Date
        /// When it was due to end.
        let plannedEnd: Date
        let isCurrent: Bool
        /// Stretches of an hour or more with no readings.
        let gaps: [DateInterval]
        var site: SensorSite? = nil

        var endedEarly: Bool { !isCurrent && end < plannedEnd.addingTimeInterval(-3600) }
        var days: Double { end.timeIntervalSince(start) / 86_400 }
    }

    static let gapMinimum: TimeInterval = 3600

    /// One bar per sensor, oldest first. A sensor ends when the next one
    /// starts or when it expires, whichever is first; the last one is current
    /// until it expires.
    static func bars(_ log: [SensorRecord], readings: [GlucoseReading], now: Date = .now) -> [Bar] {
        let sorted = log.sorted { $0.activated < $1.activated }
        let times = readings.map(\.date).sorted()
        return sorted.enumerated().map { i, r in
            let next = i + 1 < sorted.count ? sorted[i + 1].activated : nil
            let isCurrent = next == nil && now < r.expires
            let end: Date
            if let next { end = min(next, r.expires) }
            else { end = isCurrent ? now : min(r.expires, max(r.lastSeen, r.activated)) }
            return Bar(serial: r.serial, start: r.activated, end: max(end, r.activated), plannedEnd: r.expires,
                       isCurrent: isCurrent, gaps: gaps(times, from: r.activated, to: end),
                       site: r.site)
        }
    }

    /// Gaps between readings inside the span. Only where readings exist on
    /// both sides: before the stored history begins there's nothing to judge.
    static func gaps(_ sortedTimes: [Date], from start: Date, to end: Date) -> [DateInterval] {
        let inside = sortedTimes.filter { $0 >= start && $0 <= end }
        guard inside.count >= 2 else { return [] }
        var result: [DateInterval] = []
        for (a, b) in zip(inside, inside.dropFirst()) where b.timeIntervalSince(a) >= gapMinimum {
            result.append(DateInterval(start: a, end: b))
        }
        return result
    }
}
