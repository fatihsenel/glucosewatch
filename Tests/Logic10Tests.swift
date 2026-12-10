import XCTest

// Ported from the throwaway logic-test10 script: one method runs the
// original checks in order; each check is an XCTest assertion.
final class Logic10Tests: XCTestCase {
    func testChecks() throws {
        func check(_ c: Bool, _ m: String, file: StaticString = #filePath, line: UInt = #line) { XCTAssertTrue(c, m, file: file, line: line) }
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
        let now = Date(timeIntervalSince1970: 1_765_000_000) // some time of day
        let today = cal.startOfDay(for: now)
        func ev(_ kind: LoggedEvent.Kind, _ minAgo: Double, _ amt: Double) -> LoggedEvent { LoggedEvent(date: now.addingTimeInterval(-minAgo*60), kind: kind, amount: amt) }
        // OnBoard.active
        let evs = [ev(.insulin, 30, 4), ev(.insulin, 300, 2), ev(.meal, 60, 45), ev(.meal, 400, 30)]
        check(OnBoard.active(.insulin, evs, at: now, durationHours: 4) == 4, "active insulin 4")
        check(OnBoard.active(.meal, evs, at: now, durationHours: 3) == 45, "active carbs 45")
        check(OnBoard.insulin(evs, at: now, durationHours: 4) <= 4, "remaining <= dosed")
        // WeekRecap: 14 days of 15-min slots
        func series(days: Int, _ f: (Int, Int) -> Double) -> [GlucoseReading] {
            (0..<(days*96)).map { i in GlucoseReading(mgdl: f(i / 96, i % 96), trend: .stable, date: now.addingTimeInterval(-Double(days*96 - i) * 900 + 1)) }
        }
        // previous week all 200 (0%); this week: 110 except a low hour at a fixed spot
        let data = series(days: 14) { d, s in d < 7 ? 200 : ((d == 10 && s < 4) ? 60 : 110) }
        let w = WeekRecap(data, low: 70, high: 180, now: now, calendar: cal)!
        check(w.previousInRange == 0, "prev 0: \(String(describing: w.previousInRange))")
        check(w.inRange >= 98, "this week ~99: \(w.inRange)")
        check(w.lows == 1 && w.previousLows == 0, "lows \(w.lows) \(String(describing: w.previousLows))")
        check(w.best != nil && w.best!.percent == 100, "best 100: \(String(describing: w.best))")
        check(w.longestLowFree > 3 * 86_400, "longest > 3 days: \(w.longestLowFree/3600)h")
        check(WeekRecap(Array(data.suffix(20)), low: 70, high: 180, now: now, calendar: cal) == nil, "too little data -> nil")
        let gappy = series(days: 7) { _, s in s % 8 == 0 ? 110 : -1 }.filter { $0.mgdl > 0 }  // every 2h
        let wg = WeekRecap(gappy, low: 70, high: 180, now: now, calendar: cal)
        check(wg == nil || wg!.longestLowFree <= 15*60, "gaps break the stretch")
        // HourGrid
        let g = HourGrid.cells(data, days: 7, now: now, calendar: cal)
        check(g.count == 7 && g.allSatisfy { $0.count == 24 }, "7x24")
        let hNow = cal.component(.hour, from: now)
        check(g[6][hNow] != nil && (hNow == 23 || g[6][hNow + 1] == nil), "today future empty")
        check(g[0][12] == 110 || g[0][12] == 60, "values: \(String(describing: g[0][12]))")

    }
}
