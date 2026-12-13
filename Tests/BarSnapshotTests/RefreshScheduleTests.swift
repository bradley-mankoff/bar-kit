import Foundation
import XCTest
import BarSnapshot

/// The seam is the refresh schedule a Bar hands its reading to: the schedule
/// owns the waiting, calls the Bar's refresh closure every 15 seconds while
/// someone is Looking and every 60 seconds otherwise, refreshes at once when
/// Looking starts, and never refreshes while the displays sleep. A fake
/// clock advances only when the schedule sleeps, and the Popup-open and
/// displays-asleep signals are read from that same clock, so the Popup can
/// "open" or the displays can "sleep" at a chosen second of the wait with no
/// real time passing. Refresh times are read back through the refresh
/// closure the schedule calls — the public interface a Bar crosses.
final class RefreshScheduleTests: XCTestCase {
    func testRefreshingEvery60SecondsWhileNobodyIsLooking() async throws {
        let clock = FakeClock(horizon: 61)
        let recorder = RefreshRecorder(clock: clock)
        let schedule = makeSchedule(clock: clock)

        try await runUntilTheHorizon(schedule, recorder: recorder)

        XCTAssertEqual(
            recorder.times, [0, 60],
            "with nobody Looking, the Bar refreshes at once, then again after 60 seconds"
        )
    }

    func testRefreshingEvery15SecondsWhileThePopupIsOpen() async throws {
        let clock = FakeClock(horizon: 31)
        let recorder = RefreshRecorder(clock: clock)
        let schedule = makeSchedule(clock: clock, popupOpen: { true })

        try await runUntilTheHorizon(schedule, recorder: recorder)

        XCTAssertEqual(
            recorder.times, [0, 15, 30],
            "while the Popup is open, the Bar refreshes every 15 seconds"
        )
    }

    func testThePopupOpeningDuringA60SecondWaitRefreshesAtOnce() async throws {
        let clock = FakeClock(horizon: 10)
        let recorder = RefreshRecorder(clock: clock)
        // The Popup opens at 5 seconds, in the middle of the first 60-second wait.
        let schedule = makeSchedule(clock: clock, popupOpen: { clock.seconds >= 5 })

        try await runUntilTheHorizon(schedule, recorder: recorder)

        XCTAssertEqual(
            recorder.times, [0, 5],
            "the Popup opened at 5 seconds and the refresh happened at once, not at 60 seconds"
        )
    }

