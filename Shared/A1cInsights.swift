import Foundation

/// What moved the A1c estimate: the last 30 days against the 30 before, split
/// into four 6-hour parts of the day. Each part is a quarter of the day, so its
/// share of the change is a quarter of its own change in average, through GMI.
struct A1cDrivers {
    struct Part: Equatable {
        let name: String
        /// Hours of the day it covers, e.g. 0..<6.
        let hours: Range<Int>
        let mean: Double
        let previousMean: Double
        /// Its share of the change in the estimate, in A1c points.
        var effect: Double { 0.02392 * (mean - previousMean) / 4 }
    }

    static let monthDays = 30.0
    /// Each part needs this many days' worth of its slots in each month.
    static let minimumDays = 7.0

    /// Biggest effect first.
    let parts: [Part]
    /// Share of time above the high limit, last month and the one before.
    let above: Double
    let previousAbove: Double
    let below: Double
    let previousBelow: Double

    var change: Double { parts.map(\.effect).reduce(0, +) }

    static var partNames: [(Range<Int>, String)] { [(0..<6, L("Night")), (6..<12, L("Morning")), (12..<18, L("Afternoon")), (18..<24, L("Evening"))] }

    init?(slots: [GlucoseReading], now: Date, low: Double, high: Double, calendar: Calendar = .current) {
        let month = Self.monthDays * 86_400
        let last = slots.filter { $0.date > now.addingTimeInterval(-month) && $0.date <= now }
        let before = slots.filter { $0.date > now.addingTimeInterval(-2 * month) && $0.date <= now.addingTimeInterval(-month) }
        let needed = Int(Self.minimumDays * A1cEstimate.slotsPerDay / 4)
        var parts: [Part] = []
        for (hours, name) in Self.partNames {
            let inPart: (GlucoseReading) -> Bool = { hours.contains(calendar.component(.hour, from: $0.date)) }
            let now = last.filter(inPart).map(\.mgdl), then = before.filter(inPart).map(\.mgdl)
            guard now.count >= needed, then.count >= needed else { return nil }
            parts.append(Part(name: name, hours: hours, mean: now.reduce(0, +) / Double(now.count),
                              previousMean: then.reduce(0, +) / Double(then.count)))
        }
        self.parts = parts.sorted { abs($0.effect) > abs($1.effect) }
        func share(_ list: [GlucoseReading], _ test: (Double) -> Bool) -> Double {
            Double(list.filter { test($0.mgdl) }.count) / Double(list.count)
        }
        above = share(last) { $0 > high }
        previousAbove = share(before) { $0 > high }
        below = share(last) { $0 < low }
        previousBelow = share(before) { $0 < low }
    }

    /// The part that moved it most, when it moved it by at least 0.05 points.
    var main: Part? { parts.first.flatMap { abs($0.effect) >= 0.05 ? $0 : nil } }

    /// One sentence, e.g. "Mostly nights: 24 mg/dL lower on average."
    func headline(unit: GlucoseUnit) -> String {
        guard let main else { return L("Steady: no part of the day moved it by more than 0.05.") }
        let amount = "\(unit.format(abs(main.mean - main.previousMean))) \(unit.label)"
        let when: String
        switch main.hours.lowerBound {
        case 0: when = L("Mostly nights: ")
        case 6: when = L("Mostly mornings: ")
        case 12: when = L("Mostly afternoons: ")
        default: when = L("Mostly evenings: ")
        }
        return when + (main.mean < main.previousMean ? L("\(amount) lower on average.") : L("\(amount) higher on average."))
    }
}

/// How much more time in range reaches the average the A1c goal needs: highs
/// over the last two weeks brought down to the high limit, highest first, until
/// the average gets there.
struct RangeForGoal: Equatable {
    /// Hours a day in range over the last two weeks.
    let hoursNow: Double
    /// Extra hours a day in range needed; 0 when already on track.
    let extraHours: Double
    /// False when even every high brought to the limit isn't enough.
    let reachable: Bool

    var hoursNeeded: Double { min(24, hoursNow + extraHours) }

    init?(slots: [GlucoseReading], now: Date, neededMean: Double, low: Double, high: Double) {
        let recent = slots.filter { $0.date > now.addingTimeInterval(-A1cPlan.recentDays * 86_400) && $0.date <= now }
        guard Double(recent.count) >= 3 * A1cEstimate.slotsPerDay else { return nil }
        let n = Double(recent.count)
        let days = n / A1cEstimate.slotsPerDay
        hoursNow = Double(recent.filter { $0.mgdl >= low && $0.mgdl <= high }.count) / days / 4
        var excess = recent.map(\.mgdl).reduce(0, +) - neededMean * n
        guard excess > 0 else {
            extraHours = 0
            reachable = true
            return
        }
        var moved = 0
        for v in recent.map(\.mgdl).filter({ $0 > high }).sorted(by: >) {
            excess -= v - high
            moved += 1
            if excess <= 0 { break }
        }
        reachable = excess <= 0
        extraHours = Double(moved) / days / 4
    }
}
