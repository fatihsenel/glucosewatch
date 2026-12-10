import XCTest

// Ported from the throwaway logic-test13 script: one method runs the
// original checks in order; each check is an XCTest assertion.
final class Logic13Tests: XCTestCase {
    func testChecks() throws {
        func check(_ c: Bool, _ m: String, file: StaticString = #filePath, line: UInt = #line) { XCTAssertTrue(c, m, file: file, line: line) }
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "Europe/Istanbul")!
        let base = cal.date(from: DateComponents(year: 2026, month: 12, day: 8, hour: 0))!
        func r(_ min: Double, _ v: Double) -> GlucoseReading { GlucoseReading(mgdl: v, trend: .unknown, date: base.addingTimeInterval(min*60)) }

        // Gaps
        let rs = [r(0,100), r(15,110), r(30,120), r(90,150), r(105,140), r(200,90)]
        let seg = ReadingGaps.segments(rs)
        check(seg.count == 3, "3 segments \(seg.count)")
        check(seg.map(\.count) == [3,2,1], "segment sizes")
        let gaps = ReadingGaps.gaps(rs)
        check(gaps.count == 2, "2 gaps")
        check(gaps[0].length == 3600, "gap length 60m")
        check(gaps[0].middle == base.addingTimeInterval(60*60), "gap middle")
        check(ReadingGaps.segments([]).isEmpty, "empty")
        check(ReadingGaps.gaps([r(0,100)]).isEmpty, "single")
        check(ReadingGaps.segments([r(0,1), r(25,2)]).count == 1, "25 min exactly not a break")
        check(ReadingGaps.segments([r(0,1), r(25.5,2)]).count == 2, "25.5 min is a break")
        check(ReadingGaps.label(45*60) == "45m", "label 45m")
        check(ReadingGaps.label(80*60) == "1h 20m", "label 1h20")
        check(ReadingGaps.label(3*3600) == "3h", "label 3h")
        check(ReadingGaps.label(3599) == "1h", "label rounds")

        // Week mosaic
        let now = base.addingTimeInterval(12*3600) // Dec 8 noon
        var week: [GlucoseReading] = []
        for d in 0..<3 { for i in 0..<20 { week.append(GlucoseReading(mgdl: i < 15 ? 120 : 200, trend: .unknown, date: base.addingTimeInterval(Double(-d)*86400 + Double(i)*900))) } }
        let days = WeekMosaic.days(week, now: now, low: 70, high: 180, calendar: cal)
        check(days.count == 7, "7 days")
        check(days.last!.start == base, "last is today")
        check(days.first!.start == cal.date(byAdding: .day, value: -6, to: base)!, "first is 6 days back")
        check(days.last!.slots.count == 20, "today slots \(days.last!.slots.count)")
        check(abs((days.last!.inRange ?? 0) - 0.75) < 0.001, "today 75%")
        check(days[0].inRange == nil, "empty day nil")
        let sparse = WeekMosaic.days([r(0,100), r(15,100)], now: now, low: 70, high: 180, calendar: cal)
        check(sparse.last!.inRange == nil && sparse.last!.slots.count == 2, "under 8 slots -> nil but slots kept")

        // Day replay
        let frames = DayReplay.frames(week.shuffled(), day: now, calendar: cal)
        check(frames.count == 20, "frames today")
        check(zip(frames, frames.dropFirst()).allSatisfy { $0.date < $1.date }, "sorted")
        let tail = DayReplay.tail(frames, at: 4, window: 30*60)
        check(tail.count == 2, "tail last 30 min before frame 4 = frames 2,3 (\(tail.count))")
        check(DayReplay.tail(frames, at: 0, window: 1800).isEmpty, "tail at 0")
        check(DayReplay.tail(frames, at: 99, window: 1800).isEmpty, "tail out of range")
        check(abs(DayReplay.step(frameCount: 96) - 0.125) < 1e-9, "step 96")
        check(DayReplay.step(frameCount: 10000) == 0.03, "step floor")
        check(DayReplay.step(frameCount: 0) == 12, "step zero frames")

        // Morning card (night 23-07)
        let at8 = cal.date(from: DateComponents(year: 2026, month: 12, day: 8, hour: 8))!
        let n = MorningCard.due(now: at8, start: 23, end: 7, lastShown: nil, calendar: cal)
        check(n != nil, "due at 8")
        check(n?.end == cal.date(from: DateComponents(year: 2026, month: 12, day: 8, hour: 7)), "night ends 7")
        check(MorningCard.due(now: at8, start: 23, end: 7, lastShown: MorningCard.key(n!, calendar: cal), calendar: cal) == nil, "not twice")
        check(MorningCard.due(now: at8, start: 23, end: 7, lastShown: "2026-12-07", calendar: cal) != nil, "yesterday's key doesn't block")
        let at13 = cal.date(from: DateComponents(year: 2026, month: 12, day: 8, hour: 13))!
        check(MorningCard.due(now: at13, start: 23, end: 7, lastShown: nil, calendar: cal) == nil, "too late at 13")
        let at3 = cal.date(from: DateComponents(year: 2026, month: 12, day: 8, hour: 3))!
        check(MorningCard.due(now: at3, start: 23, end: 7, lastShown: nil, calendar: cal) == nil, "during night: previous night ended >5h ago")
        let at1159 = cal.date(from: DateComponents(year: 2026, month: 12, day: 8, hour: 11, minute: 59))!
        check(MorningCard.due(now: at1159, start: 23, end: 7, lastShown: nil, calendar: cal) != nil, "11:59 still due")


    }
}
