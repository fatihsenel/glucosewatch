import XCTest

// Ported from the throwaway logic-test9 script: one method runs the
// original checks in order; each check is an XCTest assertion.
final class Logic9Tests: XCTestCase {
    func testChecks() throws {
        func check(_ c: Bool, _ m: String, file: StaticString = #filePath, line: UInt = #line) { XCTAssertTrue(c, m, file: file, line: line) }
        let suite = UserDefaults(suiteName: "test9")!; suite.removePersistentDomain(forName: "test9")
        let now = Date(timeIntervalSince1970: 1_765_000_000)
        func r(_ min: Double, _ v: Double, _ t: Trend = .stable) -> GlucoseReading { GlucoseReading(mgdl: v, trend: t, date: now.addingTimeInterval(min*60)) }

        // Forecast: falling 2/min over 30 min
        let recent = stride(from: -30.0, through: -1, by: 1).map { r($0, 100 - 2*$0) }  // value at -30 = 160
        let cur = r(0, 100, .falling)
        let f = Forecast.path(current: cur, recent: recent, now: now)!
        check(f.count == 7, "7 points")
        check(abs(f.last!.mgdl - 40) < 0.5, "clamped to 40: \(f.last!.mgdl)")
        check(abs(f[1].mgdl - 90) < 0.5, "5 min ahead 90: \(f[1].mgdl)")
        check(f[0].high - f[0].low < f[6].high - f[6].low || f[6].low == 40, "band widens")
        check(f[3].high - f[3].low > f[1].high - f[1].low, "band widens mid")
        check(f.allSatisfy { $0.low <= $0.mgdl && $0.mgdl <= $0.high }, "mid inside band")
        check(Forecast.path(current: cur, recent: recent, now: now.addingTimeInterval(16*60)) == nil, "stale -> nil")
        check(Forecast.path(current: r(0,120,.unknown), recent: [], now: now) == nil, "no trend -> nil")
        let flat = Forecast.path(current: r(0,120,.stable), recent: [], now: now)!
        check(flat.allSatisfy { $0.mgdl == 120 }, "stable flat")
        // agrees with low warning
        let m = LowPrediction.minutesToLow(current: cur, recent: recent, low: 70)!
        check(m == 15, "minutes to low 15: \(m)")
        check(f[3].mgdl == 70, "forecast at 15 min = 70: \(f[3].mgdl)")

        // Rings
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
        let dayStart = cal.startOfDay(for: now)
        let end = dayStart.addingTimeInterval(23*3600 + 59*60)
        func day(_ f: (Int) -> Double) -> [GlucoseReading] { (0..<96).map { GlucoseReading(mgdl: f($0), trend: .stable, date: dayStart.addingTimeInterval(Double($0)*900 + 60)) } }
        let perfect = DailyRings.today(day { _ in 110 }, low: 70, high: 180, goal: 70, now: end, calendar: cal)
        check(perfect.allClosed, "perfect day closes all: \(perfect)")
        check(abs(perfect.range - 96/67.2) < 0.01, "range ratio")
        let half = DailyRings.today(day { _ in 110 }, low: 70, high: 180, goal: 70, now: dayStart.addingTimeInterval(12*3600), calendar: cal)
        check(!half.allClosed && half.range > 0.7 && half.range < 0.8, "midday partial: \(half)")
        let lows = DailyRings.today(day { $0 < 12 ? 60 : 110 }, low: 70, high: 180, goal: 70, now: end, calendar: cal)
        check(lows.hadLow && !lows.lowFreeClosed && !lows.allClosed, "3h of lows open: \(lows)")
        let oneLow = DailyRings.today(day { $0 == 40 ? 65 : 110 }, low: 70, high: 180, goal: 70, now: end, calendar: cal)
        check(oneLow.hadLow && oneLow.lowFree >= 1 && !oneLow.lowFreeClosed && !oneLow.allClosed, "one low slot keeps it open: \(oneLow)")
        check(!perfect.hadLow && perfect.lowFreeClosed, "no lows closes")
        XCTAssertEqual(lows.lowDips, 1); XCTAssertEqual(lows.lowSlots, 12)
        XCTAssertEqual(oneLow.lowDips, 1); XCTAssertEqual(oneLow.lowSlots, 1)
        let twoDips = DailyRings.today(day { $0 == 10 || $0 == 11 || $0 == 50 ? 60 : 110 }, low: 70, high: 180, goal: 70, now: end, calendar: cal)
        XCTAssertEqual(twoDips.lowDips, 2); XCTAssertEqual(twoDips.lowSlots, 3)
        XCTAssertEqual(perfect.lowDips, 0)
        XCTAssertEqual(DailyRings.minutesText(45), "45m")
        XCTAssertEqual(DailyRings.minutesText(90), "1h 30m")
        check(abs(DailyRings.hours(perfect.steady, target: 80) - 95.0/4) < 0.01, "hours")
        let bumpy = DailyRings.today(day { $0 % 2 == 0 ? 100 : 130 }, low: 70, high: 180, goal: 70, now: end, calendar: cal)
        check(bumpy.steady == 0 && bumpy.range >= 1, "bumpy not steady: \(bumpy)")
        let gappy = DailyRings.today(day { _ in 110 }.enumerated().filter { $0.offset % 2 == 0 }.map(\.element), low: 70, high: 180, goal: 70, now: end, calendar: cal)
        check(gappy.steady == 0, "gaps don't count as steady")
        let yesterday = DailyRings.today(day { _ in 110 }, low: 70, high: 180, goal: 70, now: end.addingTimeInterval(3600), calendar: cal)
        check(yesterday.range == 0, "new day starts empty")
        check(DailyRings.shouldCelebrate(perfect, now: end, defaults: suite), "celebrate first")
        check(!DailyRings.shouldCelebrate(perfect, now: end, defaults: suite), "only once")
        check(!DailyRings.shouldCelebrate(half, now: end.addingTimeInterval(86400), defaults: suite), "not when open")

    }
}
