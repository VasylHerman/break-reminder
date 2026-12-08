import CoreGraphics
import Foundation

enum ActivityState: String, Codable {
    case working
    case resting
}

/// Tracks continuous work and rest periods using the system-wide input idle time.
///
/// The idle time comes from CoreGraphics (`secondsSinceLastEventType`) and covers keyboard,
/// mouse and trackpad events from every app. No Accessibility or Input Monitoring permission
/// is required, and no individual key or pointer events are observed.
final class ActivityTracker {
    struct Snapshot {
        let state: ActivityState
        /// Seconds spent in the current state.
        let currentSeconds: TimeInterval
        /// Work load of the current block: the time worked, with time on the walking pad counted at
        /// its reduced weight. Equal to `currentSeconds` when resting or when nothing was walked.
        let workSeconds: TimeInterval
        /// Work load of the most recently completed work block, for the recovery gauge.
        let lastWorkLoadSeconds: TimeInterval?
        /// Whether the pad reported walking at this tick.
        let walking: Bool
        /// Length of the most recently completed work block.
        let lastWorkSeconds: TimeInterval?
        /// Length of the most recently completed rest.
        let lastRestSeconds: TimeInterval?
        /// Raw system idle time at the moment of the snapshot.
        let idleSeconds: TimeInterval
        /// When the snapshot was taken.
        let takenAt: Date
    }

    /// Idle time at or above which the user is considered resting.
    var restThreshold: TimeInterval

    /// Idle time below which the user is considered actively working again.
    /// Kept slightly above the poll interval so a single poll does not miss a return.
    private let activeWindow: TimeInterval

    private(set) var state: ActivityState = .resting
    private var stateStart: Date
    private var lastWorkSeconds: TimeInterval?
    private var lastRestSeconds: TimeInterval?

    /// Share of work time that counts while walking on the pad: 1 counts it in full, 0.5 at half speed
    /// (the work limit is twice as long while walking).
    var walkingWeight: Double = 1
    /// Work seconds forgiven in the current block because they were spent walking.
    private var workCredit: TimeInterval = 0
    private var lastWorkLoad: TimeInterval?

    /// Time of the last reminder in the current work block, kept here so it survives restarts.
    var lastReminder: Date?

    /// Called when a block ends: the finished state with its start and end.
    var onBlockEnded: ((ActivityState, Date, Date) -> Void)?

    /// Start of the current block.
    var currentBlockStart: Date { stateStart }

    // MARK: - Persistence

    private struct PersistedState: Codable {
        var state: ActivityState
        var stateStart: Date
        var lastWorkSeconds: TimeInterval?
        var lastRestSeconds: TimeInterval?
        var lastReminder: Date?
        var savedAt: Date
        var workCredit: TimeInterval?
        var lastWorkLoad: TimeInterval?
    }

    private static let storageKey = "trackerState"
    private let defaults: UserDefaults
    private let idleProvider: () -> TimeInterval
    /// When the last tick ran. A long gap means the Mac slept (the idle clock does not run in sleep).
    private var lastTickAt: Date?

    init(
        restThreshold: TimeInterval,
        pollInterval: TimeInterval,
        now: Date = Date(),
        defaults: UserDefaults = .standard,
        idle idleProvider: @escaping () -> TimeInterval = ActivityTracker.systemIdleSeconds
    ) {
        self.restThreshold = restThreshold
        self.activeWindow = pollInterval * 2
        self.defaults = defaults
        self.idleProvider = idleProvider

        let idle = idleProvider()
        self.stateStart = now.addingTimeInterval(-idle)
        self.state = idle >= restThreshold ? .resting : .working

        restore(now: now)
    }

    /// Restore the previous session if the app was away for less than the rest threshold.
    /// A longer gap cannot be classified (the Mac may have been in use with the app quit),
    /// so only the history is kept and the current block starts fresh.
    private func restore(now: Date) {
        guard let data = defaults.data(forKey: Self.storageKey),
              let saved = try? JSONDecoder().decode(PersistedState.self, from: data)
        else { return }

        lastWorkSeconds = saved.lastWorkSeconds
        lastRestSeconds = saved.lastRestSeconds
        lastWorkLoad = saved.lastWorkLoad

        let gap = now.timeIntervalSince(saved.savedAt)
        guard gap >= 0, gap < restThreshold else { return }

        state = saved.state
        stateStart = saved.stateStart
        lastReminder = saved.lastReminder
        workCredit = saved.workCredit ?? 0
    }

