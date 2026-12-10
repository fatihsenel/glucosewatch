import Foundation

/// Milestones earned anywhere in the stored history (the 90-day archive).
/// Judged on whole days only, so a half-tracked day can't win or lose one.
enum Badge: String, CaseIterable, Sendable {
    case tracked7, perfectDay, steadyDay, lowFree7, goodWeek, lowFree14, greatWeek, tracked30

    var title: String {
        switch self {
        case .tracked7: return "First week"
        case .perfectDay: return "Perfect day"
        case .steadyDay: return "Steady day"
        case .lowFree7: return "7 days, no low"
        case .goodWeek: return "Week at 80%"
        case .lowFree14: return "14 days, no low"
        case .greatWeek: return "Week at 90%"
        case .tracked30: return "30 days"
        }
    }

    /// What it takes, for the locked medal.
    var goal: String {
        switch self {
        case .tracked7: return "7 days tracked"
        case .perfectDay: return "A whole day in range"
        case .steadyDay: return "A day with CV under 20%"
        case .lowFree7: return "7 days without a low"
        case .goodWeek: return "7 days at 80% in range"
        case .lowFree14: return "14 days without a low"
        case .greatWeek: return "7 days at 90% in range"
        case .tracked30: return "30 days tracked"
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
        }
    }

    enum Tier { case bronze, silver, gold }
    var tier: Tier {
        switch self {
        case .tracked7, .perfectDay, .steadyDay: return .bronze
        case .lowFree7, .goodWeek, .tracked30: return .silver
        case .lowFree14, .greatWeek: return .gold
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

    /// The badges earned, with the day each was first earned.
    static func earned(_ days: [Day], calendar: Calendar = .current) -> [Badge: Date] {
        var result: [Badge: Date] = [:]
        func earn(_ badge: Badge, _ date: Date) { if result[badge] == nil { result[badge] = date } }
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
