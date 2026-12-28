import Foundation

/// Milestones earned anywhere in the stored history (the 90-day archive).
/// Judged on whole days only, so a half-tracked day can't win or lose one.
enum Badge: String, CaseIterable, Sendable, Identifiable {
    var id: String { rawValue }

    case tracked7, perfectDay, steadyDay, calmNight, lowFree7, goodWeek, calmNights3, lowFree14, greatWeek,
         lowFreeNights7, tracked30

    var title: String {
        switch self {
        case .tracked7: return L("First week")
        case .perfectDay: return L("Perfect day")
        case .steadyDay: return L("Steady day")
        case .lowFree7: return L("7 days, no low")
        case .goodWeek: return L("Week at 80%")
        case .lowFree14: return L("14 days, no low")
        case .greatWeek: return L("Week at 90%")
        case .tracked30: return L("30 days")
        case .calmNight: return L("Calm night")
        case .calmNights3: return L("3 calm nights")
        case .lowFreeNights7: return L("Week of nights")
        }
    }

    /// Night badges, judged on the night hours (quiet hours, or 23–7).
    var isNight: Bool { self == .calmNight || self == .calmNights3 || self == .lowFreeNights7 }

    /// What it takes, for the locked medal.
    var goal: String {
        switch self {
        case .tracked7: return L("7 days tracked")
        case .perfectDay: return L("A whole day in range")
        case .steadyDay: return L("A day with CV under 20%")
        case .lowFree7: return L("7 days without a low")
        case .goodWeek: return L("7 days at 80% in range")
        case .lowFree14: return L("14 days without a low")
        case .greatWeek: return L("7 days at 90% in range")
        case .tracked30: return L("30 days tracked")
        case .calmNight: return L("A whole night in range")
        case .calmNights3: return L("3 nights in range in a row")
        case .lowFreeNights7: return L("7 nights in a row without a low")
        }
    }

    /// Why it's worth having, for the detail sheet.
    var about: String {
        switch self {
        case .tracked7: return L("A full week of readings: enough for patterns and averages to start meaning something.")
        case .perfectDay: return L("Every reading of a whole day stayed inside your target range.")
        case .steadyDay: return L("Glucose varied little all day. A CV under 20% is very stable; 36% is the usual limit.")
        case .lowFree7: return L("A week without dropping below your low limit.")
        case .goodWeek: return L("Seven days in a row with 80% or more of the time in range.")
        case .lowFree14: return L("Two weeks without dropping below your low limit.")
        case .greatWeek: return L("Seven days in a row with 90% or more of the time in range.")
        case .tracked30: return L("A month of readings: enough for a solid A1c estimate and reliable patterns.")
        case .calmNight: return L("The whole night stayed in range, judged on your sleep from Health or the night hours.")
        case .calmNights3: return L("Three nights in a row that stayed in range all night.")
        case .lowFreeNights7: return L("A week of nights without a low.")
        }
    }

    var tierName: String {
        switch tier {
        case .bronze: return L("Bronze")
        case .silver: return L("Silver")
        case .gold: return L("Gold")
        }
    }

    var symbol: String {
        switch self {
        case .tracked7: return "calendar"
        case .perfectDay: return "star.fill"
        case .steadyDay: return "water.waves"
        case .lowFree7: return "shield.lefthalf.filled"
        case .goodWeek: return "target"
        case .lowFree14: return "shield.fill"
        case .greatWeek: return "crown.fill"
        case .tracked30: return "calendar.badge.checkmark"
        case .calmNight: return "moon.fill"
        case .calmNights3: return "moon.stars.fill"
        case .lowFreeNights7: return "moon.zzz.fill"
        }
    }

    enum Tier { case bronze, silver, gold }
    var tier: Tier {
        switch self {
        case .tracked7, .perfectDay, .steadyDay, .calmNight: return .bronze
        case .lowFree7, .goodWeek, .tracked30, .calmNights3: return .silver
        case .lowFree14, .greatWeek, .lowFreeNights7: return .gold
        }
    }

    /// A day counts once it has this many of its 96 quarter-hours.
    static let fullDay = 80

    struct Day: Equatable {
        let start: Date
        let inRange: Double
        let anyLow: Bool
        let cv: Double
    }

