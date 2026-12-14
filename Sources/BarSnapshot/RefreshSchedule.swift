import Foundation

/// How often a Bar refreshes, owning the waiting itself: every 15 seconds
/// while someone is Looking, every 60 seconds otherwise, at once when
/// Looking starts, and not at all while the displays sleep. A Bar hands its
/// reading to `run(refresh:)` and the schedule calls it on that cadence, so
/// no Bar can refresh on its own interval instead. The schedule caches
/// nothing and enforces no limit of its own on what a refresh does: it
/// calls the Bar's refresh closure on the cadence above — every 15
/// seconds while someone is Looking, even though that is well under a
/// minute — and what that closure reads or asks is the Bar's own affair.
///
/// The schedule reads Looking itself, from the Popup-open signal the Bar
/// passes in and the Wanted marker `SnapshotFile` checks against the
/// injected clock, and it watches the displays-asleep signal the same way.
/// While it waits it re-checks those signals every second, so a Popup that
/// opens, a Wanted marker that is touched, or the displays waking cut the
/// pending wait short: Looking starting refreshes at once instead of up to
/// 60 seconds late, the displays falling asleep abandons the wait with no
/// refresh, and waking from asleep refreshes at once. The Bar passes the
/// Popup-open and displays-asleep readings in because BarSnapshot is
/// Foundation only — a Bar knows its Popup from its own window and the
/// displays from the workspace notices it already watches; a test passes
/// readings from a fake clock instead. The clock, the home folder (through
/// `SnapshotFile`) and the sleeper are likewise injected, so tests run with
/// no real waiting and no real home.
///
/// `run(refresh:)` never returns on its own: it refreshes, waits, and
/// refreshes again until the task running it is cancelled (the sleeper
/// throws CancellationError), which `run` rethrows to the caller.
public struct RefreshSchedule: Sendable {
    /// The interval while someone is Looking, in seconds.
    public static let intervalWhileLooking: TimeInterval = 15
    /// The interval while nobody is Looking, in seconds.
    public static let intervalWhileNotLooking: TimeInterval = 60

    /// How often the waiting schedule re-checks Looking and the displays
    /// while a wait is pending, in seconds. One second keeps "at once" to
    /// at most a second late at the cost of one cheap reading a second.
    static let signalCheckInterval: TimeInterval = 1

    /// The Source whose Wanted marker the Looking check reads.
    private let source: String
    /// Where the Snapshot file and Wanted marker live.
    private let snapshotFile: SnapshotFile
    /// The clock Looking is checked against.
    private let now: @Sendable () -> Date
    /// Whether the Bar's Popup is open right now.
    private let popupOpen: @Sendable () -> Bool
    /// Whether the displays are asleep right now.
    private let displaysAsleep: @Sendable () -> Bool
    /// Waits the given seconds. The real one is `Task.sleep`, which throws
    /// CancellationError when the run is cancelled; a test's advances a
    /// fake clock instead.
    private let sleep: @Sendable (TimeInterval) async throws -> Void

    public init(
        source: String,
        snapshotFile: SnapshotFile = SnapshotFile(),
        now: @escaping @Sendable () -> Date = { Date() },
        popupOpen: @escaping @Sendable () -> Bool = { false },
        displaysAsleep: @escaping @Sendable () -> Bool = { false },
        sleep: @escaping @Sendable (TimeInterval) async throws -> Void = { seconds in
            try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
        }
    ) {
        self.source = source
        self.snapshotFile = snapshotFile
        self.now = now
        self.popupOpen = popupOpen
        self.displaysAsleep = displaysAsleep
        self.sleep = sleep
    }

    /// Refreshes the Bar on the schedule, forever until cancelled: at once
    /// (once the displays are awake), then every 15 seconds while someone
    /// is Looking and every 60 seconds otherwise, at once when Looking
    /// starts mid-wait, and not at all while the displays sleep — waking
    /// refreshes at once, whether or not Looking started unseen while the
    /// displays slept. The Label follows this same schedule — a Bar does
    /// not refresh its Label more often — because each menu bar redraw
    /// costs about 35 to 40 milliseconds of CPU per display, so the
    /// reading behind its Snapshot file is the only reading it makes.
    public func run(refresh: @escaping @Sendable () async -> Void) async throws {
        while true {
            // While the displays sleep there is no refresh at all. Poll the
            // signal until they wake, then fall through to the refresh a
            // wake is owed at once.
            while displaysAsleep() {
                try await sleep(Self.signalCheckInterval)
            }

            await refresh()

            // Someone may have started Looking (or the displays slept)
            // during the refresh, so the wait is measured from the readings
            // after it. A refresh that just finished owes no second one at
            // once for a Popup opened during it; the 15-second wait below
            // is the cadence it earns.
            let looking = isLookingNow()
            let interval = looking
                ? Self.intervalWhileLooking
                : Self.intervalWhileNotLooking

            // Wait the interval in slices, re-checking the signals each
            // slice. Looking starting or the displays falling asleep cuts
            // the wait short and returns to the top of the loop, which
            // refreshes at once if awake (Looking started) or waits for
            // waking first if asleep. Looking stopping does not cut a
            // 15-second wait short; the next wait is the 60-second one.
            var waited: TimeInterval = 0
            while waited < interval {
                let slice = min(Self.signalCheckInterval, interval - waited)
                try await sleep(slice)
                waited += slice
                if displaysAsleep() { break }
                if !looking && isLookingNow() { break }
            }
        }
    }

    /// Whether someone is Looking right now: the Popup is open, or the
    /// Wanted marker was changed under 60 seconds ago by the injected clock.
    private func isLookingNow() -> Bool {
        snapshotFile.isLooking(
            source: source, popupOpen: popupOpen(), now: now()
        )
    }
}
