import Foundation

// MARK: - AGP

/// One half-hour of the day in the ambulatory glucose profile.
struct AGPBin: Identifiable, Equatable {
    /// Bin centre in hours, 0..<24.
    let hour: Double
    let p5, p25, p50, p75, p95: Double
    let lowShare, highShare: Double
    let count: Int
    var id: Double { hour }
}

/// Ambulatory glucose profile: every day folded onto one 24-hour axis, with the
/// median and the 25–75% / 5–95% ranges, as in the standard AGP report.
enum AGP {
    static let binMinutes = 30
    /// Two 15-minute slots: one day of data already draws a line; the bands fill in over the days.
    static let minimumPerBin = 2
    /// The AGP report uses the last 14 days.
    static let days = 14.0

    /// Linear-interpolated percentile of an ascending array.
    static func percentile(_ sorted: [Double], _ p: Double) -> Double {
        guard !sorted.isEmpty else { return 0 }
        let position = Double(sorted.count - 1) * p
        let i = Int(position.rounded(.down))
        guard i + 1 < sorted.count else { return sorted[sorted.count - 1] }
        return sorted[i] + (sorted[i + 1] - sorted[i]) * (position - Double(i))
    }

    /// `readings` should be 15-minute slots (`GlucoseStats.bucketed`) so a day
    /// spent with the app open doesn't outweigh the others. Percentiles are
    /// smoothed with the neighbouring half-hours (wrapping at midnight).
    static func bins(_ readings: [GlucoseReading], low: Double, high: Double,
                     calendar: Calendar = .current) -> [AGPBin] {
        let perDay = 24 * 60 / binMinutes
        var groups = [[Double]](repeating: [], count: perDay)
        for r in readings {
            let c = calendar.localClock(r.date)
            groups[(c.hour * 60 + c.minute) / binMinutes].append(r.mgdl)
        }
        let raw: [[Double]?] = groups.map { values in
            guard values.count >= minimumPerBin else { return nil }
            let s = values.sorted()
            return [0.05, 0.25, 0.5, 0.75, 0.95].map { percentile(s, $0) }
        }
        return (0..<perDay).compactMap { i -> AGPBin? in
            guard raw[i] != nil else { return nil }
            var sums = [Double](repeating: 0, count: 5)
            var weight = 0.0
            for (offset, w) in [(-1, 1.0), (0, 2.0), (1, 1.0)] {
                guard let p = raw[(i + offset + perDay) % perDay] else { continue }
                for k in 0..<5 { sums[k] += p[k] * w }
                weight += w
            }
            let p = sums.map { $0 / weight }
            let values = groups[i]
            let n = Double(values.count)
            return AGPBin(hour: (Double(i) + 0.5) * Double(binMinutes) / 60,
                          p5: p[0], p25: p[1], p50: p[2], p75: p[3], p95: p[4],
                          lowShare: Double(values.filter { $0 < low }.count) / n,
                          highShare: Double(values.filter { $0 > high }.count) / n,
                          count: values.count)
        }
    }
}

// MARK: - Meal response

/// What glucose did in the hours after a logged meal.
struct MealResponse: Identifiable {
    enum Status: Equatable {
        /// The full window has passed.
        case complete
        /// The meal was less than `window` ago.
        case inProgress
        /// Another meal was logged inside the window; measured up to it.
        case cutShort
    }

    let meal: LoggedEvent
    let baseline: Double
    let peak: Double
    let minutesToPeak: Int
    /// Minutes from the meal until back within `backMargin` of the baseline after
    /// the peak. nil if it hasn't come back (yet) or the rise was too small to tell.
    let minutesBack: Int?
    let status: Status
    /// Insulin logged within 30 minutes of the meal.
    let insulin: Double?
    /// Readings from 30 minutes before the meal to the end of the window.
    let points: [GlucoseReading]

    var rise: Double { peak - baseline }
    var id: UUID { meal.id }

    static let window: TimeInterval = 3 * 3600
    static let backMargin = 20.0
    /// Longest gap allowed between readings in the window.
    static let maxGap: TimeInterval = 45 * 60

