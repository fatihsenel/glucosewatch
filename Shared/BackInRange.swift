import Foundation

/// Spots the moment a reading comes back into range after a real stretch out
/// of it, so the hero can mark it. A single reading poking over a limit and
/// straight back doesn't count.
enum BackInRange {
    /// A bright "ta-da": nothing like the alerts' direction taps and failures.
    static let haptic: [HapticStep] = [.success, .click, .success]
    static let hapticGap = 0.3

    /// How long the readings must have been out of range.
    static let minimum: TimeInterval = 15 * 60
    /// Readings further apart than this break the stretch.
    static let maxGap: TimeInterval = 20 * 60

    /// The range just left (low or high) when `current` is back in range after
    /// at least `minimum` out of it; nil otherwise.
    static func cameBack(current: GlucoseReading, timeline: [GlucoseReading],
                         low: Double, high: Double, minimum: TimeInterval = minimum) -> GlucoseRange? {
        guard GlucoseRange(current.mgdl, low: low, high: high) == .inRange else { return nil }
        let before = timeline.filter { $0.date < current.date }.sorted { $0.date > $1.date }
        guard let previous = before.first,
              current.date.timeIntervalSince(previous.date) <= maxGap else { return nil }
        let left = GlucoseRange(previous.mgdl, low: low, high: high)
        guard left != .inRange else { return nil }

        var earliest = previous.date
        var later = previous.date
        for r in before.dropFirst() {
            guard later.timeIntervalSince(r.date) <= maxGap,
                  GlucoseRange(r.mgdl, low: low, high: high) != .inRange else { break }
            earliest = r.date
            later = r.date
        }
        // Measured to the first reading back, as the episode lists do.
        return current.date.timeIntervalSince(earliest) >= minimum ? left : nil
    }
}
