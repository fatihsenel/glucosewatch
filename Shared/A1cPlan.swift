import Foundation

/// A lab HbA1c result, with how far it sat from GMI over the 90 days before it.
struct A1cLab: Codable, Equatable, Identifiable {
    var id: Date { date }
    let percent: Double
    let date: Date
    /// Lab minus GMI; nil when there wasn't enough data before the lab date.
    let offset: Double?
}

/// Lab results, the next lab date and the A1c goal (App Group, shared with the complications).
enum A1cPlan {
    private static var defaults: UserDefaults { AppGroup.defaults }
    private static let labsKey = "a1c.labs", nextKey = "a1c.nextLab", goalKey = "a1c.goal"
    /// They belong to the person followed (see `PersonData`).
    static let keys = [labsKey, nextKey, goalKey]

    static func clear() { keys.forEach { defaults.removeObject(forKey: $0) } }
    /// A lab's offset is used for a year; red cell turnover drifts after that.
    static let offsetLifetime: TimeInterval = 365 * 86_400
    /// Offsets beyond this are more likely a typo or an odd period than a real gap.
    static let maxOffset = 1.5
    /// Days of recent data the forecast assumes will carry on.
    static let recentDays = 14.0

    static var labs: [A1cLab] {
        get {
            guard let data = defaults.data(forKey: labsKey) else { return [] }
            return ((try? JSONDecoder().decode([A1cLab].self, from: data)) ?? []).sorted { $0.date < $1.date }
        }
        set { defaults.set(try? JSONEncoder().encode(newValue.sorted { $0.date < $1.date }), forKey: labsKey) }
    }

    /// Adds (or replaces, same day) a lab result, matching it against the data before it.
    @discardableResult
    static func addLab(percent: Double, date: Date, slots: [GlucoseReading], calendar: Calendar = .current) -> A1cLab {
        let lab = A1cLab(percent: percent, date: date, offset: offset(lab: percent, date: date, slots: slots))
        labs = labs.filter { !calendar.isDate($0.date, inSameDayAs: date) } + [lab]
        return lab
    }

    static func removeLab(_ lab: A1cLab) { labs = labs.filter { $0 != lab } }

    static var nextLab: Date? {
        get { defaults.object(forKey: nextKey) as? Date }
        set { defaults.set(newValue, forKey: nextKey) }
    }

    /// Goal in percent; nil when off.
    static var goal: Double? {
        get { defaults.object(forKey: goalKey) as? Double }
        set { defaults.set(newValue, forKey: goalKey) }
    }

    /// Lab minus GMI over the 90 days before `date`; nil with under 14 days of data there.
    static func offset(lab percent: Double, date: Date, slots: [GlucoseReading]) -> Double? {
        guard let e = A1cEstimate(slots: slots, now: date), e.confidence != .early else { return nil }
        return min(maxOffset, max(-maxOffset, percent - e.percent))
    }

    /// The newest lab offset still in use.
    static func currentOffset(_ labs: [A1cLab], now: Date) -> A1cLab? {
        labs.filter { $0.offset != nil && $0.date <= now && now.timeIntervalSince($0.date) <= offsetLifetime }
            .max { $0.date < $1.date }
    }

    /// Mean of the last 14 days of slots; nil with under 3 days of data.
    static func recentMean(_ slots: [GlucoseReading], now: Date) -> Double? {
        let recent = slots.filter { $0.date > now.addingTimeInterval(-recentDays * 86_400) && $0.date <= now }
        guard Double(recent.count) >= 3 * A1cEstimate.slotsPerDay else { return nil }
        return recent.map(\.mgdl).reduce(0, +) / Double(recent.count)
    }

    /// The parts of the weighted mean at `date` (up to 90 days ahead): the data
    /// already in its window, and the weight of the days still to come, in slots.
    private static func window(_ slots: [GlucoseReading], now: Date, until date: Date)
        -> (sum: Double, weight: Double, future: Double) {
        let since = date.addingTimeInterval(-Double(A1cEstimate.days) * 86_400)
        var sum = 0.0, weight = 0.0
        for r in slots where r.date > since && r.date <= now {
            let w = A1cEstimate.weight(age: date.timeIntervalSince(r.date))
            sum += w * r.mgdl
            weight += w
        }
        // ∫ (1 − a/L) da over the ages the coming days will have on `date`.
        let ahead = max(0, date.timeIntervalSince(now))
        let lifespan = A1cEstimate.lifespanDays * 86_400
        let future = (ahead - ahead * ahead / (2 * lifespan)) / HistoryStore.slot
        return (sum, weight, future)
    }

    /// GMI expected on `date` if glucose stays at `mean` until then.
    static func forecast(_ slots: [GlucoseReading], now: Date, until date: Date, mean: Double) -> Double? {
        guard date > now, date.timeIntervalSince(now) <= Double(A1cEstimate.days) * 86_400 else { return nil }
        let w = window(slots, now: now, until: date)
        guard w.weight + w.future > 0 else { return nil }
        return A1cEstimate.gmi((w.sum + w.future * mean) / (w.weight + w.future))
    }

    /// Average glucose (mg/dL) to keep from now on to reach `goal` (lab percent):
    /// by `date` when there's a next lab, otherwise for good.
    static func neededMean(goal: Double, offset: Double, slots: [GlucoseReading], now: Date, by date: Date?) -> Double {
        let target = (goal - offset - 3.31) / 0.02392
        guard let date, date > now, date.timeIntervalSince(now) <= Double(A1cEstimate.days) * 86_400 else { return target }
        let w = window(slots, now: now, until: date)
        guard w.future > 0 else { return target }
        return (target * (w.weight + w.future) - w.sum) / w.future
    }
}

