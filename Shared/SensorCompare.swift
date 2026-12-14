import Foundation

/// The new sensor next to the last one, over the same number of days from
/// each one's start. A sensor that reads noticeably higher or lower than the
/// last one shows up here in the first days, when it's worth a fingerstick.
struct SensorComparison: Equatable {
    struct Side: Equatable {
        let start: Date
        let inRange: Double
        let mean: Double
        let lows: Int
    }

    let current: Side
    let previous: Side
    /// How far into each sensor both sides cover.
    let span: TimeInterval

    /// Show on the Stats page for this long after a new sensor starts.
    static let showFor: TimeInterval = 5 * 86_400
    /// A difference in average worth pointing out (mg/dL).
    static let notableMean = 15.0

    var meanDifference: Double { current.mean - previous.mean }
    var days: Double { span / 86_400 }

    /// nil until there are two sensors with a day of readings to compare.
    static func compare(_ log: [SensorRecord], slots: [GlucoseReading], low: Double, high: Double,
                        now: Date = .now) -> SensorComparison? {
        let sorted = log.sorted { $0.activated < $1.activated }
        guard sorted.count >= 2 else { return nil }
        let cur = sorted[sorted.count - 1], prev = sorted[sorted.count - 2]
        guard now < cur.expires, now > cur.activated else { return nil }
        let prevEnd = min(cur.activated, prev.expires)
        let span = min(now.timeIntervalSince(cur.activated), prevEnd.timeIntervalSince(prev.activated))
        guard span > 0,
              let a = side(prev.activated, span: span, slots: slots, low: low, high: high),
              let b = side(cur.activated, span: span, slots: slots, low: low, high: high) else { return nil }
        return SensorComparison(current: b, previous: a, span: span)
    }

    private static func side(_ start: Date, span: TimeInterval, slots: [GlucoseReading],
                             low: Double, high: Double) -> Side? {
        let end = start.addingTimeInterval(span)
        let inside = slots.filter { $0.date >= start && $0.date < end }
        guard inside.count >= SensorRange.minimumSlots else { return nil }
        let n = Double(inside.count)
        let inRange = Double(inside.filter { $0.mgdl >= low && $0.mgdl <= high }.count) / n
        let mean = inside.map(\.mgdl).reduce(0, +) / n
        return Side(start: start, inRange: inRange, mean: mean,
                    lows: GlucoseStats.lowEpisodes(inside, low: low).count)
    }

    #if DEBUG
    /// SENSOR_DEMO=1: a last sensor from 13 days ago and a new one 2½ days in.
    static var demoLog: [SensorRecord]? {
        guard ProcessInfo.processInfo.environment["SENSOR_DEMO"] == "1" else { return nil }
        let now = Date.now
        return [
            SensorRecord(serial: "DEMO1", activated: now.addingTimeInterval(-13 * 86_400), lifetimeDays: 15,
                         lastSeen: now.addingTimeInterval(-2.5 * 86_400)),
            SensorRecord(serial: "DEMO2", activated: now.addingTimeInterval(-2.5 * 86_400), lifetimeDays: 15,
                         lastSeen: now),
        ]
    }

    /// 15-minute slots for the demo: the last sensor reads about 18 lower.
    static var demoSlots: [GlucoseReading]? {
        guard let log = demoLog else { return nil }
        let now = Date.now
        return stride(from: log[0].activated.timeIntervalSince1970, to: now.timeIntervalSince1970, by: 900).map { t in
            let h = t / 3600
            let shift = t < log[1].activated.timeIntervalSince1970 ? -18.0 : 0
            return GlucoseReading(mgdl: 135 + 50 * sin(h / 1.7) + 15 * sin(h * 1.3) + shift, trend: .unknown,
                                  date: Date(timeIntervalSince1970: t))
        }
    }
    #endif

    /// The sensor log, or the demo one in debug builds.
    static var log: [SensorRecord] {
        #if DEBUG
        if let demo = demoLog { return demo }
        #endif
        return SensorLog.load()
    }
}
