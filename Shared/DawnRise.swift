import Foundation

/// A steady early-morning rise with nothing eaten or dosed, often called the
/// dawn phenomenon. Compares the lowest point from 02:00 to 05:00 with the
/// average from 07:00 to 08:00, night by night.
enum DawnRise {
    static let nights = 14
    /// Needs this many usable nights before saying anything.
    static let minimumNights = 5
    /// A rise counts from this many mg/dL.
    static let minRise = 30.0
    /// A pattern needs this many rising nights, and at least this share.
    static let minimumRising = 4
    static let share = 0.5
    /// Lowest point looked for in these hours; the morning is the average of the next ones.
    static let nadirHours = (start: 2, end: 5)
    static let morningHours = (start: 7, end: 8)
    /// The curve runs from 02:00 to 08:00 in these steps.
    static let slot: TimeInterval = 15 * 60

    struct Night: Equatable {
        /// Midnight starting the night's morning.
        let day: Date
        let nadir: GlucoseReading
        let morning: Double
        var rise: Double { morning - nadir.mgdl }
    }

    struct Point: Equatable {
        /// Minutes after midnight.
        let minute: Int
        let mgdl: Double
    }

    struct Finding: Equatable {
        /// Usable nights, oldest first.
        let nights: [Night]
        let rising: [Night]
        /// Median of the usable nights in 15-minute steps from 02:00 to 08:00.
        let curve: [Point]

        var found: Bool {
            rising.count >= DawnRise.minimumRising && Double(rising.count) / Double(nights.count) >= DawnRise.share
        }

        /// Median rise of the rising nights.
        var typicalRise: Double? { LowHistory.median(rising.map(\.rise)) }

        /// Median time of the lowest point on rising nights, in minutes after midnight.
        func typicalStart(calendar: Calendar = .current) -> Int? {
            LowHistory.median(rising.map { $0.nadir.date.timeIntervalSince($0.day) / 60 }).map { Int($0) }
        }

        func text(unit: GlucoseUnit, calendar: Calendar = .current) -> String {
            if found, let rise = typicalRise {
                let from = typicalStart(calendar: calendar).map(DawnRise.clock) ?? L("early morning")
                return L("Mornings rise about +\(unit.format(rise)) \(unit.label) from \(from) to 07:30 on \(rising.count) of \(nights.count) nights, with nothing logged. Often called a dawn rise; worth mentioning at your next visit.")
            }
            return L("No steady early-morning rise: \(rising.count) of \(nights.count) nights rose \(unit.format(DawnRise.minRise))+ \(unit.label) by 07:00–08:00.")
        }
    }

    /// "04:15".
    static func clock(_ minute: Int) -> String {
        String(format: "%02d:%02d", minute / 60, minute % 60)
    }

    /// One night, or nil if it can't be judged: too few readings, a low (a
    /// rebound rise isn't a dawn rise), or food or insulin logged.
    static func night(day: Date, sorted: [GlucoseReading], low: Double, events: [LoggedEvent]) -> Night? {
        let start = day.addingTimeInterval(Double(nadirHours.start) * 3600)
        let end = day.addingTimeInterval(Double(morningHours.end) * 3600)
        let window = sorted.filter { $0.date >= start && $0.date < end }
        guard !window.contains(where: { $0.mgdl < low }),
              !events.contains(where: { ($0.kind == .meal || $0.kind == .insulin) && $0.date >= start && $0.date < end })
        else { return nil }
        let nadirEnd = day.addingTimeInterval(Double(nadirHours.end) * 3600)
        let morningStart = day.addingTimeInterval(Double(morningHours.start) * 3600)
        let early = window.filter { $0.date < nadirEnd }
        let morning = window.filter { $0.date >= morningStart }
        guard early.count >= 6, morning.count >= 2,
              let nadir = early.min(by: { $0.mgdl < $1.mgdl }) else { return nil }
        return Night(day: day, nadir: nadir, morning: morning.map(\.mgdl).reduce(0, +) / Double(morning.count))
    }

    /// Nil with fewer than `minimumNights` usable nights.
    static func analyze(readings: [GlucoseReading], low: Double, events: [LoggedEvent],
                        now: Date = .now, calendar: Calendar = .current) -> Finding? {
        let sorted = readings.sorted { $0.date < $1.date }
        let today = calendar.startOfDay(for: now)
        var list: [Night] = []
        for k in 0..<nights {
            guard let day = calendar.date(byAdding: .day, value: -k, to: today),
                  day.addingTimeInterval(Double(morningHours.end) * 3600) <= now,
                  let n = night(day: day, sorted: sorted, low: low, events: events) else { continue }
            list.append(n)
        }
        guard list.count >= minimumNights else { return nil }
        list.reverse()

        // Median of each 15-minute step across nights.
        let steps = Int(Double(morningHours.end - nadirHours.start) * 3600 / slot)
        var curve: [Point] = []
        for i in 0..<steps {
            let offset = Double(nadirHours.start) * 3600 + Double(i) * slot
            let means = list.compactMap { n -> Double? in
                let from = n.day.addingTimeInterval(offset)
                let values = sorted.filter { $0.date >= from && $0.date < from.addingTimeInterval(slot) }.map(\.mgdl)
                return values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
            }
            if let m = LowHistory.median(means) { curve.append(Point(minute: Int(offset / 60), mgdl: m)) }
        }
        return Finding(nights: list, rising: list.filter { $0.rise >= minRise }, curve: curve)
    }
}
