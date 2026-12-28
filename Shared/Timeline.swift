import Foundation

/// Breaks in the readings, so charts don't draw a smooth line across a sensor dropout.
enum ReadingGaps {
    /// History arrives every 15 minutes, so anything longer than this is missing data.
    static let breakAfter: TimeInterval = 25 * 60
    /// Shorter gaps get the dashed bridge but no label.
    static let labelFrom: TimeInterval = 45 * 60

    struct Gap: Equatable {
        let from: GlucoseReading
        let to: GlucoseReading
        var length: TimeInterval { to.date.timeIntervalSince(from.date) }
        var middle: Date { from.date.addingTimeInterval(length / 2) }
    }

    /// Runs of readings with no gap inside them. Input must be oldest first.
    static func segments(_ readings: [GlucoseReading], breakAfter: TimeInterval = breakAfter) -> [[GlucoseReading]] {
        var result: [[GlucoseReading]] = []
        for r in readings {
            if let last = result.last?.last, r.date.timeIntervalSince(last.date) <= breakAfter {
                result[result.count - 1].append(r)
            } else {
                result.append([r])
            }
        }
        return result
    }

    static func gaps(_ readings: [GlucoseReading], breakAfter: TimeInterval = breakAfter) -> [Gap] {
        zip(readings, readings.dropFirst()).compactMap { a, b in
            b.date.timeIntervalSince(a.date) > breakAfter ? Gap(from: a, to: b) : nil
        }
    }

    /// "45m", "1h 20m", "3h".
    static func label(_ length: TimeInterval) -> String {
        let minutes = Int((length / 60).rounded())
        let h = minutes / 60, m = minutes % 60
        if h == 0 { return L("\(m)m") }
        return m == 0 ? L("\(h)h") : L("\(h)h \(m)m")
    }
}

/// The last few days as small tiles: each day's 15-minute curve and its time in range.
enum WeekMosaic {
    struct Day: Equatable {
        let start: Date
        let slots: [GlucoseReading]
        /// Nil without enough data to say (under 2 hours).
        let inRange: Double?
    }

    static let minimumSlots = 8

    /// Good from 70 % in range (the usual target), fair from 50 %.
    enum Grade: Equatable { case good, fair, poor, none }

    static func grade(_ inRange: Double?) -> Grade {
        guard let share = inRange else { return .none }
        return share >= 0.7 ? .good : share >= 0.5 ? .fair : .poor
    }

    /// `count` calendar days ending today, oldest first.
    static func days(_ readings: [GlucoseReading], now: Date, low: Double, high: Double,
                     count: Int = 7, calendar: Calendar = .current) -> [Day] {
        let today = calendar.startOfDay(for: now)
        let slots = GlucoseStats.bucketed(readings)
        return (0..<count).reversed().compactMap { back in
            guard let start = calendar.date(byAdding: .day, value: -back, to: today),
                  let end = calendar.date(byAdding: .day, value: 1, to: start) else { return nil }
            let day = slots.filter { $0.date >= start && $0.date < end }
            let inRange = day.count >= minimumSlots
                ? Double(day.filter { $0.mgdl >= low && $0.mgdl <= high }.count) / Double(day.count)
                : nil
            return Day(start: start, slots: day, inRange: inRange)
        }
    }
}

/// One day's readings for the replay: the frames the Crown steps through.
enum DayReplay {
    /// The day's readings, oldest first. Today stops at the latest reading.
    static func frames(_ readings: [GlucoseReading], day: Date, calendar: Calendar = .current) -> [GlucoseReading] {
        let start = calendar.startOfDay(for: day)
        guard let end = calendar.date(byAdding: .day, value: 1, to: start) else { return [] }
        return readings.filter { $0.date >= start && $0.date < end }.sorted { $0.date < $1.date }
    }

    /// Readings in the half hour before frame `index`, for the dial's tail.
    static func tail(_ frames: [GlucoseReading], at index: Int, window: TimeInterval) -> [GlucoseReading] {
        guard frames.indices.contains(index) else { return [] }
        let now = frames[index].date
        return frames[..<index].filter { $0.date >= now.addingTimeInterval(-window) }
    }

