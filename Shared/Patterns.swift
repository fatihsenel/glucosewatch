import Foundation

// MARK: - Recurring patterns

/// One recurring pattern in recent weeks, in plain words.
struct PatternFinding: Identifiable, Equatable {
    enum Kind: String { case lowTime, lowWeekday, highTime, lateMeals, weekend, dawn, repeatLow }
    let kind: Kind
    let text: String
    let symbol: String
    /// true for something to look at, false for good news.
    let concern: Bool
    var id: String { kind.rawValue }
}

/// Looks for when lows and highs tend to happen. Thresholds are set so that
/// a finding means a real cluster rather than chance in two weeks of data.
enum Patterns {
    enum DayPart: Int, CaseIterable {
        case night, morning, afternoon, evening
        /// 0–6, 6–12, 12–18, 18–24.
        init(hour: Int) { self = DayPart(rawValue: min(3, hour / 6))! }
        var name: String { [L("in the night"), L("in the morning"), L("in the afternoon"), L("in the evening")][rawValue] }
        var hours: String { ["00–06", "06–12", "12–18", "18–24"][rawValue] }
    }

    /// How far back to look (needs the long-term archive past 14 days).
    static let days = 28
    /// Needs this many days with data before saying anything.
    static let minimumDays = 7
    static let minimumLows = 3
    /// A day part "has most lows" with this share of all low episodes.
    static let clusterShare = 0.4
    /// A day part's time above range must be this many times the overall
    /// share, and at least `highFloor`.
    static let highFactor = 1.5
    static let highFloor = 0.25
    static let lateMealHour = 20
    /// Late meals must rise this much more (mg/dL) than earlier ones.
    static let lateMealGap = 20.0
    static let minimumMeals = 3
    /// Weekday and weekend time in range must differ by this many points.
    static let weekendGap = 10.0

    static func find(readings: [GlucoseReading], events: [LoggedEvent], low: Double, high: Double,
                     unit: GlucoseUnit = .mgdl, days: Int = Patterns.days,
                     now: Date = .now, calendar: Calendar = .current) -> [PatternFinding] {
        let since = now.addingTimeInterval(-Double(days) * 86_400)
        let slots = GlucoseStats.bucketed(readings.filter { $0.date > since && $0.date <= now })
        let days = Set(slots.map { calendar.startOfDay(for: $0.date) })
        guard days.count >= minimumDays else { return [] }
        var findings: [PatternFinding] = []

        // The same time again and again this week.
        if let again = RepeatLow.find(readings: slots, low: low, events: events, now: now, calendar: calendar) {
            findings.append(PatternFinding(kind: .repeatLow, text: RepeatLow.text(again, calendar: calendar),
                                           symbol: "repeat.circle", concern: true))
        }

        // Lows by time of day and by weekday.
        let lows = GlucoseStats.lowEpisodes(slots, low: low)
        if lows.count >= minimumLows {
            let byPart = Dictionary(grouping: lows) { DayPart(hour: calendar.localClock($0).hour) }
            if let (part, list) = byPart.max(by: { $0.value.count < $1.value.count }),
               list.count >= minimumLows, Double(list.count) / Double(lows.count) >= clusterShare {
                findings.append(PatternFinding(
                    kind: .lowTime,
                    text: L("\(list.count) of \(lows.count) lows were \(part.name) (\(part.hours))."),
                    symbol: "clock.badge.exclamationmark", concern: true))
            }
            let byDay = Dictionary(grouping: lows) { calendar.component(.weekday, from: $0) }
            if let (weekday, list) = byDay.max(by: { $0.value.count < $1.value.count }),
               list.count >= minimumLows, Double(list.count) / Double(lows.count) >= clusterShare {
                let name = calendar.weekdaySymbols[weekday - 1]
                findings.append(PatternFinding(
                    kind: .lowWeekday, text: L("\(list.count) of \(lows.count) lows were on \(name)s."),
                    symbol: "calendar.badge.exclamationmark", concern: true))
            }
        }

        // Highs by time of day: the share of each part's readings above range.
        let overallHigh = Double(slots.filter { $0.mgdl > high }.count) / Double(slots.count)
        let partSlots = Dictionary(grouping: slots) { DayPart(hour: calendar.localClock($0.date).hour) }
        let partHigh = partSlots.compactMapValues { list -> Double? in
            // At least 3 days' worth of that part (24 slots per part per day).
            list.count >= 3 * 24 ? Double(list.filter { $0.mgdl > high }.count) / Double(list.count) : nil
        }
        if let (part, share) = partHigh.max(by: { $0.value < $1.value }),
           share >= highFloor, share >= overallHigh * highFactor {
            findings.append(PatternFinding(
                kind: .highTime,
                text: L("Highs cluster \(part.name): \(Int((share * 100).rounded()))% of \(part.hours) readings are above range, vs \(Int((overallHigh * 100).rounded()))% overall."),
                symbol: "arrow.up.circle", concern: true))
        }

        // Late meals vs earlier meals.
        let responses = MealResponse.all(events: events.filter { $0.date > since }, readings: readings, now: now)
            .filter { $0.status != .inProgress }
        let late = responses.filter { calendar.localClock($0.meal.date).hour >= lateMealHour }
        let early = responses.filter { calendar.localClock($0.meal.date).hour < lateMealHour }
        if late.count >= minimumMeals, early.count >= minimumMeals {
            let lateRise = late.map(\.rise).reduce(0, +) / Double(late.count)
            let earlyRise = early.map(\.rise).reduce(0, +) / Double(early.count)
            if lateRise - earlyRise >= lateMealGap {
                findings.append(PatternFinding(
                    kind: .lateMeals,
                    text: L("Meals after \(lateMealHour):00 rise about \(unit.format(lateRise - earlyRise)) \(unit.label) more than earlier meals (\(late.count) late, \(early.count) earlier)."),
                    symbol: "moon.stars", concern: true))
            }
        }

        // A steady rise before breakfast.
        if let dawn = DawnRise.analyze(readings: readings, low: low, events: events, now: now, calendar: calendar),
           dawn.found {
            findings.append(PatternFinding(kind: .dawn, text: dawn.text(unit: unit, calendar: calendar),
                                           symbol: "sunrise", concern: true))
        }

        // Weekdays vs weekends.
        let weekend = slots.filter { calendar.isDateInWeekend($0.date) }
        let weekday = slots.filter { !calendar.isDateInWeekend($0.date) }
        // At least two days' worth on each side.
        if weekend.count >= 2 * 96, weekday.count >= 2 * 96 {
            func tir(_ list: [GlucoseReading]) -> Double {
                Double(list.filter { $0.mgdl >= low && $0.mgdl <= high }.count) / Double(list.count) * 100
            }
            let (we, wd) = (tir(weekend), tir(weekday))
            if abs(we - wd) >= weekendGap {
                findings.append(PatternFinding(
                    kind: .weekend,
                    text: L("Weekends: \(Int(we.rounded()))% in range, weekdays: \(Int(wd.rounded()))%."),
                    symbol: "calendar", concern: we < wd))
            }
        }
        return findings
    }
}

