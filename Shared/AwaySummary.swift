import Foundation

/// What happened while the app wasn't open: shown when you come back after a
/// few hours, so someone following another person sees the gist at once.
struct AwaySummary: Equatable {
    let from: Date
    let to: Date
    let inRange: Double
    let mean: Double
    /// How many separate lows, and the lowest one.
    let lows: Int
    let lowest: GlucoseReading?
    /// The highest reading, when it went above the high limit.
    let highest: GlucoseReading?
    /// Low treatments logged in the time away.
    let treated: Int

    /// Only after this long away.
    static let minimumAway: TimeInterval = 3 * 3600
    /// Up to this far back: longer gaps are covered by the morning card and Stats.
    static let maximumAway: TimeInterval = 18 * 3600
    static let lastSeenKey = "away.lastSeen"
    static let enabledKey = "away.enabled"

    var hours: Double { to.timeIntervalSince(from) / 3600 }

    /// nil when the gap is too short, or there's less than an hour of readings in it.
    init?(readings: [GlucoseReading], events: [LoggedEvent], lastSeen: Date?, now: Date,
          low: Double, high: Double) {
        guard let lastSeen, now.timeIntervalSince(lastSeen) >= Self.minimumAway else { return nil }
        let from = max(lastSeen, now.addingTimeInterval(-Self.maximumAway))
        let inside = readings.filter { $0.date > from && $0.date <= now }.sorted { $0.date < $1.date }
        let slots = GlucoseStats.bucketed(inside)
        guard slots.count >= 4 else { return nil }
        let n = Double(slots.count)
        self.from = from
        to = now
        inRange = Double(slots.filter { $0.mgdl >= low && $0.mgdl <= high }.count) / n
        mean = slots.map(\.mgdl).reduce(0, +) / n
        lows = GlucoseStats.lowEpisodes(inside, low: low).count
        lowest = lows > 0 ? inside.min { $0.mgdl < $1.mgdl } : nil
        highest = inside.max { $0.mgdl < $1.mgdl }.flatMap { $0.mgdl > high ? $0 : nil }
        treated = events.filter { $0.text == LowTreatment.eventText && $0.date > from && $0.date <= now }.count
    }

    /// One line for the headline: the thing worth knowing first.
    var headline: String {
        if lows > 0 { return lows == 1 ? L("1 low") : L("\(lows) lows") }
        if inRange >= 0.9 { return L("All steady") }
        if highest != nil { return L("Some highs") }
        return L("In range \(Int((inRange * 100).rounded()))%")
    }
}
