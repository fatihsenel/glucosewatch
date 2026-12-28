import Foundation

protocol GlucoseProviding {
    func fetchSnapshot() async throws -> GlucoseSnapshot
}

enum GlucoseService {
    /// Picks live or demo data based on the stored credentials.
    static func make(timeout: TimeInterval = 20) throws -> GlucoseProviding {
        guard let credentials = CredentialStore.credentials else { throw LLUError.notLoggedIn }
        if credentials.isDemo { return MockGlucoseService() }
        return LiveGlucoseService(credentials: credentials, client: LibreLinkUpClient(timeout: timeout))
    }

    /// Fetches, caches and returns a snapshot. Used by the app, background
    /// refresh and the complication.
    @discardableResult
    /// Backs off while LibreLinkUp is failing (see ConnectionHealth); `force`
    /// is for a user's tap and skips the wait. `track: false` (trying a password
    /// on the sign-in screen) leaves the health state and notifications alone.
    static func refreshCache(timeout: TimeInterval = 20, force: Bool = false, track: Bool = true) async throws -> GlucoseSnapshot {
        // Blocked or backing off: nothing is sent, so nothing new to record.
        if track { try ConnectionHealth.checkAllowed(force: force) }
        let person = Following.chosenId
        let snapshot: GlucoseSnapshot
        do {
            snapshot = try await make(timeout: timeout).fetchSnapshot().applyingUserTargets()
        } catch LLUError.noReadings where track {
            // The server works, the sensor has nothing: not a connection problem.
            ConnectionHealth.state = nil
            // Known person whose sensor ended: keep the last reading, checked just now.
            guard person == Following.chosenId, var last = ReadingCache.load() else { throw LLUError.noReadings }
            last.fetchedAt = .now
            ReadingCache.save(last)
            return last
        } catch {
            if track { await ConnectionHealth.record(error) }
            throw error
        }
        if track { await ConnectionHealth.recordSuccess() }
        ReadingCache.save(snapshot)
        HistoryStore.merge(snapshot)
        return snapshot
    }
}

struct LiveGlucoseService: GlucoseProviding {
    let credentials: Credentials
    let client: LibreLinkUpClient

    func fetchSnapshot() async throws -> GlucoseSnapshot {
        if let session = CredentialStore.session, session.isValid {
            do {
                return try await fetch(with: session)
            } catch LLUError.unauthorized {
                CredentialStore.session = nil
            }
        }
        let session = try await client.login(
            email: credentials.email,
            password: credentials.password,
            region: CredentialStore.session?.region
        )
        CredentialStore.session = session
        return try await fetch(with: session)
    }

    private func fetch(with session: LibreLinkUpClient.Session) async throws -> GlucoseSnapshot {
        let connections = try await client.connections(session: session)
        let chosen = Following.pick(connections.map(\.patientId), saved: Following.chosenId)
        guard let connection = connections.first(where: { $0.patientId == chosen }) else {
            throw LLUError.noConnections
        }
        Following.chosenId = connection.patientId
        Following.people = connections.enumerated().map { i, c in
            FollowedPerson(id: c.patientId, name: Following.displayName(c.displayName, index: i),
                           reading: c.glucoseMeasurement?.reading, low: c.targetLow, high: c.targetHigh)
        }

        let graph = try await client.graph(patientId: connection.patientId, session: session)
        guard let latest = graph.connection.glucoseMeasurement ?? connection.glucoseMeasurement else {
            throw LLUError.noReadings
        }
        guard let current = latest.reading else {
            throw LLUError.unexpectedResponse(200, "Unreadable measurement")
        }

        let history = graph.graphData.compactMap(\.reading).sorted { $0.date < $1.date }
        return GlucoseSnapshot(
            current: current,
            history: history,
            targetLow: connection.targetLow ?? 70,
            targetHigh: connection.targetHigh ?? 180,
            patientName: connection.displayName,
            fetchedAt: .now,
            accountTargetLow: connection.targetLow ?? 70,
            accountTargetHigh: connection.targetHigh ?? 180,
            sensor: (graph.connection.sensor ?? connection.sensor)?.info
        )
    }
}

/// Generated data so the UI and complication can be tried without a sensor.
struct MockGlucoseService: GlucoseProviding {
    /// A debug launch switch (SIMCTL_CHILD_<name>); nil in release builds.
    static func demoSwitch(_ name: String) -> String? {
        #if DEBUG
        ProcessInfo.processInfo.environment[name]
        #else
        nil
        #endif
    }

