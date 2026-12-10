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
        case .mmol: return String(format: "%.1f", mgdl / 18.0182)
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
        if days > 0 { return "\(days)d \(hours)h" }
        if hours > 0 { return "\(hours)h \(mins)m" }
        return "\(max(mins, 1))m"
    }
}
