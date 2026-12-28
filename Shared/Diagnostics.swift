import Foundation

/// One line in the diagnostics log. Repeats of the same line are collapsed into
/// one entry with a count, so a suppressed alert checked every minute doesn't
/// fill the log.
struct DiagnosticEntry: Codable, Identifiable, Hashable, Sendable {
    enum Kind: String, Codable, Sendable {
        case backgroundStart, backgroundEnd, schedule, refreshError, alert, alertSkipped, info

        var symbol: String {
            switch self {
            case .backgroundStart: return "moon.zzz.fill"
            case .backgroundEnd: return "checkmark.circle.fill"
            case .schedule: return "clock.fill"
            case .refreshError: return "exclamationmark.triangle.fill"
            case .alert: return "bell.fill"
            case .alertSkipped: return "bell.slash.fill"
            case .info: return "info.circle.fill"
            }
        }
    }

    var id = UUID()
    /// When it first happened; `last` is the latest repeat.
    var date: Date
    var last: Date
    var kind: Kind
    var message: String
    var count = 1
}

/// Background refresh timing over a period, from the log.
struct BackgroundTiming: Equatable, Sendable {
    let runs: Int
    /// Runs that started but never logged an end: the system stopped them.
    let unfinished: Int
    let medianGap: TimeInterval?
    let longestGap: TimeInterval?
    let lastRun: Date?
}

/// A small on-watch log of background runs, refresh errors and alert
/// decisions, for seeing what happened while the app wasn't on screen.
/// Written only by the app (foreground and background), never the widget.
/// Holds no account details: errors are reduced to their type and code.
enum Diagnostics {
    static let keepDays = 7.0
    static let maxEntries = 400
    private static let lock = NSLock()
    private static let requestedKey = "diagnostics.backgroundRequestedFor"

    /// Overridable for tests.
    static var fileURL: URL? = FileManager.default
        .containerURL(forSecurityApplicationGroupIdentifier: AppGroup.id)?
        .appendingPathComponent("diagnostics.json")

    static func load() -> [DiagnosticEntry] {
        lock.lock(); defer { lock.unlock() }
        return read()
    }

    static func log(_ kind: DiagnosticEntry.Kind, _ message: String, now: Date = .now) {
        lock.lock(); defer { lock.unlock() }
        var entries = append(kind, message, to: read(), now: now)
        let cutoff = now.addingTimeInterval(-keepDays * 86_400)
        entries.removeAll { $0.last < cutoff }
        if entries.count > maxEntries { entries.removeFirst(entries.count - maxEntries) }
        write(entries)
    }

    static func clear() {
        lock.lock(); defer { lock.unlock() }
        if let fileURL { try? FileManager.default.removeItem(at: fileURL) }
    }

    /// Adds a line, or bumps the count when it repeats the latest line.
    static func append(_ kind: DiagnosticEntry.Kind, _ message: String,
                       to entries: [DiagnosticEntry], now: Date) -> [DiagnosticEntry] {
        var entries = entries
        // Background runs are never collapsed: each one's time matters for the timing.
        let collapsible = kind != .backgroundStart && kind != .backgroundEnd
        if collapsible, var lastEntry = entries.last, lastEntry.kind == kind, lastEntry.message == message {
            lastEntry.count += 1
            lastEntry.last = now
            entries[entries.count - 1] = lastEntry
        } else {
            entries.append(DiagnosticEntry(date: now, last: now, kind: kind, message: message))
        }
        return entries
    }

    // MARK: Background runs

    /// Remembers when the next background run was asked for, so the run can
    /// log how late it came.
    static func backgroundRequested(for date: Date) {
        AppGroup.defaults.set(date, forKey: requestedKey)
    }

    static var backgroundRequestedFor: Date? {
        AppGroup.defaults.object(forKey: requestedKey) as? Date
    }

    /// "Background run · 6 min late" (or early).
    static func startMessage(requested: Date?, now: Date) -> String {
        guard let requested else { return L("Background run") }
        let minutes = Int((now.timeIntervalSince(requested) / 60).rounded())
        if minutes == 0 { return L("Background run · on time") }
        return minutes > 0 ? L("Background run · \(minutes) min late") : L("Background run · \(-minutes) min early")
    }

    static func timing(_ entries: [DiagnosticEntry], since: Date) -> BackgroundTiming {
        var starts: [Date] = []
        var unfinished = 0
        var open = false
        for e in entries where e.date >= since {
            switch e.kind {
            case .backgroundStart:
                if open { unfinished += 1 }
                starts.append(e.date)
                open = true
            case .backgroundEnd:
                open = false
            default: break
            }
        }
        let gaps = zip(starts, starts.dropFirst()).map { $1.timeIntervalSince($0) }.sorted()
        let median: TimeInterval? = gaps.isEmpty ? nil
            : gaps.count % 2 == 1 ? gaps[gaps.count / 2]
            : (gaps[gaps.count / 2 - 1] + gaps[gaps.count / 2]) / 2
        return BackgroundTiming(runs: starts.count, unfinished: unfinished,
                                medianGap: median, longestGap: gaps.last, lastRun: starts.last)
    }

    // MARK: Errors

    /// Short description safe to keep on the watch: type and code, no server text.
    static func describe(_ error: Error) -> String {
        if let url = error as? URLError {
            switch url.code {
            case .notConnectedToInternet: return L("Offline (no internet)")
            case .timedOut: return L("Timed out")
            case .networkConnectionLost: return L("Connection lost")
            case .cannotFindHost, .dnsLookupFailed: return L("Can't find server")
            default: return L("Network error \(url.code.rawValue)")
            }
        }
        if let llu = error as? LLUError {
            switch llu {
            case .notLoggedIn: return L("Not signed in")
            case .badCredentials: return L("Wrong email or password")
            case .actionRequired: return L("LibreLinkUp needs terms accepted")
            case .versionRejected: return L("App version rejected")
            case .unauthorized: return L("Session expired")
            case .noConnections: return L("No one followed")
            case .noReadings: return L("No reading yet")
            case .server(let code, _): return L("LibreLinkUp error \(code)")
            case .unexpectedResponse(let http, _): return L("Unexpected response (HTTP \(http))")
            }
        }
        if let waiting = error as? ConnectionHealth.Waiting {
            return L("Backing off (\(waiting.problem.title)) until \(waiting.until.formatted(date: .omitted, time: .shortened))")
        }
        if error is CancellationError { return L("Cancelled") }
        return L("Error: \(String(describing: type(of: error)))")
    }

    // MARK: File

    private static func read() -> [DiagnosticEntry] {
        guard let fileURL, let data = try? Data(contentsOf: fileURL) else { return [] }
        return (try? JSONDecoder().decode([DiagnosticEntry].self, from: data)) ?? []
    }

    private static func write(_ entries: [DiagnosticEntry]) {
        guard let fileURL, let data = try? JSONEncoder().encode(entries) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}