    func fetchSnapshot() async throws -> GlucoseSnapshot {
        try? await Task.sleep(nanoseconds: 300_000_000)
        let now = Date.now
        func value(at date: Date) -> Double {
            let t = date.timeIntervalSince1970 / 3600
            return 130 + 55 * sin(t / 1.7) + 15 * sin(t * 1.3) + offset
        }
        // Launch switches for trying states in the simulator; always off in
        // release builds (see `demoSwitch`).
        // Shifts the sample curve, e.g. DEMO_OFFSET=-80 to see an urgent low.
        var offset = Double(Self.demoSwitch("DEMO_OFFSET") ?? "") ?? 0
        // DEMO_NAME="…": a real-length name instead of "Demo".
        var name = Self.demoSwitch("DEMO_NAME") ?? "Demo"
        // FOLLOW_DEMO=1: the account follows two people; the one picked in Settings is shown.
        if Self.demoSwitch("FOLLOW_DEMO") == "1" {
            let people = [FollowedPerson(id: "demo-1", name: name), FollowedPerson(id: "demo-2", name: "Sam Taylor")]
            Following.people = people
            let id = Following.pick(people.map(\.id), saved: Following.chosenId) ?? "demo-1"
            Following.chosenId = id
            if id == "demo-2" { offset += 45; name = "Sam Taylor" }
        }
        // WARMUP_DEMO=1: a sensor started 18 minutes ago, last reading from the old one.
        let warmup = Self.demoSwitch("WARMUP_DEMO") == "1"
        // GAP_DEMO=1: no readings from 2 h to 70 min ago, as after a sensor dropout.
        let gap = Self.demoSwitch("GAP_DEMO") == "1"
        // READY_DEMO=1: a sensor whose warm-up ended 5 minutes ago.
        let ready = Self.demoSwitch("READY_DEMO") == "1"
        // SIGNAL_DEMO=12: the newest reading is 12 minutes old while the server still answers.
        let signalLoss = Double(Self.demoSwitch("SIGNAL_DEMO") ?? "") ?? 0
        // DEMO_VALUE=62: the curve is shifted so the current reading is exactly 62.
        let pinned = Double(Self.demoSwitch("DEMO_VALUE") ?? "")
        let currentDate = now.addingTimeInterval(signalLoss > 0 ? -signalLoss * 60 : warmup ? -25 * 60 : -40)
        if let pinned { offset += pinned - value(at: currentDate) }
        let step: TimeInterval = 5 * 60
        let start = (now.timeIntervalSince1970 / step).rounded(.down) * step
        let history = (0..<144).reversed().map { i -> GlucoseReading in
            let date = Date(timeIntervalSince1970: start - Double(i) * step)
            return GlucoseReading(mgdl: value(at: date).rounded(), trend: .unknown, date: date)
        }
        .filter { !warmup || $0.date <= now.addingTimeInterval(-25 * 60) }
        .filter { !gap || $0.date < now.addingTimeInterval(-2 * 3600) || $0.date > now.addingTimeInterval(-70 * 60) }
        .filter { signalLoss <= 0 || $0.date <= now.addingTimeInterval(-signalLoss * 60) }
        let v = value(at: currentDate)
        let slope = (v - value(at: currentDate.addingTimeInterval(-900))) / 15 // mg/dL per min
        // DEMO_TREND=5: force the sensor's arrow (1 falling fast … 5 rising fast).
        let forced = Int(Self.demoSwitch("DEMO_TREND") ?? "").flatMap(Trend.init(rawValue:))
        let measured: Trend = switch slope {
        case ..<(-2): .fallingFast
        case ..<(-1): .falling
        case ...1: .stable
        case ...2: .rising
        default: .risingFast
        }
        let trend = forced ?? measured
        if Self.demoSwitch("FOLLOW_DEMO") == "1" {
            // The other person reads 45 higher or lower, rising.
            let shown = Following.chosenId ?? "demo-1"
            let me = GlucoseReading(mgdl: v.rounded(), trend: trend, date: currentDate)
            // FOLLOW_LOW=62: the other person reads 62 and falling instead.
            let otherLow = Double(Self.demoSwitch("FOLLOW_LOW") ?? "")
            let other = GlucoseReading(mgdl: otherLow ?? (v + (shown == "demo-1" ? 45 : -45)).rounded(),
                                       trend: otherLow == nil ? .rising : .falling,
                                       date: currentDate.addingTimeInterval(-60))
            Following.people = Following.people.map { p in
                var p = p
                p.reading = p.id == shown ? me : other
                p.low = 70; p.high = 180
                return p
            }
        }
        return GlucoseSnapshot(
            current: GlucoseReading(mgdl: v.rounded(), trend: trend, date: currentDate, isHigh: v > 180, isLow: v < 70),
            history: history,
            targetLow: 70,
            targetHigh: 180,
            patientName: name,
            // FETCH_AGE=20: the server was last reached 20 minutes ago ("No new readings").
            fetchedAt: now.addingTimeInterval(-60 * (Double(Self.demoSwitch("FETCH_AGE") ?? "") ?? 0)),
            accountTargetLow: 70,
            accountTargetHigh: 180,
            sensor: SensorInfo(serial: warmup ? "DEMO000001" : ready ? "DEMO000002" : "DEMO000000",
                               activated: now.addingTimeInterval(warmup ? -18 * 60 : ready ? -65 * 60 : -9.6 * 86_400),
                               lifetimeDays: UserSettings.sensorDays)
        )
    }
}
