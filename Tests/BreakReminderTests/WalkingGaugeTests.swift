import XCTest
@testable import BreakReminder

final class WalkingGaugeTests: XCTestCase {
    private var idle: TimeInterval = 0
    private var defaults: UserDefaults!
    private let t0 = Date(timeIntervalSince1970: 1_000_000)

    override func setUp() {
        defaults = UserDefaults(suiteName: "BreakReminderTests-\(UUID().uuidString)")!
        idle = 0
    }

    private func makeTracker(weight: Double) -> ActivityTracker {
        let tracker = ActivityTracker(
            restThreshold: 300, pollInterval: 5, now: t0, defaults: defaults, idle: { [unowned self] in self.idle }
        )
        tracker.walkingWeight = weight
        return tracker
    }

    /// Ticks every 5 seconds from `from` for `seconds`, typing the whole time.
    @discardableResult
    private func run(_ tracker: ActivityTracker, from: TimeInterval, seconds: TimeInterval, walking: Bool) -> ActivityTracker.Snapshot {
        var snap = tracker.tick(now: t0.addingTimeInterval(from), walking: walking)
        var t = from
        while t < from + seconds {
            t += 5
            snap = tracker.tick(now: t0.addingTimeInterval(t), walking: walking)
        }
        return snap
    }

    func testWalkingCountsAtHalfWeight() {
        let tracker = makeTracker(weight: 0.5)
        let walked = run(tracker, from: 0, seconds: 60, walking: true)
        XCTAssertEqual(walked.currentSeconds, 60, accuracy: 0.001)
        XCTAssertEqual(walked.workSeconds, 30, accuracy: 0.001)
        XCTAssertTrue(walked.walking)
        // Back to sitting: time counts in full again, and what was forgiven stays forgiven.
        let sat = run(tracker, from: 60, seconds: 60, walking: false)
        XCTAssertEqual(sat.workSeconds, 90, accuracy: 0.001)
    }

    func testFullWeightChangesNothing() {
        let tracker = makeTracker(weight: 1)
        let snap = run(tracker, from: 0, seconds: 60, walking: true)
        XCTAssertEqual(snap.workSeconds, snap.currentSeconds, accuracy: 0.001)
    }

    func testLongGapBetweenTicksIsNotCredited() {
        let tracker = makeTracker(weight: 0.5)
        tracker.tick(now: t0, walking: true)
        // The app was suspended for 100 s (shorter than the rest threshold): only one poll window counts.
        let snap = tracker.tick(now: t0.addingTimeInterval(100), walking: true)
        XCTAssertEqual(snap.workSeconds, 95, accuracy: 0.001)
    }

    func testCreditSurvivesARestartInTheSameBlock() {
        let tracker = makeTracker(weight: 0.5)
        run(tracker, from: 0, seconds: 60, walking: true)
        let restarted = ActivityTracker(
            restThreshold: 300, pollInterval: 5, now: t0.addingTimeInterval(65), defaults: defaults, idle: { [unowned self] in self.idle }
        )
        let snap = restarted.tick(now: t0.addingTimeInterval(70), walking: false)
        XCTAssertEqual(snap.workSeconds, 70 - 30, accuracy: 0.001)
    }

    func testFinishedBlockKeepsItsWorkLoadForTheGauge() {
        let tracker = makeTracker(weight: 0.5)
        run(tracker, from: 0, seconds: 120, walking: true)
        // Input stops at t = 120; a rest is detected once the idle time reaches the threshold.
        idle = 305
        let rest = tracker.tick(now: t0.addingTimeInterval(425), walking: false)
        XCTAssertEqual(rest.state, .resting)
        XCTAssertEqual(rest.lastWorkSeconds ?? 0, 120, accuracy: 0.001)
        XCTAssertEqual(rest.lastWorkLoadSeconds ?? 0, 60, accuracy: 0.001)
        // The next block starts with no credit.
        idle = 0
        let next = tracker.tick(now: t0.addingTimeInterval(430), walking: false)
        XCTAssertEqual(next.state, .working)
        XCTAssertEqual(next.workSeconds, next.currentSeconds, accuracy: 0.001)
    }

    func testResetWorkClearsTheCredit() {
        let tracker = makeTracker(weight: 0.5)
        run(tracker, from: 0, seconds: 60, walking: true)
        tracker.resetWork(now: t0.addingTimeInterval(65))
        let snap = tracker.tick(now: t0.addingTimeInterval(70), walking: false)
        XCTAssertEqual(snap.workSeconds, snap.currentSeconds, accuracy: 0.001)
    }

    func testWalkingFactorSetting() {
        let before = UserDefaults.standard.object(forKey: Settings.Key.walkingLimitFactor)
        defer {
            if let before { UserDefaults.standard.set(before, forKey: Settings.Key.walkingLimitFactor) }
            else { UserDefaults.standard.removeObject(forKey: Settings.Key.walkingLimitFactor) }
        }
        Settings.walkingLimitFactor = 9
        XCTAssertEqual(Settings.walkingLimitFactor, 4)     // clamped
        Settings.walkingLimitFactor = 0.2
        XCTAssertEqual(Settings.walkingLimitFactor, 1)
        Settings.walkingLimitFactor = 1.5
        XCTAssertEqual(Settings.walkingLimitFactorLabel, "1.5×")
    }
}