    /// Whole replay takes about this long, whatever the number of readings.
    static let playLength: TimeInterval = 12

    static func step(frameCount: Int) -> TimeInterval {
        max(playLength / Double(max(frameCount, 1)), 0.03)
    }
}

/// The morning card: last night, shown once on the first open after the night ends.
enum MorningCard {
    static let shownKey = "morningCard.lastNight"
    static let enabledKey = "morningCard.enabled"
    /// Only this long after the night ends; later, the Stats card has it.
    static let showWithin: TimeInterval = 5 * 3600

    /// The night to show, if it's due and wasn't shown already.
    static func due(now: Date, start: Int, end: Int, lastShown: String?,
                    calendar: Calendar = .current, sleeps: [DateInterval] = []) -> DateInterval? {
        guard let night = NightSummary.lastNight(before: now, start: start, end: end, calendar: calendar, sleeps: sleeps),
              now.timeIntervalSince(night.end) < showWithin,
              lastShown != key(night, calendar: calendar) else { return nil }
        return night
    }

    static func key(_ night: DateInterval, calendar: Calendar = .current) -> String {
        RangeGoal.key(night.end, calendar: calendar)
    }
}

/// The trend arrow's tilt from the measured rate, instead of five fixed steps.
enum TrendNeedle {
    /// At this rate (mg/dL per minute) the arrow points straight up or down.
    static let fullTilt = 3.0
    /// Below this the arrow stays level and still.
    static let steady = 0.3

    /// Rotation for an `arrow.right` symbol: negative tilts up.
    static func degrees(rate: Double) -> Double {
        -min(max(rate / fullTilt, -1), 1) * 90
    }
}

/// Time of day for the main page's background.
enum SkyPhase: Equatable {
    case dawn, day, dusk, night

    static func at(_ date: Date, calendar: Calendar = .current) -> SkyPhase {
        switch calendar.component(.hour, from: date) {
        case 5..<8: return .dawn
        case 8..<17: return .day
        case 17..<21: return .dusk
        default: return .night
        }
    }
}

/// Stretches below or above the target range: when, how long, how far.
enum Episodes {
    enum Kind: Hashable { case low, high }

    struct Episode: Hashable {
        let kind: Kind
        let start: Date
        /// The first reading back in range, or the last one out of it.
        let end: Date
        /// Lowest reading of a low, highest of a high.
        let extreme: GlucoseReading
        /// Still going at the latest reading.
        let ongoing: Bool
        var length: TimeInterval { end.timeIntervalSince(start) }
    }

    /// Shorter dips or spikes are left out, unless a low went urgent.
    static let minimumLength: TimeInterval = 15 * 60
    static let urgentLow = 55.0
    /// Back in range for less than this, then out again the same way: one episode.
    static let mergeWithin: TimeInterval = 15 * 60

    /// Readings oldest first. A sensor gap ends an episode at its last reading.
    static func find(_ readings: [GlucoseReading], low: Double, high: Double, now: Date,
                     breakAfter: TimeInterval = ReadingGaps.breakAfter) -> [Episode] {
        var raw: [Episode] = []
        var kind: Kind?
        var start = Date.distantPast
        var last: GlucoseReading?
        var extreme: GlucoseReading?

        func close(end: Date, ongoing: Bool) {
            guard let k = kind, let x = extreme else { return }
            raw.append(Episode(kind: k, start: start, end: end, extreme: x, ongoing: ongoing))
            kind = nil
            extreme = nil
        }

        for r in readings {
            let k: Kind? = r.mgdl < low ? .low : r.mgdl > high ? .high : nil
            if kind != nil, let previous = last, r.date.timeIntervalSince(previous.date) > breakAfter {
                close(end: previous.date, ongoing: false)
            }
            if let k {
                if kind != k {
                    if kind != nil { close(end: r.date, ongoing: false) }
                    kind = k
                    start = r.date
                    extreme = r
                } else if let x = extreme, k == .low ? r.mgdl < x.mgdl : r.mgdl > x.mgdl {
                    extreme = r
                }
            } else if kind != nil {
                close(end: r.date, ongoing: false)
            }
            last = r
        }
        if let previous = last, kind != nil {
            close(end: previous.date, ongoing: now.timeIntervalSince(previous.date) <= breakAfter)
        }

        // A reading hovering at the limit flips in and out: join those.
        var merged: [Episode] = []
        for e in raw {
            if let prev = merged.last, prev.kind == e.kind, e.start.timeIntervalSince(prev.end) < mergeWithin {
                let extreme = (e.kind == .low ? e.extreme.mgdl < prev.extreme.mgdl : e.extreme.mgdl > prev.extreme.mgdl)
                    ? e.extreme : prev.extreme
                merged[merged.count - 1] = Episode(kind: e.kind, start: prev.start, end: e.end,
                                                   extreme: extreme, ongoing: e.ongoing)
            } else {
                merged.append(e)
            }
        }
        return merged.filter { $0.length >= minimumLength || ($0.kind == .low && $0.extreme.mgdl < urgentLow) || $0.ongoing }
    }
}