    private func persist(now: Date) {
        let snapshot = PersistedState(
            state: state,
            stateStart: stateStart,
            lastWorkSeconds: lastWorkSeconds,
            lastRestSeconds: lastRestSeconds,
            lastReminder: lastReminder,
            savedAt: now,
            workCredit: workCredit,
            lastWorkLoad: lastWorkLoad
        )
        if let data = try? JSONEncoder().encode(snapshot) {
            defaults.set(data, forKey: Self.storageKey)
        }
    }

    static func systemIdleSeconds() -> TimeInterval {
        // ~0 is kCGAnyInputEventType: any keyboard, mouse, trackpad or tablet event.
        let anyInput = CGEventType(rawValue: ~0)!
        return CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyInput)
    }

    /// Restart the current work block from now.
    func resetWork(now: Date = Date()) {
        switch state {
        case .working:
            onBlockEnded?(.working, stateStart, now)
        case .resting:
            // A rest cut short by the reset still counts: it is history and it feeds the carry-over.
            lastRestSeconds = max(0, now.timeIntervalSince(stateStart))
            onBlockEnded?(.resting, stateStart, now)
        }
        state = .working
        stateStart = now
        lastReminder = nil
        workCredit = 0
        persist(now: now)
    }

    /// Ends the work block that ran from `stateStart` to `end`, keeping its length and its work load.
    private func finishWork(until end: Date) {
        let length = max(0, end.timeIntervalSince(stateStart))
        lastWorkSeconds = length
        lastWorkLoad = max(0, length - workCredit)
        workCredit = 0
    }

    /// `walking` says whether the walking pad reports a moving belt. Work done while walking counts at
    /// `walkingWeight`, which is how the work limit gets longer while walking.
    @discardableResult
    func tick(now: Date = Date(), walking: Bool = false) -> Snapshot {
        let idle = idleProvider()
        let wasWorking = state == .working
        let step = lastTickAt.map { min(max(0, now.timeIntervalSince($0)), activeWindow) } ?? 0

        // No tick for at least the rest threshold: the Mac slept or the app was suspended. The idle
        // clock does not run meanwhile, so the gap is a rest that began at the last tick, not work.
        if state == .working, let last = lastTickAt, now.timeIntervalSince(last) >= restThreshold {
            finishWork(until: last)
            onBlockEnded?(.working, stateStart, last)
            state = .resting
            stateStart = last
            lastReminder = nil
        }
        lastTickAt = now

        switch state {
        case .working:
            if idle >= restThreshold {
                // The rest actually began at the last input event, not when we noticed it.
                let restStart = now.addingTimeInterval(-idle)
                finishWork(until: restStart)
                onBlockEnded?(.working, stateStart, restStart)
                state = .resting
                stateStart = restStart
                lastReminder = nil
            }
        case .resting:
            if idle < activeWindow {
                let workStart = now.addingTimeInterval(-idle)
                lastRestSeconds = max(0, workStart.timeIntervalSince(stateStart))
                onBlockEnded?(.resting, stateStart, workStart)
                state = .working
                stateStart = workStart
                lastReminder = nil
                workCredit = 0
            }
        }

        // Walking time inside a block that continued through this tick is forgiven in part.
        if wasWorking, state == .working, walking {
            workCredit += step * (1 - min(max(walkingWeight, 0), 1))
        }

        persist(now: now)
        let elapsed = max(0, now.timeIntervalSince(stateStart))
        return Snapshot(
            state: state,
            currentSeconds: elapsed,
            workSeconds: state == .working ? max(0, elapsed - workCredit) : elapsed,
            lastWorkLoadSeconds: lastWorkLoad ?? lastWorkSeconds,
            walking: walking,
            lastWorkSeconds: lastWorkSeconds,
            lastRestSeconds: lastRestSeconds,
            idleSeconds: idle,
            takenAt: now
        )
    }
}
