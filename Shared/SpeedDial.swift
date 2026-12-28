import Foundation

/// How fast glucose is moving, for the speed dial and its complication.
enum SpeedDial {
    /// The dial runs from -`limit` to +`limit` mg/dL per minute.
    static let limit = 3.0

    enum Zone: Int, CaseIterable, Equatable {
        case fallingFast, falling, steady, rising, risingFast

        init(_ rate: Double) {
            switch rate {
            case ..<(-2): self = .fallingFast
            case ..<(-1): self = .falling
            case ...1: self = .steady
            case ...2: self = .rising
            default: self = .risingFast
            }
        }

        var label: String {
            switch self {
            case .fallingFast: L("Falling fast")
            case .falling: L("Falling")
            case .steady: L("Steady")
            case .rising: L("Rising")
            case .risingFast: L("Rising fast")
            }
        }

        /// Where the zone starts and ends on the dial, in mg/dL per minute.
        var bounds: (Double, Double) {
            switch self {
            case .fallingFast: (-SpeedDial.limit, -2)
            case .falling: (-2, -1)
            case .steady: (-1, 1)
            case .rising: (1, 2)
            case .risingFast: (2, SpeedDial.limit)
            }
        }
    }

    struct Reading: Equatable {
        /// mg/dL per minute.
        let rate: Double
        /// true when fitted from readings, false when taken from the sensor's arrow.
        let measured: Bool
        var zone: Zone { Zone(rate) }
        /// 0 at the left end of the dial, 1 at the right.
        var position: Double { (min(max(rate, -SpeedDial.limit), SpeedDial.limit) + SpeedDial.limit) / (2 * SpeedDial.limit) }
        /// Change over the next 15 minutes at this rate, in mg/dL.
        var in15: Double { rate * 15 }
    }

    /// The 15-minute fitted rate, or the arrow's rough rate when readings are sparse.
    /// Nil when stale or with nothing to go on.
    static func reading(_ snapshot: GlucoseSnapshot, recent: [GlucoseReading], now: Date = .now) -> Reading? {
        guard !snapshot.isStale(at: now) else { return nil }
        if let rate = RateCheck.rate(current: snapshot.current, recent: recent) {
            return Reading(rate: rate, measured: true)
        }
        return LowPrediction.slope(current: snapshot.current, recent: []).map { Reading(rate: $0, measured: false) }
    }

    /// "−1.4" in mg/dL, "−0.08" in mmol/L, per minute.
    static func format(_ rate: Double, unit: GlucoseUnit) -> String {
        let value = unit == .mgdl ? rate : rate / 18.0182
        let text = unit == .mgdl ? String(format: "%.1f", locale: .current, abs(value)) : String(format: "%.2f", locale: .current, abs(value))
        if abs(value) < (unit == .mgdl ? 0.05 : 0.005) { return text }
        return (value < 0 ? "−" : "+") + text
    }

    static func unitLabel(_ unit: GlucoseUnit) -> String { L("\(unit.label)/min") }
}
