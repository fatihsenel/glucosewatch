import XCTest

// Ported from the throwaway logic-test4 script: one method runs the
// original checks in order; each check is an XCTest assertion.
final class Logic4Tests: XCTestCase {
    func testChecks() throws {
        func check(_ name: String, _ ok: Bool, file: StaticString = #filePath, line: UInt = #line) { XCTAssertTrue(ok, name, file: file, line: line) }
        let base = Date(timeIntervalSince1970: 1_800_000_000)
        func r(_ v: Double, _ minAgo: Double, _ t: Trend = .stable, from: Date = base) -> GlucoseReading {
            GlucoseReading(mgdl: v, trend: t, date: from.addingTimeInterval(-minAgo * 60))
        }
        // --- Exercise window
        let ex = LoggedEvent(date: base, kind: .exercise, amount: 45)
        check("exercise active at start", ExerciseEffect.active([ex], at: base) != nil)
        check("exercise not active before start", ExerciseEffect.active([ex], at: base.addingTimeInterval(-60)) == nil)
        check("active 1h59 after end", ExerciseEffect.active([ex], at: base.addingTimeInterval((45 + 119) * 60)) != nil)
        check("inactive 2h01 after end", ExerciseEffect.active([ex], at: base.addingTimeInterval((45 + 121) * 60)) == nil)
        let noDur = LoggedEvent(date: base, kind: .exercise, amount: nil)
        check("no duration counts 30 min", ExerciseEffect.active([noDur], at: base.addingTimeInterval((30 + 119) * 60)) != nil
              && ExerciseEffect.active([noDur], at: base.addingTimeInterval((30 + 121) * 60)) == nil)
        let meal = LoggedEvent(date: base, kind: .meal, amount: 40)
        check("meal is not exercise", ExerciseEffect.active([meal], at: base) == nil)

        // --- Exercise only ever tightens prediction
        // gentle fall -0.8/min from 100: 37.5 min to 70 → nothing normally, nothing with exercise (>30)
        let gentle = [r(112, 15), r(108, 10), r(104, 5)]
        check("gentle fall far: no warning either way",
              LowPrediction.minutesToLow(current: r(100, 0), recent: gentle, low: 70) == nil &&
              LowPrediction.minutesToLow(current: r(100, 0), recent: gentle, low: 70, exercise: true) == nil)
        // -0.8/min from 90: 25 min → none normally (slope > -1), yes with exercise
        let g2 = [r(102, 15), r(98, 10), r(94, 5)]
        check("-0.8/min, 25 min out: only with exercise",
              LowPrediction.minutesToLow(current: r(90, 0), recent: g2, low: 70) == nil &&
              LowPrediction.minutesToLow(current: r(90, 0), recent: g2, low: 70, exercise: true) == 25)
        // -2/min from 120: 25 min → none normally (>20), yes with exercise
        let f = [r(150, 15), r(140, 10), r(130, 5)]
        check("-2/min 25 min out: only with exercise",
              LowPrediction.minutesToLow(current: r(120, 0), recent: f, low: 70) == nil &&
              LowPrediction.minutesToLow(current: r(120, 0), recent: f, low: 70, exercise: true) == 25)
        // any case normal fires ⇒ exercise fires too (monotonic) over a grid
        var monotonic = true
        for start in stride(from: 72.0, through: 200, by: 7) {
            for slope in stride(from: -4.0, through: 1.0, by: 0.3) {
                let rec = [r(start - slope * 15, 15), r(start - slope * 10, 10), r(start - slope * 5, 5)]
                let n = LowPrediction.minutesToLow(current: r(start, 0), recent: rec, low: 70)
                let e = LowPrediction.minutesToLow(current: r(start, 0), recent: rec, low: 70, exercise: true)
                if n != nil && e == nil { monotonic = false }
            }
        }
        check("exercise never removes a warning", monotonic)

        // --- Night window
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "Europe/Istanbul")!
        func at(_ d: Int, _ h: Int, _ m: Int = 0) -> Date { cal.date(from: DateComponents(year: 2026, month: 12, day: d, hour: h, minute: m))! }
        let n1 = NightSummary.lastNight(before: at(8, 9), start: 23, end: 7, calendar: cal)!
        check("morning: last night 23→07", n1.start == at(7, 23) && n1.end == at(8, 7))
        let n2 = NightSummary.lastNight(before: at(8, 3), start: 23, end: 7, calendar: cal)!
        check("during night: previous night", n2.start == at(6, 23) && n2.end == at(7, 7))
        let n3 = NightSummary.lastNight(before: at(8, 7), start: 23, end: 7, calendar: cal)!
        check("exactly at end counts", n3.end == at(8, 7))
        let n4 = NightSummary.lastNight(before: at(8, 9), start: 1, end: 6, calendar: cal)!
        check("same-day window 01→06", n4.start == at(8, 1) && n4.end == at(8, 6))
        check("start == end gives nil", NightSummary.lastNight(before: at(8, 9), start: 7, end: 7, calendar: cal) == nil)

        // --- Night report
        let night = DateInterval(start: at(7, 23), end: at(8, 7))
        var nr: [GlucoseReading] = []
        for i in 0..<(8 * 4) {
            let d = night.start.addingTimeInterval(Double(i) * 900 + 60)
            let v: Double = (i >= 12 && i <= 13) ? 64 : 110
            nr.append(GlucoseReading(mgdl: v, trend: .stable, date: d))
        }
        // Treated, so it stays a real low (untreated, this quick dip and bounce
        // would count as a likely pressure low).
        let treat = [LoggedEvent(date: at(8, 2, 10), kind: .meal, amount: 15)]
        check("untreated quick dip -> pressure low",
              NightSummary.report(nr, night: night, low: 70, high: 180, events: [])!.pressureLows.count == 1)
        let rep = NightSummary.report(nr, night: night, low: 70, high: 180, events: treat)!
        check("report: one low episode", rep.lowEpisodes.count == 1)
        check("report: lowest 64 at 02:01", rep.lowest.mgdl == 64 && rep.lowest.date == at(8, 2, 1))
        check("report: in range 30/32", abs(rep.inRange - 30.0 / 32) < 0.001)
        check("report: full coverage", abs(rep.coverage - 1) < 0.001)
        check("sparse night gives nil", NightSummary.report(Array(nr.prefix(10)), night: night, low: 70, high: 180) == nil)
        check("readings outside night ignored",
              NightSummary.report(nr + [GlucoseReading(mgdl: 40, trend: .stable, date: at(8, 8))], night: night, low: 70, high: 180,
                                  events: treat)!.lowest.mgdl == 64)
        let t = NightSummary.text(rep, unit: .mgdl)
        print("  ", t.title, "|", t.body)

        // --- Diagnostics
        var e: [DiagnosticEntry] = []
        e = Diagnostics.append(.alertSkipped, "Low not sent: cooldown", to: e, now: base)
        e = Diagnostics.append(.alertSkipped, "Low not sent: cooldown", to: e, now: base.addingTimeInterval(60))
        e = Diagnostics.append(.alertSkipped, "Low not sent: cooldown", to: e, now: base.addingTimeInterval(120))
        check("repeats collapse", e.count == 1 && e[0].count == 3 && e[0].last == base.addingTimeInterval(120))
        e = Diagnostics.append(.backgroundStart, "Background run · on time", to: e, now: base.addingTimeInterval(200))
        e = Diagnostics.append(.backgroundEnd, "No new reading", to: e, now: base.addingTimeInterval(210))
        e = Diagnostics.append(.backgroundStart, "Background run · on time", to: e, now: base.addingTimeInterval(200 + 900))
        e = Diagnostics.append(.backgroundStart, "Background run · on time", to: e, now: base.addingTimeInterval(200 + 2700))
        e = Diagnostics.append(.backgroundEnd, "No new reading", to: e, now: base.addingTimeInterval(200 + 2710))
        check("background runs never collapse", e.filter { $0.kind == .backgroundStart }.count == 3)
        let tm = Diagnostics.timing(e, since: base)
        check("timing: 3 runs, 1 unfinished", tm.runs == 3 && tm.unfinished == 1)
        check("timing: median 22.5 min, longest 30", tm.medianGap == 1350 && tm.longestGap == 1800)
        check("start message late", Diagnostics.startMessage(requested: base, now: base.addingTimeInterval(6 * 60)) == "Background run · 6 min late")
        check("describe hides server text", Diagnostics.describe(LLUError.server(500, "secret body")) == "LibreLinkUp error 500")
        check("describe url", Diagnostics.describe(URLError(.notConnectedToInternet)) == "Offline (no internet)")
        // file round trip
        Diagnostics.fileURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath + "/diag.json")
        Diagnostics.clear()
        for i in 0..<450 { Diagnostics.log(.info, "line \(i)", now: Date()) }
        check("log capped at 400", Diagnostics.load().count == 400 && Diagnostics.load().last?.message == "line 449")
        Diagnostics.log(.info, "old", now: Date().addingTimeInterval(-8 * 86400))
        check("old entry pruned on next write", { Diagnostics.log(.info, "new"); return !Diagnostics.load().contains { $0.message == "old" } }())
        Diagnostics.clear()

    }
}
