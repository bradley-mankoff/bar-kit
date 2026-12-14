import Foundation

/// The one whole-file writer both file writers in this module use: the
/// Snapshot file (`SnapshotFile.write`) and a Bar's settings file (the
/// `set` in `SettingsConfigCommand.run`). Foundation only, like the rest
/// of this module, and internal: a Bar crosses this seam only through
/// those two public writers, never directly.
///
/// The destination's folder is created when missing, the new bytes are
/// written to a temporary file beside the destination, and that file is
/// renamed over the destination. Renaming within one folder is the
/// atomic replace: a reader sees the old file whole or the new file
/// whole, never half of either, and a failed write leaves the old file
/// as it was and no temporary file behind.
enum AtomicFileWrite {
    static func write(_ data: Data, to destination: URL) throws {
        let folder = destination.deletingLastPathComponent()
        try FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: true
        )
        let temporary = folder.appendingPathComponent(
            ".\(destination.lastPathComponent).tmp-\(UUID().uuidString)"
        )
        defer { try? FileManager.default.removeItem(at: temporary) }
        try data.write(to: temporary, options: [.withoutOverwriting])
        guard rename(temporary.path, destination.path) == 0 else {
            // Keep rename's own error: the caller (a Bar saving its file)
            // should learn why the replace failed, not just that it did.
            let failure = Int(errno)
            throw NSError(domain: NSPOSIXErrorDomain, code: failure)
        }
    }
}