/// Extra layers on the History chart.
enum ChartLayers {
    /// The reading closest to `date`, if one is within `within`.
    static func reading(near date: Date, in points: [GlucoseReading], within: TimeInterval = 20 * 60) -> GlucoseReading? {
        guard let r = points.min(by: { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }),
              abs(r.date.timeIntervalSince(date)) <= within else { return nil }
        return r
    }

    /// Dot area for an insulin dose: bigger doses stand out, capped at 20 units.
    static func doseSize(_ units: Double) -> Double { 30 + min(max(units, 0), 20) * 10 }

    /// A value sampled every `step` from `from` to `to`, nil when it's zero throughout.
    static func curve(from: Date, to: Date, step: TimeInterval = 5 * 60,
                      _ value: (Date) -> Double) -> [(date: Date, value: Double)]? {
        guard to > from else { return nil }
        let points = stride(from: from.timeIntervalSince1970, through: to.timeIntervalSince1970, by: step).map {
            let d = Date(timeIntervalSince1970: $0)
            return (date: d, value: value(d))
        }
        return points.contains { $0.value > 0.01 } ? points : nil
    }
}

/// The one-time "sensor ready" moment when a new sensor's first readings arrive.
enum SensorReady {
    static let shownKey = "sensor.readyShown"
    /// Opening the app later than this after warm-up, it's old news.
    static let showWithin: TimeInterval = 6 * 3600

    static func id(_ sensor: SensorInfo) -> String {
        sensor.serial ?? String(Int(sensor.activated.timeIntervalSince1970))
    }

    static func due(_ sensor: SensorInfo?, current: GlucoseReading, now: Date, shown: String?) -> Bool {
        guard let sensor, now >= sensor.warmupEnds,
              now.timeIntervalSince(sensor.warmupEnds) < showWithin,
              current.date >= sensor.activated,
              shown != id(sensor) else { return false }
        return true
    }
}

/// Past low treatments: where each started and how long the climb back took.
enum TreatmentHistory {
    struct Item: Hashable {
        let date: Date
        let carbs: Double?
        /// Reading at the time of treating.
        let start: Double?
        /// First reading back at or above the low target.
        let backInRange: Date?
        /// Lowest reading between treating and getting back in range.
        let lowest: Double?
        /// Another treatment followed within `repeatWithin`.
        let repeated: Bool
        /// Not back yet, and still within the follow-up window.
        let recovering: Bool

        var minutes: Int? { backInRange.map { Int(($0.timeIntervalSince(date) / 60).rounded()) } }
    }

    static let followFor: TimeInterval = 2 * 3600
    static let repeatWithin: TimeInterval = 45 * 60

    static func isTreatment(_ e: LoggedEvent) -> Bool {
        e.kind == .meal && e.text == LowTreatment.eventText
    }

