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
        try AtomicFileWrite.write(
            snapshot.encodedData(),
            to: url(forSource: snapshot.source)
        )
    }

    /// Replaces the Snapshot file whole with a Bar's own encoded Snapshot,
    /// creating the state folder when missing. The bytes are checked by
    /// decoding them as a Snapshot, then written exactly as given, so extra
    /// fields the Bar put in its document (such as usage-bar's piProviders
    /// on a meters section) reach the file unchanged: re-encoding the
    /// decoded Snapshot would drop them. Use this writer when the Bar's
    /// document carries its own fields, and `write(_:)` when it does not.
    /// Bytes that do not decode as a Snapshot, or that are a Snapshot for
    /// a different Source, are refused with `EncodedSnapshotRefusal`
    /// before anything is written; a wrong schema is refused with
    /// `SnapshotSchemaError` instead (see that type).
    public func write(encoded: Data, forSource source: String) throws {
        let snapshot: Snapshot
        do {
            snapshot = try Snapshot.decode(encoded)
        } catch let error as SnapshotSchemaError {
            // A wrong schema already refuses in one plain sentence naming
            // both schemas (see SnapshotSchemaError); keep that refusal and
            // its type rather than wrapping it in this writer's words.
            throw error
        } catch {
            throw EncodedSnapshotRefusal.undecodable(source: source)
        }
        guard snapshot.source == source else {
            throw EncodedSnapshotRefusal.sourceMismatch(
                expected: source, actual: snapshot.source
            )
        }
        try AtomicFileWrite.write(encoded, to: url(forSource: source))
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

/// Why `SnapshotFile.write(encoded:forSource:)` refused a Bar's encoded
/// document before writing anything: the bytes did not decode as a
/// Snapshot for a given Source (`.undecodable(source:)`), or they were a
/// Snapshot for a different Source (`.sourceMismatch(expected:actual:)`).
/// Its `message` is one plain sentence computed from those facts, so a
/// caller can show the refusal as it stands. A wrong schema is not refused
/// this way: `Snapshot.decode` throws `SnapshotSchemaError`, whose message
/// already names both schemas.
public enum EncodedSnapshotRefusal: Error, Equatable, Sendable {
    case undecodable(source: String)
    case sourceMismatch(expected: String, actual: String)

    public var message: String {
        switch self {
        case .undecodable(let source):
            "The encoded document could not be read as a \(Snapshot.schema) Snapshot for \"\(source)\"."
        case .sourceMismatch(let expected, let actual):
            "Expected a Snapshot for \"\(expected)\", but the encoded document's source was \"\(actual)\"."
        }
    }
}

extension EncodedSnapshotRefusal: LocalizedError {
    public var errorDescription: String? { message }
}
