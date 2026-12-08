import XCTest
@testable import BreakReminder

final class WalkingStatsTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_000_000)

    private func walking(_ distance: Int?, speed: Double = 1.0) -> TreadmillReading {
        TreadmillReading(speedKmh: speed, distanceMeters: distance, elapsedSeconds: nil)
    }

    // MARK: Recorder

    func testSessionSumsTheGrowthOfThePadCounter() throws {
        var recorder = WalkingSessionRecorder()
        // The pad already shows 100 m when the app connects: that part is not ours.
        for second in 0...90 {
            XCTAssertNil(recorder.add(walking(100 + second / 3), at: t0.addingTimeInterval(TimeInterval(second))))
        }
        let session = try XCTUnwrap(recorder.flush())
        XCTAssertEqual(session.meters, 30, accuracy: 0.001)
        XCTAssertEqual(session.seconds, 90, accuracy: 0.001)
        XCTAssertEqual(session.start, t0)
        XCTAssertEqual(session.end, t0.addingTimeInterval(90))
    }

    func testPadCounterResetCountsFromZero() throws {
        var recorder = WalkingSessionRecorder()
        // One reading a second, like the pad. The counter grows 1 m every 2 s from 500 m, then resets to 3 m.
        for second in 0..<20 { _ = recorder.add(walking(500 + second / 2), at: t0.addingTimeInterval(TimeInterval(second))) }
        for second in 20..<40 { _ = recorder.add(walking(3 + (second - 20) / 2), at: t0.addingTimeInterval(TimeInterval(second))) }
        let session = try XCTUnwrap(recorder.flush())
        XCTAssertEqual(session.meters, 9 + 3 + 9, accuracy: 0.001)
    }

    func testPadWithoutADistanceCounterIsIntegratedFromSpeed() throws {
        var recorder = WalkingSessionRecorder()
        for second in 0...40 {
            _ = recorder.add(walking(nil, speed: 3.6), at: t0.addingTimeInterval(TimeInterval(second)))   // 1 m/s
        }
        let session = try XCTUnwrap(recorder.flush())
        XCTAssertEqual(session.meters, 40, accuracy: 0.5)
    }

    func testShortPauseStaysInOneSessionAndLongPauseSplits() throws {
        var recorder = WalkingSessionRecorder()
        var t = t0
        func feed(_ reading: TreadmillReading, for seconds: Int) -> WalkingSession? {
            var finished: WalkingSession?
            for _ in 0..<seconds {
                t = t.addingTimeInterval(1)
                if let done = recorder.add(reading, at: t) { finished = done }
            }
            return finished
        }
        XCTAssertNil(feed(walking(10), for: 40))
        XCTAssertNil(feed(walking(10, speed: 0), for: 30))          // belt stopped for 30 s
        XCTAssertNil(feed(walking(12), for: 40))
        XCTAssertNotNil(recorder.current)
        // Stopped for longer than the gap: the first still reading past it closes the session.
        let finished = try XCTUnwrap(feed(walking(12, speed: 0), for: 90))
        XCTAssertGreaterThan(finished.seconds, 70)
        XCTAssertLessThan(finished.seconds, 90)
        XCTAssertNil(recorder.current)
    }

    func testResumingAfterALongPauseReturnsTheFinishedSession() throws {
        var recorder = WalkingSessionRecorder()
        for second in 0...40 { _ = recorder.add(walking(second), at: t0.addingTimeInterval(TimeInterval(second))) }
        let resumed = recorder.add(walking(41), at: t0.addingTimeInterval(40 + 200))
        let finished = try XCTUnwrap(resumed)
        XCTAssertEqual(finished.seconds, 40, accuracy: 0.001)
        XCTAssertNotNil(recorder.current)                           // a new session has begun
    }

    func testTooShortSessionsAreDropped() {
        var recorder = WalkingSessionRecorder()
        for second in 0...10 { _ = recorder.add(walking(second), at: t0.addingTimeInterval(TimeInterval(second))) }
        XCTAssertNil(recorder.flush())
    }

    func testExpireClosesAStaleSession() throws {
        var recorder = WalkingSessionRecorder()
        for second in 0...45 { _ = recorder.add(walking(second), at: t0.addingTimeInterval(TimeInterval(second))) }
        XCTAssertNil(recorder.expire(now: t0.addingTimeInterval(45 + 30)))
        XCTAssertNotNil(recorder.expire(now: t0.addingTimeInterval(45 + 61)))
    }

    // MARK: History

    private func makeHistory(json: String? = nil) throws -> (History, URL) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("BreakReminderTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("history.json")
        if let json { try json.write(to: url, atomically: true, encoding: .utf8) }
        return (History(fileURL: url), url)
    }

    func testWalkAcrossMidnightIsSplitByTime() throws {
        let (history, _) = try makeHistory()
        let calendar = Calendar.current
        let midnight = calendar.startOfDay(for: Date()).addingTimeInterval(-3 * 86_400)
        history.recordWalk(start: midnight.addingTimeInterval(-600), end: midnight.addingTimeInterval(600), meters: 200)
        let before = history.day(for: midnight.addingTimeInterval(-60))
        let after = history.day(for: midnight.addingTimeInterval(60))
        XCTAssertEqual(before.walkSeconds, 600, accuracy: 0.001)
        XCTAssertEqual(after.walkSeconds, 600, accuracy: 0.001)
        XCTAssertEqual(before.walkMeters, 100, accuracy: 0.001)
        XCTAssertEqual(after.walkMeters, 100, accuracy: 0.001)
    }

    func testOldHistoryWithoutWalkingFieldsStillLoads() throws {
        let key = DateFormatter()
        key.dateFormat = "yyyy-MM-dd"
        key.timeZone = .autoupdatingCurrent
        let today = key.string(from: Date())
        let json = """
        {"version":1,"days":{"\(today)":{"work":100,"rest":10,"longestWork":50,"due":1,"followed":1,"late":0,"skipped":0,"heldSkipped":0}}}
        """
        let (history, url) = try makeHistory(json: json)
        let day = history.day(for: Date())
        XCTAssertEqual(day.work, 100)
        XCTAssertEqual(day.walkSeconds, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.deletingLastPathComponent().appendingPathComponent("history.corrupt.json").path))
    }

    func testWalkStreak() throws {
        let (history, _) = try makeHistory()
        let now = Date()
        let day: TimeInterval = 86_400
        func walk(daysAgo: Int, seconds: TimeInterval) {
            let start = Calendar.current.startOfDay(for: now).addingTimeInterval(-TimeInterval(daysAgo) * day + 3600)
            history.recordWalk(start: start, end: start.addingTimeInterval(seconds), meters: seconds)
        }
        walk(daysAgo: 0, seconds: 700)
        walk(daysAgo: 1, seconds: 700)
        walk(daysAgo: 2, seconds: 100)       // too little: the streak stops here
        XCTAssertEqual(history.walkStreak(asOf: now), 2)

        let (other, _) = try makeHistory()
        let start = Calendar.current.startOfDay(for: now).addingTimeInterval(-day + 3600)
        other.recordWalk(start: start, end: start.addingTimeInterval(700), meters: 700)
        XCTAssertEqual(other.walkStreak(asOf: now), 1)                       // today has nothing yet
        XCTAssertEqual(other.walkStreak(asOf: now, todayExtra: 650), 2)      // a session in progress counts
    }

    // MARK: Stats

    func testSummaryIncludesTheSessionInProgress() throws {
        let (history, _) = try makeHistory()
        let now = Date()
        let start = Calendar.current.startOfDay(for: now).addingTimeInterval(3600)
        history.recordWalk(start: start, end: start.addingTimeInterval(600), meters: 500)
        let live = WalkingSession(start: now.addingTimeInterval(-300), end: now, meters: 250, seconds: 300)
        let summary = Stats.summary(period: .day, history: history, live: nil, blockStart: nil, walking: live, now: now)
        XCTAssertEqual(summary.walkSeconds, 900, accuracy: 0.001)
        XCTAssertEqual(summary.walkMeters, 750, accuracy: 0.001)
        XCTAssertEqual(Stats.distance(750), "750 m")
        XCTAssertEqual(Stats.distance(1250), "1.25 km")
        XCTAssertEqual(Stats.steps(750), "1,000")
    }
}
