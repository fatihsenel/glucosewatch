import XCTest

// Ported from the throwaway logic-test20 script: one method runs the
// original checks in order; each check is an XCTest assertion.
final class Logic20Tests: XCTestCase {
    func testChecks() throws {
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        func r(_ min: Double, _ v: Double) -> GlucoseReading { GlucoseReading(mgdl: v, trend: .stable, date: t0.addingTimeInterval(min * 60), isHigh: false, isLow: false) }
        func check(_ name: String, _ got: GlucoseRange?, _ want: GlucoseRange?, file: StaticString = #filePath, line: UInt = #line) { XCTAssertEqual(got, want, name, file: file, line: line) }
        // 20 min high then back
        var tl = [r(0,150), r(5,190), r(10,200), r(15,195), r(20,188), r(25,170)]
        check("high 20m", BackInRange.cameBack(current: tl.last!, timeline: tl, low: 70, high: 180), .high)
        // one blip
        tl = [r(0,150), r(5,185), r(10,170)]
        check("blip", BackInRange.cameBack(current: tl.last!, timeline: tl, low: 70, high: 180), nil)
        // low 15m exactly
        tl = [r(0,80), r(5,65), r(10,62), r(15,66), r(20,75)]
        check("low 15m", BackInRange.cameBack(current: tl.last!, timeline: tl, low: 70, high: 180), .low)
        // still out
        tl = [r(0,190), r(5,200), r(10,210), r(15,220), r(20,215)]
        check("still out", BackInRange.cameBack(current: tl.last!, timeline: tl, low: 70, high: 180), nil)
        // gap before current
        tl = [r(0,190), r(5,200), r(10,210), r(15,220), r(60,150)]
        check("gap", BackInRange.cameBack(current: tl.last!, timeline: tl, low: 70, high: 180), nil)
        // in range before too
        tl = [r(0,150), r(5,160)]
        check("steady", BackInRange.cameBack(current: tl.last!, timeline: tl, low: 70, high: 180), nil)
        // unsorted input
        tl = [r(25,170), r(5,190), r(0,150), r(10,200), r(20,188), r(15,195)]
        check("unsorted", BackInRange.cameBack(current: r(25,170), timeline: tl, low: 70, high: 180), .high)

    }

    // Short age text under the dial.
    func testReadingAge() throws {
        XCTAssertEqual(ReadingAge.short(-5), "0s ago")
        XCTAssertEqual(ReadingAge.short(42), "42s ago")
        XCTAssertEqual(ReadingAge.short(59.9), "59s ago")
        XCTAssertEqual(ReadingAge.short(60), "1m ago")
        XCTAssertEqual(ReadingAge.short(65), "1m ago")
        XCTAssertEqual(ReadingAge.short(59 * 60 + 59), "59m ago")
        XCTAssertEqual(ReadingAge.short(2 * 3600 + 100), "2h ago")
    }

    // Reading-timed polling and the open-app fetch record.
    func testPollTimingAndFetchRecord() throws {
        let now = Date(timeIntervalSince1970: 1_000_000)
        // Reading 30 s old: the next lands at +30 s, asked for at +40 s.
        XCTAssertEqual(PollTiming.delay(lastReading: now.addingTimeInterval(-30), now: now), 40, accuracy: 0.01)
        // Reading 65 s old: next expected at -5 s (+10 settle = +5 s) is too soon, so the one after.
        XCTAssertEqual(PollTiming.delay(lastReading: now.addingTimeInterval(-65), now: now), 65, accuracy: 0.01)
        // Never sooner than 20 s.
        XCTAssertGreaterThanOrEqual(PollTiming.delay(lastReading: now.addingTimeInterval(-55), now: now), 20)
        // Never more than about a minute and a bit.
        for age in stride(from: 0.0, to: 300, by: 7) {
            let d = PollTiming.delay(lastReading: now.addingTimeInterval(-age), now: now)
            XCTAssertTrue(d >= 20 && d <= 80, "age \(age) gave \(d)")
        }
        // Old or missing readings: plain minute.
        XCTAssertEqual(PollTiming.delay(lastReading: now.addingTimeInterval(-600), now: now), 60)
        XCTAssertEqual(PollTiming.delay(lastReading: nil, now: now), 60)
        XCTAssertEqual(PollTiming.delay(lastReading: now.addingTimeInterval(30), now: now), 60)

        // Fetch record: counts reset with the day.
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
        var r = FetchRecord()
        let day1 = Date(timeIntervalSince1970: 86_400 * 100 + 3600)
        r.success(at: day1, duration: 0.8, readingDate: day1.addingTimeInterval(-12), calendar: cal)
        r.failure(at: day1.addingTimeInterval(60), reason: "Timed out", calendar: cal)
        XCTAssertEqual(r.todayCount, 2)
        XCTAssertEqual(r.todayFailures, 1)
        XCTAssertEqual(r.lastLag ?? -1, 12, accuracy: 0.01)
        XCTAssertEqual(r.lastFailureReason, "Timed out")
        r.success(at: day1.addingTimeInterval(86_400), duration: 1, readingDate: day1.addingTimeInterval(86_400), calendar: cal)
        XCTAssertEqual(r.todayCount, 1)
        XCTAssertEqual(r.todayFailures, 0)

        // Round-trips through defaults.
        let d = UserDefaults(suiteName: "Logic22Tests")!
        r.save(defaults: d)
        XCTAssertEqual(FetchRecord.load(defaults: d), r)
        d.removePersistentDomain(forName: "Logic22Tests")
    }
}