    /// nil when there isn't enough data around the meal.
    static func compute(_ meal: LoggedEvent, readings: [GlucoseReading], events: [LoggedEvent],
                        now: Date = .now) -> MealResponse? {
        guard meal.kind == .meal, meal.text != LowTreatment.eventText, meal.date <= now else { return nil }
        // Baseline: the reading closest to the meal, from 20 min before to 10 min after.
        let near = readings.filter { $0.date.timeIntervalSince(meal.date) >= -20 * 60 && $0.date.timeIntervalSince(meal.date) <= 10 * 60 }
        guard let base = near.min(by: { abs($0.date.timeIntervalSince(meal.date)) < abs($1.date.timeIntervalSince(meal.date)) })
        else { return nil }

        var end = min(meal.date.addingTimeInterval(window), now)
        var status: Status = now >= meal.date.addingTimeInterval(window) ? .complete : .inProgress
        if let next = events.filter({ $0.kind == .meal && $0.id != meal.id && $0.date > meal.date && $0.date < end })
            .map(\.date).min() {
            end = next
            status = .cutShort
        }

        let after = readings.filter { $0.date > base.date && $0.date <= end }.sorted { $0.date < $1.date }
        guard after.count >= 2, end.timeIntervalSince(meal.date) >= 30 * 60 else { return nil }
        // No big holes, and data up to near the end of the window.
        var previous = base.date
        for r in after {
            if r.date.timeIntervalSince(previous) > maxGap { return nil }
            previous = r.date
        }
        if end.timeIntervalSince(previous) > maxGap { return nil }

        let top = after.max { $0.mgdl < $1.mgdl }!
        let peak = max(top.mgdl, base.mgdl)
        let peakDate = top.mgdl > base.mgdl ? top.date : base.date
        var back: Int?
        if peak - base.mgdl > backMargin,
           let r = after.first(where: { $0.date > peakDate && $0.mgdl <= base.mgdl + backMargin }) {
            back = Int(r.date.timeIntervalSince(meal.date) / 60)
        }
        let insulin = events
            .filter { $0.kind == .insulin && abs($0.date.timeIntervalSince(meal.date)) <= 30 * 60 }
            .compactMap(\.amount).reduce(0, +)
        let points = readings.filter { $0.date >= meal.date.addingTimeInterval(-30 * 60) && $0.date <= end }
            .sorted { $0.date < $1.date }

        return MealResponse(meal: meal, baseline: base.mgdl, peak: peak,
                            minutesToPeak: max(0, Int(peakDate.timeIntervalSince(meal.date) / 60)),
                            minutesBack: back, status: status,
                            insulin: insulin > 0 ? insulin : nil, points: points)
    }

    /// Every meal with enough data, newest first.
    static func all(events: [LoggedEvent], readings: [GlucoseReading], now: Date = .now) -> [MealResponse] {
        let sorted = readings.sorted { $0.date < $1.date }
        return events.filter { $0.kind == .meal && $0.text != LowTreatment.eventText }
            .sorted { $0.date > $1.date }
            .compactMap { compute($0, readings: sorted, events: events, now: now) }
    }
}

// MARK: - Insulin and carbs on board

/// Rough estimate of logged insulin and carbs still active. Display only: it
/// assumes every dose is rapid-acting and carbs absorb at a steady rate.
enum OnBoard {
    /// Rapid-acting insulin peaks about 75 minutes after a dose.
    static let insulinPeakMinutes = 75.0

    /// Share of a dose still active `t` minutes later (exponential insulin
    /// curve, as used by oref0 / Loop), for an action time of `duration` minutes.
    static func insulinRemaining(minutes t: Double, duration td: Double) -> Double {
        if t <= 0 { return 1 }
        if t >= td { return 0 }
        let tp = min(insulinPeakMinutes, td * 0.45)
        let tau = tp * (1 - tp / td) / (1 - 2 * tp / td)
        let a = 2 * tau / td
        let s = 1 / (1 - a + (1 + a) * exp(-td / tau))
        let used = s * (1 - a) * ((t * t / (tau * td * (1 - a)) - t / tau - 1) * exp(-t / tau) + 1)
        return min(1, max(0, 1 - used))
    }

    /// Carbs absorb linearly over `duration` minutes.
    static func carbsRemaining(minutes t: Double, duration: Double) -> Double {
        t <= 0 ? 1 : max(0, 1 - t / duration)
    }