    /// Newest first.
    static func items(_ events: [LoggedEvent], readings: [GlucoseReading], low: Double, now: Date) -> [Item] {
        let treatments = events.filter(isTreatment).sorted { $0.date < $1.date }
        return treatments.enumerated().map { i, e in
            let after = readings.filter { $0.date > e.date && $0.date <= e.date.addingTimeInterval(followFor) }
            let back = after.first { $0.mgdl >= low }
            let until = back?.date ?? e.date.addingTimeInterval(followFor)
            let lowest = ([ChartLayers.reading(near: e.date, in: readings, within: 10 * 60)].compactMap { $0 }
                          + after.filter { $0.date <= until }).map(\.mgdl).min()
            let next = treatments.indices.contains(i + 1) ? treatments[i + 1].date : nil
            return Item(date: e.date, carbs: e.amount,
                        start: ChartLayers.reading(near: e.date, in: readings, within: 10 * 60)?.mgdl,
                        backInRange: back?.date, lowest: lowest,
                        repeated: next.map { $0.timeIntervalSince(e.date) <= repeatWithin } ?? false,
                        recovering: back == nil && now.timeIntervalSince(e.date) < followFor)
        }
        .reversed()
    }

    /// Middle value of the recovery times, minutes.
    static func typicalMinutes(_ items: [Item]) -> Int? {
        let m = items.compactMap(\.minutes).sorted()
        guard !m.isEmpty else { return nil }
        return m.count % 2 == 1 ? m[m.count / 2] : (m[m.count / 2 - 1] + m[m.count / 2]) / 2
    }
}

// MARK: - Low-free streak

/// How long since the last low, with the next milestone to aim for.
enum LowFree {
    static let milestones: [Double] = [1, 3, 7, 14, 30, 60, 90]

    struct Run: Equatable {
        /// End of the last low, or the start of the data when there was none.
        let since: Date
        /// No low anywhere in the data: the run is at least this long.
        let atLeast: Bool
        let length: TimeInterval
        var days: Int { Int(length / 86_400) }
        var hours: Int { Int(length / 3600) }

        /// Next milestone in days, and how far along to it (0–1).
        var next: (days: Double, progress: Double) {
            let d = length / 86_400
            let goal = LowFree.milestones.first { $0 > d } ?? (d / 30).rounded(.down) * 30 + 30
            let previous = LowFree.milestones.last { $0 <= d } ?? 0
            return (goal, min(max((d - previous) / (goal - previous), 0), 1))
        }
    }

    /// Nil with under an hour of data.
    static func run(_ readings: [GlucoseReading], low: Double, now: Date) -> Run? {
        let sorted = readings.filter { $0.date <= now }.sorted { $0.date < $1.date }
        guard let first = sorted.first, now.timeIntervalSince(first.date) >= 3600 else { return nil }
        guard let lastLow = sorted.lastIndex(where: { $0.mgdl < low }) else {
            return Run(since: first.date, atLeast: true, length: now.timeIntervalSince(first.date))
        }
        // The low ends at the next reading back above it; still low means a run of zero.
        guard sorted.indices.contains(lastLow + 1) else { return Run(since: now, atLeast: false, length: 0) }
        let end = sorted[lastLow + 1].date
        return Run(since: end, atLeast: false, length: now.timeIntervalSince(end))
    }
}

// MARK: - Day-end celebration

/// A one-time cheer on the first open after a good day.
enum DayEnd {
    static let shownKey = "dayEnd.lastShown"
    static let enabledKey = "dayEnd.enabled"

    enum Reason: Equatable {
        case goal(percent: Int, noLows: Bool)
        case noLows(percent: Int)
    }

