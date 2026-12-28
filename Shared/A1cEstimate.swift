import Foundation

/// An HbA1c estimate from the last 90 days of 15-minute slots.
///
/// A lab A1c reflects about three months of glucose, but not evenly: red blood
/// cells live ~120 days, so recent weeks count most (roughly half from the last
/// 30 days). Each slot is weighted by `1 - age / 120 days`, which gives the last
/// 30, 30–60 and 60–90 days about 47%, 33% and 20%. The weighted mean goes
/// through the GMI formula (Bergenstal et al. 2018). It's an estimate: lab A1c
/// can differ from GMI by 0.5 points or more for the same glucose.
struct A1cEstimate {
    static let days = 90
    static let lifespanDays = 120.0
    /// Fewer days of data than this and there's no estimate at all.
    static let minimumDays = 3.0
    /// Below this the estimate is labelled early.
    static let reliableDays = 14.0
    static let slotsPerDay = 96.0

    enum Confidence: Equatable { case early, partial, good }

    /// Estimated A1c in percent (NGSP).
    let percent: Double
    /// Weighted mean glucose behind it, mg/dL.
    let mean: Double
    /// Days' worth of slots in the window.
    let daysOfData: Double
    /// Share of the window since the first slot that has data.
    let coverage: Double
    /// GMI for each 30-day month, oldest first; nil where a month has under 2 days of data.
    let months: [Double?]
    let confidence: Confidence

    /// IFCC units, mmol/mol.
    var mmolPerMol: Double { (percent - 2.15) * 10.929 }

    /// Change from the month before to the last month, in points; nil without both.
    var monthChange: Double? {
        guard months.count == 3, let last = months[2], let before = months[1] else { return nil }
        return last - before
    }

    static func gmi(_ mgdl: Double) -> Double { 3.31 + 0.02392 * mgdl }

    static func weight(age: TimeInterval) -> Double {
        max(0, 1 - age / (lifespanDays * 86_400))
    }

    init?(slots: [GlucoseReading], now: Date) {
        let since = now.addingTimeInterval(-Double(Self.days) * 86_400)
        let inside = slots.filter { $0.date > since && $0.date <= now }
        let daysOfData = Double(inside.count) / Self.slotsPerDay
        guard daysOfData >= Self.minimumDays, let first = inside.map(\.date).min() else { return nil }

        var sum = 0.0, weights = 0.0
        var monthSums = [Double](repeating: 0, count: 3), monthCounts = [Int](repeating: 0, count: 3)
        for r in inside {
            let age = now.timeIntervalSince(r.date)
            let w = Self.weight(age: age)
            sum += w * r.mgdl
            weights += w
            let month = 2 - min(2, Int(age / (30 * 86_400)))
            monthSums[month] += r.mgdl
            monthCounts[month] += 1
        }
        mean = sum / weights
        percent = Self.gmi(mean)
        self.daysOfData = daysOfData
        let span = max(now.timeIntervalSince(first) / 86_400, daysOfData)
        coverage = min(1, daysOfData / span)
        months = (0..<3).map { i in
            Double(monthCounts[i]) >= 2 * Self.slotsPerDay ? Self.gmi(monthSums[i] / Double(monthCounts[i])) : nil
        }
        if daysOfData < Self.reliableDays {
            confidence = .early
        } else if span < 60 || coverage < 0.7 {
            confidence = .partial
        } else {
            confidence = .good
        }
    }

    /// One line on how far to trust it.
    var note: String {
        switch confidence {
        case .early:
            return L("Early guess from \(Int(daysOfData.rounded())) days. Needs 14+ days to mean much.")
        case .partial:
            return L("From \(Int(daysOfData.rounded())) days of data. Firms up as it nears 90 days.")
        case .good:
            return L("From 90 days, recent weeks weighted most, like a lab A1c.")
        }
    }
}