// MARK: - Exercise

/// What glucose did during one exercise session.
struct ExerciseSession: Identifiable, Equatable {
    let event: LoggedEvent
    let start: Double
    let end: Double
    /// Lowest reading from the start until `lowAfter` past the end.
    let lowest: Double
    let lowAfter: Bool
    var id: UUID { event.id }
    var minutes: Double { event.amount ?? 30 }
    /// mg/dL change per 30 minutes of exercise (negative = drop).
    var changePer30: Double { (end - start) / minutes * 30 }
}

/// Per activity type, how much glucose typically changes.
struct ExerciseSummary: Identifiable, Equatable {
    let name: String
    let sessions: [ExerciseSession]
    var id: String { name }
    var averageChangePer30: Double { sessions.map(\.changePer30).reduce(0, +) / Double(sessions.count) }
    var lowsAfter: Int { sessions.filter(\.lowAfter).count }
}

enum ExerciseInsight {
    /// Watch for lows this long after the end.
    static let lowAfter: TimeInterval = 2 * 3600
    /// A start/end reading must be this close to the actual time.
    static let tolerance: TimeInterval = 15 * 60
    static let maxGap: TimeInterval = 45 * 60

    static func session(_ event: LoggedEvent, readings: [GlucoseReading], low: Double, now: Date = .now) -> ExerciseSession? {
        guard event.kind == .exercise else { return nil }
        let startDate = event.date
        let endDate = event.date.addingTimeInterval((event.amount ?? 30) * 60)
        guard endDate <= now else { return nil }
        func closest(to date: Date) -> GlucoseReading? {
            readings.filter { abs($0.date.timeIntervalSince(date)) <= tolerance }
                .min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }
        }
        guard let first = closest(to: startDate), let last = closest(to: endDate) else { return nil }
        // No large holes while exercising.
        let during = readings.filter { $0.date >= first.date && $0.date <= last.date }.sorted { $0.date < $1.date }
        for (a, b) in zip(during, during.dropFirst()) where b.date.timeIntervalSince(a.date) > maxGap { return nil }
        let afterEnd = min(endDate.addingTimeInterval(lowAfter), now)
        let window = readings.filter { $0.date >= first.date && $0.date <= afterEnd }
        let lowest = window.map(\.mgdl).min() ?? min(first.mgdl, last.mgdl)
        return ExerciseSession(event: event, start: first.mgdl, end: last.mgdl, lowest: lowest,
                               lowAfter: window.contains { $0.date > endDate && $0.mgdl < low })
    }

    /// Grouped by activity name, most sessions first. Only types with
    /// `minimumSessions` or more, since one session says little.
    static func summaries(events: [LoggedEvent], readings: [GlucoseReading], low: Double,
                          minimumSessions: Int = 2, now: Date = .now) -> [ExerciseSummary] {
        let sorted = readings.sorted { $0.date < $1.date }
        let sessions = events.compactMap { session($0, readings: sorted, low: low, now: now) }
        return Dictionary(grouping: sessions) { name(for: $0.event) }
            .filter { $0.value.count >= minimumSessions }
            .map { ExerciseSummary(name: $0.key, sessions: $0.value.sorted { $0.event.date > $1.event.date }) }
            .sorted { ($0.sessions.count, $1.name) > ($1.sessions.count, $0.name) }
    }

    static func name(for event: LoggedEvent) -> String {
        guard let text = event.text?.trimmingCharacters(in: .whitespaces), !text.isEmpty else { return L("Exercise") }
        return text
    }
}
