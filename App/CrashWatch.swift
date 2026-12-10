import Foundation

/// Notices crashes, unexpected exits and hangs and records them in
/// `AppHealth` (see there for why this isn't MetricKit).
///
/// - Crashes: a handler for fatal signals writes the signal number to a
///   marker file (only async-signal-safe calls), then lets the crash go on.
///   The next launch turns the marker into an event.
/// - Unexpected exits: a flag is set while the app is open and cleared when
///   it reaches the background. Still set at the next launch, with no crash
///   marker: watchOS killed it while open.
/// - Hangs: a watchdog pings the main thread twice a second and records any
///   answer that took 2 s or more, unless the app was suspended meanwhile.
enum CrashWatch {
    private static let openKey = "appHealth.open"
    private static let queue = DispatchQueue(label: "crash-watch", qos: .utility)
    private static var timer: DispatchSourceTimer?

    static var build: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
    }

    private static var markerURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("crash.marker")
    }

    /// Call once at launch, before anything else can crash.
    static func start() {
        let defaults = UserDefaults.standard
        let marker = markerURL
        var signal: Int32?
        if let data = try? Data(contentsOf: marker), data.count >= 4 {
            signal = data.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) }
        }
        try? FileManager.default.removeItem(at: marker)
        if let event = AppHealth.previousRun(signal: signal, wasOpen: defaults.bool(forKey: openKey),
                                             at: .now, build: build) {
            AppHealth.record(event)
            Diagnostics.log(.info, "Previous run: \(event.title.lowercased())")
        }
        defaults.set(false, forKey: openKey)
        installSignalHandlers(path: marker.path)
    }

    /// Open (active or wrist-down) vs. in the background.
    static func setOpen(_ open: Bool) {
        UserDefaults.standard.set(open, forKey: openKey)
        if open { startWatchdog() } else { stopWatchdog() }
    }

    // MARK: Crashes

    private static func installSignalHandlers(path: String) {
        crashMarkerFD = open(path, O_WRONLY | O_CREAT | O_TRUNC, 0o644)
        guard crashMarkerFD >= 0 else { return }
        // The file exists from now on, so an empty one means "no crash".
        for sig in [SIGABRT, SIGBUS, SIGFPE, SIGILL, SIGSEGV, SIGTRAP] {
            signal(sig, crashSignalHandler)
        }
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

/// File for the crash marker; a global so the C signal handler can reach it
/// without capturing anything.
nonisolated(unsafe) private var crashMarkerFD: Int32 = -1

private func crashSignalHandler(_ sig: Int32) {
    var value = sig
    if crashMarkerFD >= 0 {
        _ = withUnsafeBytes(of: &value) { write(crashMarkerFD, $0.baseAddress, 4) }
    }
    // Hand over to the default action so the system still records the crash.
    signal(sig, SIG_DFL)
    raise(sig)
}
