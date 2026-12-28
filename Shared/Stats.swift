import Foundation

/// The five bands of the international consensus on time in range.
/// Low/high follow the user's target; the urgent bands are fixed at 54 and 250 mg/dL.
enum RangeBand: CaseIterable {
    case veryLow, low, inRange, high, veryHigh

    static let veryLowLimit = 54.0
    static let veryHighLimit = 250.0

    init(_ mgdl: Double, low: Double, high: Double) {
        switch mgdl {
        case ..<Self.veryLowLimit: self = .veryLow
        case ..<low: self = .low
        case ...high: self = .inRange
        case ...Self.veryHighLimit: self = .high
        default: self = .veryHigh
        }
    }

    var name: String {
        switch self {
        case .veryLow: return L("Very low")
        case .low: return L("Low")
        case .inRange: return L("In range")
        case .high: return L("High")
        case .veryHigh: return L("Very high")
        }
    }
}

struct GlucoseStats {
    let count: Int
    let mean: Double
    let cv: Double
    let gmi: Double
    let shares: [RangeBand: Double]
    let days: Double

    init?(_ readings: [GlucoseReading], low: Double, high: Double) {
        guard readings.count >= 2 else { return nil }
        let values = readings.map(\.mgdl)
        let n = Double(values.count)
        count = values.count
        let m = values.reduce(0, +) / n
        let variance = values.reduce(0) { $0 + ($1 - m) * ($1 - m) } / (n - 1)
        mean = m
        cv = m > 0 ? variance.squareRoot() / m * 100 : 0
        // Glucose Management Indicator (Bergenstal et al. 2018).
        gmi = 3.31 + 0.02392 * m
        var counts: [RangeBand: Int] = [:]
        for v in values { counts[RangeBand(v, low: low, high: high), default: 0] += 1 }
        shares = counts.mapValues { Double($0) / n }
        days = (readings.last!.date.timeIntervalSince(readings.first!.date)) / 86_400
    }

    func share(_ band: RangeBand) -> Double { shares[band] ?? 0 }

    /// History mixes 15-minute points (LibreLinkUp graph) with 1–2-minute points
    /// (while the app was open). Averaging into 15-minute slots stops the
    /// densely polled stretches from counting more than the rest.
    static func bucketed(_ readings: [GlucoseReading], slot: TimeInterval = 15 * 60) -> [GlucoseReading] {
        var groups: [Int: [GlucoseReading]] = [:]
        for r in readings { groups[Int(r.date.timeIntervalSince1970 / slot), default: []].append(r) }
        return groups.map { key, rs in
            let mean = rs.map(\.mgdl).reduce(0, +) / Double(rs.count)
            return GlucoseReading(mgdl: mean, trend: rs.last!.trend,
                                  date: Date(timeIntervalSince1970: Double(key) * slot))
        }
        .sorted { $0.date < $1.date }
    }

    /// Start times of low episodes; a new one starts after 15+ minutes back above `low`.
    static func lowEpisodes(_ readings: [GlucoseReading], low: Double) -> [Date] {
        var episodes: [Date] = []
        var lastLow: Date?
        for r in readings.sorted(by: { $0.date < $1.date }) where r.mgdl < low {
            if lastLow.map({ r.date.timeIntervalSince($0) > 15 * 60 }) ?? true { episodes.append(r.date) }
            lastLow = r.date
        }
        return episodes
    }
}

/// Close watch end time, shared with the complications for the countdown.
enum CloseWatchState {
    private static let key = "closeWatch.endsAt"

    /// nil when off or already over.
    static var endsAt: Date? {
        get { (AppGroup.defaults.object(forKey: key) as? Date).flatMap { $0 > .now ? $0 : nil } }
        set { AppGroup.defaults.set(newValue, forKey: key) }
    }
}
