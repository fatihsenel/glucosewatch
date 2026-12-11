import XCTest

// Ported from the throwaway logic-test2 script: one method runs the
// original checks in order; each check is an XCTest assertion.
final class Logic2Tests: XCTestCase {
    func testChecks() throws {
        func check(_ name: String, _ ok: Bool, file: StaticString = #filePath, line: UInt = #line) { XCTAssertTrue(ok, name, file: file, line: line) }
        let now = Date.now
        func r(_ v: Double, _ minsAgo: Double) -> GlucoseReading {
            GlucoseReading(mgdl: v, trend: .stable, date: now.addingTimeInterval(-minsAgo * 60))
        }
        func snap(_ cur: GlucoseReading, sensor: SensorInfo? = nil) -> GlucoseSnapshot {
            GlucoseSnapshot(current: cur, history: [], targetLow: 70, targetHigh: 180, patientName: "X", fetchedAt: now, sensor: sensor)
        }

        // Stale alert
        check("fresh reading: no stale alert", !StaleAlert.isDue(snap(r(120, 5)), now: now, alreadySentFor: nil))
        check("19 min: no alert", !StaleAlert.isDue(snap(r(120, 19)), now: now, alreadySentFor: nil))
        let old = r(120, 25)
        check("25 min: alert", StaleAlert.isDue(snap(old), now: now, alreadySentFor: nil))
        check("25 min, already sent for this reading: no repeat", !StaleAlert.isDue(snap(old), now: now, alreadySentFor: old.date.timeIntervalSince1970))
        check("new outage after a newer reading: alert again", StaleAlert.isDue(snap(r(120, 22)), now: now, alreadySentFor: old.date.timeIntervalSince1970))
        let warm = SensorInfo(serial: nil, activated: now.addingTimeInterval(-30 * 60))
        check("warming up: no alert", !StaleAlert.isDue(snap(old, sensor: warm), now: now, alreadySentFor: nil))
        // Sensor ended 10 minutes ago; the last reading (25 min ago) came before that.
        let ended = SensorInfo(serial: nil, activated: now.addingTimeInterval(-14 * 86_400 - 10 * 60))
        check("expired sensor, last reading before its end: no alert", !StaleAlert.isDue(snap(old, sensor: ended), now: now, alreadySentFor: nil))
        // Readings past the assumed end mean the sensor outlived it, so a gap is real.
        let outlived = SensorInfo(serial: nil, activated: now.addingTimeInterval(-15 * 86_400))
        check("readings past the sensor's end: alert", StaleAlert.isDue(snap(old, sensor: outlived), now: now, alreadySentFor: nil))
        check("stale title, in range", StaleAlert.title(minutes: 25, snapshot: snap(old)) == "No glucose data for 25 min")
        check("stale title, last low", StaleAlert.title(minutes: 25, snapshot: snap(r(62, 25))) == "No data for 25 min · last reading low")
        check("stale title, last high", StaleAlert.title(minutes: 25, snapshot: snap(r(240, 25))) == "No data for 25 min · last reading high")
        check("stale title, at the low limit is in range", StaleAlert.title(minutes: 25, snapshot: snap(r(70, 25))) == "No glucose data for 25 min")
        // Repeat once when the last reading was low
        let lowOld = r(62, 45)
        let lowStamp = lowOld.date.timeIntervalSince1970
        check("repeat: low, 45 min, first sent", StaleAlert.isRepeatDue(snap(lowOld), now: now, alreadySentFor: lowStamp, repeatedFor: nil))
        check("repeat: only once", !StaleAlert.isRepeatDue(snap(lowOld), now: now, alreadySentFor: lowStamp, repeatedFor: lowStamp))
        check("repeat: not before 40 min", !StaleAlert.isRepeatDue(snap(r(62, 35)), now: now, alreadySentFor: r(62, 35).date.timeIntervalSince1970, repeatedFor: nil))
        check("repeat: not when in range", !StaleAlert.isRepeatDue(snap(r(120, 45)), now: now, alreadySentFor: r(120, 45).date.timeIntervalSince1970, repeatedFor: nil))
        check("repeat: not without the first", !StaleAlert.isRepeatDue(snap(lowOld), now: now, alreadySentFor: nil, repeatedFor: nil))
        check("repeat: not while warming up", !StaleAlert.isRepeatDue(snap(lowOld, sensor: warm), now: now, alreadySentFor: lowStamp, repeatedFor: nil))
        // Readings back after the alert
        let sentAt = old.date.timeIntervalSince1970
        check("back in range", StaleAlert.recovery(snap(r(120, 1)), now: now, alreadySentFor: sentAt) == .backInRange)
        check("back low: just clear", StaleAlert.recovery(snap(r(60, 1)), now: now, alreadySentFor: sentAt) == .clear)
        check("back high: just clear", StaleAlert.recovery(snap(r(250, 1)), now: now, alreadySentFor: sentAt) == .clear)
        check("no alert sent: nothing to recover", StaleAlert.recovery(snap(r(120, 1)), now: now, alreadySentFor: nil) == nil)
        check("same reading still: no recovery", StaleAlert.recovery(snap(old), now: now, alreadySentFor: sentAt) == nil)
        // Outage age on complications
        check("outage 25m", ReadingAge.outage(25 * 60 + 30) == "25m")
        check("outage 1h05", ReadingAge.outage(65 * 60) == "1h05")
        check("outage 2d", ReadingAge.outage(50 * 3600) == "2d")

        // Bucketing: one hour of 1-min lows + 6 h of 15-min in-range
        var mixed: [GlucoseReading] = []
        for m in 0..<60 { mixed.append(r(60, Double(m))) }                 // last hour, every minute, low
        for q in 4..<28 { mixed.append(r(120, Double(q * 15))) }           // 15-min points, in range
        let raw = GlucoseStats(mixed, low: 70, high: 180)!
        let slots = GlucoseStats.bucketed(mixed)
        let fair = GlucoseStats(slots, low: 70, high: 180)!
        check("raw counts over-weight the dense low hour (low share \(raw.share(.low)))", raw.share(.low) > 0.6)
        check("bucketed low share ~4/28 (got \(fair.share(.low)), slots \(slots.count))", abs(fair.share(.low) - 4.0/28.0) < 0.06)

        // Weekly / period report
        var week: [GlucoseReading] = []
        for i in 0..<(3 * 96) { week.append(r(i % 10 == 0 ? 60 : 130, Double(i * 15))) } // 3 days of data
        let rep = PeriodReport(days: 14, end: now, readings: week, low: 70, high: 180, events: [])!
        check("days with data 3 or 4 (got \(rep.daysWithData))", (3...4).contains(rep.daysWithData))
        check("coverage ~3/14 (got \(rep.coverage))", abs(rep.coverage - 3.0/14.0) < 0.02)
        check("in range ~90% (got \(rep.inRangePercent))", (88...92).contains(rep.inRangePercent))
        check("low episodes counted (got \(rep.lowEpisodes))", rep.lowEpisodes > 20)
        check("too little data gives nil", PeriodReport(days: 7, end: now, readings: Array(week.prefix(20)), low: 70, high: 180, events: []) == nil)
        let prev = PeriodReport(days: 7, end: now, readings: week.map { GlucoseReading(mgdl: 130, trend: .stable, date: $0.date) }, low: 70, high: 180, events: [])
        let (t, b) = WeeklyReport.text(PeriodReport(days: 7, end: now, readings: week, low: 70, high: 180, events: [])!, previous: prev, unit: .mgdl)
        print("  weekly:", t, "|", b)
        check("weekly title shows change vs last week", t.contains("(−"))
        print("  share text:\n" + rep.shareText(unit: .mgdl, name: "Test").split(separator: "\n").map { "    " + $0 }.joined(separator: "\n"))

    }
}
