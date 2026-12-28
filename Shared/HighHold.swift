import Foundation

/// "Quiet while falling": once a high has alerted, the repeats wait for as long
/// as glucose is measurably coming down, and go out again when it stalls or
/// climbs. Anything uncertain alerts as usual: the first alert of a high is
/// never held, nor is one without enough recent readings to measure, and a
/// hold ends after `maximum` even if it's still falling. Lows, fast changes
/// and high soon aren't affected.
enum HighHold {
    /// Longest silence since the last high alert that went out.
    static let maximum: TimeInterval = 2 * 3600
    /// "Coming down": at least this fast (mg/dL per minute, last 15 minutes).
    static let fall = -0.5
    /// Slower than this either way is stalled; above it is climbing.
    static let climb = 0.5

    private static let valueKey = "highHold.value"
    private static let holdingKey = "highHold.holding"
    static let keys = [valueKey, holdingKey]

    /// `lastSent`/`lastValue`: the last high alert of this high, if any.
    static func isHeld(value: Double, rate: Double?, lastSent: Date?, lastValue: Double?, now: Date) -> Bool {
        guard let rate, rate <= fall, let lastSent, let lastValue, value < lastValue else { return false }
        let since = now.timeIntervalSince(lastSent)
        return since >= 0 && since < maximum
    }

    /// Why a held alert goes out after all.
    static func resumed(rate: Double?) -> String {
        guard let rate else { return L("Glucose is still above your target range.") }
        if rate <= fall { return L("Still above your target range after 2 hours, though coming down.") }
        if rate >= climb { return L("It was coming down, but is climbing again.") }
        return L("It was coming down, but has levelled off above your target range.")
    }

    // MARK: Stored state

    static var lastValue: Double? { AppGroup.defaults.object(forKey: valueKey) as? Double }
    static var isHolding: Bool { AppGroup.defaults.bool(forKey: holdingKey) }

    static func startHolding() { AppGroup.defaults.set(true, forKey: holdingKey) }

    /// A high alert went out at this value.
    static func sent(_ mgdl: Double) {
        AppGroup.defaults.set(mgdl, forKey: valueKey)
        AppGroup.defaults.removeObject(forKey: holdingKey)
    }

    /// Back in range, or someone else is shown.
    static func clear() { keys.forEach { AppGroup.defaults.removeObject(forKey: $0) } }
}
