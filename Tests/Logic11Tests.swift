import XCTest

// Ported from the throwaway logic-test11 script: one method runs the
// original checks in order; each check is an XCTest assertion.
final class Logic11Tests: XCTestCase {
    func testChecks() throws {
        func check(_ c: Bool, _ m: String, file: StaticString = #filePath, line: UInt = #line) { XCTAssertTrue(c, m, file: file, line: line) }
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 9, hour: 15))!
        func r(_ minsAgo: Double, _ v: Double) -> GlucoseReading { GlucoseReading(mgdl: v, trend: .stable, date: now.addingTimeInterval(-minsAgo*60)) }

        // OnBoard.active
        let ev = [LoggedEvent(date: now.addingTimeInterval(-40*60), kind: .meal, amount: 45),
                  LoggedEvent(date: now.addingTimeInterval(-20*60), kind: .insulin, amount: 4),
                  LoggedEvent(date: now.addingTimeInterval(-5*3600), kind: .insulin, amount: 6),
                  LoggedEvent(date: now.addingTimeInterval(10*60), kind: .insulin, amount: 2)]
        check(OnBoard.active(.insulin, ev, at: now, durationHours: 4) == 4, "active insulin excludes old/future")
        check(OnBoard.active(.meal, ev, at: now, durationHours: 3) == 45, "active carbs")
        check(OnBoard.active(.meal, [], at: now, durationHours: 3) == 0, "empty")

        // WeekRecap: too little data -> nil
        check(WeekRecap((0..<20).map { r(Double($0)*15, 120) }, low: 70, high: 180, now: now, calendar: cal) == nil, "needs data")
        // Full week all 120 except a low 2 days ago
        var rs: [GlucoseReading] = []
        for i in 0..<(7*96) { let m = Double(i)*15 + 1; rs.append(r(m, (m > 2*1440 && m < 2*1440+31) ? 60 : 120)) }
        let w = WeekRecap(rs, low: 70, high: 180, now: now, calendar: cal)!
        check(w.inRange >= 99, "inRange \(w.inRange)")
        check(w.lows == 1, "lows \(w.lows)")
        check(w.previousInRange == nil && w.previousLows == nil, "no previous week")
        check(w.longestLowFree > 4.5*86400 && w.longestLowFree <= 5*86400, "longest \(w.longestLowFree/3600)h")
        check(w.best != nil, "best day")
        // with previous week of highs
        var rs2 = rs; for i in 0..<(7*96) { rs2.append(r(7*1440 + Double(i)*15 + 1, 250)) }
        let w2 = WeekRecap(rs2, low: 70, high: 180, now: now, calendar: cal)!
        check(w2.previousInRange == 0 && w2.previousLows == 0, "prev \(String(describing: w2.previousInRange))")
        // gap breaks the stretch
        var rs3: [GlucoseReading] = []
        for i in 0..<(3*96) { let m = Double(i)*15 + 1; if m > 1440 && m < 1440+120 { continue }; rs3.append(r(m, 120)) }
        let w3 = WeekRecap(rs3, low: 70, high: 180, now: now, calendar: cal)!
        check(w3.longestLowFree < 2*86400 && w3.longestLowFree > 1*86400 - 3600, "gap breaks \(w3.longestLowFree/3600)h")

        // HourGrid
        let g = HourGrid.cells([r(30, 100), r(45, 140), r(26*60, 200), r(8*1440, 50)], now: now, calendar: cal)
        check(g.count == 7 && g.allSatisfy { $0.count == 24 }, "shape")
        check(g[6][14] == 120, "today 14h avg \(String(describing: g[6][14]))")
        check(g[5][13] == 200, "yesterday 13h")
        check(g.flatMap { $0 }.compactMap { $0 }.count == 2, "old reading dropped")
        check(g[6][15] == nil, "future hour empty")

    }
}
