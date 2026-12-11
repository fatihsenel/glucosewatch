import Foundation

/// Notices unexpected exits and hangs and records them in `AppHealth`
/// (see there for why this isn't MetricKit).
///
/// No signal handlers: watchOS stops any app that installs one for a crash
/// signal ("sigaction on fatal signals is not supported"), though the
/// simulator allows it. That broke build 17 on every launch.
///
/// - Unexpected exits (crashes included): a flag is set while the app is
///   open and cleared when it reaches the background. Still set at the next
///   launch: the app crashed or watchOS killed it while open.
/// - Hangs: a watchdog pings the main thread twice a second and records any
///   answer that took 2 s or more, unless the app was suspended meanwhile.
/// - Safe mode: after two unexpected closes in a row, the dial style goes
///   back to Ring, so a display setting that crashes the app can't lock the
///   user out of the Settings that would change it.
enum CrashWatch {
    private static let openKey = "appHealth.open"
    private static let stepKey = "appHealth.launchStep"
    private static let streakKey = "appHealth.exitStreak"
    /// Set when safe mode reset the dial; RootView explains it once.
    static let safeModeNoticeKey = "appHealth.safeModeNotice"
    private static let queue = DispatchQueue(label: "crash-watch", qos: .utility)
    private static var timer: DispatchSourceTimer?

    static var build: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
    }

    /// Call once at launch.
    /// Call once at launch, before the store reads the settings.
    static func start() {
        let defaults = UserDefaults.standard
        let wasOpen = defaults.bool(forKey: openKey)
        let step = defaults.string(forKey: stepKey).flatMap(LaunchStep.init(rawValue:))
        defaults.removeObject(forKey: stepKey)
        if let event = AppHealth.previousRun(wasOpen: wasOpen, step: step, at: .now, build: build) {
            AppHealth.record(event)
            Diagnostics.log(.info, "Previous run: \(event.title.lowercased())")
        }
        var streak = AppHealth.exitStreak(previous: defaults.integer(forKey: streakKey), wasOpen: wasOpen)
        let style = UserSettings.dialStyle
        if AppHealth.needsSafeMode(streak: streak, style: style) {
            UserSettings.dialStyle = .ring
            AppHealth.record(HealthEvent(date: .now, kind: .safeMode, build: build, detail: style.name))
            Diagnostics.log(.info, "Closed unexpectedly \(streak) times in a row: dial set back to Ring (was \(style.name))")
            defaults.set(true, forKey: safeModeNoticeKey)
            streak = 0
        }
        defaults.set(streak, forKey: streakKey)
        defaults.set(false, forKey: openKey)
    }

    private static var sceneMarked = false

    /// Call when the first screen starts being built. watchOS kills an app whose
    /// first screen takes over 10 s to draw, before the scene ever turns active,
    /// so without this a launch that hangs would never count towards safe mode.
    static func sceneCreating() {
        guard !sceneMarked else { return }
        sceneMarked = true
        UserDefaults.standard.set(true, forKey: openKey)
        reached(.building)
    }

    private static var step: LaunchStep?

    /// Saves how far this launch got (see LaunchStep). Only moves forward: the
    /// screen's onAppear can come after the scene has already turned active.
    static func reached(_ next: LaunchStep) {
        guard LaunchStep.advances(from: step, to: next) else { return }
        step = next
        UserDefaults.standard.set(next.rawValue, forKey: stepKey)
    }

    /// Open (active or wrist-down) vs. in the background.
    static func setOpen(_ open: Bool) {
        UserDefaults.standard.set(open, forKey: openKey)
        if open { reached(.open); startWatchdog() } else { stopWatchdog() }
    }

    // MARK: Hangs

    private static var pingSent: TimeInterval?
    private static var lastTick: TimeInterval = 0
    private static var suspendedSincePing = false
    private static let tickEvery: TimeInterval = 0.5

    private static func startWatchdog() {
        queue.async {
            guard timer == nil else { return }
            let t = DispatchSource.makeTimerSource(queue: queue)
            t.schedule(deadline: .now() + tickEvery, repeating: tickEvery, leeway: .milliseconds(100))
            t.setEventHandler(handler: tick)
            lastTick = ProcessInfo.processInfo.systemUptime
            pingSent = nil
            timer = t
            t.resume()
        }
    }

    private static func stopWatchdog() {
        queue.async {
            timer?.cancel()
            timer = nil
            pingSent = nil
        }
    }

    /// On `queue`.
    private static func tick() {
        let now = ProcessInfo.processInfo.systemUptime
        defer { lastTick = now }
        guard let sent = pingSent else {
            pingSent = now
            suspendedSincePing = false
            DispatchQueue.main.async {
                let answered = ProcessInfo.processInfo.systemUptime
                queue.async { answer(sent: now, at: answered) }
            }
            return
        }
        if AppHealth.check(waiting: now - sent, tickGap: now - lastTick, tickEvery: tickEvery) == .suspended {
            suspendedSincePing = true
        }
    }

    /// On `queue`: the main thread answered the ping sent at `sent`.
    private static func answer(sent: TimeInterval, at answered: TimeInterval) {
        guard pingSent == sent else { return }
        pingSent = nil
        let waited = answered - sent
        let suspended = suspendedSincePing
            || AppHealth.check(waiting: waited, tickGap: answered - lastTick, tickEvery: tickEvery) == .suspended
        guard !suspended, waited >= AppHealth.hangThreshold else { return }
        AppHealth.record(HealthEvent(date: .now, kind: .hang, build: build, seconds: waited))
    }
}
