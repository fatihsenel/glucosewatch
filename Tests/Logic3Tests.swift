import XCTest

// Ported from the throwaway logic-test3 script: one method runs the
// original checks in order; each check is an XCTest assertion.
final class Logic3Tests: XCTestCase {
    func testChecks() throws {
        setvbuf(stdout, nil, _IONBF, 0)
        func check(_ name: String, _ ok: Bool, file: StaticString = #filePath, line: UInt = #line) { XCTAssertTrue(ok, name, file: file, line: line) }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Europe/Istanbul")!
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 8, hour: 21, minute: 0))!
        func r(_ v: Double, _ minsAgo: Double, at base: Date = now) -> GlucoseReading {
            GlucoseReading(mgdl: v, trend: .stable, date: base.addingTimeInterval(-minsAgo * 60))
        }
        func ev(_ kind: LoggedEvent.Kind, _ amount: Double, _ minsAgo: Double) -> LoggedEvent {
            LoggedEvent(date: now.addingTimeInterval(-minsAgo * 60), kind: kind, amount: amount)
        }

        // ---------- Rate ----------
        let cur = GlucoseReading(mgdl: 100, trend: .falling, date: now)
        let fall = (1...15).map { r(100 + 2.5 * Double($0), Double($0)) }          // -2.5/min over 15 min
        let rate = RateCheck.rate(current: cur, recent: fall)!
        check("fit rate ≈ -2.5 (got \(rate))", abs(rate + 2.5) < 0.01)
        check("-2.5 with threshold 2 → falling fast, with rate", RateCheck.alert(current: cur, recent: fall, threshold: 2).map { $0.alert == .fallingFast && $0.rate != nil } == true)
        check("-2.5 with threshold 3 → nothing", RateCheck.alert(current: cur, recent: fall, threshold: 3) == nil)
        let rise = (1...15).map { r(100 - 2.1 * Double($0), Double($0)) }
        check("+2.1 → rising fast", RateCheck.alert(current: GlucoseReading(mgdl: 100, trend: .rising, date: now), recent: rise, threshold: 2)?.alert == .risingFast)
        check("old points outside 15 min ignored", abs(RateCheck.rate(current: cur, recent: fall + [r(400, 25)])! + 2.5) < 0.01)
        let sparse = [r(130, 15)]                                                    // only a 15-min graph point
        check("too few points → no measured rate", RateCheck.rate(current: cur, recent: sparse) == nil)
        check("sparse + plain falling arrow, threshold 1.5 → no alert", RateCheck.alert(current: cur, recent: sparse, threshold: 1.5) == nil)
        let fastArrow = GlucoseReading(mgdl: 100, trend: .fallingFast, date: now)
        let viaArrow = RateCheck.alert(current: fastArrow, recent: sparse, threshold: 3)
        check("sparse + fast arrow, threshold 3 → falling fast, no rate number", viaArrow?.alert == .fallingFast && viaArrow?.rate == nil)
        check("body without rate has no number", !GlucoseAlert.fallingFast.body(rate: nil).contains("mg/dL"))
        check("measured rate beats arrow (fast arrow, slow fit → nil)", RateCheck.alert(current: fastArrow, recent: (1...15).map { r(100 + 0.5 * Double($0), Double($0)) }, threshold: 2) == nil)
        check("predicted low still uses arrow fallback", LowPrediction.slope(current: cur, recent: sparse) == -1.5)
        check("fast fall is allowed in quiet hours", GlucoseAlert.fallingFast.allowedInQuietHours)
        check("rising fast is not", !GlucoseAlert.risingFast.allowedInQuietHours)
        check("rate alerts excluded from in-range cooldown reset", GlucoseAlert.allCases.filter(\.isRate) == [.fallingFast, .risingFast])
        check("alert body shows rate", GlucoseAlert.fallingFast.body(rate: -2.34).contains("2.3 mg/dL"))
        check("each alert has a distinct haptic", Set(GlucoseAlert.allCases.map { $0.haptic.map(\.rawValue).joined(separator: ",") }).count == GlucoseAlert.allCases.count)