    func testTheWantedMarkerBeingTouchedDuringA60SecondWaitRefreshesAtOnce() async throws {
        let home = FileManager.default.temporaryDirectory
            .appendingPathComponent("bar-kit-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let file = SnapshotFile(homeDirectory: home)
        let clock = FakeClock(horizon: 10)
        let recorder = RefreshRecorder(clock: clock)
        // The status page touches the Wanted marker at 5 seconds, in the
        // middle of the first 60-second wait.
        clock.schedule(at: 5) {
            try? FileManager.default.createDirectory(
                at: file.stateDirectory, withIntermediateDirectories: true
            )
            let marker = file.wantedURL(forSource: "usage-bar")
            try? Data().write(to: marker)
            try? FileManager.default.setAttributes(
                [.modificationDate: clock.date], ofItemAtPath: marker.path
            )
        }
        let schedule = makeSchedule(clock: clock, snapshotFile: file)

        try await runUntilTheHorizon(schedule, recorder: recorder)

        XCTAssertEqual(
            recorder.times, [0, 5],
            "the Wanted marker was touched at 5 seconds and the refresh happened at once, not at 60 seconds"
        )
    }

    func testNoRefreshWhileTheDisplaysSleepAndAnImmediateOneOnWaking() async throws {
        let clock = FakeClock(horizon: 20)
        let recorder = RefreshRecorder(clock: clock)
        // The displays sleep from 3 seconds until 10 seconds, during the
        // first 60-second wait.
        let schedule = makeSchedule(
            clock: clock, displaysAsleep: { clock.seconds >= 3 && clock.seconds < 10 }
        )

        try await runUntilTheHorizon(schedule, recorder: recorder)

        XCTAssertEqual(
            recorder.times, [0, 10],
            "no refresh fires between 3 and 10 seconds while the displays sleep, and waking refreshes at once"
        )
    }

    func testNoRefreshAtAllWhileTheDisplaysStartAsleep() async throws {
        let clock = FakeClock(horizon: 12)
        let recorder = RefreshRecorder(clock: clock)
        // The displays are asleep at the start and wake at 8 seconds.
        let schedule = makeSchedule(
            clock: clock, displaysAsleep: { clock.seconds < 8 }
        )

        try await runUntilTheHorizon(schedule, recorder: recorder)

        XCTAssertEqual(
            recorder.times, [8],
            "while the displays sleep the Bar does not refresh even for the first reading; waking at 8 seconds refreshes at once"
        )
    }

    func testLookingThatStartsWhileTheDisplaysSleepWaitsForWaking() async throws {
        let clock = FakeClock(horizon: 15)
        let recorder = RefreshRecorder(clock: clock)
        // The Popup opens at 5 seconds while the displays sleep until 10.
        let schedule = makeSchedule(
            clock: clock,
            popupOpen: { clock.seconds >= 5 },
            displaysAsleep: { clock.seconds < 10 }
        )

        try await runUntilTheHorizon(schedule, recorder: recorder)

        XCTAssertEqual(
            recorder.times, [10],
            "Looking started unseen at 5 seconds, so waking at 10 seconds — not 5 — refreshes at once"
        )
    }

    // MARK: - Helpers

    private func makeSchedule(
        clock: FakeClock,
        // The default Snapshot file sits in a temporary home that is never
        // created, so no Wanted marker exists there: a test that does not
        // pass one must not read the real home folder's marker.
        snapshotFile: SnapshotFile = SnapshotFile(homeDirectory: URL(
            fileURLWithPath: NSTemporaryDirectory()
        ).appendingPathComponent(
            "bar-kit-tests-\(UUID().uuidString)", isDirectory: true
        )),
        popupOpen: @escaping @Sendable () -> Bool = { false },
        displaysAsleep: @escaping @Sendable () -> Bool = { false }
    ) -> RefreshSchedule {
        RefreshSchedule(
            source: "usage-bar",
            snapshotFile: snapshotFile,
            now: { clock.date },
            popupOpen: popupOpen,
            displaysAsleep: displaysAsleep,
            sleep: { try await clock.sleep(seconds: $0) }
        )
    }

    /// Runs the schedule until the fake clock passes its horizon, where the
    /// fake sleeper stops the run the way cancelling a Bar's refresh loop
    /// would. Any other error fails the test.
    private func runUntilTheHorizon(
        _ schedule: RefreshSchedule, recorder: RefreshRecorder
    ) async throws {
        do {
            try await schedule.run { recorder.record() }
            XCTFail("the fake clock's horizon should have stopped the run")
        } catch is CancellationError {
            // The horizon stopped the run, as intended.
        }
    }
}

/// A clock the schedule sleeps against: sleeping advances it by exactly the
/// requested seconds, firing anything scheduled at a second it passes, so a
/// test scripts the Popup opening or the Wanted marker being touched at a
/// chosen moment of a wait. Past the horizon the sleeper throws
/// CancellationError, ending the run without real waiting.
private final class FakeClock: @unchecked Sendable {
    /// The fixed instant the fake clock starts at.
    let start = Date(timeIntervalSince1970: 1_700_000_000)
    /// Seconds past the horizon, sleeping stops the run.
    let horizon: TimeInterval
    /// Seconds the fake clock has advanced from `start`.
    private(set) var seconds: TimeInterval = 0

    private var actions: [(at: TimeInterval, run: () -> Void)] = []

    init(horizon: TimeInterval) {
        self.horizon = horizon
    }

    var date: Date { start.addingTimeInterval(seconds) }

    func schedule(at seconds: TimeInterval, action: @escaping () -> Void) {
        actions.append((at: seconds, run: action))
        actions.sort { $0.at < $1.at }
    }

    func sleep(seconds requested: TimeInterval) throws {
        let target = seconds + requested
        while let next = actions.first, next.at <= target {
            actions.removeFirst()
            seconds = next.at
            next.run()
        }
        seconds = target
        if seconds > horizon { throw CancellationError() }
    }
}

/// Records the fake-clock second of every refresh the schedule calls.
private final class RefreshRecorder: @unchecked Sendable {
    private let clock: FakeClock
    private(set) var times: [TimeInterval] = []

    init(clock: FakeClock) {
        self.clock = clock
    }

    func record() {
        times.append(clock.seconds)
    }
}