    static func insulin(_ events: [LoggedEvent], at now: Date, durationHours: Double) -> Double {
        events.filter { $0.kind == .insulin && $0.date <= now }.reduce(0) { sum, e in
            sum + (e.amount ?? 0) * insulinRemaining(minutes: now.timeIntervalSince(e.date) / 60, duration: durationHours * 60)
        }
    }

    static func carbs(_ events: [LoggedEvent], at now: Date, durationHours: Double) -> Double {
        events.filter { $0.kind == .meal && $0.date <= now }.reduce(0) { sum, e in
            sum + (e.amount ?? 0) * carbsRemaining(minutes: now.timeIntervalSince(e.date) / 60, duration: durationHours * 60)
        }
    }

    /// Total of the doses (or meals) still acting at `now`: what the on-board
    /// bar drains from. Zero when nothing is active.
    static func active(_ kind: LoggedEvent.Kind, _ events: [LoggedEvent], at now: Date, durationHours: Double) -> Double {
        events.filter {
            $0.kind == kind && $0.date <= now && now.timeIntervalSince($0.date) < durationHours * 3600
        }
        .compactMap(\.amount).reduce(0, +)
    }
}

// MARK: - Time-in-range goal

/// One calendar day's time in range.
struct DayResult: Codable, Equatable {
    let day: String
    let percent: Int
    /// 15-minute slots with data (96 is a full day).
    let slots: Int
}

/// Daily time in range against a goal, and the streak of days that met it.
/// History is only kept for 14 days, so finished days are stored separately.
enum RangeGoal {
    /// A day needs 12 hours of data to count.
    static let minimumSlots = 48
    private static let storeKey = "goal.days"
    private static let keepDays = 400

    static func key(_ date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// Time in range per calendar day, from 15-minute slots (same as the Stats page).
    static func days(_ readings: [GlucoseReading], low: Double, high: Double,
                     calendar: Calendar = .current) -> [String: DayResult] {
        var groups: [String: [GlucoseReading]] = [:]
        for r in GlucoseStats.bucketed(readings) { groups[key(r.date, calendar: calendar), default: []].append(r) }
        var results: [String: DayResult] = [:]
        for (day, slots) in groups {
            let inRange = slots.filter { $0.mgdl >= low && $0.mgdl <= high }.count
            results[day] = DayResult(day: day, percent: Int((Double(inRange) / Double(slots.count) * 100).rounded()),
                                     slots: slots.count)
        }
        return results
    }

    /// Days in a row that met the goal, counting back from yesterday. Today
    /// adds one once it has met the goal, but never breaks the streak while it's
    /// still going. Days without enough data are skipped (they neither count
    /// nor break it).
    static func streak(_ results: [String: DayResult], goal: Int, today: Date,
                       calendar: Calendar = .current) -> Int {
        func met(_ r: DayResult?) -> Bool? {
            guard let r, r.slots >= minimumSlots else { return nil }
            return r.percent >= goal
        }
        var count = met(results[key(today, calendar: calendar)]) == true ? 1 : 0
        guard let earliest = results.keys.min() else { return count }
        var day = calendar.date(byAdding: .day, value: -1, to: today)!
        while key(day, calendar: calendar) >= earliest {
            switch met(results[key(day, calendar: calendar)]) {
            case true?: count += 1
            case false?: return count
            case nil: break
            }
            day = calendar.date(byAdding: .day, value: -1, to: day)!
        }
        return count
    }

    /// Merges freshly computed days into stored ones. A stored day is only
    /// replaced by one with at least as much data, since the oldest day in
    /// history loses readings as it ages out.
    static func merge(_ stored: [String: DayResult], _ fresh: [String: DayResult]) -> [String: DayResult] {
        var merged = stored
        for (day, r) in fresh where (merged[day]?.slots ?? -1) <= r.slots { merged[day] = r }
        if merged.count > keepDays {
            for day in merged.keys.sorted().prefix(merged.count - keepDays) { merged[day] = nil }
        }
        return merged
    }

    static func load() -> [String: DayResult] {
        guard let data = AppGroup.defaults.data(forKey: storeKey) else { return [:] }
        return (try? JSONDecoder().decode([String: DayResult].self, from: data)) ?? [:]
    }

    /// Updates the stored days from history and returns them.
    @discardableResult
    static func record(_ readings: [GlucoseReading], low: Double, high: Double) -> [String: DayResult] {
        let merged = merge(load(), days(readings, low: low, high: high))
        if let data = try? JSONEncoder().encode(merged) { AppGroup.defaults.set(data, forKey: storeKey) }
        return merged
    }

    static func clear() { AppGroup.defaults.removeObject(forKey: storeKey) }
}

/// Three rings that fill through the day, like activity rings. Each counts
/// 15-minute slots of today, so they grow as the day goes on and close by the
/// evening on a good day with a sensor that kept reading.
struct DailyRings: Equatable {
    /// In range, as a share of the slots the goal needs (goal % of a full day).
    let range: Double
    /// Slots with data and not below the low, out of `lowFreeTarget`.
    let lowFree: Double
    /// Any slot below the low today: the low-free ring can't close.
    var hadLow = false
    /// Separate dips below the low today, and the 15-minute slots they covered.
    var lowDips = 0
    var lowSlots = 0
    /// Slots that changed ≤ `steadyChange` from the one before, out of `steadyTarget`.
    let steady: Double

