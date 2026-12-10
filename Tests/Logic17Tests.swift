import XCTest

// Ported from the throwaway logic-test17 script: one method runs the
// original checks in order; each check is an XCTest assertion.
final class Logic17Tests: XCTestCase {
    func testChecks() throws {
        func check(_ c: Bool, _ m: String, file: StaticString = #filePath, line: UInt = #line) { XCTAssertTrue(c, m, file: file, line: line) }
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "Europe/Istanbul")!
        let day0 = cal.date(from: DateComponents(year: 2026, month: 12, day: 1))!
        func t(_ h: Double) -> Date { day0.addingTimeInterval(h * 3600) }
        func r(_ h: Double, _ v: Double) -> GlucoseReading { GlucoseReading(mgdl: v, trend: .unknown, date: t(h)) }

        // TypicalBand: days 0..4 with 100 at night, 160 in the afternoon (+ day-to-day spread)
        var rs: [GlucoseReading] = []
        for d in 0..<5 { for q in stride(from: 0.0, to: 24, by: 0.25) { rs.append(r(Double(d) * 24 + q, (q >= 12 && q < 18 ? 160 : 100) + Double(d) * 5)) } }
        let today = t(5 * 24 + 10)
        let band = TypicalBand.band(rs + [r(5 * 24 + 1, 300)], today: today, calendar: cal)
        check(band != nil, "band with 5 days")
        if let band {
            let night = band.range(at: t(5 * 24 + 3), calendar: cal)!
            let noon = band.range(at: t(5 * 24 + 15), calendar: cal)!
            check(night.lowerBound >= 100 && night.upperBound <= 120, "night band \(night)")
            check(noon.lowerBound >= 160 && noon.upperBound <= 180, "afternoon band \(noon)")
            check(night.upperBound < 200, "today's 300 left out")
            let pts = band.points(from: t(5 * 24 + 9), to: t(5 * 24 + 12), calendar: cal)
            check(pts.count == 13, "13 points \(pts.count)")
            check(band.points(from: t(10), to: t(9), calendar: cal).isEmpty, "backwards")
        }
        check(TypicalBand.band(Array(rs.prefix(96 * 2)), today: today, calendar: cal) == nil, "2 days too few")
        check(TypicalBand.band(rs, today: t(30 * 24), calendar: cal) == nil, "old data only")

        // DayStory
        let ev1 = LoggedEvent(date: t(5 * 24 + 8), kind: .meal, amount: 40, text: "Breakfast")
        let ev2 = LoggedEvent(date: t(5 * 24 + 9), kind: .insulin, amount: 3, text: nil)
        let evOld = LoggedEvent(date: t(4 * 24 + 9), kind: .insulin, amount: 3, text: nil)
        let evFuture = LoggedEvent(date: t(5 * 24 + 11), kind: .note, amount: nil, text: "later")
        let lows = Episodes.find([r(5 * 24 + 6, 60), r(5 * 24 + 6.25, 60), r(5 * 24 + 6.5, 60), r(5 * 24 + 6.75, 100)],
                                 low: 70, high: 180, now: today)
        let items = DayStory.items(events: [ev1, ev2, evOld, evFuture], episodes: lows, day: today, now: today, calendar: cal)
        check(items.count == 3, "3 items \(items.count)")
        check(items.first?.date == ev2.date && items.last?.date == t(5 * 24 + 6), "newest first")
        check(Set(items.map(\.id)).count == 3, "unique ids")
        let w = DayStory.window(items[0])
        check(w.start == ev2.date.addingTimeInterval(-1800) && w.end == ev2.date.addingTimeInterval(7200), "event window")
        let ew = DayStory.window(items[2])
        check(ew.start < t(5 * 24 + 6) && ew.end > t(5 * 24 + 6.75), "episode window")

        // ClockChart
        check(abs(ClockChart.angle(t(0), calendar: cal)) < 1e-9, "midnight top")
        check(abs(ClockChart.angle(t(6), calendar: cal) - .pi / 2) < 1e-9, "6am right")
        check(abs(ClockChart.angle(t(18), calendar: cal) - 1.5 * .pi) < 1e-9, "6pm left")
        check(ClockChart.radius(20) == 0 && ClockChart.radius(400) == 1 && abs(ClockChart.radius(170) - 0.5) < 1e-9, "radius")
        let c = CGPoint(x: 50, y: 50)
        let top = ClockChart.point(angle: 0, radius: 10, center: c), right = ClockChart.point(angle: .pi / 2, radius: 10, center: c)
        check(abs(top.x - 50) < 1e-9 && abs(top.y - 40) < 1e-9, "top point")
        check(abs(right.x - 60) < 1e-9 && abs(right.y - 50) < 1e-9, "right point")

    }
}
