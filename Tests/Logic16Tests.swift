import XCTest

// Ported from the throwaway logic-test16 script: one method runs the
// original checks in order; each check is an XCTest assertion.
final class Logic16Tests: XCTestCase {
    func testChecks() throws {
        func check(_ c: Bool, _ m: String, file: StaticString = #filePath, line: UInt = #line) { XCTAssertTrue(c, m, file: file, line: line) }
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "Europe/Istanbul")!
        let base = cal.date(from: DateComponents(year: 2026, month: 12, day: 1))!
        func t(_ h: Double) -> Date { base.addingTimeInterval(h * 3600) }
        func r(_ h: Double, _ v: Double) -> GlucoseReading { GlucoseReading(mgdl: v, trend: .unknown, date: t(h)) }
        func steady(from: Double, to: Double, _ v: Double = 120) -> [GlucoseReading] { stride(from: from, through: to, by: 0.25).map { r($0, v) } }

        // LowFree
        check(LowFree.run([], low: 70, now: t(1)) == nil, "empty")
        check(LowFree.run([r(0, 100)], low: 70, now: t(0.5)) == nil, "under an hour")
        var run = LowFree.run(steady(from: 0, to: 100), low: 70, now: t(100))!
        check(run.atLeast && run.days == 4 && run.since == t(0), "no lows: at least 4 days")
        run = LowFree.run(steady(from: 0, to: 10) + [r(10.25, 60), r(10.5, 65)] + steady(from: 10.75, to: 60), low: 70, now: t(60))!
        check(!run.atLeast && run.since == t(10.75) && run.hours == 49 && run.days == 2, "since low ended \(run.hours)")
        check(run.next.days == 3 && abs(run.next.progress - (49.25/24 - 1) / 2) < 0.01, "next milestone 3 \(run.next)")
        run = LowFree.run(steady(from: 0, to: 5) + [r(5.25, 60)], low: 70, now: t(5.3))!
        check(run.length == 0, "low now")
        check(LowFree.Run(since: t(0), atLeast: false, length: 0.5 * 86400).next.days == 1, "first milestone 1 day")
        check(LowFree.Run(since: t(0), atLeast: false, length: 100 * 86400).next.days == 120, "past 90 -> 120")
        check(LowFree.Run(since: t(0), atLeast: false, length: 7 * 86400).next.days == 14, "exactly 7 -> 14, progress 0")
        check(LowFree.run(steady(from: 0, to: 30), low: 70, now: t(20))!.length == 20 * 3600, "ignores future readings")

        // DayEnd: day 2 (Dec 2) full steady at 120
        let now = t(24 * 2 + 9) // Dec 3, 09:00
        var rs = steady(from: 24, to: 47.75)
        var due = DayEnd.due(readings: rs, low: 70, high: 180, goal: 70, now: now, lastShown: nil, calendar: cal)
        check(due?.day == "2026-12-02" && due?.reason == .goal(percent: 100, noLows: true), "perfect day \(String(describing: due))")
        check(DayEnd.due(readings: rs, low: 70, high: 180, goal: 70, now: now, lastShown: "2026-12-02", calendar: cal) == nil, "shown")
        // 60% in range, no lows -> noLows
        rs = steady(from: 24, to: 33.5, 200) + steady(from: 33.75, to: 47.75)
        due = DayEnd.due(readings: rs, low: 70, high: 180, goal: 70, now: now, lastShown: nil, calendar: cal)
        if case .noLows(let p)? = due?.reason { check(p == 59, "noLows 59 \(p)") } else { check(false, "noLows \(String(describing: due))") }
        // with a low and under goal -> nil
        rs = steady(from: 24, to: 33.5, 200) + [r(33.75, 60)] + steady(from: 34, to: 47.75)
        check(DayEnd.due(readings: rs, low: 70, high: 180, goal: 70, now: now, lastShown: nil, calendar: cal) == nil, "bad day")
        // goal met with a low
        rs = [r(24, 60)] + steady(from: 24.25, to: 47.75)
        due = DayEnd.due(readings: rs, low: 70, high: 180, goal: 70, now: now, lastShown: nil, calendar: cal)
        check(due?.reason == .goal(percent: 99, noLows: false), "goal with low \(String(describing: due))")
        // partial day
        check(DayEnd.due(readings: steady(from: 40, to: 47.75), low: 70, high: 180, goal: 70, now: now, lastShown: nil, calendar: cal) == nil, "partial")

    }
}