    /// 20 hours: leaves room for sensor gaps. Any low at all keeps it open.
    static let lowFreeTarget = 80
    /// 20 hours.
    static let steadyTarget = 80
    /// mg/dL per 15 minutes (1 mg/dL a minute).
    static let steadyChange = 15.0

    var lowFreeClosed: Bool { lowFree >= 1 && !hadLow }
    var allClosed: Bool { range >= 1 && lowFreeClosed && steady >= 1 }

    /// "15m", "1h 30m".
    static func minutesText(_ minutes: Int) -> String {
        minutes < 60 ? L("\(minutes)m") : minutes % 60 == 0 ? L("\(minutes / 60)h") : L("\(minutes / 60)h \(minutes % 60)m")
    }

    /// Hours each ring has counted (15-minute slots).
    static func hours(_ progress: Double, target: Double) -> Double { progress * target / 4 }

    /// Today's rings, from readings of any density (they're averaged into slots).
    static func today(_ readings: [GlucoseReading], low: Double, high: Double, goal: Int,
                      now: Date = .now, calendar: Calendar = .current) -> DailyRings {
        let start = calendar.startOfDay(for: now)
        let slots = GlucoseStats.bucketed(readings.filter { $0.date >= start && $0.date <= now })
        let inRange = slots.filter { $0.mgdl >= low && $0.mgdl <= high }.count
        let lowFree = slots.filter { $0.mgdl >= low }.count
        var steady = 0
        for (a, b) in zip(slots, slots.dropFirst())
        where b.date.timeIntervalSince(a.date) <= 15 * 60 + 1 && abs(b.mgdl - a.mgdl) <= steadyChange {
            steady += 1
        }
        // A dip is a run of low slots; a slot back in range (or a gap) ends it.
        var dips = 0
        var previousLow: GlucoseReading?
        for slot in slots {
            guard slot.mgdl < low else { previousLow = nil; continue }
            if let previousLow, slot.date.timeIntervalSince(previousLow.date) <= 15 * 60 + 1 {} else { dips += 1 }
            previousLow = slot
        }
        let rangeTarget = max(Double(goal) / 100 * 96, 1)
        return DailyRings(range: Double(inRange) / rangeTarget,
                          lowFree: Double(lowFree) / Double(lowFreeTarget),
                          hadLow: lowFree < slots.count,
                          lowDips: dips,
                          lowSlots: slots.count - lowFree,
                          steady: Double(steady) / Double(steadyTarget))
    }

    /// Celebrate once per day.
    private static let celebratedKey = "rings.celebrated"
    static func shouldCelebrate(_ rings: DailyRings, now: Date = .now,
                                defaults: UserDefaults = AppGroup.defaults) -> Bool {
        guard rings.allClosed else { return false }
        let today = RangeGoal.key(now)
        guard defaults.string(forKey: celebratedKey) != today else { return false }
        defaults.set(today, forKey: celebratedKey)
        return true
    }
}


/// Last 7 days against the 7 before, for the recap cards.
struct WeekRecap: Equatable {
    struct Day: Equatable { let date: Date; let percent: Int }

