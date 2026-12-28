import XCTest

// Ported from the throwaway logic-test8 script: one method runs the
// original checks in order; each check is an XCTest assertion.
final class Logic8Tests: XCTestCase {
    func testChecks() async throws {

        func check(_ c: Bool, _ m: String, file: StaticString = #filePath, line: UInt = #line) { XCTAssertTrue(c, m, file: file, line: line) }
        let cal = Calendar.current
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 9, hour: 14, minute: 0))!
        func r(_ mgdl: Double, _ d: Date) -> GlucoseReading { GlucoseReading(mgdl: mgdl, trend: .stable, date: d) }

        // MARK: Archive round trip
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("gw-archive-\(UUID()).bin")
        HistoryStore.archiveURL = tmp
        var readings: [GlucoseReading] = []
        for i in 0..<(100 * 24 * 4) { // 100 days of 15-min readings
            let d = now.addingTimeInterval(-Double(i) * 900)
            readings.append(r(100 + Double(i % 50) + 0.3, d))
        }
        HistoryStore.updateArchive(with: readings, from: nil, now: now)
        let arch = HistoryStore.loadArchive()
        check(arch.count > 0 && arch.count <= 90 * 96 + 1, "archive trimmed to 90 days: \(arch.count)")
        let size = (try? FileManager.default.attributesOfItem(atPath: tmp.path)[.size] as? Int) ?? 0
        check(size == 4 + arch.count * 6, "file size \(size)")
        let key = Int(now.timeIntervalSince1970 / 900)
        check(abs((arch[key] ?? 0) - 100.3) < 0.051, "value precision \(arch[key] ?? -1)")
        // Second update only touches the span given.
        HistoryStore.updateArchive(with: [r(250, now.addingTimeInterval(-30 * 86_400))], from: now.addingTimeInterval(-3600), now: now)
        let arch2 = HistoryStore.loadArchive()
        check(arch2[Int(now.addingTimeInterval(-30 * 86_400).timeIntervalSince1970 / 900)] != 250, "old slot not overwritten")
        HistoryStore.updateArchive(with: [r(222, now.addingTimeInterval(-600))], from: now.addingTimeInterval(-900), now: now)
        let s = HistoryStore.slots(days: 28, now: now, recent: [])
        check(s.count >= 27 * 96 && s.count <= 28 * 96 + 1, "28-day slots \(s.count)")
        check(s.first!.date > now.addingTimeInterval(-28 * 86_400), "slots start")
        check(zip(s, s.dropFirst()).allSatisfy { $0.date < $1.date }, "sorted")
        let withRecent = HistoryStore.slots(days: 1, now: now, recent: [r(300, now.addingTimeInterval(-60))])
        let slotOfRecent = withRecent.first { Int($0.date.timeIntervalSince1970 / 900) == Int(now.addingTimeInterval(-60).timeIntervalSince1970 / 900) }
        check(slotOfRecent?.mgdl == 300, "recent overrides archive \(slotOfRecent?.mgdl ?? -1)")
        // Corrupt file → empty, not crash.
        try? Data("XXXX123".utf8).write(to: tmp)
        check(HistoryStore.loadArchive().isEmpty, "bad magic")
        try? FileManager.default.removeItem(at: tmp)

        // MARK: Period comparison
        func period(start: Date, days: Int, value: (Int) -> Double) -> [GlucoseReading] {
            (0..<(days * 96)).map { i in r(value(i), start.addingTimeInterval(Double(i) * 900)) }
        }
        let prev = period(start: now.addingTimeInterval(-28 * 86_400), days: 14) { $0 % 4 == 0 ? 200 : 120 } // 75% in range
        let cur = period(start: now.addingTimeInterval(-14 * 86_400), days: 14) { _ in 120 }              // 100%
        let cmp = PeriodComparison(days: 14, end: now, readings: prev + cur, low: 70, high: 180, events: [])
        check(cmp != nil, "comparison built")
        if let cmp {
            let c = cmp.changes(unit: .mgdl)
            check(c.first { $0.title == "In range" }?.direction == .better, "TIR better")
            check(c.first { $0.title == "Average" }?.direction == .better, "avg better")
            check(c.first { $0.title == "Below range" }?.direction == .same, "below same")
            check(cmp.summary(unit: .mgdl).hasPrefix("Better"), cmp.summary(unit: .mgdl))
        }
        check(PeriodComparison(days: 14, end: now, readings: cur, low: 70, high: 180, events: []) == nil, "no previous → nil")

