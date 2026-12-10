import Foundation

/// Unexpected closes and hangs, noticed by the app itself: MetricKit isn't
/// available on watchOS, and watchOS doesn't let apps install handlers for
/// crash signals (doing so stops the app at launch), so a crash shows up as
/// an unexpected close. Shown on the Diagnostics page so TestFlight problems
/// are visible without Xcode. Holds no readings or account details.
struct HealthEvent: Codable, Equatable, Identifiable, Sendable {
    enum Kind: String, Codable, Sendable {
        /// The app was open and then gone without passing through the
        /// background: it crashed, or watchOS killed it (memory, watchdog).
        case unexpectedExit
        /// The screen stopped responding for `seconds`.
        case hang
    }

    var id = UUID()
    var date: Date
    var kind: Kind
    /// App build (CFBundleVersion) it happened in.
    var build: String
    var seconds: Double? = nil
    var detail: String? = nil

    var title: String {
        switch kind {
        case .unexpectedExit: "Closed unexpectedly while open"
        case .hang: String(format: "Froze for %.1f s", seconds ?? 0)
        }
    }

    var symbol: String {
        switch kind {
        case .unexpectedExit: "exclamationmark.octagon.fill"
        case .hang: "hourglass"
        }
    }
}

/// Counts for the Diagnostics summary.
struct HealthSummary: Equatable, Sendable {
    var exits = 0
    var hangs = 0
    var longestHang: Double? = nil
    var total: Int { exits + hangs }
}

enum AppHealth {
    static let key = "appHealth.events"
    static let keep = 30
    /// A main thread that doesn't answer for this long counts as a hang.
    static let hangThreshold: TimeInterval = 2

    static func load(defaults: UserDefaults = .standard) -> [HealthEvent] {
        guard let data = defaults.data(forKey: key),
              let events = try? JSONDecoder().decode([HealthEvent].self, from: data) else { return [] }
        return events
    }

    static func save(_ events: [HealthEvent], defaults: UserDefaults = .standard) {
        defaults.set(try? JSONEncoder().encode(events), forKey: key)
    }

    /// Newest last, at most `keep`.
    static func appending(_ event: HealthEvent, to events: [HealthEvent]) -> [HealthEvent] {
        var all = events + [event]
        all.sort { $0.date < $1.date }
        if all.count > keep { all.removeFirst(all.count - keep) }
        return all
    }

    static func record(_ event: HealthEvent, defaults: UserDefaults = .standard) {
        save(appending(event, to: load(defaults: defaults)), defaults: defaults)
    }

    static func summary(_ events: [HealthEvent], since: Date) -> HealthSummary {
        var s = HealthSummary()
        for e in events where e.date >= since {
            switch e.kind {
            case .unexpectedExit: s.exits += 1
            case .hang:
                s.hangs += 1
                s.longestHang = max(s.longestHang ?? 0, e.seconds ?? 0)
            }
        }
        return s
    }

    /// What the previous run left behind, read at launch: a run that was
    /// still open ended without reaching the background.
    static func previousRun(wasOpen: Bool, at date: Date, build: String) -> HealthEvent? {
        wasOpen ? HealthEvent(date: date, kind: .unexpectedExit, build: build) : nil
    }

    /// The hang watchdog's decision on each of its ticks. `waiting` is how long
    /// the main thread has left the current ping unanswered; `tickGap` is the
    /// time since the watchdog's own previous tick. A long tick gap means the
    /// whole app was suspended (wrist down, background), which isn't a hang.
    enum HangCheck: Equatable { case fine, hanging, suspended }

    static func check(waiting: TimeInterval, tickGap: TimeInterval, tickEvery: TimeInterval) -> HangCheck {
        if tickGap > tickEvery * 3 { return .suspended }
        return waiting >= hangThreshold ? .hanging : .fine
    }
}
