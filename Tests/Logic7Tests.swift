import XCTest

// Ported from the throwaway logic-test7 script: one method runs the
// original checks in order; each check is an XCTest assertion.
final class Logic7Tests: XCTestCase {
    func testChecks() throws {
        func check(_ c: Bool, _ m: String, file: StaticString = #filePath, line: UInt = #line) { XCTAssertTrue(c, m, file: file, line: line) }
        func R(_ v: Double, _ d: Date, _ t: Trend = .stable) -> GlucoseReading { GlucoseReading(mgdl: v, trend: t, date: d) }
        func snap(_ r: GlucoseReading) -> GlucoseSnapshot {
            GlucoseSnapshot(current: r, history: [], targetLow: 70, targetHigh: 180, patientName: "", fetchedAt: r.date)
        }
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "Europe/Istanbul")!
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 9, hour: 14))!
        let H = 3600.0

        // MARK: MissedInsulin
        do {
            let meal = LoggedEvent(date: now - 1*H, kind: .meal, amount: 45)
            let oldInsulin = LoggedEvent(date: now - 3*86400, kind: .insulin, amount: 4)
            check(MissedInsulin.meal([meal], at: now) == nil, "no insulin user -> silent")
            check(MissedInsulin.meal([meal, oldInsulin], at: now)?.id == meal.id, "meal without insulin flagged")
            let pre = LoggedEvent(date: now - 1.3*H, kind: .insulin, amount: 4) // 18 min before meal
            check(MissedInsulin.meal([meal, oldInsulin, pre], at: now) == nil, "pre-bolus covers")
            let after = LoggedEvent(date: now - 0.5*H, kind: .insulin, amount: 4)
            check(MissedInsulin.meal([meal, oldInsulin, after], at: now) == nil, "later insulin covers")
            let small = LoggedEvent(date: now - 1*H, kind: .meal, amount: 10)
            check(MissedInsulin.meal([small, oldInsulin], at: now) == nil, "small snack ignored")
            let treat = LoggedEvent(date: now - 1*H, kind: .meal, amount: 15, text: LowTreatment.eventText)
            check(MissedInsulin.meal([treat, oldInsulin], at: now) == nil, "treatment ignored")
            let old = LoggedEvent(date: now - 2.5*H, kind: .meal, amount: 45)
            check(MissedInsulin.meal([old, oldInsulin], at: now) == nil, "old meal ignored")
            let body = GlucoseAlert.risingFast.body(rate: 3, missedMeal: meal)
            check(body.contains("No insulin logged for the 45 g meal"), "body hint: \(body)")
            check(GlucoseAlert.high.body(missedMeal: meal).hasPrefix("Glucose is above your target range. No insulin"), "high hint")
            check(!GlucoseAlert.low.body(missedMeal: meal).contains("insulin"), "no hint on low")
        }

        // MARK: rising toggle
        do {
            UserSettings.rateAlertsEnabled = true; UserSettings.rateThreshold = 2; UserSettings.predictiveAlertsEnabled = true
            UserSettings.highAlertsEnabled = true
            let recent = (1...15).map { R(100 + Double($0) * 3, now - Double(15 - $0) * 60 - 60) }
            let cur = R(150, now, .risingFast)
            let s = snap(cur)
            check(AlertManager.alert(for: s, recent: recent, rising: true)?.alert == .risingFast, "rising on")
            check(AlertManager.alert(for: s, recent: recent, rising: false) == nil, "rising off")
            let fallRecent = (1...15).map { R(200 - Double($0) * 3, now - Double(15 - $0) * 60 - 60) }
            check(AlertManager.alert(for: snap(R(150, now)), recent: fallRecent, rising: false)?.alert == .fallingFast, "falling still on")
        }

        // MARK: RelevantMoments
        do {
            let low = snap(R(65, now - 120))
            var w = RelevantMoments.windows(snapshot: low, recent: [], events: [], treatment: nil, now: now)
            check(w.map(\.moment) == [.low], "low window")
            check(w.first!.end == now + 20*60, "low window end")
            let stale = snap(R(65, now - 30*60))
            check(RelevantMoments.windows(snapshot: stale, recent: [], events: [], treatment: nil, now: now).isEmpty, "stale -> none")
            let ok = snap(R(120, now - 60))
            check(RelevantMoments.windows(snapshot: ok, recent: [], events: [], treatment: nil, now: now).isEmpty, "in range -> none")
            let meal = LoggedEvent(date: now - 30*60, kind: .meal, amount: 50)
            w = RelevantMoments.windows(snapshot: ok, recent: [], events: [meal], treatment: nil, now: now)
            check(w.map(\.moment) == [.meal] && w[0].end == meal.date + 2*H, "meal window")
            let t = LowTreatment.Active(startedAt: now - 5*60, recheckAt: now + 10*60, eventId: nil)
            w = RelevantMoments.windows(snapshot: low, recent: [], events: [], treatment: t, now: now)
            check(w.map(\.moment) == [.treatment, .low], "treatment + low")
            check(RelevantMoments.primary([.meal, .treatment, .high]) == .treatment, "primary order")
            check(RelevantMoments.state(snap(R(200, now)), recent: [], exercise: false) == .high, "high state")
            check(RelevantMoments.state(snap(R(120, now, .fallingFast)), recent: [], exercise: false) != nil, "fast arrow")

            let d = UserDefaults(suiteName: "test-relevance")!; d.removePersistentDomain(forName: "test-relevance")
            let lw = RelevantMoments.windows(snapshot: low, recent: [], events: [], treatment: nil, now: now)
            check(RelevantMoments.changed(lw, now: now, defaults: d), "first -> changed")
            check(!RelevantMoments.changed(lw, now: now + 60, defaults: d), "same -> unchanged")
            check(RelevantMoments.changed(lw, now: now + 11*60, defaults: d), "extend after 10 min")
            check(RelevantMoments.changed([], now: now + 12*60, defaults: d), "cleared -> changed")
            check(!RelevantMoments.changed([], now: now + 40*60, defaults: d), "empty stays quiet")
            let mw = RelevantMoments.windows(snapshot: ok, recent: [], events: [meal], treatment: nil, now: now)
            check(RelevantMoments.changed(mw, now: now, defaults: d), "meal -> changed")
            check(!RelevantMoments.changed(mw, now: now + 30*60, defaults: d), "meal no periodic extend")

            // Back in range: 20 min low, then gently back up.
            let lows = (0..<5).map { R(64, now - Double(40 - $0 * 5) * 60) }
            let recent = lows + [R(72, now - 15*60), R(75, now - 10*60)]
            let cur = snap(R(77, now - 5*60))
            let back = RelevantMoments.returned(cur, recent: recent)
            check(back?.from == .low && back?.date == now - 15*60, "back from low, dated at the first reading back")
            w = RelevantMoments.windows(snapshot: cur, recent: recent, events: [], treatment: nil, now: now)
            check(w.map(\.moment) == [.backInRange] && w[0].start == now - 15*60 && w[0].end == now + 5*60,
                  "back-in-range window: 20 min from the return")
            check(RelevantMoments.windows(snapshot: cur, recent: recent, events: [], treatment: nil, now: now + 6*60).isEmpty,
                  "back-in-range window over")
            let dip = [R(64, now - 25*60), R(64, now - 20*60), R(72, now - 15*60)]
            check(RelevantMoments.returned(cur, recent: dip) == nil, "short dip isn't a comeback")
            check(RelevantMoments.returned(snap(R(66, now)), recent: recent) == nil, "still low -> not back")

            // How long it's been high.
            let highs = [R(120, now - 50*60), R(200, now - 40*60), R(210, now - 20*60)]
            check(RelevantMoments.outOfRangeSince(snap(R(220, now)), recent: highs) == now - 40*60, "high since first high")
            check(RelevantMoments.outOfRangeSince(snap(R(220, now)), recent: [R(200, now - 50*60), R(210, now - 25*60)]) == now,
                  "a gap over 20 min restarts the stretch")
            check(RelevantMoments.outOfRangeSince(snap(R(120, now)), recent: highs) == nil, "in range -> nil")

            // Watch closely.
            w = RelevantMoments.windows(snapshot: ok, recent: [], events: [], treatment: nil, closeWatchUntil: now + 30*60, now: now)
            check(w.map(\.moment) == [.closeWatch] && w[0].end == now + 30*60, "close watch window until its end")
            check(RelevantMoments.windows(snapshot: ok, recent: [], events: [], treatment: nil,
                                          closeWatchUntil: now - 60, now: now).isEmpty, "ended close watch -> none")
            check(RelevantMoments.windows(snapshot: low, recent: [], events: [], treatment: nil,
                                          closeWatchUntil: now + 30*60, now: now).map(\.moment) == [.low],
                  "close watch yields to a low: one card, not two")
            check(RelevantMoments.windows(snapshot: low, recent: [], events: [meal], treatment: nil,
                                          closeWatchUntil: now + 30*60, now: now).map(\.moment) == [.low, .meal],
                  "a low with close watch keeps the meal card")
            check(RelevantMoments.windows(snapshot: ok, recent: [], events: [meal], treatment: nil,
                                          closeWatchUntil: now + 30*60, now: now).map(\.moment) == [.closeWatch],
                  "close watch takes the meal's place")
            check(RelevantMoments.windows(snapshot: stale, recent: [], events: [], treatment: nil,
                                          closeWatchUntil: now + 30*60, now: now).map(\.moment) == [.closeWatch],
                  "close watch shows a lost signal")
            let d2 = UserDefaults(suiteName: "test-relevance2")!; d2.removePersistentDomain(forName: "test-relevance2")
            let cw = { (at: Date, until: Date) in
                RelevantMoments.windows(snapshot: ok, recent: [], events: [], treatment: nil, closeWatchUntil: until, now: at)
            }
            check(RelevantMoments.changed(cw(now, now + 30*60), now: now, defaults: d2), "close watch -> changed")
            check(!RelevantMoments.changed(cw(now + 5*60, now + 30*60), now: now + 5*60, defaults: d2),
                  "close watch: same end, quiet")
            check(!RelevantMoments.changed(cw(now + 15*60, now + 30*60), now: now + 15*60, defaults: d2),
                  "close watch: no periodic extend")
            check(RelevantMoments.changed(cw(now + 16*60, now + 60*60), now: now + 16*60, defaults: d2), "new end -> changed")
            check(RelevantMoments.primary([.closeWatch, .backInRange, .meal]) == .backInRange, "back in range first")
            check(RelevantMoments.primary([.closeWatch, .meal, .wakeup]) == .closeWatch, "close watch before meal")

            // Sensor: its end from 3 h before, a new one's warm-up end for 20 min.
            let ending = SensorInfo(serial: nil, activated: now - 14*86_400 + 2*H)
            w = RelevantMoments.windows(snapshot: ok, recent: [], events: [], treatment: nil, sensor: ending, now: now)
            check(w.map(\.moment) == [.sensor] && w[0].start == now - H && w[0].end == now + 2.5*H, "sensor end window")
            let later = SensorInfo(serial: nil, activated: now - 10*86_400)
            w = RelevantMoments.windows(snapshot: ok, recent: [], events: [], treatment: nil, sensor: later, now: now)
            check(w.map(\.moment) == [.sensor] && w[0].start == later.expires - 3*H, "sensor end window booked ahead")
            check(RelevantMoments.windows(snapshot: ok, recent: [], events: [], treatment: nil,
                                          closeWatchUntil: now + 30*60, sensor: later, now: now).map(\.moment) == [.sensor, .closeWatch],
                  "a sensor window ahead doesn't block close watch")
            let fresh = SensorInfo(serial: nil, activated: now - 30*60)
            w = RelevantMoments.windows(snapshot: ok, recent: [], events: [], treatment: nil, sensor: fresh, now: now)
            check(w.map(\.moment) == [.sensor] && w[0].start == now + 30*60 && w[0].end == now + 50*60, "warm-up end window")
            let ended = SensorInfo(serial: nil, activated: now - 15*86_400)
            check(RelevantMoments.windows(snapshot: ok, recent: [], events: [], treatment: nil, sensor: ended, now: now).isEmpty,
                  "long-ended sensor -> none")
        }

        // MARK: Patterns
        do {
            // 14 days of 15-min slots: 120 baseline; afternoon dips on 4 days; evening highs every day.
            var rs: [GlucoseReading] = []
            let start = cal.startOfDay(for: now) - 13*86400
            for i in 0..<(14*96) {
                let d = start + Double(i) * 900
                guard d <= now else { break }
                let h = cal.component(.hour, from: d)
                let day = i / 96
                var v = 120.0
                if (19...22).contains(h) { v = 220 }
                if [1, 4, 7, 10].contains(day) && h == 15 { v = 60 }
                if day == 12 && h == 3 { v = 62 }
                rs.append(R(v, d))
            }
            let f = Patterns.find(readings: rs, events: [], low: 70, high: 180, now: now, calendar: cal)
            print(f.map(\.text).joined(separator: "\n"))
            check(f.contains { $0.kind == .lowTime && $0.text.hasPrefix("4 of 5 lows were in the afternoon") }, "afternoon lows")
            check(f.contains { $0.kind == .highTime && $0.text.contains("evening") }, "evening highs")
            check(!f.contains { $0.kind == .lowWeekday }, "no weekday cluster")
            check(Patterns.find(readings: Array(rs.suffix(96 * 5)), events: [], low: 70, high: 180, now: now, calendar: cal).isEmpty, "needs 7 days")
            // Flat in range: nothing.
            let flat = rs.map { R(120, $0.date) }
            check(Patterns.find(readings: flat, events: [], low: 70, high: 180, now: now, calendar: cal).isEmpty, "flat -> none")
        }

        // MARK: Exercise
        do {
            var rs: [GlucoseReading] = []
            var evs: [LoggedEvent] = []
            for k in 0..<3 {
                let s = now - Double(k + 1) * 86400
                evs.append(LoggedEvent(date: s, kind: .exercise, amount: 60, text: "Running"))
                for m in stride(from: -30, through: 180, by: 5) {
                    let d = s + Double(m) * 60
                    var v = 160.0
                    if m > 0 && m <= 60 { v = 160 - Double(m) }       // -60 over 60 min
                    if m > 60 { v = 100 }
                    if k == 0 && m == 120 { v = 65 }                   // one low after
                    rs.append(R(v, d))
                }
            }
            let walk = LoggedEvent(date: now - 5*86400, kind: .exercise, amount: 30, text: "Walking")
            evs.append(walk)
            for m in stride(from: -10, through: 40, by: 5) { rs.append(R(140 - Double(max(0, m)) * 0.5, walk.date + Double(m) * 60)) }
            let sums = ExerciseInsight.summaries(events: evs, readings: rs, low: 70, now: now)
            check(sums.count == 1 && sums[0].name == "Running", "only running has 2+ (\(sums.map(\.name)))")
            check(abs(sums[0].averageChangePer30 - -30) < 0.01, "per30 \(sums[0].averageChangePer30)")
            check(sums[0].lowsAfter == 1, "lows after")
            check(ExerciseInsight.summaries(events: evs, readings: rs, low: 70, minimumSessions: 1, now: now).count == 2, "walk with min 1")
            // Gap in data -> session skipped.
            let gappy = rs.filter { !($0.date > now - 3*86400 + 10*60 && $0.date < now - 3*86400 + 58*60) }
            check(ExerciseInsight.summaries(events: evs, readings: gappy, low: 70, now: now).first?.sessions.count == 2, "gap skipped")
            // Still in progress -> none.
            let live = LoggedEvent(date: now - 10*60, kind: .exercise, amount: 30, text: "Running")
            check(ExerciseInsight.session(live, readings: rs, low: 70, now: now) == nil, "in progress skipped")
        }

        // MARK: DataExport file name unaffected

    }
}
