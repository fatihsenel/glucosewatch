import XCTest

// Ported from the throwaway logic-test14 script: one method runs the
// original checks in order; each check is an XCTest assertion.
final class Logic14Tests: XCTestCase {
    func testChecks() throws {
        func check(_ c: Bool, _ m: String, file: StaticString = #filePath, line: UInt = #line) { XCTAssertTrue(c, m, file: file, line: line) }
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "Europe/Istanbul")!
        let base = cal.date(from: DateComponents(year: 2026, month: 12, day: 9, hour: 0))!
        func r(_ min: Double, _ v: Double) -> GlucoseReading { GlucoseReading(mgdl: v, trend: .unknown, date: base.addingTimeInterval(min*60)) }
        func series(_ vals: [(Double, Double)]) -> [GlucoseReading] { vals.map { r($0.0, $0.1) } }
        let far = base.addingTimeInterval(86400)

        // Episodes: low 20 min, then in range, then high 30 min
        var rs = series([(0,100),(5,65),(10,60),(15,58),(20,62),(25,66),(30,90),(35,150),(40,190),(50,220),(60,200),(70,185),(75,170)])
        var e = Episodes.find(rs, low: 70, high: 180, now: far)
        check(e.count == 2, "2 episodes \(e.count)")
        check(e[0].kind == .low && e[0].start == r(5,0).date && e[0].end == r(30,0).date, "low span")
        check(e[0].extreme.mgdl == 58, "lowest 58")
        check(e[1].kind == .high && e[1].extreme.mgdl == 220 && e[1].end == r(75,0).date, "high span")
        check(!e[0].ongoing && !e[1].ongoing, "not ongoing")
        // short spike under 15 min dropped
        rs = series([(0,100),(5,190),(10,100)])
        check(Episodes.find(rs, low: 70, high: 180, now: far).isEmpty, "10 min high dropped")
        // short urgent low kept
        rs = series([(0,100),(5,50),(10,100)])
        check(Episodes.find(rs, low: 70, high: 180, now: far).count == 1, "short urgent low kept")
        // ongoing
        rs = series([(0,100),(5,60),(10,58)])
        e = Episodes.find(rs, low: 70, high: 180, now: r(12,0).date)
        check(e.count == 1 && e[0].ongoing && e[0].end == r(10,0).date, "ongoing low")
        check(Episodes.find(rs, low: 70, high: 180, now: r(60,0).date).first?.ongoing != true, "stale: not ongoing (and short -> dropped)")
        // gap splits
        rs = series([(0,60),(10,60),(20,60),(80,60),(90,60),(100,60)])
        e = Episodes.find(rs, low: 70, high: 180, now: far)
        check(e.count == 2 && e[0].end == r(20,0).date && e[1].start == r(80,0).date, "gap splits low")
        // low directly to high
        rs = series([(0,60),(10,60),(20,60),(30,200),(40,200),(50,200),(60,100)])
        e = Episodes.find(rs, low: 70, high: 180, now: far)
        check(e.count == 2 && e[0].end == r(30,0).date && e[1].kind == .high, "low to high")
        check(Episodes.find([], low: 70, high: 180, now: far).isEmpty, "empty")

        // Hovering at the limit merges
        rs = series([(0,100),(5,65),(10,72),(15,64),(20,73),(25,62),(30,100)])
        e = Episodes.find(rs, low: 70, high: 180, now: far)
        check(e.count == 1 && e[0].start == r(5,0).date && e[0].end == r(30,0).date && e[0].extreme.mgdl == 62, "flicker merged \(e.count)")
        // 20 min back in range keeps them apart (each 15 min long)
        rs = series([(0,60),(5,60),(10,60),(15,100),(20,100),(25,100),(30,100),(35,60),(40,60),(45,60),(50,100)])
        check(Episodes.find(rs, low: 70, high: 180, now: far).count == 2, "20 min apart stays 2")
        // low then high never merge
        rs = series([(0,60),(10,60),(20,200),(30,200),(40,100)])
        check(Episodes.find(rs, low: 70, high: 180, now: far).map(\.kind) == [.low, .high], "kinds kept")

        // Needle
        check(TrendNeedle.degrees(rate: 0) == 0, "flat")
        check(TrendNeedle.degrees(rate: 3) == -90, "up full")
        check(TrendNeedle.degrees(rate: -6) == 90, "down clamp")
        check(abs(TrendNeedle.degrees(rate: 1.5) + 45) < 1e-9, "half up")

        // Sky
        func at(_ h: Int) -> SkyPhase { SkyPhase.at(cal.date(bySettingHour: h, minute: 30, second: 0, of: base)!, calendar: cal) }
        check(at(4) == .night && at(5) == .dawn && at(7) == .dawn && at(8) == .day && at(16) == .day && at(17) == .dusk && at(20) == .dusk && at(21) == .night && at(0) == .night, "sky phases")

        // Grade
        check(WeekMosaic.grade(nil) == .none && WeekMosaic.grade(0.7) == .good && WeekMosaic.grade(0.69) == .fair && WeekMosaic.grade(0.5) == .fair && WeekMosaic.grade(0.49) == .poor, "grades")


    }
}
