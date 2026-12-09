import XCTest
@testable import BreakReminder

final class StatsClarityTests: XCTestCase {
    func testDayRestSkipsAwayTimeAndClipsToToday() {
        let now = Date()
        let dayStart = Calendar.current.startOfDay(for: now)
        let blocks = [
            // Last night's long rest into the morning: away, not a break.
            History.Block(kind: .resting, start: dayStart.addingTimeInterval(-7 * 3600), end: dayStart.addingTimeInterval(4 * 3600)),
            History.Block(kind: .working, start: dayStart.addingTimeInterval(4 * 3600), end: dayStart.addingTimeInterval(5 * 3600)),
            History.Block(kind: .resting, start: dayStart.addingTimeInterval(5 * 3600), end: dayStart.addingTimeInterval(5 * 3600 + 600)),
        ]
        let rest = Stats.dayRest(blocks: blocks, live: (nil, nil), now: now)
        XCTAssertEqual(rest, 600, accuracy: 0.001)
    }

    func testHeadlineSaysWhatHappenedToday() {
        var summary = Stats.Summary()
        summary.work = 6 * 3600 + 35 * 60
        summary.due = 6
        summary.taken = 0
        let text = Stats.headline(period: .day, summary: summary, previous: Stats.Summary(), longestStart: nil)
        XCTAssertEqual(text, "Focused 6h 35m today, 0 of 6 breaks taken.")
    }
}
