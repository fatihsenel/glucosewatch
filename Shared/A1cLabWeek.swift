import Foundation

/// Where things stand around the next lab: the week before it, the day
/// itself, and the days after while the result hasn't been added. The A1c
/// complication moves up the Smart Stack then, and says what's coming.
enum A1cLabWeek {
    enum Stage: Equatable, Sendable {
        case none
        /// Days until the lab, 1...7.
        case soon(days: Int)
        case today
        /// The lab has been and its result isn't in yet.
        case addResult(lab: Date)
    }

    /// Days before the lab when it starts to matter.
    static let leadDays = 7
    /// Days after the lab to keep asking for the result.
    static let afterDays = 10

    static func stage(nextLab: Date?, labs: [A1cLab], now: Date, calendar: Calendar = .current) -> Stage {
        // A result from around the date is in: nothing left to point at.
        guard let nextLab, A1cReminder.resultMissing(nextLab: nextLab, labs: labs, calendar: calendar) else { return .none }
        let day = calendar.startOfDay(for: nextLab)
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: day).day ?? 0
        switch days {
        case 1...leadDays: return .soon(days: days)
        case 0: return .today
        case (-afterDays)...(-1): return .addResult(lab: nextLab)
        default: return .none
        }
    }

    /// 0–100, on the same scale as the glucose complication: the lab day and
    /// the last two days before it come near the top of the stack.
    static func score(_ stage: Stage) -> Float {
        switch stage {
        case .none: return 0
        case .soon(let days): return days <= 2 ? 50 : 30
        case .today: return 70
        case .addResult: return 40
        }
    }

    /// When the stage can change from `now`: each midnight through the lab week
    /// and the days after, so the timeline has an entry for each.
    static func changes(nextLab: Date?, now: Date, calendar: Calendar = .current) -> [Date] {
        guard let nextLab,
              let first = calendar.date(byAdding: .day, value: -leadDays, to: calendar.startOfDay(for: nextLab)),
              let last = calendar.date(byAdding: .day, value: afterDays + 1, to: calendar.startOfDay(for: nextLab))
        else { return [] }
        var dates: [Date] = []
        var day = calendar.startOfDay(for: now)
        while dates.count < 20, let next = calendar.date(byAdding: .day, value: 1, to: day) {
            day = next
            if day > last { break }
            if day >= first { dates.append(day) }
        }
        return dates
    }

    /// Date ranges for the Smart Stack to show the A1c card on its own: the
    /// lab week through the lab day, then the days after; nothing once the result is in.
    static func windows(nextLab: Date?, labs: [A1cLab], now: Date, calendar: Calendar = .current) -> [ClosedRange<Date>] {
        guard let nextLab, A1cReminder.resultMissing(nextLab: nextLab, labs: labs, calendar: calendar) else { return [] }
        let day = calendar.startOfDay(for: nextLab)
        guard let start = calendar.date(byAdding: .day, value: -leadDays, to: day),
              let dayEnd = calendar.date(byAdding: .day, value: 1, to: day),
              let afterEnd = calendar.date(byAdding: .day, value: afterDays + 1, to: day) else { return [] }
        return [start...dayEnd, dayEnd...afterEnd].filter { $0.upperBound > now }.map { max($0.lowerBound, min(now, $0.upperBound))...$0.upperBound }
    }
}
