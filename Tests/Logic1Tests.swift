import XCTest

// Ported from the throwaway logic-test script: one method runs the
// original checks in order; each check is an XCTest assertion.
final class Logic1Tests: XCTestCase {
    func testChecks() throws {
        func r(_ v: Double, _ minsAgo: Double, _ t: Trend = .stable) -> GlucoseReading {
            GlucoseReading(mgdl: v, trend: t, date: Date.now.addingTimeInterval(-minsAgo * 60))
        }
        func check(_ name: String, _ ok: Bool, file: StaticString = #filePath, line: UInt = #line) { XCTAssertTrue(ok, name, file: file, line: line) }

        // Falling 2/min from 110 → hits 70 in 20 min
        let cur = r(100, 0, .falling)
        let recent = [r(130, 15), r(120, 10), r(110, 5)]
        let m = LowPrediction.minutesToLow(current: cur, recent: recent, low: 70)
        check("falling 2/min from 100 predicts ~15 min (got \(String(describing: m)))", m == 15)
        check("steady gives no prediction", LowPrediction.minutesToLow(current: r(100, 0), recent: [r(100, 15), r(101, 5)], low: 70) == nil)
        check("far away gives nil", LowPrediction.minutesToLow(current: r(180, 0), recent: [r(200, 15), r(190, 5)], low: 70) == nil)
        check("already low gives nil", LowPrediction.minutesToLow(current: r(65, 0), recent: [r(80, 15)], low: 70) == nil)
        check("trend fallback when no history", LowPrediction.minutesToLow(current: r(80, 0, .fallingFast), recent: [], low: 70) == 4)

        // Quiet hours wrap past midnight
        UserSettings.quietHoursEnabled = true; UserSettings.quietStart = 22; UserSettings.quietEnd = 7
        let cal = Calendar.current
        func at(_ h: Int) -> Date { cal.date(bySettingHour: h, minute: 30, second: 0, of: .now)! }
        check("quiet at 23:30", UserSettings.isQuietTime(at(23)))
        check("quiet at 03:30", UserSettings.isQuietTime(at(3)))
        check("not quiet at 12:30", !UserSettings.isQuietTime(at(12)))
        UserSettings.quietHoursEnabled = false

        // Daily summary
        let day = cal.date(bySettingHour: 12, minute: 0, second: 0, of: .now)!
        var readings: [GlucoseReading] = []
        for i in 0..<48 { // every 15 min from 00:00 to 11:45
            let d = cal.startOfDay(for: day).addingTimeInterval(Double(i) * 900)
            let v: Double = (8...10).contains(i) ? 60 : (30...33).contains(i) ? 220 : 120
            readings.append(GlucoseReading(mgdl: v, trend: .stable, date: d))
        }
        let ev = [LoggedEvent(date: day, kind: .meal, amount: 45), LoggedEvent(date: day, kind: .insulin, amount: 4.5)]
        if let rep = DailySummary.report(for: day, readings: readings, low: 70, high: 180, events: ev) {
            let t = DailySummary.text(rep, unit: .mgdl)
            print("  ", t.title, "|", t.body)
            check("one low episode", rep.lowEpisodes.count == 1)
            check("1h high", abs(rep.highHours - 1.0) < 0.01)
            check("in range 41/48", abs(rep.inRange - 41.0/48) < 0.001)
        } else { check("report made", false) }

    }
}