    let inRange: Int
    let previousInRange: Int?
    let best: Day?
    /// Each calendar day of the week with 12 hours of data, oldest first.
    let days: [Day]
    /// Longest stretch without a reading below the low (gaps up to 30 min don't break it).
    let longestLowFree: TimeInterval
    let lows: Int
    let previousLows: Int?

    /// Needs 12 hours of data in the week.
    init?(_ readings: [GlucoseReading], low: Double, high: Double, now: Date = .now, calendar: Calendar = .current) {
        let weekStart = now.addingTimeInterval(-7 * 86_400)
        let slots = GlucoseStats.bucketed(readings.filter { $0.date > weekStart && $0.date <= now })
        guard slots.count >= RangeGoal.minimumSlots else { return nil }
        func percent(_ s: [GlucoseReading]) -> Int {
            Int((Double(s.filter { $0.mgdl >= low && $0.mgdl <= high }.count) / Double(max(s.count, 1)) * 100).rounded())
        }
        inRange = percent(slots)
        lows = GlucoseStats.lowEpisodes(slots, low: low).count

        let before = GlucoseStats.bucketed(readings.filter {
            $0.date > weekStart.addingTimeInterval(-7 * 86_400) && $0.date <= weekStart
        })
        let hasBefore = before.count >= RangeGoal.minimumSlots
        previousInRange = hasBefore ? percent(before) : nil
        previousLows = hasBefore ? GlucoseStats.lowEpisodes(before, low: low).count : nil

        // Best full-enough day.
        let byDay = Dictionary(grouping: slots) { calendar.startOfDay(for: $0.date) }
        days = byDay.filter { $0.value.count >= RangeGoal.minimumSlots }
            .map { Day(date: $0.key, percent: percent($0.value)) }
            .sorted { $0.date < $1.date }
        best = days.max { ($0.percent, $0.date) < ($1.percent, $1.date) }

        var longest: TimeInterval = 0
        var runStart: Date?
        var last: Date?
        for r in slots {
            let gapBreaks = last.map { r.date.timeIntervalSince($0) > 30 * 60 } ?? false
            if r.mgdl < low || gapBreaks {
                if let start = runStart, let end = last { longest = max(longest, end.timeIntervalSince(start) + 15 * 60) }
                runStart = r.mgdl < low ? nil : r.date
            } else if runStart == nil {
                runStart = r.date
            }
            last = r.date
        }
        if let start = runStart, let end = last { longest = max(longest, end.timeIntervalSince(start) + 15 * 60) }
        longestLowFree = longest
    }
}

/// Average glucose per hour of day for each of the last `days` days, oldest
/// day first: the day × hour grid. nil where there's no data.
enum HourGrid {
    static func cells(_ readings: [GlucoseReading], days: Int = 7, now: Date = .now,
                      calendar: Calendar = .current) -> [[Double?]] {
        let today = calendar.startOfDay(for: now)
        let first = calendar.date(byAdding: .day, value: -(days - 1), to: today)!
        var sums = Array(repeating: Array(repeating: (0.0, 0), count: 24), count: days)
        for r in readings where r.date >= first && r.date <= now {
            guard let d = calendar.dateComponents([.day], from: first, to: calendar.startOfDay(for: r.date)).day,
                  (0..<days).contains(d) else { continue }
            let h = calendar.localClock(r.date).hour
            sums[d][h].0 += r.mgdl
            sums[d][h].1 += 1
        }
        return sums.map { row in row.map { $0.1 > 0 ? $0.0 / Double($0.1) : nil } }
    }
}

// MARK: - Steadiness

/// How much today has swung, from the coefficient of variation of today's
/// 15-minute slots. Under 20% reads as smooth; over 36% (the usual
/// stability limit) as bumpy.
enum Steadiness: Equatable {
    case smooth, someSwings, bumpy

    static let minimumSlots = 8

    init(cv: Double) {
        self = cv <= 20 ? .smooth : cv <= 36 ? .someSwings : .bumpy
    }

    var label: String {
        switch self {
        case .smooth: return L("Smooth day")
        case .someSwings: return L("Some swings")
        case .bumpy: return L("Bumpy day")
        }
    }

