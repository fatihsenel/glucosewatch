import XCTest

// Ported from the throwaway logic-test12 script: one method runs the
// original checks in order; each check is an XCTest assertion.
final class Logic12Tests: XCTestCase {
    func testChecks() throws {
        func check(_ c: Bool, _ m: String, file: StaticString = #filePath, line: UInt = #line) { XCTAssertTrue(c, m, file: file, line: line) }
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let d = 86_400.0
        // merge
        let s1 = SensorInfo(serial: "A", activated: now.addingTimeInterval(-20*d), lifetimeDays: 14)
        var log = SensorLog.merge([], s1, now: now.addingTimeInterval(-10*d))
        check(log.count == 1, "first")
        log = SensorLog.merge(log, s1, now: now.addingTimeInterval(-10*d + 600))
        check(log[0].lastSeen == now.addingTimeInterval(-10*d), "lastSeen not bumped under 30 min")
        log = SensorLog.merge(log, s1, now: now.addingTimeInterval(-7*d))
        check(log.count == 1 && log[0].lastSeen == now.addingTimeInterval(-7*d), "lastSeen bumped")
        // same serial, moved activation -> same record
        let s1b = SensorInfo(serial: "A", activated: now.addingTimeInterval(-20*d + 300), lifetimeDays: 14)
        log = SensorLog.merge(log, s1b, now: now.addingTimeInterval(-7*d))
        check(log.count == 1 && log[0].activated == s1b.activated, "serial match")
        // new sensor, ended first one early (after 10 d)
        let s2 = SensorInfo(serial: "B", activated: now.addingTimeInterval(-10*d), lifetimeDays: 14)
        log = SensorLog.merge(log, s2, now: now)
        check(log.count == 2 && log.last?.serial == "B", "second")
        // no serial: match on activation
        let s3 = SensorInfo(serial: nil, activated: now.addingTimeInterval(-2*d), lifetimeDays: 14)
        var l2 = SensorLog.merge([], s3, now: now)
        l2 = SensorLog.merge(l2, SensorInfo(serial: nil, activated: s3.activated.addingTimeInterval(30), lifetimeDays: 14), now: now)
        check(l2.count == 1, "activation match")
        // keep limit
        var many: [SensorRecord] = []
        for i in 0..<20 { many = SensorLog.merge(many, SensorInfo(serial: "S\(i)", activated: now.addingTimeInterval(Double(i)*d), lifetimeDays: 14), now: now) }
        check(many.count == SensorLog.keep && many.first?.serial == "S8", "keep \(many.count)")
        // bars
        let readings = stride(from: -9.5*d, to: 0, by: 300).compactMap { t -> GlucoseReading? in
            (t > -5*d && t < -5*d + 3*3600) ? nil : GlucoseReading(mgdl: 120, trend: .stable, date: now.addingTimeInterval(t)) }
        let bars = SensorLog.bars(log, readings: readings, now: now)
        check(bars.count == 2, "bars")
        check(bars[0].endedEarly && abs(bars[0].days - 10) < 0.01, "first ended early \(bars[0].days)")
        check(!bars[0].isCurrent && bars[1].isCurrent, "current")
        check(bars[1].gaps.count == 1 && bars[1].gaps[0].duration >= 3*3600, "gap \(bars[1].gaps)")
        check(bars[0].gaps.isEmpty, "no gaps judged before history")
        // expired last sensor, nothing after
        let old = [SensorRecord(serial: "Z", activated: now.addingTimeInterval(-20*d), lifetimeDays: 14, lastSeen: now.addingTimeInterval(-6*d))]
        let ob = SensorLog.bars(old, readings: [], now: now)
        check(!ob[0].isCurrent && abs(ob[0].days - 14) < 0.01 && !ob[0].endedEarly, "expired \(ob[0].days)")
        let early = [SensorRecord(serial: "Z", activated: now.addingTimeInterval(-20*d), lifetimeDays: 14, lastSeen: now.addingTimeInterval(-15*d))]
        check(SensorLog.bars(early, readings: [], now: now)[0].endedEarly, "lastSeen early, no successor")

        // expected recovery path
        let start = now, recheck = now.addingTimeInterval(15*60)
        let path = LowTreatment.expectedPath(from: start, startMgdl: 60, carbs: 15, recheckAt: recheck)
        check(path.count == 16, "points \(path.count)")
        check(path.first?.mgdl == 60 && abs((path.last?.mgdl ?? 0) - 105) < 0.001, "ends")
        check(zip(path, path.dropFirst()).allSatisfy { $0.mgdl <= $1.mgdl }, "monotone")
        check(abs(path[8].mgdl - 60) > 20, "midway risen")
        check(LowTreatment.expected(at: start.addingTimeInterval(-60), on: path)?.mgdl == 60, "clamp before")
        check(LowTreatment.expected(at: recheck.addingTimeInterval(600), on: path)?.mgdl == path.last?.mgdl, "clamp after")
        check(LowTreatment.expectedPath(from: start, startMgdl: 60, carbs: 15, recheckAt: start).isEmpty, "zero span")

    }
}
