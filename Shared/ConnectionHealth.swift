import Foundation
import UserNotifications

/// Tracks whether LibreLinkUp is reachable and accepting the account, shared by
/// the app, background refresh, Siri and the complication.
///
/// - A rejected password blocks further logins until the user signs in again:
///   retrying a wrong password in the background could get the account locked.
/// - Server trouble backs off (1, 2, 5, 10 min) instead of hammering the server.
/// - The user is told once per episode, and again when it recovers.
enum ConnectionHealth {
    enum Problem: String, Codable, Sendable {
        case signIn, terms, appVersion, serverChanged, server, network

        init?(_ error: Error) {
            switch error {
            case let url as URLError where url.code == .cancelled: return nil
            case is URLError: self = .network
            case is DecodingError: self = .serverChanged
            case let llu as LLUError:
                switch llu {
                case .badCredentials: self = .signIn
                case .actionRequired: self = .terms
                case .versionRejected: self = .appVersion
                case .unexpectedResponse: self = .serverChanged
                case .server, .unauthorized: self = .server
                case .notLoggedIn, .noConnections, .noReadings: return nil
                }
            default: return nil
            }
        }

        /// Needs the user to do something; no point waiting it out.
        var needsUser: Bool { self == .signIn || self == .terms || self == .appVersion }

        var title: String {
            switch self {
            case .signIn: L("LibreLinkUp signed you out")
            case .terms: L("LibreLinkUp needs you")
            case .appVersion: L("LibreLinkUp changed")
            case .serverChanged: L("LibreLinkUp changed")
            case .server: L("LibreLinkUp is having trouble")
            case .network: L("Can't reach LibreLinkUp")
            }
        }

        var message: String {
            switch self {
            case .signIn: L("Your password was rejected. Sign in again on the watch; history and logs are kept.")
            case .terms: L("Open the LibreLinkUp phone app and accept the new terms. The watch retries on its own.")
            case .appVersion: L("The server rejected this app version. An app update may be needed; the watch keeps trying.")
            case .serverChanged: L("Readings came back in a form the app doesn't understand. It keeps retrying.")
            case .server: L("The server is returning errors. The watch keeps retrying.")
            case .network: L("The watch is offline.")
            }
        }

        var shortText: String {
            switch self {
            case .signIn: L("Sign in again")
            case .terms: L("Accept terms on phone")
            case .appVersion: L("App update needed")
            case .serverChanged: L("Server changed")
            case .server: L("Server trouble")
            case .network: L("Offline")
            }
        }
    }

    struct State: Codable, Equatable, Sendable {
        var problem: Problem
        var since: Date
        var failures: Int
        var lastAttempt: Date
        var notified: Bool
    }

    private static let key = "connectionHealth"
    static var defaults: UserDefaults = AppGroup.defaults

    static var state: State? {
        get {
            guard let data = defaults.data(forKey: key) else { return nil }
            return try? JSONDecoder().decode(State.self, from: data)
        }
        set {
            if let newValue, let data = try? JSONEncoder().encode(newValue) {
                defaults.set(data, forKey: key)
            } else {
                defaults.removeObject(forKey: key)
            }
        }
    }

    /// The current problem the user should see, if any.
    static var problem: Problem? { state?.problem }

    // MARK: Retry policy

    /// Wait after the given number of failures before trying again.
    static func delay(for problem: Problem, failures: Int) -> TimeInterval {
        switch problem {
        case .signIn: return .infinity
        case .network: return 0 // The watch's own connection; retry whenever asked.
        case .terms, .appVersion: return 30 * 60
        case .server, .serverChanged:
            let steps: [TimeInterval] = [60, 120, 300, 600]
            return steps[min(max(failures - 1, 0), steps.count - 1)]
        }
    }

    /// When the next request may go out, or nil if there's no wait.
    static func nextAttempt(_ state: State?) -> Date? {
        guard let state else { return nil }
        let wait = delay(for: state.problem, failures: state.failures)
        return wait.isFinite ? state.lastAttempt.addingTimeInterval(wait) : .distantFuture
    }

    /// Throws instead of contacting the server while backing off. `force`
    /// (a user's tap) skips the wait, but never retries a rejected password.
    static func checkAllowed(now: Date = .now, force: Bool = false) throws {
        guard let state else { return }
        if state.problem == .signIn { throw LLUError.badCredentials }
        if force { return }
        if let next = nextAttempt(state), now < next { throw Waiting(problem: state.problem, until: next) }
    }

    /// Thrown while backing off; callers treat it like the stored problem.
    struct Waiting: LocalizedError {
        let problem: Problem
        let until: Date
        var errorDescription: String? { problem.message }
    }

    // MARK: Recording

    static func recordSuccess(now: Date = .now) async {
        guard let previous = state else { return }
        state = nil
        let minutes = Int(now.timeIntervalSince(previous.since) / 60)
        Diagnostics.log(.info, L("Connected again after \(minutes) min (\(previous.problem.title), \(previous.failures) failures)"))
        guard previous.notified, !inExtension else { return }
        await post(id: notificationId, title: L("Connected to LibreLinkUp again"),
                   body: L("Readings are coming in again."))
    }

    static func record(_ error: Error, now: Date = .now) async {
        if error is Waiting { return }
        guard let problem = Problem(error) else { return }
        var next = state.flatMap { $0.problem == problem ? $0 : nil }
            ?? State(problem: problem, since: now, failures: 0, lastAttempt: now, notified: false)
        next.failures += 1
        next.lastAttempt = now
        // The complication's extension may not get to deliver notifications;
        // leave it to the app or background refresh.
        if !next.notified, !inExtension, shouldNotify(next, now: now) {
            next.notified = true
            state = next
            Diagnostics.log(.alert, L("Connection alert: \(problem.title)"))
            await post(id: notificationId, title: problem.title, body: problem.message)
        } else {
            state = next
        }
    }

    static func shouldNotify(_ state: State, now: Date) -> Bool {
        if state.problem.needsUser { return true }
        switch state.problem {
        case .serverChanged, .server:
            return state.failures >= 3 && now.timeIntervalSince(state.since) >= 10 * 60
        default:
            return false // Offline is shown on screen and by the no-data alert.
        }
    }

    /// The user signed in again (or out): start fresh.
    static func reset() {
        state = nil
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [notificationId])
    }

    static let notificationId = "connection-health"

    private static var inExtension: Bool { Bundle.main.bundlePath.hasSuffix(".appex") }

    private static func post(id: String, title: String, body: String) async {
        guard UserSettings.alertsEnabled else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.threadIdentifier = "glucose"
        let request = UNNotificationRequest(identifier: id, content: content, trigger: nil)
        try? await UNUserNotificationCenter.current().add(request)
    }
}
