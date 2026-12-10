import XCTest

// Ported from the throwaway logic-test19 script: one method runs the
// original checks in order; each check is an XCTest assertion.
final class Logic19Tests: XCTestCase {
    func testChecks() throws {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
        let base = cal.date(from: DateComponents(year: 2026, month: 11, day: 1))!
        func day(_ d: Int, _ f: (Int) -> Double, slots: Int = 96) -> [GlucoseReading] {
            (0..<slots).map { GlucoseReading(mgdl: f($0), trend: .unknown, date: base.addingTimeInterval(Double(d) * 86400 + Double($0) * 900), isHigh: false, isLow: false) }
        }
        func check(_ c: Bool, _ m: String, file: StaticString = #filePath, line: UInt = #line) { XCTAssertTrue(c, m, file: file, line: line) }
        let now = base.addingTimeInterval(40 * 86400)
        // 10 perfect flat days
        var s: [GlucoseReading] = []
        for d in 0..<10 { s += day(d) { _ in 120 } }
        var days = Badge.days(s, low: 70, high: 180, now: now, calendar: cal)
        check(days.count == 10, "10 days")
        var e = Badge.earned(days, calendar: cal)
        check(e[.tracked7] != nil && e[.perfectDay] != nil && e[.steadyDay] != nil && e[.lowFree7] != nil && e[.goodWeek] != nil && e[.greatWeek] != nil, "flat earns")
        check(e[.lowFree14] == nil && e[.tracked30] == nil, "not 14/30")
        check(e[.lowFree7] == days[6].start, "lowFree7 on day 7")
        // a low on day 3 resets run
        s = []; for d in 0..<10 { s += day(d) { i in d == 3 && i == 10 ? 60 : 120 } }
        e = Badge.earned(Badge.days(s, low: 70, high: 180, now: now, calendar: cal), calendar: cal)
        check(e[.lowFree7] == nil, "low resets")
        // missing day breaks run and week
        s = []; for d in 0..<10 where d != 4 { s += day(d) { _ in 120 } }
        e = Badge.earned(Badge.days(s, low: 70, high: 180, now: now, calendar: cal), calendar: cal)
        check(e[.lowFree7] == nil && e[.goodWeek] == nil, "gap breaks")
        check(e[.tracked7] != nil, "tracked7 counts days")
        // partial day ignored
        s = day(0, { _ in 120 }, slots: 50)
        check(Badge.days(s, low: 70, high: 180, now: now, calendar: cal).isEmpty, "partial ignored")
        // today excluded
        let today = cal.startOfDay(for: now)
        check(Badge.days(day(39) { _ in 120 }, low: 70, high: 180, now: now, calendar: cal).count == 1, "yesterday counts")
        _ = today
        // swingy day: not steady, not perfect
        s = day(0) { i in i % 2 == 0 ? 80 : 200 }
        e = Badge.earned(Badge.days(s, low: 70, high: 180, now: now, calendar: cal), calendar: cal)
        check(e[.steadyDay] == nil && e[.perfectDay] == nil, "swingy")

    }
}