        // MARK: Night limits
        let snap = GlucoseSnapshot(current: r(75, now), history: [], targetLow: 70, targetHigh: 180, patientName: "x", fetchedAt: now)
        let (ns, ne) = NightSummary.hours
        print("night hours", ns, ne)
        let night = cal.date(bySettingHour: (ns + 1) % 24, minute: 0, second: 0, of: now)!
        let day = cal.date(bySettingHour: 13, minute: 0, second: 0, of: now)!
        check(AlertLimits.isNight(night), "night hour")
        check(!AlertLimits.isNight(day), "day hour")
        check(AlertLimits.limits(snap, at: night, enabled: true).night, "enabled at night")
        check(AlertLimits.limits(snap, at: night, enabled: true).low == UserSettings.nightLow, "night low")
        check(!AlertLimits.limits(snap, at: night, enabled: false).night, "disabled")
        check(AlertLimits.limits(snap, at: day, enabled: true) == .init(low: 70, high: 180, night: false), "day limits")

        // MARK: Insulin aware
        let bolus = LoggedEvent(date: now.addingTimeInterval(-30 * 60), kind: .insulin, amount: 6, text: nil)
        let iob = InsulinEffect.onBoard(at: now, events: [bolus], enabled: true)
        check(iob != nil && iob! > 1 && iob! < 6, "IOB \(iob ?? -1)")
        check(InsulinEffect.onBoard(at: now, events: [bolus], enabled: false) == nil, "disabled")
        check(InsulinEffect.onBoard(at: now.addingTimeInterval(10 * 3600), events: [bolus], enabled: true) == nil, "gone later")
        let small = LoggedEvent(date: now.addingTimeInterval(-3 * 3600), kind: .insulin, amount: 1, text: nil)
        check(InsulinEffect.onBoard(at: now, events: [small], enabled: true) == nil, "small dose ignored")
        check(LowRisk.at(now, events: []) == .none, "no risk")
        let body = GlucoseAlert.predictedLow.body(rate: nil, unit: .mgdl, afterExercise: false, insulinOnBoard: 3.2)
        print("predicted body:", body)
        check(body.contains("insulin"), "body mentions insulin")

        // MARK: Meal reminder
        var meals: [LoggedEvent] = []
        for d in 1...10 {
            let base = cal.date(byAdding: .day, value: -d, to: cal.startOfDay(for: now))!
            meals.append(LoggedEvent(date: base.addingTimeInterval(8 * 3600 + Double(d % 3) * 600), kind: .meal, amount: 40, text: nil)) // ~8:00-8:20
            if d <= 6 { meals.append(LoggedEvent(date: base.addingTimeInterval(19 * 3600 + 1800), kind: .meal, amount: 60, text: nil)) } // 19:30
            if d <= 3 { meals.append(LoggedEvent(date: base.addingTimeInterval(13 * 3600), kind: .meal, amount: 50, text: nil)) } // too few
        }
        let times = MealReminder.usualTimes(meals, now: now, calendar: cal)
        print("usual times", times)
        check(times.count == 2, "two usual times")
        check(times.first.map { (480...500).contains($0) } ?? false, "breakfast ~8:10")
        check(times.last == 19 * 60 + 30, "dinner 19:30")
        check(MealReminder.circularMedian([1430, 10, 20]) == 10, "wraps midnight \(MealReminder.circularMedian([1430, 10, 20]))")
        let up = MealReminder.upcoming(times: times, events: meals, now: now, calendar: cal)
        print("upcoming", up.map { $0.fire })
        check(up.allSatisfy { $0.fire > now && $0.fire <= now.addingTimeInterval(86_400) }, "within 24h")
        check(up.contains { cal.component(.hour, from: $0.meal) == 19 }, "tonight's dinner")
        let ateDinner = meals + [LoggedEvent(date: cal.date(bySettingHour: 19, minute: 0, second: 0, of: now)!, kind: .meal, amount: 50, text: nil)]
        let up2 = MealReminder.upcoming(times: times, events: ateDinner, now: cal.date(bySettingHour: 19, minute: 5, second: 0, of: now)!, calendar: cal)
        check(!up2.contains { cal.isDate($0.meal, inSameDayAs: now) && cal.component(.hour, from: $0.meal) == 19 }, "eaten skipped")

