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

    private mutating func rollDay(_ date: Date, calendar: Calendar) {
        if let day, calendar.isDate(day, inSameDayAs: date) { return }
        day = calendar.startOfDay(for: date)
        todayCount = 0
        todayFailures = 0
    }
}