/// Everything the A1c card, screen, complication and reports show.
struct A1cSummary {
    let estimate: A1cEstimate
    /// The lab whose offset is applied.
    let calibration: A1cLab?
    let lastLab: A1cLab?
    let nextLab: Date?
    /// Expected lab result on `nextLab`, adjusted.
    let forecast: Double?
    let goal: Double?
    /// Average to keep (mg/dL) to reach the goal.
    let neededMean: Double?
    /// Last 14 days' average (mg/dL).
    let recentMean: Double?

    var offset: Double { calibration?.offset ?? 0 }
    /// The estimate, adjusted to the lab when there is one.
    var percent: Double { estimate.percent + offset }
    var mmolPerMol: Double { (percent - 2.15) * 10.929 }
    var onTrack: Bool? {
        guard let neededMean, let recentMean else { return nil }
        return recentMean <= neededMean
    }

    init?(slots: [GlucoseReading], now: Date, labs: [A1cLab], nextLab: Date?, goal: Double?) {
        guard let estimate = A1cEstimate(slots: slots, now: now) else { return nil }
        self.estimate = estimate
        calibration = A1cPlan.currentOffset(labs, now: now)
        lastLab = labs.filter { $0.date <= now }.max { $0.date < $1.date }
        let offset = calibration?.offset ?? 0
        let upcoming = nextLab.flatMap { $0 > now ? $0 : nil }
        self.nextLab = upcoming
        let recent = A1cPlan.recentMean(slots, now: now)
        recentMean = recent
        forecast = upcoming.flatMap { date in
            recent.flatMap { A1cPlan.forecast(slots, now: now, until: date, mean: $0) }
        }.map { $0 + offset }
        self.goal = goal
        neededMean = goal.map { A1cPlan.neededMean(goal: $0, offset: offset, slots: slots, now: now, by: upcoming) }
    }

    /// From the stored history and settings.
    static func current(now: Date = .now) -> A1cSummary? {
        A1cSummary(slots: HistoryStore.slots(days: A1cEstimate.days, now: now), now: now,
                   labs: A1cPlan.labs, nextLab: A1cPlan.nextLab, goal: A1cPlan.goal)
    }
}

/// One average per day for a year, so the A1c estimate can be traced back past
/// the 90-day archive. Stored as [day start, mean, slots] triples (~10 KB).
enum DailyLog {
    struct Day: Equatable {
        let start: Date
        let mean: Double
        let slots: Int
    }

    static let keepDays = 400
    /// Overridable for tests.
    static var url: URL? = FileManager.default
        .containerURL(forSecurityApplicationGroupIdentifier: AppGroup.id)?.appendingPathComponent("daily.json")

    static func load() -> [Day] {
        guard let url, let data = try? Data(contentsOf: url),
              let rows = try? JSONDecoder().decode([[Double]].self, from: data) else { return [] }
        return rows.compactMap { $0.count == 3 ? Day(start: Date(timeIntervalSince1970: $0[0]), mean: $0[1], slots: Int($0[2])) : nil }
    }

    private static func save(_ days: [Day]) {
        guard let url else { return }
        let rows = days.map { [$0.start.timeIntervalSince1970, ($0.mean * 10).rounded() / 10, Double($0.slots)] }
        if let data = try? JSONEncoder().encode(rows) { try? data.write(to: url, options: .atomic) }
    }

    /// Rewrites the days `slots` touch (whole days from the slots given), and
    /// on first use takes everything in them. Drops days older than `keepDays`.
    static func update(with slots: [GlucoseReading], from: Date?, now: Date = .now, calendar: Calendar = .current) {
        var days = Dictionary(load().map { ($0.start, $0) }, uniquingKeysWith: { $1 })
        let first = days.isEmpty ? Date.distantPast : calendar.startOfDay(for: from ?? now)
        let grouped = Dictionary(grouping: slots.filter { $0.date >= first }) { calendar.startOfDay(for: $0.date) }
        for (start, list) in grouped {
            days[start] = Day(start: start, mean: list.map(\.mgdl).reduce(0, +) / Double(list.count), slots: list.count)
        }
        let oldest = now.addingTimeInterval(-Double(keepDays) * 86_400)
        save(days.values.filter { $0.start >= oldest }.sorted { $0.start < $1.start })
    }

    static func clear() { if let url { try? FileManager.default.removeItem(at: url) } }

    /// The A1c estimate (GMI + `offset`) at the end of each week over the last
    /// `weeks`, from daily means; weeks with under 14 days of data are left out.
    static func trail(_ days: [Day], now: Date, weeks: Int = 52, offset: Double = 0) -> [(date: Date, percent: Double)] {
        (0..<weeks).reversed().compactMap { back -> (date: Date, percent: Double)? in
            let end = now.addingTimeInterval(-Double(back) * 7 * 86_400)
            let since = end.addingTimeInterval(-Double(A1cEstimate.days) * 86_400)
            var sum = 0.0, weight = 0.0, slots = 0
            for d in days where d.start > since && d.start <= end {
                // A day's slots sit around its middle.
                let w = A1cEstimate.weight(age: max(0, end.timeIntervalSince(d.start) - 43_200)) * Double(d.slots)
                sum += w * d.mean
                weight += w
                slots += d.slots
            }
            guard Double(slots) >= A1cEstimate.reliableDays * A1cEstimate.slotsPerDay, weight > 0 else { return nil }
            return (end, A1cEstimate.gmi(sum / weight) + offset)
        }
    }
}

enum A1cWidgetKind {
    static let kind = "GlucoseA1c"
    /// The Smart Stack card around the lab (watchOS 26).
    static let moment = "GlucoseA1cMoment"
}