        // ---------- On board ----------
        check("IOB at 0 = 100%", OnBoard.insulinRemaining(minutes: 0, duration: 240) == 1)
        check("IOB at end = 0", OnBoard.insulinRemaining(minutes: 240, duration: 240) == 0)
        let mid = OnBoard.insulinRemaining(minutes: 120, duration: 240)
        check("IOB at 2h of 4h ≈ 25–50% (got \(mid))", mid > 0.25 && mid < 0.5)
        var mono = true
        var prevIOB = 1.0
        for t in stride(from: 0.0, through: 240, by: 5) {
            let v = OnBoard.insulinRemaining(minutes: t, duration: 240)
            if v > prevIOB + 1e-9 { mono = false }
            prevIOB = v
        }
        check("IOB never increases", mono)
        check("IOB 3h duration works (peak clamped)", OnBoard.insulinRemaining(minutes: 90, duration: 180) < 1)
        let dose = [ev(.insulin, 4, 60), ev(.insulin, 2, 300), ev(.insulin, 3, -10)]   // one expired, one in the future
        let iob = OnBoard.insulin(dose, at: now, durationHours: 4)
        check("IOB sums only active past doses (got \(iob))", iob > 2.5 && iob < 4)
        check("COB linear: 60 g, 90 min of 3 h → 30 g", abs(OnBoard.carbs([ev(.meal, 60, 90)], at: now, durationHours: 3) - 30) < 0.001)
        check("COB gone after duration", OnBoard.carbs([ev(.meal, 60, 200)], at: now, durationHours: 3) == 0)

        // ---------- Meal response ----------
        let meal = ev(.meal, 45, 240)
        var curve: [GlucoseReading] = []
        for m in stride(from: 270.0, through: 0, by: -5) {          // 4.5 h of 5-min data
            let t = 240 - m                                         // minutes since meal
            let v: Double = t < 0 ? 110 : t <= 60 ? 110 + t * 1.5 : t <= 150 ? 200 - (t - 60) : 110
            curve.append(r(v, m))
        }
        let resp = MealResponse.compute(meal, readings: curve, events: [meal, ev(.insulin, 4, 245)], now: now)!
        check("baseline 110 (got \(resp.baseline))", resp.baseline == 110)
        check("peak 200 at 60 min (got \(resp.peak) at \(resp.minutesToPeak))", resp.peak == 200 && resp.minutesToPeak == 60)
        check("back within 20 at 130 min (got \(String(describing: resp.minutesBack)))", resp.minutesBack == 130)
        check("complete", resp.status == .complete)
        check("insulin within 30 min attached", resp.insulin == 4)
        let second = ev(.meal, 20, 180)                                     // 60 min after the first
        let cut = MealResponse.compute(meal, readings: curve, events: [meal, second], now: now)!
        check("second meal cuts window short", cut.status == .cutShort && cut.points.last!.date <= second.date)
        let recent = ev(.meal, 30, 50)
        let live = MealResponse.compute(recent, readings: curve, events: [recent], now: now)
        check("recent meal is in progress", live?.status == .inProgress)
        check("meal 10 min ago: too soon", MealResponse.compute(ev(.meal, 30, 10), readings: curve, events: [], now: now) == nil)
        let gappy = curve.filter { !($0.date > meal.date.addingTimeInterval(30 * 60) && $0.date < meal.date.addingTimeInterval(100 * 60)) }
        check("70-min gap in window → nil", MealResponse.compute(meal, readings: gappy, events: [meal], now: now) == nil)
        check("no reading near meal time → nil", MealResponse.compute(meal, readings: curve.filter { abs($0.date.timeIntervalSince(meal.date)) > 25 * 60 }, events: [meal], now: now) == nil)
        let flat = (0...54).map { r(120, Double($0 * 5)) }
        let flatResp = MealResponse.compute(meal, readings: flat, events: [meal], now: now)!
        check("flat: rise 0, no 'back' time", flatResp.rise == 0 && flatResp.minutesBack == nil)
        check("all() newest first", MealResponse.all(events: [meal, recent], readings: curve.shuffled(), now: now).map(\.meal.id) == [recent.id, meal.id])

