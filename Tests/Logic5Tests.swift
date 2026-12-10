import XCTest

// Ported from the throwaway logic-test5 script: one method runs the
// original checks in order; each check is an XCTest assertion.
final class Logic5Tests: XCTestCase {
    func testChecks() throws {
        func check(_ name: String, _ ok: Bool, file: StaticString = #filePath, line: UInt = #line) { XCTAssertTrue(ok, name, file: file, line: line) }
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        let recheck = t0.addingTimeInterval(15 * 60)
        func rd(_ v: Double, at m: Double) -> GlucoseReading { GlucoseReading(mgdl: v, trend: .stable, date: t0.addingTimeInterval(m * 60)) }
        func out(now m: Double, _ r: GlucoseReading) -> LowTreatment.Outcome {
            LowTreatment.outcome(startedAt: t0, recheckAt: recheck, now: t0.addingTimeInterval(m * 60), current: r, low: 70)
        }
        // recheck
        check("before recheck: wait", out(now: 14, rd(60, at: 14)) == .wait)
        check("at recheck, fresh low reading: still low", out(now: 15, rd(62, at: 14.5)) == .stillLow(62))
        check("at recheck, fresh good reading: recovered", out(now: 16, rd(88, at: 15.5)) == .recovered(88))
        check("reading at 12 min counts (3 min slack)", out(now: 15, rd(75, at: 12)) == .recovered(75))
        check("reading from before treating: wait", out(now: 20, rd(60, at: -1)) == .wait)
        check("reading at 11 min too early: wait", out(now: 20, rd(60, at: 11)) == .wait)
        check("no fresh reading 30 min later: noData", out(now: 30, rd(60, at: 5)) == .noData)
        check("exactly at low counts as recovered", out(now: 15, rd(70, at: 15)) == .recovered(70))

        // sensor reminders
        let act = Date(timeIntervalSince1970: 1_800_000_000)
        let s14 = SensorInfo(serial: "X", activated: act, warmupMinutes: 60, lifetimeDays: 14)
        let end = act.addingTimeInterval(14 * 86_400)
        check("fresh sensor: 3 reminders ahead", SensorReminder.reminders(for: s14, now: act).map(\.id) == ["sensor-1d", "sensor-2h", "sensor-ended"])
        check("1d before end at -24h", SensorReminder.reminders(for: s14, now: act)[0].date == end.addingTimeInterval(-86_400))
        check("12 h left: only 2h and ended", SensorReminder.reminders(for: s14, now: end.addingTimeInterval(-12 * 3600)).map(\.id) == ["sensor-2h", "sensor-ended"])
        check("past end: none", SensorReminder.reminders(for: s14, now: end.addingTimeInterval(60)).isEmpty)
        let s15 = SensorInfo(serial: "X", activated: act, warmupMinutes: 60, lifetimeDays: 15)
        check("15-day sensor ends a day later", SensorReminder.reminders(for: s15, now: act).last!.date == end.addingTimeInterval(86_400))

        // change detection
        check("first seen", SensorReminder.change(sensor: s14, lastActivated: nil, bookedFor: nil) == .firstSeen)
        check("same sensor, booked: none", SensorReminder.change(sensor: s14, lastActivated: act, bookedFor: SensorReminder.bookingKey(s14)) == .none)
        check("lifetime changed: rebook", SensorReminder.change(sensor: s15, lastActivated: act, bookedFor: SensorReminder.bookingKey(s14)) == .rebook)
        let newer = SensorInfo(serial: "Y", activated: act.addingTimeInterval(14 * 86_400 + 600))
        check("newer sensor: newSensor", SensorReminder.change(sensor: newer, lastActivated: act, bookedFor: SensorReminder.bookingKey(s14)) == .newSensor)
        check("activation jitter <60s: not new", SensorReminder.change(sensor: SensorInfo(serial: "X", activated: act.addingTimeInterval(30)), lastActivated: act, bookedFor: "x") == .rebook)

        // stale alert vs expired sensor
        func snap(current: GlucoseReading, sensor: SensorInfo) -> GlucoseSnapshot {
            GlucoseSnapshot(current: current, history: [], targetLow: 70, targetHigh: 180, patientName: "", fetchedAt: current.date, sensor: sensor)
        }
        let lastBeforeEnd = GlucoseReading(mgdl: 100, trend: .stable, date: end.addingTimeInterval(-60))
        check("sensor really ended: no stale alert", !StaleAlert.isDue(snap(current: lastBeforeEnd, sensor: s14), now: end.addingTimeInterval(3600), alreadySentFor: nil))
        let afterEnd = GlucoseReading(mgdl: 100, trend: .stable, date: end.addingTimeInterval(6 * 3600))
        check("readings past assumed end then gap: stale alert fires", StaleAlert.isDue(snap(current: afterEnd, sensor: s14), now: end.addingTimeInterval(7 * 3600), alreadySentFor: nil))

        // meal response skips treatment carbs
        let treat = LoggedEvent(date: t0, kind: .meal, amount: 15, text: LowTreatment.eventText)
        var rs: [GlucoseReading] = []
        for m in stride(from: -30.0, through: 200, by: 5) { rs.append(rd(m < 0 ? 65 : 65 + min(m, 60), at: m)) }
        check("treatment carbs not a meal response", MealResponse.compute(treat, readings: rs, events: [treat], now: t0.addingTimeInterval(4 * 3600)) == nil)

    }
}