    /// Yesterday's result, if it earned a cheer and hasn't had one.
    static func due(readings: [GlucoseReading], low: Double, high: Double, goal: Int,
                    now: Date, lastShown: String?, calendar: Calendar = .current) -> (day: String, reason: Reason)? {
        let today = calendar.startOfDay(for: now)
        guard let yesterday = calendar.date(byAdding: .day, value: -1, to: today) else { return nil }
        let key = RangeGoal.key(yesterday, calendar: calendar)
        guard key != lastShown else { return nil }
        let slots = GlucoseStats.bucketed(readings.filter { $0.date >= yesterday && $0.date < today })
        guard slots.count >= RangeGoal.minimumSlots else { return nil }
        let percent = Int((Double(slots.filter { $0.mgdl >= low && $0.mgdl <= high }.count) / Double(slots.count) * 100).rounded())
        let noLows = !slots.contains { $0.mgdl < low }
        if percent >= goal { return (key, .goal(percent: percent, noLows: noLows)) }
        if noLows { return (key, .noLows(percent: percent)) }
        return nil
    }
}

// MARK: - Typical band

/// Your usual range for each half-hour (the middle 50% of the previous 14 days),
/// to shade behind today's line.
enum TypicalBand {
    /// Fewer days than this and "usual" doesn't mean much yet.
    static let minimumDays = 3

    struct Band: Equatable {
        /// Half-hour index of the day (0..<48) to 25th and 75th percentile, mg/dL.
        let bins: [Int: ClosedRange<Double>]

        func range(at date: Date, calendar: Calendar = .current) -> ClosedRange<Double>? {
            let c = calendar.localClock(date)
            return bins[(c.hour * 60 + c.minute) / AGP.binMinutes]
        }

        /// Points every `step` from `from` to `to`, skipping hours with no usual.
        func points(from: Date, to: Date, step: TimeInterval = 15 * 60,
                    calendar: Calendar = .current) -> [(date: Date, range: ClosedRange<Double>)] {
            guard to > from else { return [] }
            return stride(from: from.timeIntervalSince1970, through: to.timeIntervalSince1970, by: step).compactMap {
                let d = Date(timeIntervalSince1970: $0)
                return range(at: d, calendar: calendar).map { (d, $0) }
            }
        }
    }

    /// From the 14 days before `today`'s start; today itself is left out.
    static func band(_ readings: [GlucoseReading], today: Date, calendar: Calendar = .current) -> Band? {
        let end = calendar.startOfDay(for: today)
        let start = end.addingTimeInterval(-AGP.days * 86_400)
        let past = GlucoseStats.bucketed(readings.filter { $0.date >= start && $0.date < end })
        let days = Set(past.map { calendar.startOfDay(for: $0.date) })
        guard days.count >= minimumDays else { return nil }
        var bins: [Int: ClosedRange<Double>] = [:]
        for bin in AGP.bins(past, low: 70, high: 180, calendar: calendar) where bin.count >= minimumDays {
            bins[Int(bin.hour * 60) / AGP.binMinutes] = min(bin.p25, bin.p75)...max(bin.p25, bin.p75)
        }
        return bins.isEmpty ? nil : Band(bins: bins)
    }
}

// MARK: - Day story

/// Today in order: what was logged and the lows and highs, newest first.
enum DayStory {
    enum Kind: Equatable {
        case event(LoggedEvent)
        case episode(Episodes.Episode)
    }

    struct Item: Identifiable, Equatable {
        let date: Date
        let kind: Kind
        var id: String {
            switch kind {
            case .event(let e): "e-\(e.id)"
            case .episode(let e): "x-\(e.kind)-\(e.start.timeIntervalSince1970)"
            }
        }
    }

    static func items(events: [LoggedEvent], episodes: [Episodes.Episode], day: Date, now: Date,
                      calendar: Calendar = .current) -> [Item] {
        let start = calendar.startOfDay(for: day)
        guard let end = calendar.date(byAdding: .day, value: 1, to: start) else { return [] }
        let inDay = { (d: Date) in d >= start && d < end && d <= now }
        let logged = events.filter { inDay($0.date) }.map { Item(date: $0.date, kind: .event($0)) }
        let spells = episodes.filter { inDay($0.start) }.map { Item(date: $0.start, kind: .episode($0)) }
        return (logged + spells).sorted { $0.date > $1.date }
    }