    /// Whole days, oldest first. Today only counts once it's over.
    static func days(_ slots: [GlucoseReading], low: Double, high: Double, now: Date,
                     calendar: Calendar = .current) -> [Day] {
        let today = calendar.startOfDay(for: now)
        let grouped = Dictionary(grouping: slots.filter { $0.date < today }) { calendar.startOfDay(for: $0.date) }
        return grouped.compactMap { start, list -> Day? in
            guard list.count >= fullDay else { return nil }
            let values = list.map(\.mgdl)
            let n = Double(values.count)
            let mean = values.reduce(0, +) / n
            let sd = (values.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / max(n - 1, 1)).squareRoot()
            return Day(start: start,
                       inRange: Double(values.filter { $0 >= low && $0 <= high }.count) / n,
                       anyLow: values.contains { $0 < low },
                       cv: mean > 0 ? sd / mean * 100 : 0)
        }
        .sorted { $0.start < $1.start }
    }

    struct Night: Equatable {
        /// When the night started (the evening before).
        let start: Date
        let allInRange: Bool
        let anyLow: Bool
    }

    /// Whole nights from `startHour` to `endHour`, oldest first. A night counts
    /// once it's over and has as large a share of its quarter-hours as a whole day needs.
    static func nights(_ slots: [GlucoseReading], low: Double, high: Double, startHour: Int, endHour: Int,
                       now: Date, calendar: Calendar = .current, sleeps: [DateInterval] = []) -> [Night] {
        guard startHour != endHour, let first = slots.map(\.date).min() else { return [] }
        let hours = (endHour - startHour + 24) % 24
        let needed = Int((Double(hours * 4) * Double(fullDay) / 96).rounded(.up))
        var result: [Night] = []
        var day = calendar.startOfDay(for: first)
        while day <= now {
            if let fixedEnd = calendar.date(bySettingHour: endHour, minute: 0, second: 0, of: day),
               let fixedStart = calendar.date(byAdding: .hour, value: -hours, to: fixedEnd), fixedEnd <= now {
                // The sleep from Health when one matches; the badge needs as
                // much of it covered as of the fixed night.
                let sleep = SleepLog.match(DateInterval(start: fixedStart, end: fixedEnd), in: sleeps, now: now)
                let start = sleep?.start ?? fixedStart, end = sleep?.end ?? fixedEnd
                let wanted = sleep.map { Int(($0.duration / 900 * Double(fullDay) / 96).rounded(.up)) } ?? needed
                let values = slots.filter { $0.date >= start && $0.date < end }.map(\.mgdl)
                if values.count >= wanted {
                    result.append(Night(start: fixedStart, allInRange: values.allSatisfy { $0 >= low && $0 <= high },
                                        anyLow: values.contains { $0 < low }))
                }
            }
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        return result
    }

    /// The badges earned, with the day (or night) each was first earned.
    static func earned(_ days: [Day], nights: [Night] = [], calendar: Calendar = .current) -> [Badge: Date] {
        var result: [Badge: Date] = [:]
        func earn(_ badge: Badge, _ date: Date) { if result[badge] == nil { result[badge] = date } }
        var calmRun = 0, lowFreeNightRun = 0
        var previousNight: Date?
        for night in nights {
            let consecutive = previousNight.map { calendar.dateComponents([.day], from: $0, to: night.start).day == 1 } ?? false
            calmRun = night.allInRange ? (consecutive ? calmRun + 1 : 1) : 0
            lowFreeNightRun = night.anyLow ? 0 : (consecutive ? lowFreeNightRun + 1 : 1)
            if night.allInRange { earn(.calmNight, night.start) }
            if calmRun >= 3 { earn(.calmNights3, night.start) }
            if lowFreeNightRun >= 7 { earn(.lowFreeNights7, night.start) }
            previousNight = night.start
        }
        var lowFreeRun = 0
        var previous: Date?
        for (i, day) in days.enumerated() {
            if i + 1 >= 7 { earn(.tracked7, day.start) }
            if i + 1 >= 30 { earn(.tracked30, day.start) }
            if day.inRange >= 1 { earn(.perfectDay, day.start) }
            if day.cv < 20 { earn(.steadyDay, day.start) }
            // Runs need back-to-back days: a missing day breaks them.
            let consecutive = previous.map { calendar.dateComponents([.day], from: $0, to: day.start).day == 1 } ?? false
            lowFreeRun = day.anyLow ? 0 : (consecutive ? lowFreeRun + 1 : 1)
            if lowFreeRun >= 7 { earn(.lowFree7, day.start) }
            if lowFreeRun >= 14 { earn(.lowFree14, day.start) }
            if i >= 6 {
                let week = days[(i - 6)...i]
                let span = calendar.dateComponents([.day], from: week.first!.start, to: day.start).day ?? 99
                if span == 6 {
                    let average = week.map(\.inRange).reduce(0, +) / 7
                    if average >= 0.8 { earn(.goodWeek, day.start) }
                    if average >= 0.9 { earn(.greatWeek, day.start) }
                }
            }
            previous = day.start
        }
        return result
    }
}
