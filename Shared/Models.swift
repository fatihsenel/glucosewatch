import Foundation

/// LibreLinkUp `TrendArrow`: 1 = falling fast … 5 = rising fast.
enum Trend: Int, Codable, Sendable {
    case unknown = 0
    case fallingFast = 1
    case falling = 2
    case stable = 3
    case rising = 4
    case risingFast = 5

    var arrow: String {
        switch self {
        case .fallingFast: return "↓"
        case .falling: return "↘"
        case .stable: return "→"
        case .rising: return "↗"
        case .risingFast: return "↑"
        case .unknown: return "?"
        }
    }

    var symbolName: String {
        switch self {
        case .fallingFast: return "arrow.down"
        case .falling: return "arrow.down.right"
        case .stable: return "arrow.right"
        case .rising: return "arrow.up.right"
        case .risingFast: return "arrow.up"
        case .unknown: return "questionmark"
        }
    }
}

struct GlucoseReading: Codable, Hashable, Sendable {
    var mgdl: Double
    var trend: Trend
    var date: Date
    var isHigh: Bool = false
    var isLow: Bool = false
}

struct GlucoseSnapshot: Codable, Sendable {
    var current: GlucoseReading
    /// ~12 h of 5-minute readings, oldest first.
    var history: [GlucoseReading]
    var targetLow: Double
    var targetHigh: Double
    var patientName: String
    var fetchedAt: Date
    /// The range set on the LibreLinkUp account; `targetLow/High` may be a
    /// custom range from Settings instead.
    var accountTargetLow: Double?
    var accountTargetHigh: Double?
    var sensor: SensorInfo?

    /// A reading older than this is treated as stale in the UI.
    static let staleAfter: TimeInterval = 15 * 60

    func isStale(at now: Date = .now) -> Bool {
        now.timeIntervalSince(current.date) > Self.staleAfter
    }
}

enum GlucoseUnit: String, CaseIterable, Codable, Sendable {
    case mgdl, mmol

    var label: String { self == .mgdl ? "mg/dL" : "mmol/L" }

    func format(_ mgdl: Double) -> String {
        switch self {
        case .mgdl: return String(Int(mgdl.rounded()))
        case .mmol: return String(format: "%.1f", locale: .current, mgdl / 18.0182)
        }
    }

    func convert(_ mgdl: Double) -> Double {
        self == .mgdl ? mgdl : mgdl / 18.0182
    }
}

enum GlucoseRange {
    case low, inRange, high

    init(_ mgdl: Double, low: Double, high: Double) {
        if mgdl < low { self = .low } else if mgdl > high { self = .high } else { self = .inRange }
    }
}

struct SensorInfo: Codable, Hashable, Sendable {
    var serial: String?
    var activated: Date
    var warmupMinutes: Int = 60
    var lifetimeDays: Int = 14

    var warmupEnds: Date { activated.addingTimeInterval(Double(warmupMinutes) * 60) }
    var expires: Date { activated.addingTimeInterval(Double(lifetimeDays) * 86_400) }

    enum Status: Equatable {
        case warmingUp(remaining: TimeInterval)
        case active(remaining: TimeInterval)
        case expired
    }

    func status(at now: Date = .now) -> Status {
        if now < warmupEnds { return .warmingUp(remaining: warmupEnds.timeIntervalSince(now)) }
        if now >= expires { return .expired }
        return .active(remaining: expires.timeIntervalSince(now))
    }

    /// "13d 4h", "5h 12m", "23m".
    static func format(_ interval: TimeInterval) -> String {
        let minutes = Int(interval / 60)
        let days = minutes / 1440, hours = (minutes % 1440) / 60, mins = minutes % 60
        if days > 0 { return L("\(days)d \(hours)h") }
        if hours > 0 { return L("\(hours)h \(mins)m") }
        return L("\(max(mins, 1))m")
    }
}

/// Said aloud by the shortcuts and VoiceOver.
extension Trend {
    var spoken: String {
        switch self {
        case .fallingFast: return L("falling fast")
        case .falling: return L("falling")
        case .stable: return L("steady")
        case .rising: return L("rising")
        case .risingFast: return L("rising fast")
        case .unknown: return L("trend unknown")
        }
    }
}

