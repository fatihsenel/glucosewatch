import Foundation

/// "Safe to drive?": the reading now, where it's heading over the next half
/// hour, and a plain answer. Uses 90 mg/dL (5 mmol/L) as the floor, the usual
/// "five to drive" advice, and the same slope as the low warning.
struct DriveCheck: Equatable {
    enum Verdict: Equatable { case ok, checkFirst, wait, noData }

    let verdict: Verdict
    let title: String
    let detail: String
    /// The reading the answer is based on, mg/dL.
    let mgdl: Double?
    /// Where it's heading in 30 minutes, mg/dL.
    let in30: Double?

    /// Don't drive below this (mg/dL).
    static let floor = 90.0
    /// With exercise or insulin on board, a projection under this asks for a check.
    static let cautiousFloor = 110.0
    /// A reading older than this doesn't say enough.
    static let maxAge: TimeInterval = 10 * 60
    /// The usual wait after treating a low, before driving.
    static let waitMinutes = 45

    init(verdict: Verdict, title: String, detail: String, mgdl: Double?, in30: Double?) {
        self.verdict = verdict
        self.title = title
        self.detail = detail
        self.mgdl = mgdl
        self.in30 = in30
    }

    static func check(current: GlucoseReading?, recent: [GlucoseReading], risk: LowRisk = .none,
                      unit: GlucoseUnit, now: Date = .now) -> DriveCheck {
        let floorText = "\(unit.format(floor)) \(unit.label)"
        guard let current, now.timeIntervalSince(current.date) <= maxAge else {
            return DriveCheck(verdict: .noData, title: L("No recent reading"),
                              detail: L("Check with a fingerstick before driving."), mgdl: current?.mgdl, in30: nil)
        }
        let value = current.mgdl
        let slope = LowPrediction.slope(current: current, recent: recent)
        let in30 = slope.map { min(max(value + $0 * 30, 40), 400) }
        let now = unit.format(value)

        if value < floor {
            return DriveCheck(verdict: .wait, title: L("Don't drive yet"),
                              detail: L("\(now) is under \(floorText). Treat it, and wait \(waitMinutes) min after you're back above it."),
                              mgdl: value, in30: in30)
        }
        if let in30, in30 < floor {
            return DriveCheck(verdict: .checkFirst, title: L("Check first"),
                              detail: L("Falling: about \(unit.format(in30)) in 30 min. Have some carbs and recheck before you set off."),
                              mgdl: value, in30: in30)
        }
        if risk.sensitive, let in30, in30 < cautiousFloor, (slope ?? 0) < 0 {
            let why = risk.exercise ? L("after exercise") : L("with insulin active")
            return DriveCheck(verdict: .checkFirst, title: L("Check first"),
                              detail: L("Heading to about \(unit.format(in30)) \(why), when it can keep dropping. A snack before you go helps."),
                              mgdl: value, in30: in30)
        }
        let trend: String
        switch slope ?? 0 {
        case ..<(-1): trend = L("falling")
        case ..<(-0.3): trend = L("drifting down")
        case 1...: trend = L("rising")
        case 0.3...: trend = L("rising slowly")
        default: trend = L("steady")
        }
        return DriveCheck(verdict: .ok, title: L("OK to drive"),
                          detail: L("\(now) and \(trend). On long drives, check again every 2 hours."),
                          mgdl: value, in30: in30)
    }

    /// One sentence for Siri.
    var spoken: String { "\(title). \(detail)" }
}
