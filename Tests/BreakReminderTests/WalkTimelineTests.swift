import XCTest
@testable import BreakReminder

final class WalkTimelineTests: XCTestCase {
    func testWalksAreKeptForTheTimelineAndFilteredByInterval() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("hist-\(UUID().uuidString).json")
        let history = History(fileURL: url)
        let now = Date()
        history.recordWalk(start: now.addingTimeInterval(-600), end: now.addingTimeInterval(-300), meters: 200)
        let hit = history.walks(in: DateInterval(start: now.addingTimeInterval(-900), end: now))
        XCTAssertEqual(hit.count, 1)
        XCTAssertEqual(hit.first?.end, now.addingTimeInterval(-300))
        XCTAssertTrue(history.walks(in: DateInterval(start: now.addingTimeInterval(-200), end: now)).isEmpty)
    }
}