        // MARK: Connection health
        let suite = UserDefaults(suiteName: "gw-test-\(UUID())")!
        ConnectionHealth.defaults = suite
        check(ConnectionHealth.Problem(LLUError.badCredentials) == .signIn, "map signIn")
        check(ConnectionHealth.Problem(LLUError.actionRequired("tou")) == .terms, "map terms")
        check(ConnectionHealth.Problem(URLError(.notConnectedToInternet)) == .network, "map net")
        check(ConnectionHealth.Problem(URLError(.cancelled)) == nil, "cancel ignored")
        check(ConnectionHealth.Problem(LLUError.unexpectedResponse(200, nil)) == .serverChanged, "map changed")
        check(ConnectionHealth.Problem(LLUError.noConnections) == nil, "no connections not health")
        check(ConnectionHealth.delay(for: .server, failures: 1) == 60 && ConnectionHealth.delay(for: .server, failures: 9) == 600, "backoff")
        check(ConnectionHealth.delay(for: .network, failures: 5) == 0, "network no wait")

        let t0 = now
        await ConnectionHealth.record(LLUError.server(500, nil), now: t0)
        check(ConnectionHealth.state?.failures == 1, "1 failure")
        do { try ConnectionHealth.checkAllowed(now: t0.addingTimeInterval(30)); check(false, "should wait") } catch is ConnectionHealth.Waiting { check(true, "") } catch { check(false, "\(error)") }
        do { try ConnectionHealth.checkAllowed(now: t0.addingTimeInterval(30), force: true); check(true, "") } catch { check(false, "force") }
        do { try ConnectionHealth.checkAllowed(now: t0.addingTimeInterval(61)); check(true, "") } catch { check(false, "after wait") }
        await ConnectionHealth.record(ConnectionHealth.Waiting(problem: .server, until: t0), now: t0)
        check(ConnectionHealth.state?.failures == 1, "Waiting not counted")
        await ConnectionHealth.record(LLUError.server(500, nil), now: t0.addingTimeInterval(70))
        check(ConnectionHealth.state?.failures == 2 && ConnectionHealth.state?.since == t0, "streak kept")
        check(!ConnectionHealth.shouldNotify(ConnectionHealth.state!, now: t0.addingTimeInterval(70)), "no notify yet")
        var st = ConnectionHealth.state!; st.failures = 3
        check(ConnectionHealth.shouldNotify(st, now: t0.addingTimeInterval(11 * 60)), "notify after 10 min, 3 failures")
        check(!ConnectionHealth.shouldNotify(.init(problem: .network, since: t0, failures: 50, lastAttempt: t0, notified: false), now: t0.addingTimeInterval(3600)), "network never")
        check(ConnectionHealth.shouldNotify(.init(problem: .signIn, since: t0, failures: 1, lastAttempt: t0, notified: false), now: t0), "signIn immediately")
        await ConnectionHealth.record(URLError(.timedOut), now: t0.addingTimeInterval(200))
        check(ConnectionHealth.problem == .network && ConnectionHealth.state?.failures == 1, "new problem resets streak")
        await ConnectionHealth.recordSuccess(now: t0.addingTimeInterval(300))
        check(ConnectionHealth.state == nil, "cleared")
        ConnectionHealth.state = .init(problem: .signIn, since: t0, failures: 1, lastAttempt: t0, notified: true)
        do { try ConnectionHealth.checkAllowed(now: t0.addingTimeInterval(86_400), force: true); check(false, "signIn must block") } catch LLUError.badCredentials { check(true, "") } catch { check(false, "\(error)") }
        check(ConnectionHealth.nextAttempt(ConnectionHealth.state) == .distantFuture, "never")
        ConnectionHealth.state = nil


    }
}

// MARK: First sign-in

/// Answers LibreLinkUp requests from a table, so nothing reaches the server.
private final class StubServer: URLProtocol {
    enum Answer {
        case json(String, http: Int = 200)
        case fails(URLError.Code)
    }
    /// By the end of the path: "login", "connections" or "graph".
    static var answers: [String: Answer] = [:]

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        switch Self.answers[request.url!.lastPathComponent] {
        case .json(let body, let http):
            let response = HTTPURLResponse(url: request.url!, statusCode: http, httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(body.utf8))
            client?.urlProtocolDidFinishLoading(self)
        case .fails(let code):
            client?.urlProtocol(self, didFailWithError: URLError(code))
        case nil:
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
        }
    }
}

/// What a new user is told for each way a first sign-in can go. The account
/// and every answer are made up.
final class FirstSignInTests: XCTestCase {
    private static let login = #"{"status":0,"data":{"user":{"id":"u1"},"authTicket":{"token":"t","expires":4102444800}}}"#
    private static let person = #""patientId":"p1","firstName":"Sam","lastName":"Taylor","targetLow":70,"targetHigh":180"#
    private static let reading = #"{"ValueInMgPerDl":112,"TrendArrow":3,"FactoryTimestamp":"12/8/2026 3:14:15 PM"}"#

