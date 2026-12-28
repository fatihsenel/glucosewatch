import Foundation

/// Heart rate around lows, from the watch's own measurements in Health. A
/// racing heart is one of the body's low warnings; this only reports what was
/// measured, it doesn't diagnose anything.
enum LowHeartRate {
    struct Sample: Equatable, Sendable {
        let date: Date
        let bpm: Double
    }

    struct Finding: Equatable {
        /// Lows with enough heart rate around them to compare.
        let lows: Int
        /// Of those, how many had the heart rate go up.
        let rose: Int
        /// The median rise over those that rose, bpm.
        let typicalRise: Double
    }

    /// The usual rate: samples from an hour before the low to 10 minutes before.
    static let baselineFrom: TimeInterval = 60 * 60
    static let baselineTo: TimeInterval = 10 * 60
    static let minimumBaseline = 3
    /// Looked at for this long from the start of the low.
    static let during: TimeInterval = 30 * 60
    /// Counts as a rise from this many bpm above the usual rate.
    static let riseBpm = 15.0
    /// Exercise this close before a low makes its heart rate meaningless.
    static let workoutMargin: TimeInterval = 60 * 60
    /// The live value is shown while it's at most this old.
    static let maxAge: TimeInterval = 10 * 60
    /// Below this many lows to compare, no finding.
    static let minimumLows = 2

    /// How far the heart rate rose in a low starting at `start`, or nil without
    /// enough samples before and during it.
    static func rise(at start: Date, samples: [Sample]) -> Double? {
        let before = samples.filter {
            let ahead = start.timeIntervalSince($0.date)
            return ahead >= baselineTo && ahead <= baselineFrom
        }.map(\.bpm)
        let inLow = samples.filter { $0.date >= start && $0.date <= start.addingTimeInterval(during) }.map(\.bpm)
        guard before.count >= minimumBaseline, let peak = inLow.max(),
              let usual = LowHistory.median(before) else { return nil }
        return peak - usual
    }

    /// Across `lows` (start times), skipping those near logged or imported exercise.
    static func finding(lows: [Date], samples: [Sample], events: [LoggedEvent]) -> Finding? {
        let calm = lows.filter { start in
            !events.contains { e in
                guard e.kind == .exercise else { return false }
                let end = e.date.addingTimeInterval((e.amount ?? 30) * 60)
                return e.date <= start.addingTimeInterval(during) && end >= start.addingTimeInterval(-workoutMargin)
            }
        }
        let rises = calm.compactMap { rise(at: $0, samples: samples) }
        guard rises.count >= minimumLows else { return nil }
        let up = rises.filter { $0 >= riseBpm }
        return Finding(lows: rises.count, rose: up.count, typicalRise: LowHistory.median(up) ?? 0)
    }

    /// "Your heart rate rose during 3 of 5 lows, typically by 18 bpm."
    static func note(_ f: Finding) -> String {
        guard f.rose > 0 else {
            return L("Your heart rate stayed about the same during \(f.lows) lows. Some people feel lows less over time; the alerts are there for that.")
        }
        return L("Your heart rate rose during \(f.rose) of \(f.lows) lows, typically by \(Int(f.typicalRise.rounded())) bpm. A racing heart can be an early sign of a low.")
    }

    /// The latest sample, if recent enough to show next to the reading.
    static func latest(_ samples: [Sample], now: Date = .now) -> Sample? {
        samples.filter { $0.date <= now && now.timeIntervalSince($0.date) <= maxAge }.max { $0.date < $1.date }
    }
}