/// The sentence the "Get Glucose" shortcut says.
enum SpokenReading {
    /// `name`: whose reading, said first when given.
    static func sentence(name: String?, reading: GlucoseReading, low: Double, high: Double,
                         unit: GlucoseUnit = AppGroup.unit, now: Date = .now) -> String {
        let value = "\(unit.format(reading.mgdl)) \(unit == .mgdl ? L("milligrams per deciliter") : L("millimoles"))"
        let minutes = Int(now.timeIntervalSince(reading.date) / 60)
        let age = minutes < 1 ? L("just now") : minutes == 1 ? L("1 minute ago") : L("\(minutes) minutes ago")
        let who = name.map { "\($0): " } ?? ""
        if now.timeIntervalSince(reading.date) > GlucoseSnapshot.staleAfter {
            return L("\(who)No recent reading. The last one was \(value), \(age).")
        }
        let range = GlucoseRange(reading.mgdl, low: low, high: high)
        let state = range == .inRange ? "" : range == .high ? L(" That's high.") : L(" That's low.")
        return "\(who)\(value), \(reading.trend.spoken), \(age).\(state)"
    }
}

/// Spoken summaries for "How was my night?" and "How's my day going?".
enum SpokenSummary {
    /// Under this many hours of readings since midnight there's no day summary.
    static let minimumDayHours = 1.0

    static func night(_ report: NightReport?, sleep: Bool, unit: GlucoseUnit = AppGroup.unit) -> String {
        guard let r = report else { return L("There aren't enough readings from last night.") }
        let time = { (d: Date) in d.formatted(date: .omitted, time: .shortened) }
        let opening = sleep ? L("While you slept") : L("Last night")
        var parts = [L("\(opening), you were in range \(Int((r.inRange * 100).rounded())) percent of the time.")]
        if r.lowEpisodes.isEmpty {
            parts.append(L("No lows. Lowest \(unit.format(r.lowest.mgdl)) at \(time(r.lowest.date))."))
        } else {
            let n = r.lowEpisodes.count
            parts.append(plural(n, "One low", "\(n) lows") + L(", lowest \(unit.format(r.lowest.mgdl)) at \(time(r.lowest.date))."))
        }
        if r.highHours >= 0.5 { parts.append(LF("%.1f hours high.", r.highHours)) }
        parts.append(L("Average \(unit.format(r.average))."))
        return parts.joined(separator: " ")
    }

    static func day(_ readings: [GlucoseReading], low: Double, high: Double, unit: GlucoseUnit = AppGroup.unit,
                    now: Date = .now, calendar: Calendar = .current) -> String {
        let midnight = calendar.startOfDay(for: now)
        let today = readings.filter { $0.date >= midnight && $0.date <= now }.sorted { $0.date < $1.date }
        let slots = GlucoseStats.bucketed(today)
        let hours = Double(slots.count) / 4
        guard hours >= minimumDayHours, let stats = GlucoseStats(slots, low: low, high: high),
              let lowest = today.min(by: { $0.mgdl < $1.mgdl }),
              let highest = today.max(by: { $0.mgdl < $1.mgdl }) else {
            return L("There aren't enough readings today yet.")
        }
        let time = { (d: Date) in d.formatted(date: .omitted, time: .shortened) }
        let span = hours < 1.5 ? L("the last hour") : L("\(Int(hours.rounded())) hours")
        var parts = [L("So far today, you've been in range \(Int((stats.share(.inRange) * 100).rounded())) percent of \(span).")]
        let lows = GlucoseStats.lowEpisodes(today, low: low).count
        parts.append(lows == 0 ? L("No lows.") : plural(lows, "One low", "\(lows) lows") + L(", lowest \(unit.format(lowest.mgdl)) at \(time(lowest.date))."))
        if highest.mgdl > high { parts.append(L("Highest \(unit.format(highest.mgdl)) at \(time(highest.date)).")) }
        parts.append(L("Average \(unit.format(stats.mean))."))
        return parts.joined(separator: " ")
    }
}
