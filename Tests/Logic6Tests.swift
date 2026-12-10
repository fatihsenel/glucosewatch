import XCTest

// Ported from the throwaway logic-test6 script: one method runs the
// original checks in order; each check is an XCTest assertion.
final class Logic6Tests: XCTestCase {
    func testChecks() throws {
        func check(_ c: Bool, _ m: String, file: StaticString = #filePath, line: UInt = #line) { XCTAssertTrue(c, m, file: file, line: line) }
        let tz = TimeZone(secondsFromGMT: 3 * 3600)!
        let base = Date(timeIntervalSince1970: 1_765_238_400) // 2025-12-09 00:00 UTC
        let r = [GlucoseReading(mgdl: 120.0, trend: .rising, date: base, isHigh: false, isLow: false),
                 GlucoseReading(mgdl: 121, trend: .rising, date: base.addingTimeInterval(20), isHigh: false, isLow: false), // same minute
                 GlucoseReading(mgdl: 95.5, trend: .falling, date: base.addingTimeInterval(300), isHigh: false, isLow: false)]
        var e1 = LoggedEvent(date: base.addingTimeInterval(100), kind: .note); e1.text = "pizza, \"big\""
        var e2 = LoggedEvent(date: base.addingTimeInterval(200), kind: .meal); e2.amount = 15; e2.text = LowTreatment.eventText
        var e3 = LoggedEvent(date: base.addingTimeInterval(250), kind: .insulin); e3.amount = 2.5
        var e4 = LoggedEvent(date: base.addingTimeInterval(260), kind: .note); e4.text = "=HYPERLINK(1)"
        let csv = DataExport.csv(readings: r, events: [e1, e2, e3, e4], from: base.addingTimeInterval(-1), to: base.addingTimeInterval(600), timeZone: tz)
        let lines = csv.split(separator: "\n").map(String.init)
        print(csv)
        check(lines[0] == "type,time,value,unit,note", "header")
        check(lines.count == 7, "row count \(lines.count)")
        check(lines[1] == "glucose,2025-12-09T03:00:00+03:00,120,mg/dL,rising", "glucose row")
        check(lines[2].hasSuffix(",\"pizza, \"\"big\"\"\""), "escape")
        check(lines[3].hasPrefix("low_treatment,") && lines[3].contains(",15,g,"), "low treatment")
        check(lines[4].contains("insulin,") && lines[4].contains(",2.5,U,"), "insulin decimal")
        check(lines[5].hasSuffix(",'=HYPERLINK(1)"), "formula guard")
        check(lines[6].contains(",95.5,"), "decimal")
        check(DataExport.fileName("x", ext: "csv", date: base.addingTimeInterval(-3600), timeZone: tz) == "x-2025-12-09.csv", "local file date")
        check(DataExport.fileName("x", ext: "csv", date: base.addingTimeInterval(-3600), timeZone: TimeZone(identifier: "UTC")!) == "x-2025-12-08.csv", "utc file date")

    }
}
