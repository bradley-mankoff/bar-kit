import Foundation

/// Tells a running Bar when its settings file changed, so it applies new
/// settings within a few seconds instead of only at launch.
///
/// Two sources watch together, because no one source sees every change:
/// a watcher on the file sees it edited in place, but replacing the file by
/// a rename — as the config command's atomic write does — gives it a new
/// identity that watcher would never see; a watcher on the folder sees the
/// replacement, and reattaches the file watcher to the new file. A burst of
/// changes settles for a moment before the Bar is called, so a write that
/// arrives in several pieces calls it once, once the file is whole.
public final class SettingsFileWatcher: @unchecked Sendable {
    /// The settings file whose changes the Bar is told about.
    public let settingsFile: URL

    private let onChange: () -> Void
    private let queue = DispatchQueue(label: "bar-kit.settings-file-watcher")
    /// The one folder source, on the folder currently watched (see
    /// `watchedFolder`); replaced whenever a nearer folder exists.
    private var folderSource: DispatchSourceFileSystemObject?
    /// The folder currently watched for the settings file being replaced by
    /// a rename: the settings file's folder when it exists, otherwise its
    /// nearest existing parent, so a folder made after `start()` (a fresh
    /// install's first set) is noticed and then watched itself.
    private var watchedFolder: URL?
    private var isWatching = false
    private var fileSource: DispatchSourceFileSystemObject?
    private var pending: DispatchWorkItem?
    /// What the settings file looked like when the Bar was last told about
    /// it, so folder changes that are not this file (its own temporary
    /// neighbour, another file entirely) do not call the Bar.
    private var lastNotifiedStamp: String?
    private let lock = NSLock()

    public init(settingsFile: URL, onChange: @escaping () -> Void) {
        self.settingsFile = settingsFile
        self.onChange = onChange
    }

    /// Starts watching. The Bar is called on a background queue, soon after
    /// the settings file changes.
    public func start() {
        lock.lock()
        guard !isWatching else {
            lock.unlock()
            return
        }
        isWatching = true
        lock.unlock()

        refreshFolderSource()
        reattachFileSource()
        lock.lock()
        lastNotifiedStamp = currentStamp()
        lock.unlock()
    }

    /// Stops watching. No further calls are made.
    public func stop() {
        lock.lock()
        let stopped = [folderSource, fileSource].compactMap { $0 }
        folderSource = nil
        watchedFolder = nil
        isWatching = false
        fileSource = nil
        pending?.cancel()
        pending = nil
        lock.unlock()
        stopped.forEach { $0.cancel() }
    }

    deinit {
        stop()
    }

    /// Watches the nearest existing folder at or above the settings file's
    /// folder, replacing an earlier folder watcher when a nearer folder now
    /// exists. Called at `start()` (when the folder may not exist yet) and
    /// on every folder event (when it may have just been created).
    private func refreshFolderSource() {
        // Keep moving the watch down until it reaches the deepest folder
        // that exists. One step is not enough when several levels are
        // missing at `start()`: the event for the first level can be
        // handled before the deepest level exists, leaving the watch on
        // an intermediate folder that never sees renames inside the
        // settings file's own folder. Re-checking after each install
        // also catches a deeper folder made while this one was being
        // installed, whose creation event the new source may have missed
        // before it resumed.
        while true {
            let folder = nearestExistingFolder(atOrAbove: settingsFile.deletingLastPathComponent())
            lock.lock()
            let alreadyWatching = watchedFolder == folder && folderSource != nil
            lock.unlock()
            guard !alreadyWatching else { return }

            guard let source = makeSource(for: folder) else { return }
            source.setEventHandler { [weak self] in
                self?.handleChange()
            }
            lock.lock()
            let stillWatching = isWatching
            let previous = folderSource
            folderSource = source
            watchedFolder = folder
            lock.unlock()
            previous?.cancel()
            guard stillWatching else {
                source.cancel()
                return
            }
            source.resume()
            if nearestExistingFolder(atOrAbove: settingsFile.deletingLastPathComponent()) == folder {
                return
            }
        }
    }

    /// The nearest folder at or above `folder` that exists now, walking up
    /// to the root in the worst case.
    private func nearestExistingFolder(atOrAbove folder: URL) -> URL {
        var candidate = folder
        while !FileManager.default.fileExists(atPath: candidate.path) {
            let parent = candidate.deletingLastPathComponent()
            if parent.path == candidate.path { break }
            candidate = parent
        }
        return candidate
    }

    /// Watches the settings file as it exists now for edits in place,
    /// replacing any earlier file watcher.
    private func reattachFileSource() {
        lock.lock()
        let previous = fileSource
        fileSource = nil
        lock.unlock()
        previous?.cancel()

        guard let newSource = makeSource(for: settingsFile) else { return }
        newSource.setEventHandler { [weak self] in
            self?.handleChange()
        }
        lock.lock()
        fileSource = newSource
        let stillWatching = isWatching
        lock.unlock()
        if stillWatching {
            newSource.resume()
        } else {
            newSource.cancel()
        }
    }

    /// One file-system source on a file or folder, closing its descriptor
    /// when the source is cancelled.
    private func makeSource(
        for url: URL
    ) -> DispatchSourceFileSystemObject? {
        let descriptor = open(url.path, O_RDONLY)
        guard descriptor >= 0 else { return nil }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor,
            eventMask: [.write, .rename, .delete, .attrib],
            queue: queue
        )
        source.setCancelHandler {
            close(descriptor)
        }
        return source
    }

    /// What the settings file is right now — its identity, size and exact
    /// modification time — or "missing" when it is not there.
    private func currentStamp() -> String {
        var stamp = stat()
        guard stat(settingsFile.path, &stamp) == 0 else { return "missing" }
        return "\(stamp.st_ino):\(stamp.st_size):\(stamp.st_mtimespec.tv_sec).\(stamp.st_mtimespec.tv_nsec)"
    }

    /// A watched folder or the file itself reported a change. Either way the
    /// watches themselves may now be stale: a nearer folder may have appeared
    /// (refresh the folder watch), and replacing the file by a rename leaves
    /// the file watcher on the old file's identity, giving it only a delete
    /// (reattach to the file as it is now), or nothing watches the replacement
    /// and later changes go unseen. Then tell the Bar, once the burst settles.
    private func handleChange() {
        refreshFolderSource()
        reattachFileSource()
        scheduleChangeNotification()
    }

    /// Settles a burst of changes into one call a moment later, so the Bar
    /// reads the settings file once it is whole.
    private func scheduleChangeNotification() {
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            let stamp = self.currentStamp()
            self.lock.lock()
            let changed = stamp != self.lastNotifiedStamp
            if changed { self.lastNotifiedStamp = stamp }
            self.lock.unlock()
            if changed { self.onChange() }
        }
        lock.lock()
        pending?.cancel()
        pending = work
        lock.unlock()
        queue.asyncAfter(deadline: .now() + 0.25, execute: work)
    }
}
