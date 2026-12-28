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

    func testAppHealth() {
        let t = Date(timeIntervalSince1970: 1_800_000_000)
        // What the previous run left behind.
        XCTAssertEqual(AppHealth.previousRun(wasOpen: true, at: t, build: "16")?.kind, .unexpectedExit)
        XCTAssertNil(AppHealth.previousRun(wasOpen: false, at: t, build: "16"))
        // A launch killed before it finished opening says where it was.
        let opening = AppHealth.previousRun(wasOpen: true, step: .building, at: t, build: "22")
        XCTAssertEqual(opening?.title, "Closed while opening, building the screen")
        XCTAssertEqual(AppHealth.previousRun(wasOpen: true, step: .drawn, at: t, build: "22")?.title,
                       "Closed while opening, showing the first screen")
        XCTAssertEqual(AppHealth.previousRun(wasOpen: true, step: .open, at: t, build: "22")?.title,
                       "Closed unexpectedly while open")
        // Steps only move forward: a late onAppear doesn't undo "open".
        XCTAssertTrue(LaunchStep.advances(from: nil, to: .building))
        XCTAssertTrue(LaunchStep.advances(from: .building, to: .open))
        XCTAssertFalse(LaunchStep.advances(from: .open, to: .drawn))

        // The log keeps the newest `keep` events, oldest first.
        var events: [HealthEvent] = []
        for i in 0..<(AppHealth.keep + 5) {
            events = AppHealth.appending(HealthEvent(date: t.addingTimeInterval(Double(i)), kind: .hang,
                                                     build: "16", seconds: Double(i)), to: events)
        }
        XCTAssertEqual(events.count, AppHealth.keep)
        XCTAssertEqual(events.first?.seconds, 5)
        XCTAssertEqual(events.last?.seconds, Double(AppHealth.keep + 4))

        // Summary counts only the period asked for.
        let mixed = [
            HealthEvent(date: t.addingTimeInterval(-10 * 86_400), kind: .unexpectedExit, build: "15"),
            HealthEvent(date: t.addingTimeInterval(-1800), kind: .unexpectedExit, build: "16"),
            HealthEvent(date: t.addingTimeInterval(-60), kind: .hang, build: "16", seconds: 2.5),
            HealthEvent(date: t.addingTimeInterval(-30), kind: .hang, build: "16", seconds: 4.0),
        ]
        let s = AppHealth.summary(mixed, since: t.addingTimeInterval(-7 * 86_400))
        XCTAssertEqual(s, HealthSummary(exits: 1, hangs: 2, longestHang: 4.0))
        XCTAssertEqual(s.total, 3)
        XCTAssertEqual(mixed[2].title, "Froze for 2.5 s")

        // Watchdog: a long gap between its own ticks means the app was suspended.
        XCTAssertEqual(AppHealth.check(waiting: 0.4, tickGap: 0.5, tickEvery: 0.5), .fine)
        XCTAssertEqual(AppHealth.check(waiting: 2.5, tickGap: 0.5, tickEvery: 0.5), .hanging)
        XCTAssertEqual(AppHealth.check(waiting: 30, tickGap: 30, tickEvery: 0.5), .suspended)

        // Round-trips through defaults.
        let d = UserDefaults(suiteName: "AppHealthTests")!
        AppHealth.save(mixed, defaults: d)
        XCTAssertEqual(AppHealth.load(defaults: d), mixed)
        d.removePersistentDomain(forName: "AppHealthTests")
    }

    func testEcoPolling() {
        let t = Date(timeIntervalSince1970: 1_800_000_000)
        func reading(_ minAgo: Double, _ v: Double, _ trend: Trend = .stable) -> GlucoseReading {
            GlucoseReading(mgdl: v, trend: trend, date: t.addingTimeInterval(-minAgo * 60), isHigh: false, isLow: false)
        }
        let flat = stride(from: 15.0, through: 1, by: -1).map { reading($0, 120 + ($0.truncatingRemainder(dividingBy: 2))) }
        // Steady and well inside 70–180.
        XCTAssertTrue(PollTiming.isSteady(current: reading(0, 121), recent: flat, low: 70, high: 180))
        // Too close to a limit.
        XCTAssertFalse(PollTiming.isSteady(current: reading(0, 85), recent: flat.map { reading(t.timeIntervalSince($0.date) / 60, 85) },
                                           low: 70, high: 180))
        XCTAssertFalse(PollTiming.isSteady(current: reading(0, 165), recent: flat.map { reading(t.timeIntervalSince($0.date) / 60, 165) },
                                           low: 70, high: 180))
        // Moving: arrow or spread over 15 min.
        XCTAssertFalse(PollTiming.isSteady(current: reading(0, 121, .falling), recent: flat, low: 70, high: 180))
        let sliding = stride(from: 15.0, through: 1, by: -1).map { reading($0, 140 - (15 - $0) * 1.5) }
        XCTAssertFalse(PollTiming.isSteady(current: reading(0, 118), recent: sliding, low: 70, high: 180))
        // Not enough history to judge.
        XCTAssertFalse(PollTiming.isSteady(current: reading(0, 121), recent: Array(flat.suffix(5)), low: 70, high: 180))

        // Eco waits four readings longer than the usual timing.
        let last = t.addingTimeInterval(-30)
        XCTAssertEqual(PollTiming.ecoDelay(lastReading: last, now: t),
                       PollTiming.delay(lastReading: last, now: t) + 4 * 60, accuracy: 0.001)
    }

    func testSafeMode() {
        // A normal close resets the count; each unexpected one adds to it.
        XCTAssertEqual(AppHealth.exitStreak(previous: 0, wasOpen: true), 1)
        XCTAssertEqual(AppHealth.exitStreak(previous: 1, wasOpen: true), 2)
        XCTAssertEqual(AppHealth.exitStreak(previous: 5, wasOpen: false), 0)
        // Two in a row on a non-default dial: back to Ring.
        XCTAssertFalse(AppHealth.needsSafeMode(streak: 1, style: .number))
        XCTAssertTrue(AppHealth.needsSafeMode(streak: 2, style: .number))
        XCTAssertTrue(AppHealth.needsSafeMode(streak: 3, style: .glance))
        // Already on Ring: nothing to reset.
        XCTAssertFalse(AppHealth.needsSafeMode(streak: 4, style: .ring))

        let event = HealthEvent(date: .now, kind: .safeMode, build: "20", detail: "Number")
        XCTAssertEqual(event.title, "Dial reset to Ring (was Number)")
        // Not counted as a close or a freeze.
        XCTAssertEqual(AppHealth.summary([event], since: .distantPast).total, 0)
        // Survives saving and loading.
        let defaults = UserDefaults(suiteName: "safe-mode-test")!
        defaults.removePersistentDomain(forName: "safe-mode-test")
        AppHealth.record(event, defaults: defaults)
        XCTAssertEqual(AppHealth.load(defaults: defaults).first?.kind, .safeMode)
    }

    func testEcoSavings() {
        // A full eco wait saves four fetches, even when the sleep ends late.
        XCTAssertEqual(PollTiming.ecoSaved(usual: 30, waited: 30 + 240), 4)
        XCTAssertEqual(PollTiming.ecoSaved(usual: 30, waited: 30 + 240.8), 4)
        // Cut short: only the fetches the usual timing would have made by then.
        XCTAssertEqual(PollTiming.ecoSaved(usual: 30, waited: 20), 0)
        XCTAssertEqual(PollTiming.ecoSaved(usual: 30, waited: 31), 1)
        XCTAssertEqual(PollTiming.ecoSaved(usual: 30, waited: 30 + 125), 3)

        // Added up per day, starting again the next day.
        let cal = Calendar(identifier: .gregorian)
        let day = cal.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: 9))!
        var record = FetchRecord()
        record.ecoSaved(4, at: day, calendar: cal)
        record.ecoSaved(0, at: day, calendar: cal)
        record.ecoSaved(2, at: day.addingTimeInterval(3600), calendar: cal)
        XCTAssertEqual(record.todayEcoSaved, 6)
        record.success(at: day.addingTimeInterval(86400), duration: 1, readingDate: day.addingTimeInterval(86400), calendar: cal)
        XCTAssertNil(record.todayEcoSaved)
        // Records saved before this field existed still load.
        let old = Data(#"{"todayCount":3,"todayFailures":0}"#.utf8)
        XCTAssertEqual(try? JSONDecoder().decode(FetchRecord.self, from: old).todayCount, 3)
    }

    /// Build 18 froze on the Number and Glance styles: with no dial, the
    /// measured width was the number's own, and the number was sized from it.
    func testDialNumberSizing() {
        // Plain styles ignore the measured width entirely, so the number's
        // size can't feed back into itself.
        for side in [40.0, 90.0, 150.0, 400.0] {
            let room = DialNumber.room(plain: true, dialSide: side, outer: 0, inset: 16)
            XCTAssertEqual(DialNumber.size(designed: 64, text: "120", width: room), 64)
            XCTAssertEqual(DialNumber.size(designed: 76, text: "6.7", width: room), 76)
        }
        // Ring styles fit the number inside the dial.
        XCTAssertEqual(DialNumber.room(plain: false, dialSide: 150, outer: 4, inset: 20), 102)
        XCTAssertEqual(DialNumber.size(designed: 38, text: "120", width: 150), 38)
        XCTAssertEqual(DialNumber.size(designed: 38, text: "120", width: 60), 32)
        XCTAssertEqual(DialNumber.size(designed: 38, text: "120", width: 10), 12)
        XCTAssertEqual(DialNumber.size(designed: 38, text: "120", width: -5), 38)
    }
    /// The tide inside the dial while a low is being treated.
    func testLowRecoveryLevel() {
        let start = Date(timeIntervalSince1970: 1_000_000)
        func r(_ min: Double, _ v: Double) -> GlucoseReading {
            GlucoseReading(mgdl: v, trend: .stable, date: start.addingTimeInterval(min * 60))
        }
        let readings = [r(-15, 75), r(-5, 60), r(1, 58), r(5, 62)]
        // Starts from the reading nearest the treatment (58), climbs to the limit.
        XCTAssertEqual(LowTreatment.recovery(startedAt: start, readings: readings, current: 58, low: 70), 0)
        XCTAssertEqual(LowTreatment.recovery(startedAt: start, readings: readings, current: 64, low: 70)!, 0.5, accuracy: 0.001)
        XCTAssertEqual(LowTreatment.recovery(startedAt: start, readings: readings, current: 85, low: 70), 1)
        // Dropping further stays empty, not negative.
        XCTAssertEqual(LowTreatment.recovery(startedAt: start, readings: readings, current: 50, low: 70), 0)
        // Treated while already at or above the limit: full once at the limit.
        let above = [r(0, 72)]
        XCTAssertEqual(LowTreatment.recovery(startedAt: start, readings: above, current: 72, low: 70), 1)
        XCTAssertEqual(LowTreatment.recovery(startedAt: start, readings: above, current: 66, low: 70), 0)
        // No reading near the start: no tide.
        XCTAssertNil(LowTreatment.recovery(startedAt: start, readings: [r(-30, 60), r(20, 65)], current: 65, low: 70))
    }

    func testDialLineWidths() {
        XCTAssertEqual(DialStyle.bold.lineWidth, 15)
        XCTAssertEqual(DialStyle.gauge.lineWidth, 4)
        XCTAssertEqual(DialStyle.ring.lineWidth, 9)
        // Gauge sits with the dial styles, before the plain ones.
        XCTAssertEqual(DialStyle.allCases.firstIndex(of: .gauge), 3)
        XCTAssertFalse(AppHealth.needsSafeMode(streak: 1, style: .gauge))
    }
    func testDayWeather() {
        let start = Date(timeIntervalSince1970: 1_000_000)
        func day(_ values: [Double]) -> [GlucoseReading] {
            values.enumerated().map { GlucoseReading(mgdl: $1, trend: .stable, date: start.addingTimeInterval(Double($0) * 900)) }
        }
        func weather(low: Int, high: Int, total: Int = 100) -> DayWeather {
            DayWeather.of(day(Array(repeating: 60, count: low) + Array(repeating: 200, count: high)
                              + Array(repeating: 120, count: total - low - high)), low: 70, high: 180)
        }
        XCTAssertEqual(weather(low: 0, high: 5), .sunny)
        XCTAssertEqual(weather(low: 3, high: 9), .sunny)
        XCTAssertEqual(weather(low: 0, high: 10), .partlyCloudy)
        XCTAssertEqual(weather(low: 0, high: 25), .cloudy)
        XCTAssertEqual(weather(low: 4, high: 0), .rain)
        XCTAssertEqual(weather(low: 4, high: 24), .rain)
        XCTAssertEqual(weather(low: 4, high: 25), .storm)
        // Under two hours of slots: no call.
        XCTAssertEqual(DayWeather.of(day([120, 120, 120]), low: 70, high: 180), .unknown)
        XCTAssertEqual(Set(DayWeather.allCases.map(\.symbol)).count, DayWeather.allCases.count)
    }

    func testWeekSpiralPoints() {
        let c = CGPoint(x: 50, y: 50)
        // Midnight of the first day: straight up, at the inner start.
        let first = WeekSpiral.point(day: 0, fraction: 0, days: 7, center: c, radius: 50)
        XCTAssertEqual(first.x, 50, accuracy: 0.001)
        XCTAssertEqual(first.y, 40, accuracy: 0.001)
        // 06:00 is to the right (clockwise), a quarter turn further out.
        let six = WeekSpiral.point(day: 0, fraction: 0.25, days: 7, center: c, radius: 50)
        XCTAssertGreaterThan(six.x, 50)
        XCTAssertEqual(six.y, 50, accuracy: 0.001)
        // The end of the last day reaches the full radius.
        let last = WeekSpiral.point(day: 6, fraction: 1, days: 7, center: c, radius: 50)
        XCTAssertEqual(hypot(last.x - 50, last.y - 50), 50, accuracy: 0.001)
    }

    func testInRangeRun() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let midnight = cal.startOfDay(for: Date(timeIntervalSince1970: 1_800_000_000))
        func r(_ min: Double, _ v: Double) -> GlucoseReading {
            GlucoseReading(mgdl: v, trend: .stable, date: midnight.addingTimeInterval(min * 60), isHigh: false, isLow: false)
        }
        func at(_ min: Double) -> Date { midnight.addingTimeInterval(min * 60) }

        // One reading out of range splits the stretch; the current one starts after it.
        var tl = [r(0, 120), r(15, 130), r(30, 190), r(45, 150), r(60, 140), r(75, 130)]
        XCTAssertEqual(InRangeRun.current(tl, low: 70, high: 180, now: at(76))?.start, at(45))
        XCTAssertEqual(InRangeRun.current(tl, low: 70, high: 180, now: at(76))?.length, 30 * 60)
        // The limits themselves count as in range.
        XCTAssertEqual(InRangeRun.current([r(0, 70), r(15, 180)], low: 70, high: 180, now: at(15))?.length, 15 * 60)

        // Missing data breaks it: no credit for the time nobody saw.
        tl = [r(0, 120), r(15, 120), r(60, 120), r(75, 120)]
        XCTAssertEqual(InRangeRun.current(tl, low: 70, high: 180, now: at(75))?.start, at(60))

        // Stale or out of range now: no current stretch.
        XCTAssertNil(InRangeRun.current(tl, low: 70, high: 180, now: at(75 + 16)))
        XCTAssertNil(InRangeRun.current([r(0, 120), r(15, 60)], low: 70, high: 180, now: at(15)))
        XCTAssertNil(InRangeRun.current([], low: 70, high: 180, now: at(0)))

        // Unsorted input gives the same answer.
        tl = [r(75, 130), r(45, 150), r(0, 120), r(60, 140), r(30, 190), r(15, 130)]
        XCTAssertEqual(InRangeRun.current(tl, low: 70, high: 180, now: at(76))?.start, at(45))

        // Across midnight: the current stretch keeps its full length, today's best only the part since midnight.
        tl = stride(from: -120.0, through: 30, by: 15).map { r($0, 125) }
        XCTAssertEqual(InRangeRun.current(tl, low: 70, high: 180, now: at(31))?.length, 150 * 60)
        XCTAssertEqual(InRangeRun.bestToday(tl, low: 70, high: 180, now: at(31), calendar: cal), 30 * 60)

        // Today's best picks the longest finished stretch, not the current one.
        tl = [r(60, 120), r(75, 120), r(90, 120), r(105, 120), r(120, 200), r(135, 120), r(150, 120)]
        XCTAssertEqual(InRangeRun.bestToday(tl, low: 70, high: 180, now: at(151), calendar: cal), 45 * 60)

        XCTAssertEqual(InRangeRun.format(45 * 60), "45m")
        XCTAssertEqual(InRangeRun.format(340 * 60), "5h 40m")
    }

    func testInRangeWeekBestAndRecord() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func r(_ hoursAgo: Double, _ v: Double) -> GlucoseReading {
            GlucoseReading(mgdl: v, trend: .stable, date: now.addingTimeInterval(-hoursAgo * 3600), isHigh: false, isLow: false)
        }
        func stretch(from: Double, to: Double, _ v: Double = 120) -> [GlucoseReading] {
            stride(from: from, through: to, by: -0.25).map { r($0, v) }
        }
        // 9 days ago: a 10 h stretch (outside the week); 3 days ago: 6 h; now: 2 h.
        let tl = stretch(from: 9 * 24 + 10, to: 9 * 24) + [r(9 * 24 - 0.25, 200)]
            + stretch(from: 3 * 24 + 6, to: 3 * 24) + [r(3 * 24 - 0.25, 200)]
            + stretch(from: 2, to: 0)
        let week = InRangeRun.bestThisWeek(tl, low: 70, high: 180, now: now)
        XCTAssertEqual(week?.length, 6 * 3600, "week best ignores older stretches")
        // A stretch crossing the week's edge counts only its part inside it.
        let edge = stretch(from: 7 * 24 + 3, to: 7 * 24 - 2)
        XCTAssertEqual(InRangeRun.bestThisWeek(edge, low: 70, high: 180, now: now)?.length, 2 * 3600)

        // Best day: highest percent with enough data; ties to the latest day.
        func key(_ daysAgo: Int) -> String { RangeGoal.key(now.addingTimeInterval(-Double(daysAgo) * 86_400), calendar: cal) }
        var days: [String: DayResult] = [:]
        for (ago, pct, slots) in [(1, 80, 96), (2, 92, 96), (3, 95, 20), (4, 92, 90), (9, 99, 96)] {
            days[key(ago)] = DayResult(day: key(ago), percent: pct, slots: slots)
        }
        let best = InRangeRun.bestDay(days, now: now, calendar: cal)
        XCTAssertEqual(best?.percent, 92)
        XCTAssertEqual(best.map { cal.isDate($0.date, inSameDayAs: now.addingTimeInterval(-2 * 86_400)) }, true,
                       "tie goes to the latest day; thin days and older ones don't count")
        XCTAssertNil(InRangeRun.bestDay([:], now: now, calendar: cal))

        // Record: seeded silently, a growing stretch keeps its status, a longer new one is a record.
        let a = InRangeRun.Run(start: now - 10 * 3600, end: now - 5 * 3600)
        let seeded = InRangeRecord.next(nil, longest: a, now: now)
        XCTAssertEqual(seeded?.length, 5 * 3600)
        XCTAssertNil(seeded?.beatenAt, "first record is not news")
        let grown = InRangeRecord.next(seeded, longest: InRangeRun.Run(start: a.start, end: now), now: now)
        XCTAssertEqual(grown?.length, 10 * 3600)
        XCTAssertNil(grown?.beatenAt, "the seeded stretch growing stays quiet")
        let b = InRangeRun.Run(start: now - 4 * 3600, end: now)
        XCTAssertEqual(InRangeRecord.next(grown, longest: b, now: now), grown, "shorter doesn't replace it")
        let c = InRangeRun.Run(start: now - 11 * 3600, end: now)
        let beaten = InRangeRecord.next(grown, longest: c, now: now)
        XCTAssertEqual(beaten?.beatenAt, now)
        XCTAssertEqual(beaten?.isNew(now: now + 3600, calendar: cal), true)
        XCTAssertEqual(beaten?.isNew(now: now + 2 * 86_400, calendar: cal), false)
        let longer = InRangeRecord.next(beaten, longest: InRangeRun.Run(start: c.start, end: now + 3600), now: now + 3600)
        XCTAssertEqual(longer?.beatenAt, now, "keeps the time it was first beaten")
        // A tiny first stretch is seeded, but beating it needs an hour.
        let tiny = InRangeRecord.next(nil, longest: InRangeRun.Run(start: now - 900, end: now), now: now)
        XCTAssertNil(InRangeRecord.next(tiny, longest: InRangeRun.Run(start: now, end: now + 1800), now: now)?.beatenAt)

        let d = UserDefaults(suiteName: "test-record")!; d.removePersistentDomain(forName: "test-record")
        XCTAssertNil(InRangeRecord.update(tl, low: 70, high: 180, now: now, defaults: d)?.beatenAt)
        XCTAssertEqual(InRangeRecord.load(d)?.length, 10 * 3600)
    }

    func testPressureLows() {
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        func r(_ min: Double, _ v: Double) -> GlucoseReading {
            GlucoseReading(mgdl: v, trend: .stable, date: t0.addingTimeInterval(min * 60), isHigh: false, isLow: false)
        }
        let night: (Date) -> Bool = { _ in true }
        func episodes(_ tl: [GlucoseReading], events: [LoggedEvent] = [], isNight: @escaping (Date) -> Bool = night) -> [PressureLow.Episode] {
            PressureLow.episodes(tl, low: 70, events: events, isNight: isNight)
        }

        // Sparse (15-min graph points): one reading dips and the next is back.
        let sparse = [r(0, 120), r(15, 118), r(30, 60), r(45, 115), r(60, 120)]
        XCTAssertEqual(episodes(sparse), [PressureLow.Episode(start: t0 + 30 * 60, end: t0 + 30 * 60, lowest: 60)])

        // Dense (1-min): a 10-minute plunge, 15 minutes down, back up in 10.
        var dense: [GlucoseReading] = (0...20).map { r(Double($0), 120) }
        dense += (1...10).map { r(20 + Double($0), 120 - 6.5 * Double($0)) }       // to 55 at 30
        dense += (1...15).map { r(30 + Double($0), 55) }                           // until 45
        dense += (1...10).map { r(45 + Double($0), 55 + 6 * Double($0)) }          // to 115 at 55
        let found = episodes(dense)
        XCTAssertEqual(found.count, 1)
        XCTAssertEqual(found.first?.lowest, 55)

        // Real lows stay lows: a slow slide…
        var slide: [GlucoseReading] = (0...80).map { r(Double($0), 120 - Double($0) * 0.8) }
        slide += (1...20).map { r(80 + Double($0), 56 + Double($0) * 3) }
        XCTAssertTrue(episodes(slide).isEmpty, "slow fall is a real low")
        // …a fast drop that stays down…
        let stays = [r(0, 120), r(15, 118), r(30, 60), r(45, 58), r(60, 62), r(75, 66), r(90, 64), r(105, 110)]
        XCTAssertTrue(episodes(stays).isEmpty, "down for 45+ min is a real low")
        // …one that doesn't come back…
        XCTAssertTrue(episodes([r(0, 120), r(15, 118), r(30, 60), r(45, 75), r(60, 78)]).isEmpty, "no bounce")
        // …one with carbs logged…
        let treated = LoggedEvent(date: t0 + 35 * 60, kind: .meal, amount: 15)
        XCTAssertTrue(episodes(sparse, events: [treated]).isEmpty, "treated low is real")
        XCTAssertEqual(episodes(sparse, events: [LoggedEvent(date: t0 + 3 * 3600, kind: .meal, amount: 40)]).count, 1,
                       "a meal much later doesn't matter")
        // …and anything in the day.
        XCTAssertTrue(episodes(sparse, isNight: { _ in false }).isEmpty, "daytime is never a pressure low")
        // A drop from low-ish isn't one either (from 80 to 60).
        XCTAssertTrue(episodes([r(0, 82), r(15, 80), r(30, 60), r(45, 85)]).isEmpty)

        // Removing leaves the readings around it.
        let cleaned = PressureLow.removing(episodes(sparse), from: sparse)
        XCTAssertEqual(cleaned.map(\.mgdl), [120, 118, 115, 120])

        // Night report: not a low, not the lowest, but listed.
        let nightTl = (0..<32).map { r(Double($0) * 15, 120) }.map { $0.date == t0 + 4 * 3600 ? r(240, 58) : $0 }
        let span = DateInterval(start: t0, duration: 8 * 3600)
        let report = NightSummary.report(nightTl, night: span, low: 70, high: 180, events: [])
        XCTAssertEqual(report?.lowEpisodes, [])
        XCTAssertEqual(report?.pressureLows.count, 1)
        XCTAssertEqual(report?.lowest.mgdl, 120)
        XCTAssertTrue(NightSummary.text(report!, unit: .mgdl).body.contains("1 likely pressure low"))
        XCTAssertEqual(NightSummary.report(nightTl, night: span, low: 70, high: 180,
                                           events: [LoggedEvent(date: t0 + 4 * 3600, kind: .meal, amount: 15)])?.lowEpisodes.count, 1,
                       "treated: a real low in the report")
        XCTAssertTrue(PressureLow.note(report!.pressureLows, unit: .mgdl).hasPrefix("1 likely pressure low (58 at "))

        // Alert review: its low alert is counted apart.
        let records = [AlertRecord(date: t0 + 240 * 60 + 30, alert: GlucoseAlert.low.rawValue, mgdl: 58, limit: 70, response: nil),
                       AlertRecord(date: t0 + 7 * 3600, alert: GlucoseAlert.high.rawValue, mgdl: 200, limit: 180, response: nil)]
        let review = AlertReview(records: records, readings: nightTl, high: 180, unit: .mgdl, quietHours: false,
                                 isNight: night, now: t0 + 8 * 3600)
        XCTAssertEqual(review?.pressureAlerts, 1)
        XCTAssertEqual(review?.total, 1)
        XCTAssertEqual(review?.counts.map(\.alert), [.high])
        XCTAssertTrue(review?.suggestions.contains { $0.contains("lying on the sensor") } == true)
        let dayReview = AlertReview(records: records, readings: nightTl, high: 180, unit: .mgdl, quietHours: false,
                                    isNight: { _ in false }, now: t0 + 8 * 3600)
        XCTAssertEqual(dayReview?.pressureAlerts, 0)
        XCTAssertEqual(dayReview?.total, 2)
    }

    func testBedtimeCheck() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func r(_ min: Double, _ v: Double) -> GlucoseReading {
            GlucoseReading(mgdl: v, trend: .stable, date: now.addingTimeInterval(min * 60), isHigh: false, isLow: false)
        }
        func night(lows: Int) -> NightReport {
            let start = now - 86_400
            return NightReport(start: start, end: start + 8 * 3600, inRange: 0.9, average: 120, lowest: r(-1000, 100),
                               highest: r(-1000, 150), lowEpisodes: Array(repeating: start, count: lows), highHours: 0,
                               cv: 20, coverage: 1, slots: [])
        }
        let quiet = Array(repeating: night(lows: 0), count: 14)
        let steady = (0...30).map { r(Double(-$0), 140) }
        func check(_ value: Double, recent: [GlucoseReading]? = nil, risk: LowRisk = .none, exercised: Bool = false,
                   nights: [NightReport] = quiet) -> BedtimeCheck {
            BedtimeCheck.check(current: r(0, value), recent: recent ?? steady, risk: risk, exercisedToday: exercised,
                               pastNights: nights, nightLow: 70, alertsOn: true, unit: .mgdl, now: now)
        }

        let calm = check(140)
        XCTAssertEqual(calm.level, .calm)
        XCTAssertEqual(calm.title, "Looks calm tonight")
        XCTAssertTrue(calm.reasons.isEmpty)
        XCTAssertTrue(calm.detail.hasSuffix("Low alerts stay on overnight."))

        // Close to the night low counts twice; within 50 once.
        XCTAssertEqual(check(95).level, .some)
        XCTAssertEqual(check(110).level, .calm)
        XCTAssertEqual(check(110, exercised: true).level, .some)
        XCTAssertEqual(check(110, exercised: true).reasons.first, "110 leaves less room than 120 would.")

        // Falling toward the low, with insulin working and lows most nights: higher.
        let falling = (0...30).map { r(Double(-$0), 130 + Double($0) * 1.5) }
        let many = (0..<14).map { night(lows: $0 < 6 ? 1 : 0) }
        let worst = check(130, recent: falling, risk: LowRisk(exercise: false, insulin: 2.5), nights: many)
        XCTAssertEqual(worst.level, .higher)
        XCTAssertTrue(worst.reasons.contains("2.5 u of insulin still working."))
        XCTAssertTrue(worst.reasons.contains("Lows on 6 of your last 14 nights."))
        XCTAssertEqual(worst.reasons.first, "Falling to about 85 in 30 min, close to your night low of 70.")
        // Falling but staying well clear: one point, said plainly.
        let gentle = (0...30).map { r(Double(-$0), 200 + Double($0) * 1.0) }
        XCTAssertEqual(check(200, recent: gentle).reasons, ["Falling to about 170 in 30 min."])
        XCTAssertEqual(worst.nightsWithLows, 6)

        // Too few nights: history isn't counted.
        let few = (0..<3).map { _ in night(lows: 1) }
        XCTAssertFalse(check(140, nights: few).reasons.contains { $0.hasPrefix("Lows on") })
        XCTAssertEqual(check(140, nights: few).level, .calm)

        // No recent reading.
        let old = BedtimeCheck.check(current: r(-30, 140), recent: [], risk: .none, exercisedToday: false,
                                     pastNights: quiet, nightLow: 70, alertsOn: false, unit: .mgdl, now: now)
        XCTAssertEqual(old.level, .noData)
        XCTAssertFalse(check(140).spoken.isEmpty)
        XCTAssertEqual(DeepLink.action(from: DeepLink.bedtimeCheck), .bedtimeCheck)
    }

    func testLowHeartRate() {
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        func hr(_ min: Double, _ bpm: Double) -> LowHeartRate.Sample { .init(date: t0.addingTimeInterval(min * 60), bpm: bpm) }
        // Resting 62 for the hour before; up to 85 in the low.
        let calmThenUp = stride(from: -60.0, through: -10, by: 5).map { hr($0, 62) } + [hr(5, 80), hr(12, 85)]
        XCTAssertEqual(LowHeartRate.rise(at: t0, samples: calmThenUp), 23)
        XCTAssertNil(LowHeartRate.rise(at: t0, samples: [hr(-30, 60), hr(5, 90)]), "too little before")
        XCTAssertNil(LowHeartRate.rise(at: t0, samples: stride(from: -60.0, through: -10, by: 5).map { hr($0, 62) }), "nothing during")

        // Two lows a day apart: one rose, one didn't.
        let day = 1440.0
        let flat = stride(from: day - 60, through: day - 10, by: 5).map { hr($0, 70) } + [hr(day + 5, 74)]
        let f = LowHeartRate.finding(lows: [t0, t0 + day * 60], samples: calmThenUp + flat, events: [])
        XCTAssertEqual(f, LowHeartRate.Finding(lows: 2, rose: 1, typicalRise: 23))
        XCTAssertTrue(LowHeartRate.note(f!).hasPrefix("Your heart rate rose during 1 of 2 lows, typically by 23 bpm."))

        // A workout right before a low: left out, so too few to say anything.
        let run = LoggedEvent(date: t0 - 50 * 60, kind: .exercise, amount: 40)
        XCTAssertNil(LowHeartRate.finding(lows: [t0, t0 + day * 60], samples: calmThenUp + flat, events: [run]))
        XCTAssertTrue(LowHeartRate.note(.init(lows: 3, rose: 0, typicalRise: 0)).hasPrefix("Your heart rate stayed about the same"))

        // Live value: only while recent.
        XCTAssertEqual(LowHeartRate.latest([hr(-20, 70), hr(-4, 88)], now: t0)?.bpm, 88)
        XCTAssertNil(LowHeartRate.latest([hr(-11, 88)], now: t0))
    }

    func testRangePreviewAndEntryFill() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func r(_ minAgo: Double, _ v: Double) -> GlucoseReading {
            GlucoseReading(mgdl: v, trend: .stable, date: now.addingTimeInterval(-minAgo * 60), isHigh: false, isLow: false)
        }
        // Only the last 24 h counts; older and future readings are left out.
        let history = [r(25 * 60, 300), r(60, 60), r(45, 100), r(30, 150), r(15, 200), r(-5, 300)]
        let slots = RangePreview.readings(history, now: now)
        XCTAssertEqual(slots.count, 4)
        XCTAssertEqual(RangePreview.inRangeShare(slots, low: 70, high: 180), 0.5)
        // Widening the range moves the share; the limits count as in range.
        XCTAssertEqual(RangePreview.inRangeShare(slots, low: 60, high: 200), 1)
        // Too little data: no number.
        XCTAssertNil(RangePreview.inRangeShare(Array(slots.prefix(3)), low: 70, high: 180))
        // Fast polling within one 15-minute slot counts once.
        let dense = (1...10).map { r(Double($0), 120) } + [r(20, 120), r(35, 120), r(50, 250)]
        XCTAssertEqual(RangePreview.inRangeShare(RangePreview.readings(dense, now: now), low: 70, high: 180), 0.75)

        XCTAssertTrue(EntryFill.cubes(grams: 0) == (0, false))
        XCTAssertTrue(EntryFill.cubes(grams: 30) == (3, false))
        XCTAssertTrue(EntryFill.cubes(grams: 35) == (3, true))
        XCTAssertTrue(EntryFill.cubes(grams: 245) == (24, true))
        XCTAssertTrue(EntryFill.cubes(grams: 250) == (25, false))
        XCTAssertTrue(EntryFill.cubes(grams: 900) == (25, false))
        XCTAssertEqual(EntryFill.penFill(units: 4), 0.1)
        XCTAssertEqual(EntryFill.penFill(units: 0), 0)
        XCTAssertEqual(EntryFill.penFill(units: 80), 1)
    }

    func testFollowingPick() {
        // The saved person while still followed, else the first; nobody followed, nobody shown.
        XCTAssertEqual(Following.pick(["a", "b", "c"], saved: "b"), "b")
        XCTAssertEqual(Following.pick(["a", "c"], saved: "b"), "a")
        XCTAssertEqual(Following.pick(["a", "b"], saved: nil), "a")
        XCTAssertNil(Following.pick([], saved: "b"))
        // People without a name still get one for the list.
        XCTAssertEqual(Following.displayName(" Sam Taylor ", index: 0), "Sam Taylor")
        XCTAssertEqual(Following.displayName("  ", index: 1), "Person 2")
    }

    func testPersonDataStashAndRestore() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let suite = "test.persondata.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        func write(_ name: String, _ text: String) throws { try Data(text.utf8).write(to: root.appendingPathComponent(name)) }
        func read(_ name: String) -> String? { (try? Data(contentsOf: root.appendingPathComponent(name))).map { String(decoding: $0, as: UTF8.self) } }

        // Alex is shown: their files and keys are in the usual places.
        try write("history.json", "alex history")
        try write("events.json", "alex events")
        try write("diagnostics.json", "app-wide")
        defaults.set("alex goals", forKey: "goal.days")
        defaults.set("mg/dL", forKey: AppGroup.Keys.unit)

        // Switch to Sam, never shown before: the usual places start empty.
        PersonData.stash("alex", root: root, defaults: defaults)
        PersonData.restore("sam", root: root, defaults: defaults)
        XCTAssertNil(read("history.json"))
        XCTAssertNil(read("events.json"))
        XCTAssertNil(defaults.object(forKey: "goal.days"))
        // App-wide files and settings stay put.
        XCTAssertEqual(read("diagnostics.json"), "app-wide")
        XCTAssertEqual(defaults.string(forKey: AppGroup.Keys.unit), "mg/dL")
        XCTAssertTrue(PersonData.hasStash("alex", root: root, defaults: defaults))

        // Sam gets data, then switch back: Alex's comes back, Sam's is kept.
        try write("history.json", "sam history")
        defaults.set("sam goals", forKey: "goal.days")
        PersonData.stash("sam", root: root, defaults: defaults)
        PersonData.restore("alex", root: root, defaults: defaults)
        XCTAssertEqual(read("history.json"), "alex history")
        XCTAssertEqual(read("events.json"), "alex events")
        XCTAssertEqual(defaults.string(forKey: "goal.days"), "alex goals")
        XCTAssertFalse(PersonData.hasStash("alex", root: root, defaults: defaults))
        XCTAssertTrue(PersonData.hasStash("sam", root: root, defaults: defaults))

        // And to Sam again.
        PersonData.stash("alex", root: root, defaults: defaults)
        PersonData.restore("sam", root: root, defaults: defaults)
        XCTAssertEqual(read("history.json"), "sam history")
        XCTAssertNil(read("events.json"))
        XCTAssertEqual(defaults.string(forKey: "goal.days"), "sam goals")

        // Signing out drops everyone kept aside.
        PersonData.removeAll(root: root, defaults: defaults)
        XCTAssertFalse(PersonData.hasStash("alex", root: root, defaults: defaults))
        XCTAssertEqual(PersonData.folderName("a/b:c-1"), "a_b_c-1")
    }

    func testMinutesToHigh() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func c(_ v: Double, _ t: Trend) -> GlucoseReading { GlucoseReading(mgdl: v, trend: t, date: now) }
        // With no recent readings the sensor arrow gives the rate (rising = 1.5 per min).
        XCTAssertEqual(LowPrediction.minutesToHigh(current: c(160, .rising), recent: [], high: 180), 13)
        XCTAssertEqual(LowPrediction.minutesToHigh(current: c(150, .rising), recent: [], high: 180), 20)
        XCTAssertEqual(LowPrediction.minutesToHigh(current: c(175, .risingFast), recent: [], high: 180), 2)
        // Too far off, not rising, or already high: no warning.
        XCTAssertNil(LowPrediction.minutesToHigh(current: c(140, .rising), recent: [], high: 180))
        XCTAssertNil(LowPrediction.minutesToHigh(current: c(170, .stable), recent: [], high: 180))
        XCTAssertNil(LowPrediction.minutesToHigh(current: c(190, .risingFast), recent: [], high: 180))
        // Fitted from readings: +2 per minute over the last 15 min.
        let recent = stride(from: 15.0, through: 1, by: -1).map {
            GlucoseReading(mgdl: 150 - 2 * $0, trend: .unknown, date: now.addingTimeInterval(-$0 * 60))
        }
        XCTAssertEqual(LowPrediction.minutesToHigh(current: c(150, .unknown), recent: recent, high: 180), 15)
    }

    func testFollowingBadge() {
        XCTAssertNil(Following.badge(name: "Sam Taylor", followed: 1))
        XCTAssertEqual(Following.badge(name: "Sam Taylor", followed: 2), "ST")
        XCTAssertEqual(Following.badge(name: "ada lovelace byron", followed: 3), "AL")
        XCTAssertEqual(Following.badge(name: "Mia", followed: 2), "M")
        XCTAssertNil(Following.badge(name: "  ", followed: 2))
    }

    func testLowHistory() throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = try XCTUnwrap(TimeZone(identifier: "UTC"))
        let now = Date(timeIntervalSince1970: 1_800_000_000) // a Friday, 08:00 UTC
        let day = 86_400.0
        func treat(_ ago: TimeInterval, _ g: Double?) -> LoggedEvent {
            LoggedEvent(date: now.addingTimeInterval(-ago), kind: .meal, amount: g, text: LowTreatment.eventText)
        }
        func r(_ ago: TimeInterval, _ v: Double) -> GlucoseReading {
            GlucoseReading(mgdl: v, trend: .stable, date: now.addingTimeInterval(-ago))
        }
        // Never treated: no card.
        XCTAssertNil(LowHistory.summary(events: [LoggedEvent(date: now, kind: .meal, amount: 40)], readings: [],
                                        low: 70, now: now, calendar: cal))
        // Treated only longer ago: the card says none this week.
        let old = LowHistory.summary(events: [treat(20 * day, 15)], readings: [], low: 70, now: now, calendar: cal)
        XCTAssertEqual(old?.count, 0)
        XCTAssertEqual(old?.perDay, [0, 0, 0, 0, 0, 0, 0])
        XCTAssertNil(old?.typicalCarbs)

        let events = [treat(6 * day, 20), treat(3600, 15), treat(2 * 3600, 15), treat(7 * day + 3600, 30),
                      LoggedEvent(date: now.addingTimeInterval(-1800), kind: .meal, amount: 60), treat(-600, 15)]
        let readings = [r(3600 - 300, 62), r(3600 - 900, 74),             // first: back above 70 after 15 min
                        r(2 * 3600 - 120, 65), r(2 * 3600 - 600, 71),     // second: 10 min
                        r(6 * day - 300, 80)]                              // third: never seen low, not timed
        let s = try XCTUnwrap(LowHistory.summary(events: events, readings: readings, low: 70, now: now, calendar: cal))
        // Six days ago up to now; the 7-day-old one, the plain meal and the future one don't count.
        XCTAssertEqual(s.count, 3)
        XCTAssertEqual(s.perDay, [1, 0, 0, 0, 0, 0, 2])
        XCTAssertEqual(s.typicalCarbs, 15)
        XCTAssertEqual(s.typicalRecovery, 12.5 * 60)
        // A treatment with no reading back above the limit within 2 h has no recovery time.
        let none = LowHistory.summary(events: [treat(3600, 20)], readings: [r(3500, 60), r(3600 - 3 * 3600, 90)],
                                      low: 70, now: now, calendar: cal)
        XCTAssertNil(none?.typicalRecovery)
        // Above the limit a minute after treating, but low again 5 min later: timed from that low.
        let dip = LowHistory.summary(events: [treat(3600, 15)],
                                     readings: [r(3600 + 120, 64), r(3600 - 60, 71), r(3600 - 300, 66), r(3600 - 1200, 75)],
                                     low: 70, now: now, calendar: cal)
        XCTAssertEqual(dip?.typicalRecovery, 20 * 60)
        XCTAssertEqual(LowHistory.median([3, 1, 2, 10]), 2.5)
    }

    func testPredictedHighAlert() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let rising = GlucoseReading(mgdl: 160, trend: .rising, date: now)
        let snap = GlucoseSnapshot(current: rising, history: [], targetLow: 70, targetHigh: 180,
                                   patientName: "", fetchedAt: now)
        let on = AlertManager.alert(for: snap, recent: [], rising: false, predictHigh: true)
        XCTAssertEqual(on?.alert, .predictedHigh)
        XCTAssertEqual(on?.minutes, 13)
        XCTAssertNil(AlertManager.alert(for: snap, recent: [], rising: false, predictHigh: false))
        XCTAssertEqual(GlucoseAlert.predictedHigh.title(snap, unit: .mgdl, minutes: 13), "High in ~13 min · 160 mg/dL ↗")
        // Fires in range, so it keeps its cooldown there; not during quiet hours.
        XCTAssertFalse(GlucoseAlert.predictedHigh.resetsInRange)
        XCTAssertTrue(GlucoseAlert.high.resetsInRange)
        XCTAssertFalse(GlucoseAlert.predictedHigh.allowedInQuietHours)
    }

    func testFollowAlert() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func p(_ id: String, _ v: Double?, ago: TimeInterval = 60, low: Double? = 70) -> FollowedPerson {
            FollowedPerson(id: id, name: "Sam Taylor",
                           reading: v.map { GlucoseReading(mgdl: $0, trend: .falling, date: now.addingTimeInterval(-ago)) },
                           low: low, high: 180)
        }
        XCTAssertEqual(FollowAlert.kind(p("a", 50), now: now), .urgentLow)
        XCTAssertEqual(FollowAlert.kind(p("a", 65), now: now), .low)
        XCTAssertEqual(FollowAlert.kind(p("a", 75, low: 80), now: now), .low, "their own target")
        XCTAssertEqual(FollowAlert.kind(p("a", 65, low: nil), now: now), .low, "70 without a target")
        XCTAssertNil(FollowAlert.kind(p("a", 95), now: now))
        XCTAssertNil(FollowAlert.kind(p("a", 60, ago: 30 * 60), now: now), "old reading")
        XCTAssertNil(FollowAlert.kind(p("a", nil), now: now))

        let people = [p("me", 60), p("sam", 62), p("kim", 120)]
        // Not the person shown (their own alerts cover them).
        XCTAssertEqual(FollowAlert.due(people, shownId: "me", now: now, sent: [:], snoozed: [:]).map(\.person.id), ["sam"])
        // Cooldown, then due again.
        let sent = ["sam.low": now.addingTimeInterval(-10 * 60)]
        XCTAssertTrue(FollowAlert.due(people, shownId: "me", now: now, sent: sent, snoozed: [:]).isEmpty)
        XCTAssertEqual(FollowAlert.due(people, shownId: "me", now: now,
                                       sent: ["sam.low": now.addingTimeInterval(-31 * 60)], snoozed: [:]).count, 1)
        // Urgent has its own, shorter cooldown: a drop to urgent alerts at once.
        let urgent = [p("me", 100), p("sam", 50)]
        XCTAssertEqual(FollowAlert.due(urgent, shownId: "me", now: now, sent: sent, snoozed: [:]).first?.kind, .urgentLow)
        // Snoozed per person.
        XCTAssertTrue(FollowAlert.due(people, shownId: "me", now: now, sent: [:],
                                      snoozed: ["sam": now.addingTimeInterval(600)]).isEmpty)
        XCTAssertEqual(FollowAlert.title(p("sam", 62), kind: .low, unit: .mgdl), "Sam · Low · 62 mg/dL ↘")
        // A tap shows them; a snooze doesn't.
        XCTAssertEqual(FollowAlert.handle(action: FollowAlert.showAction, userInfo: [FollowAlert.userInfoKey: "sam"]), "sam")
        XCTAssertNil(FollowAlert.handle(action: "snooze-30", userInfo: [FollowAlert.userInfoKey: "test-snooze"]))
        XCTAssertNil(FollowAlert.handle(action: FollowAlert.showAction, userInfo: [:]))
    }

    func testFollowingDuo() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let old = GlucoseReading(mgdl: 100, trend: .stable, date: now.addingTimeInterval(-300))
        let fresh = GlucoseReading(mgdl: 110, trend: .rising, date: now)
        let people = [FollowedPerson(id: "a", name: "Sam Taylor", reading: old),
                      FollowedPerson(id: "b", name: "Kim", reading: old)]
        let duo = FollowingDuo.people(people, shownId: "b", current: fresh)
        XCTAssertEqual(duo.map(\.id), ["b", "a"], "shown first")
        XCTAssertEqual(duo.first?.reading, fresh)
        XCTAssertEqual(duo.last?.reading, old)
        // An older snapshot doesn't replace a newer reading from the list.
        let stale = FollowingDuo.people(people, shownId: "a", current: GlucoseReading(mgdl: 90, trend: .stable, date: now.addingTimeInterval(-900)))
        XCTAssertEqual(stale.first?.reading, old)
        XCTAssertEqual(FollowingDuo.firstName("Sam Taylor"), "Sam")
        XCTAssertEqual(FollowingDuo.firstName("Kim"), "Kim")
    }

    func testSpokenReading() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let r = GlucoseReading(mgdl: 62, trend: .falling, date: now.addingTimeInterval(-120))
        XCTAssertEqual(SpokenReading.sentence(name: "Sam", reading: r, low: 70, high: 180, unit: .mgdl, now: now),
                       "Sam: 62 milligrams per deciliter, falling, 2 minutes ago. That's low.")
        XCTAssertEqual(SpokenReading.sentence(name: nil, reading: r, low: 60, high: 180, unit: .mgdl, now: now),
                       "62 milligrams per deciliter, falling, 2 minutes ago.")
        XCTAssertTrue(SpokenReading.sentence(name: nil, reading: r, low: 70, high: 180, unit: .mgdl,
                                             now: now.addingTimeInterval(3600)).hasPrefix("No recent reading."))
    }

    func testNightBadges() throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = try XCTUnwrap(TimeZone(identifier: "UTC"))
        let day0 = Date(timeIntervalSince1970: 1_800_000_000 - 8 * 3600) // midnight UTC
        // Nights 23:00–07:00 (8 h, 32 quarter-hours). `values[n]`: night n's reading, nil for no data.
        func slots(_ values: [Double?]) -> [GlucoseReading] {
            values.enumerated().flatMap { n, v -> [GlucoseReading] in
                guard let v else { return [] }
                let start = day0.addingTimeInterval(Double(n) * 86_400 + 23 * 3600)
                return (0..<32).map { GlucoseReading(mgdl: v, trend: .stable, date: start.addingTimeInterval(Double($0) * 900)) }
            }
        }
        func earned(_ values: [Double?]) -> [Badge: Date] {
            let s = slots(values)
            let now = day0.addingTimeInterval(Double(values.count + 1) * 86_400)
            return Badge.earned([], nights: Badge.nights(s, low: 70, high: 180, startHour: 23, endHour: 7, now: now, calendar: cal),
                                calendar: cal)
        }
        let nights = Badge.nights(slots([100, 200]), low: 70, high: 180, startHour: 23, endHour: 7,
                                  now: day0.addingTimeInterval(3 * 86_400), calendar: cal)
        XCTAssertEqual(nights.count, 2)
        XCTAssertEqual(nights.map(\.allInRange), [true, false])
        XCTAssertEqual(nights.first?.start, day0.addingTimeInterval(23 * 3600))

        XCTAssertNil(earned([200, 60])[.calmNight])
        XCTAssertNotNil(earned([200, 100])[.calmNight])
        // Three calm nights in a row; a missing night breaks the run.
        XCTAssertNotNil(earned([100, 120, 110])[.calmNights3])
        XCTAssertNil(earned([100, nil, 120, 110])[.calmNights3])
        XCTAssertNil(earned([100, 200, 120, 110])[.calmNights3])
        // A week of nights without a low: highs are fine.
        XCTAssertNotNil(earned([200, 100, 220, 100, 100, 190, 100])[.lowFreeNights7])
        XCTAssertNil(earned([200, 100, 220, 60, 100, 190, 100])[.lowFreeNights7])
        // A night still going doesn't count; a night with too little data doesn't either.
        let partial = slots([100]).prefix(20)
        XCTAssertTrue(Badge.nights(Array(partial), low: 70, high: 180, startHour: 23, endHour: 7,
                                   now: day0.addingTimeInterval(2 * 86_400), calendar: cal).isEmpty)
        XCTAssertTrue(Badge.nights(slots([100]), low: 70, high: 180, startHour: 23, endHour: 7,
                                   now: day0.addingTimeInterval(86_400 + 5 * 3600), calendar: cal).isEmpty)
        XCTAssertTrue(Badge.calmNight.isNight && !Badge.perfectDay.isNight)
    }

    func testFollowAlertMuted() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let sam = FollowedPerson(id: "sam", name: "Sam", reading: GlucoseReading(mgdl: 60, trend: .falling, date: now), low: 70)
        let kim = FollowedPerson(id: "kim", name: "Kim", reading: GlucoseReading(mgdl: 50, trend: .falling, date: now), low: 70)
        let due = FollowAlert.due([sam, kim], shownId: nil, now: now, sent: [:], snoozed: [:], muted: ["sam"])
        XCTAssertEqual(due.map(\.person.id), ["kim"])
    }

    func testLowTreatmentList() throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = try XCTUnwrap(TimeZone(identifier: "UTC"))
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func treat(_ ago: TimeInterval, _ g: Double?) -> LoggedEvent {
            LoggedEvent(date: now.addingTimeInterval(-ago), kind: .meal, amount: g, text: LowTreatment.eventText)
        }
        func r(_ ago: TimeInterval, _ v: Double) -> GlucoseReading {
            GlucoseReading(mgdl: v, trend: .stable, date: now.addingTimeInterval(-ago))
        }
        let events = [treat(2 * 3600, 15), treat(3600, 20), treat(9 * 86_400, 15)]
        let readings = [r(3600 + 1800, 90),                              // before the curve starts
                        r(3600 + 300, 64), r(3600 - 300, 58), r(3600 - 900, 75), r(3600 - 1200, 95)]
        let list = LowHistory.treatments(events: events, readings: readings, low: 70, now: now, calendar: cal)
        XCTAssertEqual(list.count, 2, "older than 7 days left out")
        XCTAssertEqual(list.first?.date, now.addingTimeInterval(-3600), "newest first")
        XCTAssertEqual(list.first?.grams, 20)
        XCTAssertEqual(list.first?.recovery, 15 * 60)
        XCTAssertEqual(list.first?.lowest, 58)
        XCTAssertEqual(list.first?.curve.count, 4, "15 min before to 90 min after")
        XCTAssertNil(list.last?.recovery, "no low near it")
    }

    func testSleepNights() throws {
        let t = Date(timeIntervalSince1970: 1_800_000_000)
        func iv(_ a: Double, _ b: Double) -> DateInterval { DateInterval(start: t.addingTimeInterval(a * 3600), end: t.addingTimeInterval(b * 3600)) }
        // Samples under an hour apart join; a short nap on its own is dropped.
        let merged = SleepLog.merge([iv(0, 2), iv(2.5, 5), iv(5.2, 7), iv(14, 15)])
        XCTAssertEqual(merged, [iv(0, 7)])
        XCTAssertTrue(SleepLog.merge([iv(0, 1), iv(3, 5)]).isEmpty, "two pieces 2 h apart, each too short")

        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = try XCTUnwrap(TimeZone(identifier: "UTC"))
        let midnight = cal.startOfDay(for: t)
        let at = { (h: Double) in midnight.addingTimeInterval(h * 3600) }
        let sleep = DateInterval(start: at(-0.33), end: at(6.83))   // 23:40–06:50
        let fixed = DateInterval(start: at(-1), end: at(7))
        XCTAssertEqual(NightSummary.lastNight(before: at(9), start: 23, end: 7, calendar: cal, sleeps: [sleep]), sleep)
        XCTAssertEqual(NightSummary.lastNight(before: at(9), start: 23, end: 7, calendar: cal, sleeps: []), fixed)
        // A daytime sleep doesn't stand in for the night; one not over yet doesn't either.
        XCTAssertEqual(NightSummary.lastNight(before: at(20), start: 23, end: 7, calendar: cal,
                                              sleeps: [DateInterval(start: at(12), end: at(16))]), fixed)
        let late = DateInterval(start: at(1), end: at(9.5))
        XCTAssertEqual(NightSummary.lastNight(before: at(8), start: 23, end: 7, calendar: cal, sleeps: [late]), fixed)
        XCTAssertEqual(NightSummary.lastNight(before: at(10), start: 23, end: 7, calendar: cal, sleeps: [late]), late)

        // Night badges judge the sleep: a low after the night hours but while asleep counts.
        let readings = stride(from: -1.0, to: 9.5, by: 0.25).map {
            GlucoseReading(mgdl: $0 >= 8 ? 60 : 110, trend: .stable, date: at($0))
        }
        let byHours = Badge.nights(readings, low: 70, high: 180, startHour: 23, endHour: 7, now: at(12), calendar: cal)
        let bySleep = Badge.nights(readings, low: 70, high: 180, startHour: 23, endHour: 7, now: at(12), calendar: cal,
                                   sleeps: [late])
        XCTAssertEqual(byHours.map(\.anyLow), [false])
        XCTAssertEqual(bySleep.map(\.anyLow), [true])
        XCTAssertEqual(bySleep.first?.start, fixed.start, "keyed by the night, so runs of nights still line up")
    }

    func testSpokenSummaries() throws {
        let t = Date(timeIntervalSince1970: 1_800_000_000)
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = try XCTUnwrap(TimeZone(identifier: "UTC"))
        let midnight = cal.startOfDay(for: t)
        let now = midnight.addingTimeInterval(10 * 3600)
        let day = stride(from: 0.0, to: 10, by: 0.25).map { h -> GlucoseReading in
            GlucoseReading(mgdl: h < 1 ? 60 : h < 3 ? 210 : 120, trend: .stable, date: midnight.addingTimeInterval(h * 3600))
        }
        let text = SpokenSummary.day(day, low: 70, high: 180, unit: .mgdl, now: now, calendar: cal)
        XCTAssertTrue(text.hasPrefix("So far today, you've been in range 70 percent of 10 hours."), text)
        XCTAssertTrue(text.contains("One low, lowest 60"), text)
        XCTAssertTrue(text.contains("Highest 210"), text)
        XCTAssertEqual(SpokenSummary.day(Array(day.prefix(2)), low: 70, high: 180, unit: .mgdl, now: now, calendar: cal),
                       "There aren't enough readings today yet.")

        let night = DateInterval(start: midnight.addingTimeInterval(-3600), end: midnight.addingTimeInterval(7 * 3600))
        let readings = stride(from: -1.0, to: 7, by: 0.25).map {
            GlucoseReading(mgdl: 100 + $0, trend: .stable, date: midnight.addingTimeInterval($0 * 3600))
        }
        let report = NightSummary.report(readings, night: night, low: 70, high: 180)
        let spoken = SpokenSummary.night(report, sleep: true, unit: .mgdl)
        XCTAssertTrue(spoken.hasPrefix("While you slept, you were in range 100 percent of the time. No lows."), spoken)
        XCTAssertTrue(SpokenSummary.night(report, sleep: false, unit: .mgdl).hasPrefix("Last night,"))
        XCTAssertEqual(SpokenSummary.night(nil, sleep: false), "There aren't enough readings from last night.")
    }

    func testTimeZoneLocalClock() throws {
        let ny = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let london = try XCTUnwrap(TimeZone(identifier: "Europe/London"))
        let flight = Date(timeIntervalSince1970: 1_800_000_000)
        let log = [TimeZoneLog.Change(since: .distantPast, zone: ny), TimeZoneLog.Change(since: flight, zone: london)]
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = london
        // Before the flight a reading is placed on New York's clock, after it on London's.
        let before = flight.addingTimeInterval(-86_400)
        var nyCal = cal; nyCal.timeZone = ny
        XCTAssertEqual(cal.localClock(before, log: log).hour, nyCal.component(.hour, from: before))
        XCTAssertEqual(cal.localClock(flight.addingTimeInterval(3600), log: log).hour,
                       cal.component(.hour, from: flight.addingTimeInterval(3600)))
        // No travel: the calendar's own zone.
        XCTAssertNil(TimeZoneLog.zone(at: before, in: [log[0]]))
        XCTAssertEqual(TimeZoneLog.zoneCount(in: DateInterval(start: before, end: flight.addingTimeInterval(3600)), log: log), 2)
        XCTAssertEqual(TimeZoneLog.zoneCount(in: DateInterval(start: flight, end: flight.addingTimeInterval(3600)), log: log), 1)
        XCTAssertEqual(TimeZoneLog.zoneCount(in: DateInterval(start: before, end: flight), log: [log[0]]), 1)
    }

    func testSensorComparison() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let day = 86_400.0
        let prevStart = now.addingTimeInterval(-12 * day), curStart = now.addingTimeInterval(-2 * day)
        let log = [SensorRecord(serial: "A", activated: prevStart, lifetimeDays: 14, lastSeen: curStart),
                   SensorRecord(serial: "B", activated: curStart, lifetimeDays: 14, lastSeen: now)]
        // Last sensor: 120 with one low on its first day; this one reads 150.
        var slots: [GlucoseReading] = []
        for i in 0..<(10 * 96) {
            let d = prevStart.addingTimeInterval(Double(i) * 900)
            slots.append(GlucoseReading(mgdl: i == 10 || i == 11 ? 60 : 120, trend: .stable, date: d))
        }
        for i in 0..<(2 * 96) {
            slots.append(GlucoseReading(mgdl: 150, trend: .stable, date: curStart.addingTimeInterval(Double(i) * 900)))
        }
        let c = SensorComparison.compare(log, slots: slots, low: 70, high: 180, now: now)
        XCTAssertNotNil(c)
        // Same span from each start: two days, not the last sensor's ten.
        XCTAssertEqual(c?.span ?? 0, 2 * day, accuracy: 1)
        XCTAssertEqual(c?.current.mean ?? 0, 150, accuracy: 0.01)
        XCTAssertEqual(c?.previous.mean ?? 0, (120 * 190 + 120) / 192, accuracy: 0.01)
        XCTAssertEqual(c?.previous.lows, 1)
        XCTAssertEqual(c?.current.lows, 0)
        XCTAssertEqual(c?.current.inRange, 1)
        XCTAssertGreaterThanOrEqual(c?.meanDifference ?? 0, SensorComparison.notableMean)
        // Under a day of readings on the new sensor: nothing to compare yet.
        XCTAssertNil(SensorComparison.compare(log, slots: slots, low: 70, high: 180,
                                              now: curStart.addingTimeInterval(0.5 * day)))
        // One sensor only, or the new one expired.
        XCTAssertNil(SensorComparison.compare([log[1]], slots: slots, low: 70, high: 180, now: now))
        XCTAssertNil(SensorComparison.compare(log, slots: slots, low: 70, high: 180, now: now.addingTimeInterval(20 * day)))
    }

    func testMuteAndControls() {
        let d = UserDefaults(suiteName: "MuteTests")!
        d.removePersistentDomain(forName: "MuteTests")
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertNil(AlertMute.until(now: now, defaults: d))
        AlertMute.mute(now: now, defaults: d)
        XCTAssertEqual(AlertMute.until(now: now, defaults: d), now.addingTimeInterval(3600))
        // Ends on its own after an hour.
        XCTAssertNil(AlertMute.until(now: now.addingTimeInterval(3601), defaults: d))
        AlertMute.unmute(defaults: d)
        XCTAssertNil(AlertMute.until(now: now, defaults: d))
        // Lows break through a Focus and the mute; highs wait.
        for a in [GlucoseAlert.urgentLow, .low, .predictedLow, .fallingFast] {
            XCTAssertEqual(a.interruptionLevel, .timeSensitive, a.name)
        }
        for a in [GlucoseAlert.high, .predictedHigh, .risingFast] {
            XCTAssertEqual(a.interruptionLevel, .active, a.name)
        }
        XCTAssertEqual(DeepLink.action(from: DeepLink.treatLow), .treatLow)
        XCTAssertEqual(DeepLink.action(from: DeepLink.logMeal), .logMeal)
        XCTAssertNil(DeepLink.action(from: URL(string: "glucosewatch://treat/high")!))
    }

    func testRangeWeather() {
        // None in range; starts at 0.3 just past the limit, full 30 below / 80 above.
        XCTAssertEqual(RangeWeather.frost(100, low: 70), 0)
        XCTAssertEqual(RangeWeather.heat(150, high: 180), 0)
        XCTAssertEqual(RangeWeather.frost(69, low: 70), 0.3 + 0.7 / 30, accuracy: 1e-9)
        XCTAssertEqual(RangeWeather.frost(40, low: 70), 1)
        XCTAssertEqual(RangeWeather.frost(20, low: 70), 1)
        XCTAssertEqual(RangeWeather.heat(220, high: 180), 0.65, accuracy: 1e-9)
        XCTAssertEqual(RangeWeather.heat(400, high: 180), 1)
    }

    func testA1cEstimate() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func slots(days: Double, _ value: (TimeInterval) -> Double) -> [GlucoseReading] {
            stride(from: 0.0, to: days * 86_400, by: 900).map { age in
                GlucoseReading(mgdl: value(age), trend: .unknown, date: now.addingTimeInterval(-age))
            }
        }
        // Flat 154 mg/dL for 90 days is GMI 7.0%, about 53 mmol/mol.
        let flat = A1cEstimate(slots: slots(days: 90) { _ in 154 }, now: now)!
        XCTAssertEqual(flat.percent, 3.31 + 0.02392 * 154, accuracy: 1e-9)
        XCTAssertEqual(flat.mmolPerMol, 53, accuracy: 0.5)
        XCTAssertEqual(flat.confidence, .good)
        XCTAssertEqual(flat.coverage, 1, accuracy: 0.01)
        XCTAssertEqual(flat.monthChange ?? 99, 0, accuracy: 1e-9)

        // The last month counts more than the first: 120 recent, 200 before.
        let improving = A1cEstimate(slots: slots(days: 90) { $0 < 30 * 86_400 ? 120 : 200 }, now: now)!
        let plainMean = (120.0 + 200 + 200) / 3
        XCTAssertLessThan(improving.mean, plainMean)
        XCTAssertEqual(improving.months.compactMap { $0 }.count, 3)
        XCTAssertEqual(improving.monthChange!, 0.02392 * (120 - 200), accuracy: 1e-6)
        XCTAssertEqual(A1cEstimate.weight(age: 0), 1)
        XCTAssertEqual(A1cEstimate.weight(age: 60 * 86_400), 0.5, accuracy: 1e-9)

        // Short history: early under 14 days, partial until ~60, none under 3.
        XCTAssertEqual(A1cEstimate(slots: slots(days: 7) { _ in 150 }, now: now)?.confidence, .early)
        let month = A1cEstimate(slots: slots(days: 30) { _ in 150 }, now: now)!
        XCTAssertEqual(month.confidence, .partial)
        XCTAssertNil(month.months[0])
        XCTAssertNil(month.monthChange)
        XCTAssertNil(A1cEstimate(slots: slots(days: 2) { _ in 150 }, now: now))
        // Sparse data over 90 days is partial; slots older than 90 days are ignored.
        let sparse = slots(days: 90) { _ in 150 }.enumerated().filter { $0.offset % 2 == 0 }.map(\.element)
        XCTAssertEqual(A1cEstimate(slots: sparse, now: now)?.confidence, .partial)
        let old = slots(days: 100) { $0 > 90 * 86_400 ? 400 : 150 }
        XCTAssertEqual(A1cEstimate(slots: old, now: now)!.mean, 150, accuracy: 1e-9)
    }

    func testA1cPlan() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let day = 86_400.0
        func slots(days: Double, _ value: (TimeInterval) -> Double) -> [GlucoseReading] {
            stride(from: 0.0, to: days * day, by: 900).map { age in
                GlucoseReading(mgdl: value(age), trend: .unknown, date: now.addingTimeInterval(-age))
            }
        }
        let flat = slots(days: 90) { _ in 154 }
        let gmi154 = A1cEstimate.gmi(154)

        // Calibration: lab 0.4 above GMI, clamped at 1.5, none without 14 days before it.
        XCTAssertEqual(A1cPlan.offset(lab: gmi154 + 0.4, date: now, slots: flat)!, 0.4, accuracy: 1e-9)
        XCTAssertEqual(A1cPlan.offset(lab: gmi154 + 3, date: now, slots: flat), 1.5)
        XCTAssertNil(A1cPlan.offset(lab: 7, date: now, slots: slots(days: 5) { _ in 154 }))
        // The newest lab with an offset, within a year.
        let labs = [A1cLab(percent: 7, date: now.addingTimeInterval(-200 * day), offset: 0.2),
                    A1cLab(percent: 7, date: now.addingTimeInterval(-20 * day), offset: -0.3),
                    A1cLab(percent: 7, date: now.addingTimeInterval(-5 * day), offset: nil)]
        XCTAssertEqual(A1cPlan.currentOffset(labs, now: now)?.offset, -0.3)
        XCTAssertNil(A1cPlan.currentOffset([labs[0]], now: now.addingTimeInterval(200 * day)))

        // Forecast: steady glucose forecasts the same; a better month pulls it down.
        let lab = now.addingTimeInterval(30 * day)
        XCTAssertEqual(A1cPlan.forecast(flat, now: now, until: lab, mean: 154)!, gmi154, accuracy: 1e-9)
        let better = A1cPlan.forecast(flat, now: now, until: lab, mean: 120)!
        XCTAssertLessThan(better, gmi154)
        XCTAssertGreaterThan(better, A1cEstimate.gmi(120))
        XCTAssertNil(A1cPlan.forecast(flat, now: now, until: now.addingTimeInterval(-day), mean: 154))
        XCTAssertNil(A1cPlan.forecast(flat, now: now, until: now.addingTimeInterval(100 * day), mean: 154))

        // Needed average: without a lab date it's the goal's GMI mean; with one,
        // keeping it makes the forecast land exactly on the goal.
        XCTAssertEqual(A1cPlan.neededMean(goal: gmi154, offset: 0, slots: flat, now: now, by: nil), 154, accuracy: 1e-6)
        XCTAssertEqual(A1cPlan.neededMean(goal: gmi154 + 0.3, offset: 0.3, slots: flat, now: now, by: nil), 154, accuracy: 1e-6)
        let needed = A1cPlan.neededMean(goal: 6.5, offset: 0, slots: flat, now: now, by: lab)
        XCTAssertLessThan(needed, (6.5 - 3.31) / 0.02392)
        XCTAssertEqual(A1cPlan.forecast(flat, now: now, until: lab, mean: needed)!, 6.5, accuracy: 1e-6)

        // Summary: adjusted by the lab, on track when the last 2 weeks are under the needed average.
        let summary = A1cSummary(slots: flat, now: now, labs: [labs[1]], nextLab: lab, goal: 7.5)!
        XCTAssertEqual(summary.percent, gmi154 - 0.3, accuracy: 1e-9)
        XCTAssertEqual(summary.forecast!, gmi154 - 0.3, accuracy: 1e-9)
        XCTAssertEqual(summary.recentMean!, 154, accuracy: 1e-9)
        XCTAssertEqual(summary.onTrack, true)
        XCTAssertEqual(A1cSummary(slots: flat, now: now, labs: [], nextLab: nil, goal: 6)?.onTrack, false)
        XCTAssertNil(A1cSummary(slots: flat, now: now, labs: [], nextLab: now.addingTimeInterval(-day), goal: nil)?.nextLab)
        // The weekly notification shows it in place of the week's GMI.
        let week = PeriodReport(days: 7, end: now, readings: flat, low: 70, high: 180, events: [])!
        XCTAssertTrue(WeeklyReport.text(week, previous: nil, unit: .mgdl, a1c: 6.84).body.contains("A1c ~6.8%"))
        XCTAssertTrue(WeeklyReport.text(week, previous: nil, unit: .mgdl).body.contains("GMI 7.0%"))
    }

    func testDailyLog() {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("daily-\(UUID()).json")
        let saved = DailyLog.url
        DailyLog.url = tmp
        defer { DailyLog.url = saved; try? FileManager.default.removeItem(at: tmp) }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let day = 86_400.0
        let slots = stride(from: 0.0, to: 120 * day, by: 900).map {
            GlucoseReading(mgdl: 154, trend: .unknown, date: now.addingTimeInterval(-$0))
        }
        // First use takes everything; later updates rewrite only the days touched.
        DailyLog.update(with: slots, from: now, now: now, calendar: calendar)
        let days = DailyLog.load()
        XCTAssertEqual(days.count, 121)
        XCTAssertEqual(days.last!.mean, 154)
        let today = calendar.startOfDay(for: now)
        DailyLog.update(with: [GlucoseReading(mgdl: 200, trend: .unknown, date: now)], from: now, now: now, calendar: calendar)
        XCTAssertEqual(DailyLog.load().last!, DailyLog.Day(start: today, mean: 200, slots: 1))
        XCTAssertEqual(DailyLog.load().count, 121)
        // Weekly trail: weeks with 14+ days behind them, offset applied.
        let trail = DailyLog.trail(days, now: now, weeks: 20, offset: -0.2)
        XCTAssertEqual(trail.count, 16)
        XCTAssertEqual(trail.last!.percent, A1cEstimate.gmi(154) - 0.2, accuracy: 0.01)
        // Days older than 400 are dropped.
        DailyLog.update(with: [], from: now, now: now.addingTimeInterval(400 * day), calendar: calendar)
        XCTAssertLessThan(DailyLog.load().count, 121)
    }

    func testA1cDriversAndRangeForGoal() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let day = 86_400.0
        // Nights 210 → 150 over the last month; the rest flat at 140.
        let slots = stride(from: 0.0, to: 60 * day, by: 900).map { age -> GlucoseReading in
            let date = now.addingTimeInterval(-age)
            let night = calendar.component(.hour, from: date) < 6
            return GlucoseReading(mgdl: night ? (age < 30 * day ? 150 : 210) : 140, trend: .unknown, date: date)
        }
        let d = A1cDrivers(slots: slots, now: now, low: 70, high: 180, calendar: calendar)!
        XCTAssertEqual(d.main?.name, "Night")
        XCTAssertEqual(d.main!.effect, 0.02392 * -60 / 4, accuracy: 1e-6)
        XCTAssertEqual(d.change, d.main!.effect, accuracy: 1e-6)
        XCTAssertEqual(d.headline(unit: .mgdl), "Mostly nights: 60 mg/dL lower on average.")
        XCTAssertEqual(d.previousAbove, 0.25, accuracy: 0.01)
        XCTAssertEqual(d.above, 0, accuracy: 1e-9)
        // Under 7 days of a part in either month: nothing.
        XCTAssertNil(A1cDrivers(slots: slots.filter { $0.date > now.addingTimeInterval(-35 * day) },
                                now: now, low: 70, high: 180, calendar: calendar))

        // 2 weeks: 20 h a day at 120, 4 h at 260 (mean ~143). Goal mean 131:
        // bring the highest down to 180 until the average gets there.
        let mixed = stride(from: 0.0, to: 14 * day, by: 900).map { age -> GlucoseReading in
            let date = now.addingTimeInterval(-age)
            return GlucoseReading(mgdl: calendar.component(.hour, from: date) < 4 ? 260 : 120, trend: .unknown, date: date)
        }
        let r = RangeForGoal(slots: mixed, now: now, neededMean: 131, low: 70, high: 180)!
        XCTAssertEqual(r.hoursNow, 20, accuracy: 0.01)
        XCTAssertTrue(r.reachable)
        // Excess (143.3 − 131) × 24 h ÷ 80 per high hour ≈ 3.7 h.
        XCTAssertEqual(r.extraHours, (143.333 - 131) * 24 / 80, accuracy: 0.1)
        XCTAssertEqual(r.hoursNeeded, 23.7, accuracy: 0.1)
        XCTAssertEqual(RangeForGoal(slots: mixed, now: now, neededMean: 150, low: 70, high: 180)!.extraHours, 0)
        XCTAssertFalse(RangeForGoal(slots: mixed, now: now, neededMean: 110, low: 70, high: 180)!.reachable)
        let partial = RangeForGoal(slots: mixed, now: now, neededMean: 140, low: 70, high: 180)!
        XCTAssertEqual(partial.extraHours, (143.333 - 140) * 24 / 80, accuracy: 0.1)
    }

    func testA1cReminder() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let now = cal.date(from: DateComponents(year: 2026, month: 3, day: 1, hour: 12))!
        let lab = cal.date(from: DateComponents(year: 2026, month: 3, day: 20, hour: 9))!
        XCTAssertTrue(A1cReminder.reminders(nextLab: nil, labs: [], now: now, calendar: cal).isEmpty)

        let both = A1cReminder.reminders(nextLab: lab, labs: [], now: now, calendar: cal)
        XCTAssertEqual(both.map(\.id), A1cReminder.ids)
        XCTAssertEqual(both[0].date, cal.date(from: DateComponents(year: 2026, month: 3, day: 22, hour: 18)))
        XCTAssertEqual(both[1].date, cal.date(from: DateComponents(year: 2026, month: 3, day: 29, hour: 18)))
        XCTAssertEqual(both[0].title, "Got your A1c result?")

        // An old lab doesn't count; one from around the date (even a few days early) does.
        let old = A1cLab(percent: 7, date: lab.addingTimeInterval(-90 * 86_400), offset: nil)
        XCTAssertEqual(A1cReminder.reminders(nextLab: lab, labs: [old], now: now, calendar: cal).count, 2)
        let early = A1cLab(percent: 7, date: lab.addingTimeInterval(-3 * 86_400), offset: nil)
        XCTAssertTrue(A1cReminder.reminders(nextLab: lab, labs: [old, early], now: now, calendar: cal).isEmpty)
        let later = A1cLab(percent: 7, date: lab.addingTimeInterval(2 * 86_400), offset: nil)
        XCTAssertTrue(A1cReminder.reminders(nextLab: lab, labs: [later], now: now, calendar: cal).isEmpty)

        // Past the first reminder, only the second is left.
        let after = cal.date(from: DateComponents(year: 2026, month: 3, day: 25))!
        XCTAssertEqual(A1cReminder.reminders(nextLab: lab, labs: [], now: after, calendar: cal).map(\.id), ["a1c-lab-2"])

        XCTAssertEqual(DeepLink.action(from: DeepLink.addA1cLab), .addA1cLab)
        XCTAssertNil(DeepLink.page(from: DeepLink.addA1cLab))
    }

    func testA1cLabWeek() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        func day(_ d: Int, _ h: Int = 12) -> Date { cal.date(from: DateComponents(year: 2026, month: 3, day: d, hour: h))! }
        let lab = day(20, 9)
        XCTAssertEqual(A1cLabWeek.stage(nextLab: nil, labs: [], now: day(19), calendar: cal), .none)
        XCTAssertEqual(A1cLabWeek.stage(nextLab: lab, labs: [], now: day(12), calendar: cal), .none)
        XCTAssertEqual(A1cLabWeek.stage(nextLab: lab, labs: [], now: day(13), calendar: cal), .soon(days: 7))
        XCTAssertEqual(A1cLabWeek.stage(nextLab: lab, labs: [], now: day(19, 23), calendar: cal), .soon(days: 1))
        XCTAssertEqual(A1cLabWeek.stage(nextLab: lab, labs: [], now: day(20, 20), calendar: cal), .today)
        XCTAssertEqual(A1cLabWeek.stage(nextLab: lab, labs: [], now: day(21), calendar: cal), .addResult(lab: lab))
        XCTAssertEqual(A1cLabWeek.stage(nextLab: lab, labs: [], now: day(31), calendar: cal), .none)
        // Result in: nothing left to show, before or after.
        let result = A1cLab(percent: 6.6, date: day(20, 10), offset: nil)
        XCTAssertEqual(A1cLabWeek.stage(nextLab: lab, labs: [result], now: day(22), calendar: cal), .none)
        XCTAssertTrue(A1cLabWeek.windows(nextLab: lab, labs: [result], now: day(15), calendar: cal).isEmpty)

        XCTAssertEqual(A1cLabWeek.score(.today), 70)
        XCTAssertGreaterThan(A1cLabWeek.score(.soon(days: 2)), A1cLabWeek.score(.soon(days: 5)))
        XCTAssertEqual(A1cLabWeek.score(.none), 0)

        // Each midnight from the week before to the end of the after-days.
        let changes = A1cLabWeek.changes(nextLab: lab, now: day(1), calendar: cal)
        XCTAssertEqual(changes.first, day(13, 0))
        XCTAssertEqual(changes.last, day(31, 0))
        XCTAssertEqual(changes.count, 19)
        XCTAssertTrue(A1cLabWeek.changes(nextLab: nil, now: day(1), calendar: cal).isEmpty)

        let windows = A1cLabWeek.windows(nextLab: lab, labs: [], now: day(15), calendar: cal)
        XCTAssertEqual(windows.count, 2)
        XCTAssertEqual(windows[0].lowerBound, day(15))
        XCTAssertEqual(windows[0].upperBound, day(21, 0))
        XCTAssertEqual(windows[1].upperBound, day(31, 0))
        XCTAssertEqual(A1cLabWeek.windows(nextLab: lab, labs: [], now: day(25), calendar: cal).count, 1)
    }

    func testFingersticks() {
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        let readings = (0..<6).map { GlucoseReading(mgdl: 100 + Double($0) * 5, trend: .unknown, date: t0.addingTimeInterval(Double($0) * 300)) }
        // Halfway between 110 (10 min) and 115 (15 min).
        XCTAssertEqual(Fingersticks.sensorValue(at: t0.addingTimeInterval(750), readings: readings)!, 112.5, accuracy: 0.01)
        XCTAssertEqual(Fingersticks.sensorValue(at: t0.addingTimeInterval(1500 + 300), readings: readings), 125)
        XCTAssertNil(Fingersticks.sensorValue(at: t0.addingTimeInterval(1500 + 900), readings: readings))
        XCTAssertEqual(Fingersticks.rate(at: t0.addingTimeInterval(1500), readings: readings)!, 1, accuracy: 0.01)

        let check = Fingersticks.make(meter: 100, date: t0.addingTimeInterval(1500), readings: readings)
        XCTAssertEqual(check.difference, 25)
        XCTAssertEqual(check.agrees, false)
        XCTAssertTrue(check.steady)
        XCTAssertEqual(Fingerstick(date: t0, meter: 90, sensor: 104, rate: 0).agrees, true)
        XCTAssertEqual(Fingerstick(date: t0, meter: 200, sensor: 232, rate: 0).agrees, false)

        // Two steady checks reading high; a fast-moving one is left out.
        let checks = [Fingerstick(date: t0, meter: 120, sensor: 136, rate: 0.2),
                      Fingerstick(date: t0.addingTimeInterval(3600), meter: 100, sensor: 112, rate: -0.5),
                      Fingerstick(date: t0.addingTimeInterval(7200), meter: 180, sensor: 140, rate: 3)]
        let accuracy = SensorAccuracy(checks)!
        XCTAssertEqual(accuracy.used, 2)
        XCTAssertEqual(accuracy.bias, 14)
        XCTAssertEqual(accuracy.leaning, 1)
        XCTAssertEqual(accuracy.agreement, 1)
        XCTAssertEqual(accuracy.verdict(unit: .mgdl), "Reads about 14 mg/dL high against your meter.")
        XCTAssertEqual(SensorAccuracy([checks[0]])!.verdict(unit: .mgdl), "One check: 16 mg/dL high.")
        XCTAssertNil(SensorAccuracy([checks[2]]))

        // Checks go to the sensor that was on; a sensor ends where the next starts.
        let log = [SensorRecord(serial: "A", activated: t0.addingTimeInterval(-86_400), lifetimeDays: 15, lastSeen: t0),
                   SensorRecord(serial: "B", activated: t0.addingTimeInterval(5000), lifetimeDays: 15, lastSeen: t0)]
        // B's only check was taken while moving fast, so B has nothing to show yet.
        XCTAssertEqual(Fingersticks.bySensor(checks, log: log).map(\.sensor.serial), ["A"])
        let later = Fingerstick(date: t0.addingTimeInterval(9000), meter: 150, sensor: 138, rate: 0)
        let groups = Fingersticks.bySensor(checks + [later], log: log)
        XCTAssertEqual(groups.map(\.sensor.serial), ["A", "B"])
        XCTAssertEqual(groups[0].accuracy.used, 2)
        XCTAssertEqual(groups[1].accuracy.checks.count, 2)
        XCTAssertEqual(groups[1].accuracy.bias, -12)

        let defaults = UserDefaults(suiteName: "fingerstick-test")!
        defaults.removePersistentDomain(forName: "fingerstick-test")
        Fingersticks.save(checks, now: t0, defaults: defaults)
        XCTAssertEqual(Fingersticks.load(defaults).count, 3)
        Fingersticks.remove(checks[1], defaults: defaults)
        XCTAssertEqual(Fingersticks.load(defaults).map(\.meter), [120, 180])
    }

    func testDriveCheck() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func series(_ start: Double, slope: Double) -> (GlucoseReading, [GlucoseReading]) {
            let all = (0...6).map { k -> GlucoseReading in
                let t = Double(k - 6) * 5
                return GlucoseReading(mgdl: start + slope * t, trend: .stable, date: now.addingTimeInterval(t * 60))
            }
            return (all.last!, Array(all.dropLast()))
        }
        var (current, recent) = series(130, slope: 0)
        var c = DriveCheck.check(current: current, recent: recent, unit: .mgdl, now: now)
        XCTAssertEqual(c.verdict, .ok)
        XCTAssertEqual(c.detail, "130 and steady. On long drives, check again every 2 hours.")

        (current, recent) = series(85, slope: 0)
        XCTAssertEqual(DriveCheck.check(current: current, recent: recent, unit: .mgdl, now: now).verdict, .wait)

        (current, recent) = series(130, slope: -1.5)
        c = DriveCheck.check(current: current, recent: recent, unit: .mgdl, now: now)
        XCTAssertEqual(c.verdict, .checkFirst)
        XCTAssertEqual(c.in30!, 85, accuracy: 0.5)

        XCTAssertEqual(DriveCheck.check(current: current, recent: recent, unit: .mgdl,
                                        now: now.addingTimeInterval(20 * 60)).verdict, .noData)
        XCTAssertEqual(DriveCheck.check(current: nil, recent: [], unit: .mgdl, now: now).verdict, .noData)

        // A gentle fall is fine, unless exercise makes it likely to keep going.
        (current, recent) = series(120, slope: -0.5)
        c = DriveCheck.check(current: current, recent: recent, unit: .mgdl, now: now)
        XCTAssertEqual(c.verdict, .ok)
        XCTAssertTrue(c.detail.hasPrefix("120 and drifting down"))
        c = DriveCheck.check(current: current, recent: recent, risk: LowRisk(exercise: true, insulin: nil), unit: .mgdl, now: now)
        XCTAssertEqual(c.verdict, .checkFirst)
        XCTAssertTrue(c.detail.contains("after exercise"))

        // A slow rise says so, so the text matches the forecast.
        (current, recent) = series(101, slope: 0.6)
        XCTAssertTrue(DriveCheck.check(current: current, recent: recent, unit: .mgdl, now: now)
            .detail.hasPrefix("101 and rising slowly"))
    }

    func testAlertLogAndReview() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let now = cal.date(from: DateComponents(year: 2026, month: 3, day: 8, hour: 23, minute: 30))!
        let defaults = UserDefaults(suiteName: "alertlog-test")!
        defaults.removePersistentDomain(forName: "alertlog-test")

        // Snooze and treatment mark the right alert.
        AlertLog.record(.high, mgdl: 190, limit: 180, now: now.addingTimeInterval(-600), defaults: defaults)
        AlertLog.record(.predictedLow, mgdl: 95, limit: 70, now: now.addingTimeInterval(-300), defaults: defaults)
        AlertLog.respond(.snoozed, to: .high, now: now, defaults: defaults)
        AlertLog.respond(.treated, to: nil, now: now, defaults: defaults)
        XCTAssertEqual(AlertLog.load(defaults).map(\.response), [.snoozed, .treated])
        // Old ones drop off.
        AlertLog.record(.low, mgdl: 60, limit: 70, now: now.addingTimeInterval(40 * 86_400), defaults: defaults)
        XCTAssertEqual(AlertLog.load(defaults).count, 1)

        // A week of evening highs, mostly snoozed, and Low soon alerts that mostly didn't happen.
        var records: [AlertRecord] = []
        for day in 0..<7 {
            let evening = cal.date(byAdding: .day, value: -day, to: cal.date(bySettingHour: 21, minute: 0, second: 0, of: now)!)!
            records.append(AlertRecord(date: evening, alert: "high", mgdl: day < 4 ? 190 : 230, limit: 180,
                                       response: day == 0 ? nil : .snoozed))
            records.append(AlertRecord(date: evening.addingTimeInterval(3600), alert: "high", mgdl: 188, limit: 180, response: .snoozed))
            if day % 2 == 0 {
                records.append(AlertRecord(date: evening.addingTimeInterval(-6 * 3600), alert: "predictedLow", mgdl: 90, limit: 70))
            }
        }
        // Only the newest Low soon went on to a low.
        let lowSoon = records.filter { $0.alert == "predictedLow" }.max { $0.date < $1.date }!
        let readings = [GlucoseReading(mgdl: 66, trend: .falling, date: lowSoon.date.addingTimeInterval(20 * 60))]

        let review = AlertReview(records: records, readings: readings, high: 180, unit: .mgdl,
                                 quietHours: false, now: now, calendar: cal)!
        XCTAssertEqual(review.total, 18)
        XCTAssertEqual(review.counts.first?.alert, .high)
        XCTAssertEqual(review.counts.first?.sent, 14)
        XCTAssertEqual(review.counts.first?.snoozed, 13)
        XCTAssertEqual(review.predictedLows, 4)
        XCTAssertEqual(review.predictedLowsReached, 1)
        XCTAssertEqual(review.busiest?.start, 21)
        XCTAssertEqual(review.suggestions.count, 3)
        XCTAssertEqual(review.suggestions[0], "You snoozed 13 of 14 high alerts. A high limit of 200 would have skipped about 11 of them.")
        XCTAssertTrue(review.suggestions[1].hasPrefix("3 of 4 Low soon alerts didn't reach low."))
        XCTAssertTrue(review.suggestions[2].hasPrefix("All of the non-low alerts came between 21:00 and 0:00."))
        XCTAssertEqual(GlucoseAlert.predictedLow.listName, "Low soon")
        // Seven days ending today, adding up to the total; highs all in the 21:00 block.
        XCTAssertEqual(review.daily.count, 7)
        XCTAssertEqual(review.daily.reduce(0) { $0 + $1.lows + $1.others }, review.total)
        XCTAssertEqual(review.blocks.count, 8)
        XCTAssertEqual(review.blocks.reduce(0, +), review.total)
        XCTAssertEqual(review.blocks[7], 14)
        // When every high was under the raised limit, it says so.
        let allLow = records.map { AlertRecord(date: $0.date, alert: $0.alert, mgdl: $0.alert == "high" ? 190 : $0.mgdl,
                                               limit: $0.limit, response: $0.response) }
        XCTAssertTrue(AlertReview(records: allLow, readings: readings, high: 180, unit: .mgdl, quietHours: false,
                                  now: now, calendar: cal)!.suggestions[0].hasSuffix("would have skipped all of them."))
        XCTAssertEqual(review.text.title, "Alerts this week: 18")
        // With quiet hours on, no quiet-hours tip.
        XCTAssertEqual(AlertReview(records: records, readings: readings, high: 180, unit: .mgdl,
                                   quietHours: true, now: now, calendar: cal)!.suggestions.count, 2)
        XCTAssertNil(AlertReview(records: [], readings: [], high: 180, unit: .mgdl, quietHours: false, now: now))
    }

    func testAwaySummary() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let lastSeen = now.addingTimeInterval(-6 * 3600)
        // Every 5 min for 6 h: 120, with a dip to 60 two hours in and a peak of 230 later.
        let readings = stride(from: 0.0, to: 6 * 3600, by: 300).map { t -> GlucoseReading in
            let v: Double = (7200...7800).contains(t) ? 60 : (14_400...15_000).contains(t) ? 230 : 120
            return GlucoseReading(mgdl: v, trend: .stable, date: lastSeen.addingTimeInterval(t + 60))
        }
        let treated = LoggedEvent(date: lastSeen.addingTimeInterval(7300), kind: .meal, amount: 15, text: LowTreatment.eventText)
        let s = AwaySummary(readings: readings, events: [treated], lastSeen: lastSeen, now: now, low: 70, high: 180)!
        XCTAssertEqual(s.hours, 6, accuracy: 0.01)
        XCTAssertEqual(s.lows, 1)
        XCTAssertEqual(s.lowest?.mgdl, 60)
        XCTAssertEqual(s.highest?.mgdl, 230)
        XCTAssertEqual(s.treated, 1)
        XCTAssertEqual(s.headline, "1 low")
        XCTAssertEqual(s.inRange, 66.0 / 72, accuracy: 0.001)

        XCTAssertNil(AwaySummary(readings: readings, events: [], lastSeen: now.addingTimeInterval(-2 * 3600), now: now, low: 70, high: 180))
        XCTAssertNil(AwaySummary(readings: readings, events: [], lastSeen: nil, now: now, low: 70, high: 180))
        XCTAssertNil(AwaySummary(readings: [], events: [], lastSeen: lastSeen, now: now, low: 70, high: 180))
        let steady = readings.map { GlucoseReading(mgdl: 120, trend: .stable, date: $0.date) }
        XCTAssertEqual(AwaySummary(readings: steady, events: [], lastSeen: lastSeen, now: now, low: 70, high: 180)!.headline, "All steady")

        XCTAssertEqual(DeepLink.action(from: DeepLink.driveCheck), .driveCheck)
    }

    func testTreatmentFollowThrough() {
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        func t(_ h: Double, grams: Double, back: Double?, peak: Double?) -> LowHistory.Treatment {
            LowHistory.Treatment(id: UUID(), date: t0 + h * 3600, grams: grams, recovery: back.map { $0 * 60 },
                                 lowest: 60, curve: [], peak: peak)
        }
        XCTAssertNil(LowHistory.followThrough([t(0, grams: 15, back: 15, peak: 150)], high: 180), "one is too few")
        let list = [t(0, grams: 15, back: 15, peak: 230), t(10, grams: 15, back: 20, peak: 150),
                    t(20, grams: 20, back: 18, peak: 250), t(30, grams: 15, back: nil, peak: nil)]
        let f = LowHistory.followThrough(list, high: 180)!
        XCTAssertEqual(f.count, 4)
        XCTAssertEqual(f.typicalGrams, 15)
        XCTAssertEqual(f.typicalRecovery, 18 * 60)
        XCTAssertEqual(f.withPeak, 3)
        XCTAssertEqual(f.rebounds, 2)
        XCTAssertEqual(f.typicalReboundPeak, 240)
        XCTAssertEqual(f.text(high: 180, unit: .mgdl),
                       "15 g usually brings you back in about 18 min. 2 of 3 went above 180 within 3 h after, typically to 240.")
        let calm = LowHistory.followThrough([t(0, grams: 15, back: 12, peak: 140), t(5, grams: 15, back: 14, peak: 150)],
                                            high: 180)!
        XCTAssertEqual(calm.text(high: 180, unit: .mgdl),
                       "15 g usually brings you back in about 13 min. None went above 180 afterwards.")

        // Peak comes from the 3 h after treating.
        let now = t0 + 6 * 3600
        let readings = stride(from: -30.0, through: 240, by: 5).map { m -> GlucoseReading in
            let v = m < 10 ? 62 : m < 120 ? 62 + (m - 10) * 1.5 : 200 - (m - 120) * 0.5
            return GlucoseReading(mgdl: v, trend: .stable, date: t0 + m * 60)
        }
        let event = LoggedEvent(date: t0, kind: .meal, amount: 15, text: LowTreatment.eventText)
        let treated = LowHistory.treatments(events: [event], readings: readings, low: 70, now: now,
                                            calendar: Calendar(identifier: .gregorian))
        XCTAssertEqual(treated.first?.peak ?? 0, 219.5, accuracy: 0.01)
    }

    func testDawnRise() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let today = cal.startOfDay(for: Date(timeIntervalSince1970: 1_800_000_000))
        let now = today + 12 * 3600
        func nights(_ count: Int, rise: Double) -> [GlucoseReading] {
            (0..<count).flatMap { k -> [GlucoseReading] in
                let day = today - Double(k) * 86_400
                return stride(from: 0.0, through: 9 * 60, by: 5).map { m in
                    let v = m < 240 ? 100 : m < 450 ? 100 + rise * (m - 240) / 210 : 100 + rise
                    return GlucoseReading(mgdl: v, trend: .stable, date: day + m * 60)
                }
            }
        }
        let rising = DawnRise.analyze(readings: nights(7, rise: 50), low: 70, events: [], now: now, calendar: cal)!
        XCTAssertTrue(rising.found)
        XCTAssertEqual(rising.nights.count, 7)
        XCTAssertEqual(rising.rising.count, 7)
        XCTAssertEqual(rising.typicalRise ?? 0, 47.6, accuracy: 0.5)
        XCTAssertEqual(rising.curve.count, 24)
        XCTAssertTrue(rising.text(unit: .mgdl, calendar: cal).hasPrefix("Mornings rise about +48 mg/dL from"))
        XCTAssertTrue(rising.text(unit: .mgdl, calendar: cal).contains("on 7 of 7 nights"))

        let flat = DawnRise.analyze(readings: nights(7, rise: 10), low: 70, events: [], now: now, calendar: cal)!
        XCTAssertFalse(flat.found)
        XCTAssertEqual(flat.text(unit: .mgdl), "No steady early-morning rise: 0 of 7 nights rose 30+ mg/dL by 07:00–08:00.")

        // Breakfast logged at 06:00 rules each night out; too few nights left.
        let meals = (0..<7).map { LoggedEvent(date: today - Double($0) * 86_400 + 6 * 3600, kind: .meal, amount: 40) }
        XCTAssertNil(DawnRise.analyze(readings: nights(7, rise: 50), low: 70, events: meals, now: now, calendar: cal))
        XCTAssertNil(DawnRise.analyze(readings: nights(4, rise: 50), low: 70, events: [], now: now, calendar: cal),
                     "four nights are too few")
        // A low in the night makes the rise a rebound, not a dawn rise.
        var low = nights(7, rise: 50)
        low.append(GlucoseReading(mgdl: 60, trend: .stable, date: today + 3 * 3600 + 60))
        XCTAssertEqual(DawnRise.analyze(readings: low, low: 70, events: [], now: now, calendar: cal)?.nights.count, 6)
        // Shows up among the patterns.
        let kinds = Patterns.find(readings: nights(8, rise: 50), events: [], low: 70, high: 180,
                                  now: now, calendar: cal).map(\.kind)
        XCTAssertTrue(kinds.contains(.dawn))
    }

    func testSteadinessDaily() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let today = cal.startOfDay(for: Date(timeIntervalSince1970: 1_800_000_000))
        let now = today + 23 * 3600
        func day(_ k: Int, _ value: (Int) -> Double, hours: Int = 12) -> [GlucoseReading] {
            (0..<(hours * 4)).map { i in
                GlucoseReading(mgdl: value(i), trend: .stable, date: today - Double(k) * 86_400 + Double(i) * 900 + 3600)
            }
        }
        let readings = day(2) { _ in 120 } + day(1) { $0 % 2 == 0 ? 80 : 160 } + day(0) { _ in 120 }
            + day(3, { $0 % 2 == 0 ? 80 : 160 }, hours: 4)
        let days = Steadiness.daily(readings, now: now, calendar: cal)
        XCTAssertEqual(days.count, 3, "a day with 4 h is skipped")
        XCTAssertEqual(days.map(\.date), [today - 2 * 86_400, today - 86_400, today])
        XCTAssertEqual(days[0].cv, 0, accuracy: 0.01)
        XCTAssertEqual(days[1].cv, 33.68, accuracy: 0.1)
        XCTAssertNotNil(Steadiness.overall(readings, now: now, calendar: cal))
    }

    func testFocusHold() {
        let defaults = UserDefaults(suiteName: "test.focusHold")!
        defaults.removePersistentDomain(forName: "test.focusHold")
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertFalse(FocusHold.isOn(now: t0, defaults: defaults))
        FocusHold.set(true, now: t0, defaults: defaults)
        XCTAssertTrue(FocusHold.isOn(now: t0 + 3600, defaults: defaults))
        FocusHold.set(true, now: t0 + 3600, defaults: defaults)
        XCTAssertFalse(FocusHold.isOn(now: t0 + FocusHold.maxLength + 1, defaults: defaults), "keeps its start; lapses")
        FocusHold.set(false, defaults: defaults)
        XCTAssertFalse(FocusHold.isOn(now: t0 + 60, defaults: defaults))
        XCTAssertEqual(DeepLink.action(from: DeepLink.signal), .signal)
    }

    func testGoalLadder() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let today = cal.startOfDay(for: Date(timeIntervalSince1970: 1_800_000_000)) + 12 * 3600
        func days(_ percents: [Int]) -> [String: DayResult] {
            var out: [String: DayResult] = [:]
            for (k, p) in percents.enumerated() {
                let key = RangeGoal.key(today - Double(k + 1) * 86_400, calendar: cal)
                out[key] = DayResult(day: key, percent: p, slots: 96)
            }
            return out
        }
        // 13 of 14 days met 70%, typically ~80%: raise to 75.
        let strong = days([82, 78, 80, 85, 76, 81, 79, 83, 77, 80, 84, 66, 80, 81])
        let up = GoalLadder.suggestion(days: strong, goal: 70, today: today, calendar: cal)!
        XCTAssertEqual(up.direction, .raise)
        XCTAssertEqual(up.to, 75)
        XCTAssertEqual(up.met, 13)
        XCTAssertEqual(up.typical, 80)
        XCTAssertEqual(up.streakAtNew, 11, "today has no data; 11 days at 75%+ back to the 66")
        XCTAssertEqual(up.text, "You met 70% on 13 of the last 14 days, typically 80%. At 75% your streak would be 11 days.")
        // Waved off or just changed: quiet for two weeks.
        XCTAssertNil(GoalLadder.suggestion(days: strong, goal: 70, today: today, dismissedAt: today - 86_400, calendar: cal))
        XCTAssertNil(GoalLadder.suggestion(days: strong, goal: 70, today: today, changedAt: today - 13 * 86_400, calendar: cal))
        XCTAssertNotNil(GoalLadder.suggestion(days: strong, goal: 70, today: today, changedAt: today - 15 * 86_400, calendar: cal))
        XCTAssertNil(GoalLadder.suggestion(days: days(Array(repeating: 97, count: 14)), goal: 90, today: today, calendar: cal),
                     "already at the top")
        XCTAssertEqual(GoalLadder.suggestion(days: strong, goal: 90, today: today, calendar: cal)?.to, 85,
                       "90% met on no days: ease")
        // Met every day, but only just: no raise.
        XCTAssertNil(GoalLadder.suggestion(days: days(Array(repeating: 72, count: 14)), goal: 70, today: today, calendar: cal))
        // Rough stretch: ease.
        let rough = days([55, 62, 71, 58, 60, 49, 63, 66, 72, 59, 61, 57, 64])
        let down = GoalLadder.suggestion(days: rough, goal: 70, today: today, calendar: cal)!
        XCTAssertEqual(down.direction, .ease)
        XCTAssertEqual(down.to, 65)
        XCTAssertEqual(down.met, 2)
        XCTAssertNil(GoalLadder.suggestion(days: days(Array(repeating: 30, count: 14)), goal: 50, today: today, calendar: cal),
                     "already at the bottom")
        XCTAssertNil(GoalLadder.suggestion(days: days([80, 80, 80, 80, 80, 80, 80, 80, 80]), goal: 70, today: today,
                                           calendar: cal), "nine days are too few")
    }

    func testSpeedDial() {
        XCTAssertEqual(SpeedDial.Zone(-2.5), .fallingFast)
        XCTAssertEqual(SpeedDial.Zone(-1.5), .falling)
        XCTAssertEqual(SpeedDial.Zone(0.4), .steady)
        XCTAssertEqual(SpeedDial.Zone(1), .steady)
        XCTAssertEqual(SpeedDial.Zone(1.6), .rising)
        XCTAssertEqual(SpeedDial.Zone(2.4), .risingFast)
        XCTAssertEqual(SpeedDial.Reading(rate: 0, measured: true).position, 0.5)
        XCTAssertEqual(SpeedDial.Reading(rate: -9, measured: true).position, 0)
        XCTAssertEqual(SpeedDial.Reading(rate: 1.5, measured: true).position, 0.75)
        XCTAssertEqual(SpeedDial.Reading(rate: 1.4, measured: true).in15, 21, accuracy: 0.001)
        XCTAssertEqual(SpeedDial.format(-1.44, unit: .mgdl), "−1.4")
        XCTAssertEqual(SpeedDial.format(1.44, unit: .mmol), "+0.08")
        XCTAssertEqual(SpeedDial.format(0.01, unit: .mgdl), "0.0")

        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        let history = (0..<4).map { GlucoseReading(mgdl: 100 + Double($0) * 10, trend: .rising, date: t0 + Double($0) * 300) }
        let snap = GlucoseSnapshot(current: history.last!, history: history, targetLow: 70, targetHigh: 180,
                                   patientName: "T", fetchedAt: t0 + 900)
        let r = SpeedDial.reading(snap, recent: history, now: t0 + 960)!
        XCTAssertTrue(r.measured)
        XCTAssertEqual(r.rate, 2, accuracy: 0.01)
        XCTAssertEqual(SpeedDial.reading(snap, recent: [], now: t0 + 960), SpeedDial.Reading(rate: 1.5, measured: false),
                       "falls back to the arrow")
        XCTAssertNil(SpeedDial.reading(snap, recent: history, now: t0 + 3 * 3600), "stale")
        XCTAssertEqual(DeepLink.action(from: DeepLink.speed), .speed)
    }

    // Repeats of a high wait only while it's measurably coming down.
    func testHighHold() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func held(_ value: Double = 220, rate: Double? = -1, sentAgo: Double? = 40, last: Double? = 260) -> Bool {
            HighHold.isHeld(value: value, rate: rate, lastSent: sentAgo.map { now - $0 * 60 }, lastValue: last, now: now)
        }
        XCTAssertTrue(held())
        XCTAssertFalse(held(sentAgo: nil), "the first alert of a high always goes out")
        XCTAssertFalse(held(last: nil), "nothing to compare with: alert")
        XCTAssertFalse(held(rate: nil), "no measured rate: alert")
        XCTAssertFalse(held(rate: -0.2), "levelled off")
        XCTAssertFalse(held(rate: 1), "climbing")
        XCTAssertFalse(held(270), "above the last alert")
        XCTAssertTrue(held(sentAgo: 119))
        XCTAssertFalse(held(sentAgo: 120), "never silent for more than 2 h")
        XCTAssertFalse(held(sentAgo: -10), "clock moved back: alert")
        XCTAssertTrue(HighHold.resumed(rate: 0.9).contains("climbing again"))
        XCTAssertTrue(HighHold.resumed(rate: 0).contains("levelled off"))
        XCTAssertTrue(HighHold.resumed(rate: -1).contains("after 2 hours"))
    }

    func testRepeatLow() {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 10, hour: 12))!
        /// 15-minute readings for 5 days at 120, with 30-minute lows at the given times.
        func week(_ lows: [Date]) -> [GlucoseReading] {
            (0..<(5 * 96)).map { i in
                let date = now - Double(i) * 900
                let isLow = lows.contains { date >= $0 && date < $0 + 1800 }
                return GlucoseReading(mgdl: isLow ? 60 : 120, trend: .stable, date: date)
            }
        }
        func at(_ day: Int, _ h: Int, _ m: Int) -> Date {
            cal.date(from: DateComponents(year: 2026, month: 12, day: day, hour: h, minute: m))!
        }
        func find(_ lows: [Date], events: [LoggedEvent] = [], night: Bool = false) -> RepeatLow.Finding? {
            RepeatLow.find(readings: week(lows), low: 70, events: events, now: now, calendar: cal, isNight: { _ in night })
        }
        XCTAssertEqual(find([at(7, 15, 0), at(8, 15, 30), at(9, 15, 15)]), RepeatLow.Finding(minute: 15 * 60 + 15, count: 3))
        XCTAssertNil(find([at(8, 15, 0), at(9, 15, 0)]), "two days are too few")
        XCTAssertNil(find([at(7, 9, 0), at(8, 15, 0), at(9, 21, 0)]), "different times")
        XCTAssertNil(find([at(9, 14, 45), at(9, 15, 45), at(8, 15, 0)]), "twice in one afternoon is one day")
        XCTAssertEqual(find([at(7, 23, 45), at(9, 0, 15), at(9, 23, 45)])?.count, 3, "around midnight")
        XCTAssertNil(find([at(8, 23, 45), at(9, 0, 30), at(9, 23, 45)]), "either side of midnight is one night")
        // Fast drop, straight back, untreated, at night: likely pressure lows.
        let pressed = [at(7, 3, 0), at(8, 3, 0), at(9, 3, 0)]
        XCTAssertNil(find(pressed, night: true))
        XCTAssertNotNil(find(pressed, events: pressed.map { LoggedEvent(date: $0 + 600, kind: .meal, amount: 15) }, night: true),
                        "treated ones are real")

        let night = (start: 23, end: 7)
        func remind(_ minute: Int, _ from: Date) -> RepeatLow.Reminder? {
            RepeatLow.reminder(RepeatLow.Finding(minute: minute, count: 3), now: from, night: night, calendar: cal)
        }
        XCTAssertEqual(remind(15 * 60, now)?.fire, at(10, 14, 30))
        XCTAssertEqual(remind(15 * 60, at(10, 14, 40))?.fire, at(11, 14, 30), "passed for today")
        let early = remind(3 * 60, now)!
        XCTAssertEqual(early.fire, at(10, 22, 30), "3:00 lows: the evening before")
        XCTAssertTrue(early.beforeNight)
        XCTAssertEqual(remind(7 * 60 + 10, now)?.fire, at(10, 22, 30))
        XCTAssertEqual(remind(3 * 60, at(10, 22, 45))?.fire, at(11, 22, 30))
    }

    func testSensorSite() throws {
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        // A log saved before arms existed still loads.
        let old = Data(#"[{"serial":"A","activated":0,"lifetimeDays":14,"lastSeen":100}]"#.utf8)
        let loaded = try JSONDecoder().decode([SensorRecord].self, from: old)
        XCTAssertEqual(loaded.count, 1)
        XCTAssertNil(loaded[0].site)

        func rec(_ day: Double, _ site: SensorSite?, _ serial: String) -> SensorRecord {
            SensorRecord(serial: serial, activated: t0 + day * 86_400, lifetimeDays: 14, lastSeen: t0 + day * 86_400, site: site)
        }
        let log = [rec(0, .left, "A"), rec(14, .right, "B"), rec(24, .left, "C"), rec(38, nil, "D")]
        let set = SensorLog.withSite(.right, activated: t0 + 38 * 86_400, in: log)
        XCTAssertEqual(set.map(\.site), [.left, .right, .left, .right])
        XCTAssertEqual(SensorLog.withSite(.right, activated: t0 + 99 * 86_400, in: log), log, "unknown sensor: nothing changes")
        // A refresh keeps the arm.
        let info = SensorInfo(serial: "D", activated: t0 + 38 * 86_400, lifetimeDays: 14)
        XCTAssertEqual(SensorLog.merge(set, info, now: t0 + 40 * 86_400).last?.site, .right)

        let bars = SensorLog.bars(set, readings: [], now: t0 + 40 * 86_400)
        XCTAssertEqual(SensorSite.summaries(bars), [
            SensorSite.Summary(site: .left, count: 2, averageDays: 14, endedEarly: 0),
            SensorSite.Summary(site: .right, count: 2, averageDays: 10, endedEarly: 1),
        ])
        XCTAssertTrue(PersonData.keys.contains(SensorLog.key), "each person keeps their own sensors")

        let info2: [AnyHashable: Any] = [SensorSite.userInfoKey: t0.timeIntervalSince1970]
        XCTAssertEqual(SensorSite.choice(action: "site-left", userInfo: info2)?.site, .left)
        XCTAssertNil(SensorSite.choice(action: "snooze-30", userInfo: info2))
        XCTAssertTrue(SensorReminder.reminders(for: info, now: t0 + 40 * 86_400, site: .right).last!.body.contains("right arm"))
        XCTAssertEqual(DeepLink.action(from: DeepLink.sensors), .sensors)
    }

    func testWeekRecapDaysAndText() {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 13, hour: 18))!
        let best = cal.date(from: DateComponents(year: 2026, month: 12, day: 10))!
        let week = (0..<(7 * 96)).map { i -> GlucoseReading in
            let date = now - Double(i) * 900
            let high = i % 4 == 0 && !cal.isDate(date, inSameDayAs: best)
            return GlucoseReading(mgdl: high ? 220 : 120, trend: .stable, date: date)
        }
        let recap = WeekRecap(week, low: 70, high: 180, now: now, calendar: cal)!
        XCTAssertEqual(recap.days.count, 7, "the first evening is under 12 h")
        XCTAssertEqual(recap.days.map(\.date), recap.days.map(\.date).sorted())
        XCTAssertEqual(recap.best, WeekRecap.Day(date: best, percent: 100))
        let report = PeriodReport(days: 7, end: now, readings: week, low: 70, high: 180, events: [])!
        let body = WeeklyReport.text(report, previous: nil, unit: .mgdl, best: recap.best, streak: 4).body
        XCTAssertTrue(body.contains("100%") && body.contains("4-day streak"), body)
        XCTAssertFalse(WeeklyReport.text(report, previous: nil, unit: .mgdl, streak: 1).body.contains("streak"))
        XCTAssertEqual(DeepLink.action(from: DeepLink.week), .week)
    }

    /// Every language has every text, with the same values in it. A wrong
    /// placeholder would crash or print nonsense only in that language.
    func testTranslationsAreComplete() throws {
        func table(_ language: String) throws -> [String: String] {
            let path = try XCTUnwrap(Localized.bundle.path(forResource: "Localizable", ofType: "strings", inDirectory: nil, forLocalization: language), language)
            return try XCTUnwrap(NSDictionary(contentsOfFile: path) as? [String: String], language)
        }
        /// Placeholders in argument order, plus the number of literal percent signs.
        func values(_ text: String) -> [String] {
            let regex = try! NSRegularExpression(pattern: #"%(?:(\d+)\$)?(lld|0?\d*d|@|g|\.\d+f|%)"#)
            let source = text as NSString
            var next = 0, found: [(Int, String)] = [], percents = 0
            for match in regex.matches(in: text, range: NSRange(location: 0, length: source.length)) {
                let kind = source.substring(with: match.range(at: 2))
                if kind == "%" { percents += 1; continue }
                next += 1
                let place = match.range(at: 1)
                found.append((place.location == NSNotFound ? next : Int(source.substring(with: place))!, kind))
            }
            return found.sorted { $0.0 < $1.0 }.map { "\($0.0)\($0.1)" } + ["\(percents)%"]
        }
        let german = try table("de")
        XCTAssertGreaterThan(german.count, 1_400)
        for language in ["fr", "es", "it", "tr"] {
            XCTAssertEqual(Set(try table(language).keys), Set(german.keys), language)
        }
        for language in ["de", "fr", "es", "it", "tr"] {
            for (key, text) in try table(language) {
                XCTAssertFalse(text.isEmpty, "\(language): \(key)")
                // Text without values is never formatted, so its % is plain.
                guard values(key).count > 1 else { continue }
                XCTAssertEqual(values(text), values(key), "\(language): \(key)")
            }
        }
    }

    func testPercentSignsSurviveLookup() {
        XCTAssertEqual(L("Week at 80%"), "Week at 80%")
        XCTAssertEqual(L("target ≤ 36%"), "target ≤ 36%")
        XCTAssertEqual(L("In range \(82)%"), "In range 82%")
        XCTAssertEqual(LF("GMI %.1f%%", 6.4), "GMI 6.4%")
        XCTAssertEqual(L("Clear (colours)"), "Clear", "the key only tells it apart")
    }
}
