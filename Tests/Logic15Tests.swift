import XCTest

// Ported from the throwaway logic-test15 script: one method runs the
// original checks in order; each check is an XCTest assertion.
final class Logic15Tests: XCTestCase {
    func testChecks() throws {
        func check(_ c: Bool, _ m: String, file: StaticString = #filePath, line: UInt = #line) { XCTAssertTrue(c, m, file: file, line: line) }
        let base = Date(timeIntervalSince1970: 1_800_000_000)
        func r(_ min: Double, _ v: Double) -> GlucoseReading { GlucoseReading(mgdl: v, trend: .unknown, date: base.addingTimeInterval(min*60)) }
        func t(_ min: Double) -> Date { base.addingTimeInterval(min*60) }

        // DeepLink
        check(DeepLink.page(from: DeepLink.history) == 1, "history -> 1")
        check(DeepLink.page(from: DeepLink.stats) == 2 && DeepLink.page(from: DeepLink.hero) == 0, "stats/hero")
        check(DeepLink.page(from: URL(string: "glucosewatch://page/3")!) == 3, "page 3")
        check(DeepLink.page(from: URL(string: "glucosewatch://page/9")!) == nil, "out of range")
        check(DeepLink.action(from: DeepLink.closeWatch) == .closeWatch, "close watch link")
        check(DeepLink.action(from: DeepLink.logMeal) == .logMeal, "log meal link")
        check(DeepLink.action(from: DeepLink.history) == nil && DeepLink.page(from: DeepLink.closeWatch) == nil,
              "pages and actions don't overlap")
        check(DeepLink.action(from: URL(string: "glucosewatch://log/insulin")!) == nil, "unknown log kind")
        check(DeepLink.action(from: URL(string: "https://closewatch")!) == nil, "other scheme")
        check(DeepLink.page(from: URL(string: "https://page/1")!) == nil, "other scheme")
        check(DeepLink.page(from: URL(string: "glucosewatch://other/1")!) == nil, "other host")
        check(DeepLink.page(from: URL(string: "glucosewatch://page/x")!) == nil, "not a number")

        // ChartLayers
        let rs = [r(0,100), r(5,110), r(30,120)]
        check(ChartLayers.reading(near: t(4), in: rs)?.mgdl == 110, "nearest")
        check(ChartLayers.reading(near: t(60), in: rs) == nil, "too far")
        check(ChartLayers.reading(near: t(0), in: []) == nil, "empty")
        check(ChartLayers.doseSize(0) == 30 && ChartLayers.doseSize(4) == 70 && ChartLayers.doseSize(50) == 230 && ChartLayers.doseSize(-3) == 30, "dose size")
        check(ChartLayers.curve(from: t(0), to: t(60)) { _ in 0 } == nil, "flat zero -> nil")
        check(ChartLayers.curve(from: t(60), to: t(0)) { _ in 1 } == nil, "backwards -> nil")
        check(ChartLayers.curve(from: t(0), to: t(60)) { _ in 1 }?.count == 13, "13 samples")

        // SensorReady
        let s = SensorInfo(serial: "ABC", activated: t(0))
        check(!SensorReady.due(s, current: r(30,100), now: t(30), shown: nil), "still warming")
        check(SensorReady.due(s, current: r(65,100), now: t(65), shown: nil), "due after warm-up")
        check(!SensorReady.due(s, current: r(65,100), now: t(65), shown: "ABC"), "already shown")
        check(SensorReady.due(s, current: r(65,100), now: t(65), shown: "OLD"), "older sensor shown")
        check(!SensorReady.due(s, current: r(65,100), now: t(60 + 7*60), shown: nil), "too late")
        check(!SensorReady.due(s, current: r(-10,100), now: t(65), shown: nil), "reading from old sensor")
        check(!SensorReady.due(nil, current: r(65,100), now: t(65), shown: nil), "no sensor")
        check(SensorReady.id(SensorInfo(serial: nil, activated: t(0))) == String(Int(t(0).timeIntervalSince1970)), "id fallback")

        // TreatmentHistory
        func treat(_ m: Double, _ g: Double? = 15) -> LoggedEvent { LoggedEvent(date: t(m), kind: .meal, amount: g, text: LowTreatment.eventText) }
        let readings = [r(0,62), r(5,60), r(10,58), r(15,66), r(20,74), r(25,85), r(100,64), r(105,63), r(110,63)]
        var items = TreatmentHistory.items([treat(0), LoggedEvent(date: t(3), kind: .meal, amount: 40, text: "Lunch"), treat(100)],
                                           readings: readings, low: 70, now: t(130))
        check(items.count == 2, "2 treatments, meal ignored \(items.count)")
        check(items.last?.minutes == 20 && items.last?.lowest == 58 && items.last?.start == 62, "first: back in 20, lowest 58")
        check(items.first?.recovering == true && items.first?.backInRange == nil, "second recovering")
        check(items.allSatisfy { !$0.repeated }, "not repeated")
        items = TreatmentHistory.items([treat(0), treat(30)], readings: readings, low: 70, now: t(300))
        check(items.last?.repeated == true && items.first?.repeated == false, "repeat within 45")
        check(TreatmentHistory.items([treat(0)], readings: readings, low: 70, now: t(300)).first?.recovering == false, "stale not recovering")
        func item(_ m: Int?) -> TreatmentHistory.Item { .init(date: t(0), carbs: nil, start: nil, backInRange: m.map { t(Double($0)) }, lowest: nil, repeated: false, recovering: false) }
        check(TreatmentHistory.typicalMinutes([item(10), item(30), item(20)]) == 20, "median odd")
        check(TreatmentHistory.typicalMinutes([item(10), item(20), item(nil)]) == 15, "median even skips nil")
        check(TreatmentHistory.typicalMinutes([]) == nil, "none")

        // Episodes are hashable (navigation item)
        let ep = Episodes.find([r(0,60), r(10,60), r(20,60), r(30,100)], low: 70, high: 180, now: t(500))
        check(Set(ep).count == ep.count && ep.count == 1, "hashable")


    }
}