    /// CV of today's slots so far; nil with under 2 hours of data.
    static func todayCV(_ readings: [GlucoseReading], now: Date = .now, calendar: Calendar = .current) -> Double? {
        let start = calendar.startOfDay(for: now)
        let slots = GlucoseStats.bucketed(readings.filter { $0.date >= start && $0.date <= now })
        guard slots.count >= minimumSlots,
              let stats = GlucoseStats(slots, low: 0, high: .infinity) else { return nil }
        return stats.cv
    }

    struct Day: Equatable {
        /// Midnight.
        let date: Date
        let cv: Double
    }

    /// A day needs this many 15-minute slots (8 h) to get a score.
    static let dayMinimumSlots = 32

    /// CV of each day with enough data over the last `days` days, oldest first.
    /// Today counts once it has enough.
    static func daily(_ readings: [GlucoseReading], days: Int = 14, now: Date = .now,
                      calendar: Calendar = .current) -> [Day] {
        let today = calendar.startOfDay(for: now)
        guard let from = calendar.date(byAdding: .day, value: -(days - 1), to: today) else { return [] }
        let slots = GlucoseStats.bucketed(readings.filter { $0.date >= from && $0.date <= now })
        return Dictionary(grouping: slots) { calendar.startOfDay(for: $0.date) }
            .compactMap { day, list -> Day? in
                guard list.count >= dayMinimumSlots,
                      let stats = GlucoseStats(list, low: 0, high: .infinity) else { return nil }
                return Day(date: day, cv: stats.cv)
            }
            .sorted { $0.date < $1.date }
    }

    /// CV over the whole period, from the same slots.
    static func overall(_ readings: [GlucoseReading], days: Int = 14, now: Date = .now,
                        calendar: Calendar = .current) -> Double? {
        let today = calendar.startOfDay(for: now)
        guard let from = calendar.date(byAdding: .day, value: -(days - 1), to: today) else { return nil }
        let slots = GlucoseStats.bucketed(readings.filter { $0.date >= from && $0.date <= now })
        guard slots.count >= dayMinimumSlots else { return nil }
        return GlucoseStats(slots, low: 0, high: .infinity)?.cv
    }
}

// MARK: - Hour grid standouts

extension HourGrid {
    struct Standouts: Equatable {
        /// Hour with the most days in range (ties: the least spread).
        var steadiest: Int?
        /// Hour most often out of range, and whether that's mostly high.
        var worst: Int?
        var worstIsHigh = true
    }

    /// Needs at least 3 in-range days for a steadiest hour and 2 out-of-range
    /// days for a worst one.
    static func standouts(_ cells: [[Double?]], low: Double, high: Double) -> Standouts {
        var result = Standouts()
        var best: (hour: Int, inRange: Int, spread: Double)?
        var worst: (hour: Int, count: Int, highs: Int)?
        for h in 0..<24 {
            let values = cells.compactMap { $0.indices.contains(h) ? $0[h] : nil }
            guard !values.isEmpty else { continue }
            let inRange = values.filter { $0 >= low && $0 <= high }.count
            let highs = values.filter { $0 > high }.count
            let lows = values.filter { $0 < low }.count
            let mean = values.reduce(0, +) / Double(values.count)
            let spread = (values.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(values.count)).squareRoot()
            if inRange >= 3, best.map({ inRange > $0.inRange || (inRange == $0.inRange && spread < $0.spread) }) ?? true {
                best = (h, inRange, spread)
            }
            if highs + lows >= 2, worst.map({ highs + lows > $0.count }) ?? true {
                worst = (h, highs + lows, highs)
            }
        }
        result.steadiest = best?.hour
        if let worst {
            result.worst = worst.hour
            result.worstIsHigh = worst.highs * 2 >= worst.count
        }
        if result.worst == result.steadiest { result.steadiest = nil }
        return result
    }
}

// MARK: - Sensor warm-up

extension SensorInfo {
    /// 0…1 through the warm-up; nil once it's over (or before it started).
    func warmupProgress(at now: Date = .now) -> Double? {
        guard now >= activated, now < warmupEnds, warmupMinutes > 0 else { return nil }
        return now.timeIntervalSince(activated) / warmupEnds.timeIntervalSince(activated)
    }
}