        // ---------- AGP ----------
        var days14: [GlucoseReading] = []
        for d in 0..<14 {
            for q in 0..<96 {
                let date = cal.startOfDay(for: now).addingTimeInterval(Double(-d * 86_400 + q * 900))
                let hour = Double(q) / 4
                let v = (hour >= 3 && hour < 4) ? 50.0 + Double(d) : 140 + Double(d) * 2  // lows 3–4 am
                days14.append(GlucoseReading(mgdl: v, trend: .stable, date: date))
            }
        }
        let bins = AGP.bins(GlucoseStats.bucketed(days14), low: 70, high: 180, calendar: cal)
        check("48 half-hour bins (got \(bins.count))", bins.count == 48)
        check("percentiles ordered", bins.allSatisfy { $0.p5 <= $0.p25 && $0.p25 <= $0.p50 && $0.p50 <= $0.p75 && $0.p75 <= $0.p95 })
        let worst = bins.max { $0.lowShare < $1.lowShare }!
        check("lowest bin around 3–4 am (got \(worst.hour))", worst.hour >= 3 && worst.hour < 4 && worst.lowShare == 1)
        check("percentile interpolates", AGP.percentile([1, 2, 3, 4], 0.5) == 2.5)
        check("thin bins dropped", AGP.bins([r(100, 0)], low: 70, high: 180, calendar: cal).isEmpty)

        // ---------- Goal & streak ----------
        func day(_ offset: Int) -> Date { cal.date(byAdding: .day, value: offset, to: now)! }
        func res(_ offset: Int, _ pct: Int, slots: Int = 96) -> (String, DayResult) {
            let k = RangeGoal.key(day(offset), calendar: cal); return (k, DayResult(day: k, percent: pct, slots: slots))
        }
        func results(_ items: [(String, DayResult)]) -> [String: DayResult] { Dictionary(uniqueKeysWithValues: items) }
        check("3 good days before today", RangeGoal.streak(results([res(-1, 80), res(-2, 75), res(-3, 71), res(-4, 50)]), goal: 70, today: now, calendar: cal) == 3)
        check("today below goal doesn't break", RangeGoal.streak(results([res(0, 40), res(-1, 80), res(-2, 80)]), goal: 70, today: now, calendar: cal) == 2)
        check("today meeting goal adds one", RangeGoal.streak(results([res(0, 90), res(-1, 80)]), goal: 70, today: now, calendar: cal) == 2)
        check("thin day skipped, not broken", RangeGoal.streak(results([res(-1, 80), res(-2, 10, slots: 20), res(-3, 80)]), goal: 70, today: now, calendar: cal) == 2)
        check("missing day skipped", RangeGoal.streak(results([res(-1, 80), res(-3, 80), res(-4, 60)]), goal: 70, today: now, calendar: cal) == 2)
        check("streak can exceed 14 days", RangeGoal.streak(results((1...30).map { res(-$0, 85) }), goal: 70, today: now, calendar: cal) == 30)
        check("empty → 0", RangeGoal.streak([:], goal: 70, today: now, calendar: cal) == 0)
        let stored = results([res(-13, 82, slots: 96)])
        let fresh = results([res(-13, 50, slots: 30), res(-1, 77)])
        let merged = RangeGoal.merge(stored, fresh)
        check("ageing-out day keeps fuller stored result", merged[RangeGoal.key(day(-13), calendar: cal)]?.percent == 82)
        check("new day added", merged[RangeGoal.key(day(-1), calendar: cal)]?.percent == 77)
        let perDay = RangeGoal.days(days14, low: 70, high: 180, calendar: cal)
        let d1 = perDay[RangeGoal.key(day(-1), calendar: cal)]!
        check("day TIR 23/24 ≈ 96% (got \(d1.percent), \(d1.slots) slots)", d1.percent == 96 && d1.slots == 96)

        // ---------- Replay real history through the rate check ----------
    }
}