    private static let noReading = "Signed in, but the sensor has no reading yet. A new sensor takes about an hour to start; an ended one needs replacing. Readings will show here on their own."

    override func setUp() {
        StubServer.answers = ["login": .json(Self.login)]
        reset()
    }

    override func tearDown() { reset() }

    private func reset() {
        CredentialStore.session = nil
        Following.people = []
        Following.chosenId = nil
    }

    private func fetch() async throws -> GlucoseSnapshot {
        try await LiveGlucoseService(credentials: Credentials(email: "follower@example.com", password: "x"),
                                     client: LibreLinkUpClient(protocolClasses: [StubServer.self])).fetchSnapshot()
    }

    /// The error a sign-in ends with, or nil with a test failure when it works.
    private func failure(file: StaticString = #filePath, line: UInt = #line) async -> Error? {
        do {
            _ = try await fetch()
            XCTFail("expected an error", file: file, line: line)
            return nil
        } catch { return error }
    }

    /// Someone followed, with `measurement` as the current reading and `graph` as the history.
    private func follow(measurement: String, graph: String) {
        let connection = "{\(Self.person),\"glucoseMeasurement\":\(measurement)}"
        StubServer.answers["connections"] = .json("{\"status\":0,\"data\":[\(connection)]}")
        StubServer.answers["graph"] = .json("{\"status\":0,\"data\":{\"connection\":\(connection)\(graph)}}")
    }

    func testCurrentReadingSignsIn() async throws {
        follow(measurement: Self.reading, graph: ",\"graphData\":[\(Self.reading)]")
        let snapshot = try await fetch()
        XCTAssertEqual(snapshot.current.mgdl, 112)
        XCTAssertEqual(snapshot.patientName, "Sam Taylor")
    }

    func testNoCurrentReading() async {
        for graph in [",\"graphData\":[]", ",\"graphData\":[\(Self.reading)]", ",\"graphData\":null", ""] {
            follow(measurement: "null", graph: graph)
            let error = await failure()
            XCTAssertEqual(error.map(LLUError.message), Self.noReading, "graph: \(graph)")
        }
    }

    func testOtherCases() async {
        StubServer.answers["login"] = .json(#"{"status":2,"error":{"message":"notAuthenticated"}}"#)
        var error = await failure()
        XCTAssertEqual(error.map(LLUError.message),
                       "Wrong email or password. Use the follower account you invited in the Libre app.", "wrong password")

        StubServer.answers["login"] = .json(#"{"status":4,"data":{"step":{"type":"tou"}}}"#)
        error = await failure()
        XCTAssertEqual(error.map(LLUError.message),
                       "LibreLinkUp needs you to accept new terms. Open the LibreLinkUp phone app, sign in with this account, then try again.", "terms")

        StubServer.answers["login"] = .json(#"{"status":429,"data":{"code":60,"message":"locked"}}"#, http: 429)
        error = await failure()
        XCTAssertEqual(error.map(LLUError.message),
                       "Too many tries. Wait a few minutes, then try again.", "too many tries")

        StubServer.answers["login"] = .fails(.notConnectedToInternet)
        error = await failure()
        XCTAssertEqual(error.map(LLUError.message),
                       "Can't reach LibreLinkUp. Check that the watch has Wi-Fi or your iPhone is nearby, then try again.", "offline")

        StubServer.answers["login"] = .json(Self.login)
        StubServer.answers["connections"] = .json(#"{"status":0,"data":[]}"#)
        error = await failure()
        XCTAssertEqual(error.map(LLUError.message),
                       "This account follows nobody yet. In the Libre app, invite this email as a follower. Accept the invite in the LibreLinkUp phone app, then try again.", "nobody followed")
    }

    /// A reading in a form the app can't read is LibreLinkUp changing, not a sensor without one.
    func testUnreadableReadingIsNotAMissingOne() async {
        follow(measurement: #"{"ValueInMgPerDl":112,"FactoryTimestamp":"2026-12-08"}"#, graph: ",\"graphData\":[]")
        let error = await failure()
        XCTAssertEqual(error.flatMap { ConnectionHealth.Problem($0) }, .serverChanged)
    }

    func testNoReadingIsNotAConnectionProblem() {
        XCTAssertNil(ConnectionHealth.Problem(LLUError.noReadings))
        XCTAssertEqual(Diagnostics.describe(LLUError.noReadings), "No reading yet")
    }
}
