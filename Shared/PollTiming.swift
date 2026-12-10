import Foundation

/// When the open app asks LibreLinkUp again. Readings arrive about once a
/// minute, so a fixed 60-second loop could see each one up to a minute late;
/// asking just after the next one is due shows it within ~10 seconds.
enum PollTiming {
    static let readingEvery: TimeInterval = 60
    /// Wait this long past the expected reading, for the upload to land.
    static let settle: TimeInterval = 10
    /// Never ask again sooner than this.
    static let shortest: TimeInterval = 20
    /// A wrist raise within this long of the last fetch doesn't fetch again.
    static let fresh: TimeInterval = 15

    /// Seconds until the next fetch.
    static func delay(lastReading: Date?, now: Date) -> TimeInterval {
        guard let last = lastReading else { return readingEvery }
        let age = now.timeIntervalSince(last)
        // No reading for a while (sensor gap, signal loss) or a clock oddity:
        // nothing to line up with, so just check every minute.
        guard age >= 0, age < 5 * 60 else { return readingEvery }
        var next = last.addingTimeInterval(readingEvery + settle)
        while next.timeIntervalSince(now) < shortest { next += readingEvery }
        return next.timeIntervalSince(now)
    }

    // MARK: Eco

    /// With eco on and glucose steady, ask for every 5th reading instead.
    static let ecoEvery = 5
    /// Steady: this far inside both limits...
    static let ecoMargin = 20.0
    /// ...and moved less than this over the last 15 minutes.
    static let ecoMaxChange = 15.0

    /// In range with room to spare and barely moving, so a reading a few
    /// minutes late can't hide a low or high. Needs at least 10 minutes of
    /// recent readings to judge.
    static func isSteady(current: GlucoseReading, recent: [GlucoseReading], low: Double, high: Double) -> Bool {
        let v = current.mgdl
        guard v >= low + ecoMargin, v <= high - ecoMargin else { return false }
        guard current.trend != .fallingFast, current.trend != .risingFast,
              current.trend != .falling, current.trend != .rising else { return false }
        let window = recent.filter {
            $0.date >= current.date.addingTimeInterval(-15 * 60) && $0.date <= current.date
        }
        guard let oldest = window.min(by: { $0.date < $1.date }),
              current.date.timeIntervalSince(oldest.date) >= 10 * 60 else { return false }
        let values = window.map(\.mgdl) + [v]
        return (values.max()! - values.min()!) < ecoMaxChange
    }

    /// Seconds until the next fetch in eco mode: the usual timing, then
    /// skip ahead to every `ecoEvery`-th reading.
    static func ecoDelay(lastReading: Date?, now: Date) -> TimeInterval {
        delay(lastReading: lastReading, now: now) + Double(ecoEvery - 1) * readingEvery
    }

    /// Fetches an eco wait saved: the usual timing would have fetched at
    /// `usual`, then every minute, until the wait ended after `waited`
    /// seconds (in full, or cut short when the app closed). A full eco wait
    /// saves `ecoEvery - 1`; its own fetch at the end isn't one saved.
    static func ecoSaved(usual: TimeInterval, waited: TimeInterval) -> Int {
        guard waited >= usual else { return 0 }
        // Capped: the full wait (which ends a little late) reaches the
        // usual timing's 5th fetch, the one eco makes itself.
        return min(ecoEvery - 1, Int(((waited - usual) / readingEvery).rounded(.down)) + 1)
    }
}

/// The open app's most recent fetches, for Diagnostics (the log itself only
/// keeps background runs and errors, so it isn't flooded once a minute).
struct FetchRecord: Codable, Equatable, Sendable {
    var lastSuccess: Date?
    var lastDuration: TimeInterval?
    /// Newest reading's age when it was fetched: how far behind the watch was.
    var lastLag: TimeInterval?
    var lastFailure: Date?
    var lastFailureReason: String?
    var todayCount = 0
    var todayFailures = 0
    /// Fetches eco checking saved today (optional: older records lack it).
    var todayEcoSaved: Int?
    var day: Date?

    private static let key = "fetchRecord"

    static func load(defaults: UserDefaults = AppGroup.defaults) -> FetchRecord {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(FetchRecord.self, from: $0) } ?? FetchRecord()
    }

    func save(defaults: UserDefaults = AppGroup.defaults) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.key) }
    }

    mutating func success(at date: Date, duration: TimeInterval, readingDate: Date, calendar: Calendar = .current) {
        rollDay(date, calendar: calendar)
        lastSuccess = date
        lastDuration = duration
        lastLag = max(0, date.timeIntervalSince(readingDate))
        todayCount += 1
    }

    mutating func failure(at date: Date, reason: String, calendar: Calendar = .current) {
        rollDay(date, calendar: calendar)
        lastFailure = date
        lastFailureReason = reason
        todayCount += 1
        todayFailures += 1
    }

    mutating func ecoSaved(_ count: Int, at date: Date, calendar: Calendar = .current) {
        guard count > 0 else { return }
        rollDay(date, calendar: calendar)
        todayEcoSaved = (todayEcoSaved ?? 0) + count
    }

    private mutating func rollDay(_ date: Date, calendar: Calendar) {
        if let day, calendar.isDate(day, inSameDayAs: date) { return }
        day = calendar.startOfDay(for: date)
        todayCount = 0
        todayFailures = 0
        todayEcoSaved = nil
    }
}
