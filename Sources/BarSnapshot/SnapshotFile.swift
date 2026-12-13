import Foundation

/// The Snapshot file a Bar replaces whole after each refresh, and the Wanted
/// marker that says someone on the status page is Looking at it. Both live
/// under `~/.local/state/bars/`, named for the Source. The home folder is
/// passed in (the real one by default), so a test can write into a temporary
/// home; the clock is passed to `isLooking(source:popupOpen:now:)`, so a
/// test fixes the instant instead of waiting.
///
/// Writing is whole-file replacement: the state folder is created when
/// missing, the new Snapshot is written beside the Snapshot file and then
/// renamed over it, so the status page only ever reads a complete file —
/// the old one or the new one, never half of one.
public struct SnapshotFile: Sendable {
    /// The home folder the state folder sits under.
    private let homeDirectory: URL

    public init(homeDirectory: URL = URL(fileURLWithPath: NSHomeDirectory())) {
        self.homeDirectory = homeDirectory
    }

    /// `~/.local/state/bars`, where every Bar's Snapshot file and Wanted
    /// marker live.
    public var stateDirectory: URL {
        homeDirectory
            .appendingPathComponent(".local/state/bars", isDirectory: true)
    }

    /// The Snapshot file for a Source: `~/.local/state/bars/<source>.json`.
    public func url(forSource source: String) -> URL {
        stateDirectory.appendingPathComponent("\(source).json")
    }

    /// The Wanted marker for a Source:
    /// `~/.local/state/bars/<source>.wanted`, touched by the status page
    /// while one of its pages is open.
    public func wantedURL(forSource source: String) -> URL {
        stateDirectory.appendingPathComponent("\(source).wanted")
    }

    /// Replaces the Snapshot's file whole, creating the state folder when
    /// missing. The Snapshot is written to a temporary file beside its
    /// Snapshot file and renamed over it, so a reader never sees half a
    /// file.
    public func write(_ snapshot: Snapshot) throws {
        let fileManager = FileManager.default
        try fileManager.createDirectory(
            at: stateDirectory, withIntermediateDirectories: true
        )
        let destination = url(forSource: snapshot.source)
        let temporary = stateDirectory
            .appendingPathComponent(".\(snapshot.source).json.tmp-\(UUID().uuidString)")
        defer { try? fileManager.removeItem(at: temporary) }

        // The rename over the Snapshot file below is what makes the write
        // whole; writing the temporary file itself needs no atomic option.
        try snapshot.encodedData().write(to: temporary)
        if fileManager.fileExists(atPath: destination.path) {
            try fileManager.replaceItem(
                at: destination, withItemAt: temporary, backupItemName: nil,
                options: [], resultingItemURL: nil
            )
        } else {
            try fileManager.moveItem(at: temporary, to: destination)
        }
    }

    /// How long a Wanted marker stays fresh, in seconds: "changed under
    /// 60 seconds ago" in the Looking rule (see `GLOSSARY.md`).
    static let wantedMarkerFreshness: TimeInterval = 60

    /// How far in the future a Wanted marker may be dated and still count
    /// as just changed, in seconds. Two clocks disagreeing by a few seconds
    /// must not hide a fresh touch, but a marker dated far in the future
    /// would otherwise keep a Bar Looking on the 15-second schedule forever.
    static let futureMarkerAllowance: TimeInterval = 5

    /// Whether someone is Looking at this Source: the Bar's Popup is open,
    /// or its Wanted marker was changed less than 60 seconds before `now`.
    /// A missing marker with a closed Popup is not Looking. A marker dated
    /// a few seconds in the future (clock skew) counts as just changed; one
    /// dated further in the future does not.
    public func isLooking(source: String, popupOpen: Bool, now: Date) -> Bool {
        if popupOpen { return true }
        guard let attributes = try? FileManager.default.attributesOfItem(
            atPath: wantedURL(forSource: source).path
        ),
            let changedAt = attributes[.modificationDate] as? Date
        else { return false }
        let age = now.timeIntervalSince(changedAt)
        return age < Self.wantedMarkerFreshness && age >= -Self.futureMarkerAllowance
    }
}