    /// Readings around an item, for its little chart: an hour either side, or the episode with a margin.
    static func window(_ item: Item) -> DateInterval {
        switch item.kind {
        case .event(let e):
            return DateInterval(start: e.date.addingTimeInterval(-30 * 60), end: e.date.addingTimeInterval(2 * 3600))
        case .episode(let e):
            return DateInterval(start: e.start.addingTimeInterval(-20 * 60), end: e.end.addingTimeInterval(20 * 60))
        }
    }
}

// MARK: - Clock chart

/// Geometry for a day drawn around a 24-hour clock: midnight at the top,
/// noon at the bottom, higher glucose further out.
enum ClockChart {
    static let floor = 40.0
    static let ceiling = 300.0

    /// Radians clockwise from 12 o'clock.
    static func angle(_ date: Date, calendar: Calendar = .current) -> Double {
        let c = calendar.dateComponents([.hour, .minute, .second], from: date)
        let seconds = Double((c.hour ?? 0) * 3600 + (c.minute ?? 0) * 60 + (c.second ?? 0))
        return seconds / 86_400 * 2 * .pi
    }

    /// 0 at the inner edge, 1 at the outer.
    static func radius(_ mgdl: Double) -> Double {
        (min(max(mgdl, floor), ceiling) - floor) / (ceiling - floor)
    }

    static func point(angle: Double, radius: Double, center: CGPoint) -> CGPoint {
        CGPoint(x: center.x + sin(angle) * radius, y: center.y - cos(angle) * radius)
    }
}

/// A day summed up as weather: sun when it stayed in range, clouds for highs,
/// rain for lows, a storm for both. The limits follow the usual targets: under
/// 4 % of the time low and under 25 % high.
enum DayWeather: Equatable, CaseIterable {
    case sunny, partlyCloudy, cloudy, rain, storm, unknown

    static func of(_ slots: [GlucoseReading], low: Double, high: Double) -> DayWeather {
        guard slots.count >= WeekMosaic.minimumSlots else { return .unknown }
        let count = Double(slots.count)
        let lows = Double(slots.filter { $0.mgdl < low }.count) / count
        let highs = Double(slots.filter { $0.mgdl > high }.count) / count
        switch (lows >= 0.04, highs) {
        case (true, 0.25...): return .storm
        case (true, _): return .rain
        case (false, 0.25...): return .cloudy
        case (false, 0.10...): return .partlyCloudy
        default: return .sunny
        }
    }

    var symbol: String {
        switch self {
        case .sunny: return "sun.max.fill"
        case .partlyCloudy: return "cloud.sun.fill"
        case .cloudy: return "cloud.fill"
        case .rain: return "cloud.rain.fill"
        case .storm: return "cloud.bolt.rain.fill"
        case .unknown: return "cloud.fog.fill"
        }
    }

    var title: String {
        switch self {
        case .sunny: return L("Sunny")
        case .partlyCloudy: return L("Mostly sunny")
        case .cloudy: return L("Cloudy")
        case .rain: return L("Rain")
        case .storm: return L("Stormy")
        case .unknown: return L("Too early to tell")
        }
    }

    var caption: String {
        switch self {
        case .sunny: return L("Steady in range.")
        case .partlyCloudy: return L("In range with a few highs.")
        case .cloudy: return L("A lot of time high.")
        case .rain: return L("Some lows.")
        case .storm: return L("Lows and a lot of time high.")
        case .unknown: return L("Needs a couple of hours of readings.")
        }
    }
}

/// Where a moment of the week sits on the spiral: one turn per day, the
/// oldest day innermost, midnight at the top, turning clockwise.
enum WeekSpiral {
    /// `day` counts from 0 (innermost); `fraction` is the time of day, 0–1.
    /// The spiral starts at `inner` of the full radius.
    static func point(day: Int, fraction: Double, days: Int, center: CGPoint, radius: Double,
                      inner: Double = 0.2) -> CGPoint {
        let start = radius * inner
        let turn = (radius - start) / Double(max(days, 1))
        let r = start + (Double(day) + fraction) * turn
        let angle = -Double.pi / 2 + fraction * 2 * Double.pi
        return CGPoint(x: center.x + r * cos(angle), y: center.y + r * sin(angle))
    }
}
