import XCTest

// Ported from the throwaway logic-test18 script: one method runs the
// original checks in order; each check is an XCTest assertion.
final class Logic18Tests: XCTestCase {
    func testChecks() throws {
        func check(_ c: Bool, _ m: String, file: StaticString = #filePath, line: UInt = #line) { XCTAssertTrue(c, m, file: file, line: line) }
        let now = Date(timeIntervalSinceReferenceDate: 800_000_000)
        func snap(readingAgo: Double, fetchedAgo: Double) -> GlucoseSnapshot {
            GlucoseSnapshot(current: GlucoseReading(mgdl: 120, trend: .unknown, date: now.addingTimeInterval(-readingAgo * 60)),
                            history: [], targetLow: 70, targetHigh: 180, patientName: "", fetchedAt: now.addingTimeInterval(-fetchedAgo * 60), sensor: nil)
        }
        check(SignalCheck.state(snap(readingAgo: 1, fetchedAgo: 0), now: now) == .ok, "fresh")
        check(SignalCheck.state(snap(readingAgo: 5, fetchedAgo: 0), now: now) == .ok, "exactly 5 min still ok")
        check(SignalCheck.state(snap(readingAgo: 7, fetchedAgo: 0.5), now: now) == .late(minutes: 7, phoneSide: true), "late, server answered")
        check(SignalCheck.state(snap(readingAgo: 7, fetchedAgo: 6.5), now: now) == .late(minutes: 7, phoneSide: false), "late, watch hasn't fetched")
        check(SignalCheck.state(snap(readingAgo: 20, fetchedAgo: 1), now: now) == .lost(minutes: 20, phoneSide: true), "lost, phone side")
        check(SignalCheck.state(snap(readingAgo: 20, fetchedAgo: 10), now: now) == .lost(minutes: 20, phoneSide: false), "lost, server not reached recently")
        // Fetched long enough after the reading but over 4 min ago: unknown side.
        check(SignalCheck.state(snap(readingAgo: 20, fetchedAgo: 5), now: now) == .lost(minutes: 20, phoneSide: false), "fetch 5 min old")
        // Fetch came right after the reading (fresh then), then the watch went offline.
        check(SignalCheck.state(snap(readingAgo: 8, fetchedAgo: 7.5), now: now) == .late(minutes: 8, phoneSide: false), "offline after fresh fetch")
        check(SignalCheck.State.lost(minutes: 3, phoneSide: true).phoneSide && !SignalCheck.State.ok.phoneSide, "phoneSide accessor")

    }
}
