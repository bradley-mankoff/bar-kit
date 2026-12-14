import Foundation
import XCTest
import BarSnapshot

/// The seam is `SettingsFileWatcher`: a Bar starts it on its settings file
/// and it calls the Bar back when that file changes — in place, by a
/// rename replacing it, when its folder is created after the watcher
/// started, and after several such replacements. These tests cross only
/// that watcher interface and read back the calls it made, waiting for
/// each call rather than sleeping a fixed time.
final class SettingsFileWatcherTests: XCTestCase {
    func testTheSettingsFileWatcherCallsTheBarWhenTheSettingsFileChanges() throws {
        let folder = try SettingsConfigCommandTests.makeTemporaryFolder(prefixed: "bar-kit-settings")
        defer { try? FileManager.default.removeItem(at: folder) }
        let settingsFile = folder.appendingPathComponent("settings.json")
        try Data("{}".utf8).write(to: settingsFile)

        let calls = CallCount()
        let watcher = SettingsFileWatcher(settingsFile: settingsFile) { calls.increment() }
        watcher.start()
        defer { watcher.stop() }

        try Data(#"{"values":{"refreshSeconds":600}}"#.utf8).write(to: settingsFile)
        XCTAssertTrue(
            wait { calls.value > 0 },
            "the watcher calls the Bar within a few seconds of the file changing"
        )
    }

    func testTheSettingsFileWatcherCallsTheBarWhenTheFileIsReplacedByARename() throws {
        let folder = try SettingsConfigCommandTests.makeTemporaryFolder(prefixed: "bar-kit-settings")
        defer { try? FileManager.default.removeItem(at: folder) }
        let settingsFile = folder.appendingPathComponent("settings.json")
        try Data("{}".utf8).write(to: settingsFile)

        let calls = CallCount()
        let watcher = SettingsFileWatcher(settingsFile: settingsFile) { calls.increment() }
        watcher.start()
        defer { watcher.stop() }

        // Replacing a file by a rename gives it a new identity; a watcher
        // holding the old file alone would never see this.
        let replacement = folder.appendingPathComponent("settings.json.tmp")
        try Data(#"{"values":{"refreshSeconds":900}}"#.utf8).write(to: replacement)
        XCTAssertEqual(rename(replacement.path, settingsFile.path), 0)
        XCTAssertTrue(
            wait { calls.value > 0 },
            "the watcher calls the Bar when the settings file is replaced by a rename"
        )
        // A watcher still holding the replaced file would miss this edit;
        // the folder watcher must have reattached to the new file.
        let afterRename = calls.value
        try Data(#"{"values":{"refreshSeconds":1200}}"#.utf8).write(to: settingsFile)
        XCTAssertTrue(
            wait { calls.value > afterRename },
            "the watcher calls the Bar again when the renamed file is then edited in place"
        )
    }

    func testTheSettingsFileWatcherCallsTheBarWhenItsFolderIsCreatedAfterStart() throws {
        let parent = try SettingsConfigCommandTests.makeTemporaryFolder(prefixed: "bar-kit-settings")
        defer { try? FileManager.default.removeItem(at: parent) }
        let folder = parent.appendingPathComponent("not-yet-created", isDirectory: true)
        let settingsFile = folder.appendingPathComponent("settings.json")

        let calls = CallCount()
        let watcher = SettingsFileWatcher(settingsFile: settingsFile) { calls.increment() }
        watcher.start()
        defer { watcher.stop() }

        // A fresh install: the folder and file appear only on the first set.
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: settingsFile)
        XCTAssertTrue(
            wait { calls.value > 0 },
            "the watcher calls the Bar when the settings file is first created in a folder made after start"
        )
        let afterCreate = calls.value
        try Data(#"{"values":{"refreshSeconds":900}}"#.utf8).write(to: settingsFile)
        XCTAssertTrue(
            wait { calls.value > afterCreate },
            "the watcher keeps calling the Bar for later edits in that folder"
        )
    }

    func testTheSettingsFileWatcherKeepsCallingTheBarWhenTwoFolderLevelsAreMissingAtStart() throws {
        let parent = try SettingsConfigCommandTests.makeTemporaryFolder(prefixed: "bar-kit-settings")
        defer { try? FileManager.default.removeItem(at: parent) }
        // Neither level exists when the watcher starts: the settings file
        // is a/b/settings.json under an existing folder.
        let folder = parent
            .appendingPathComponent("a", isDirectory: true)
            .appendingPathComponent("b", isDirectory: true)
        let settingsFile = folder.appendingPathComponent("settings.json")

        let calls = CallCount()
        let watcher = SettingsFileWatcher(settingsFile: settingsFile) { calls.increment() }
        watcher.start()
        defer { watcher.stop() }

        // Several sets, each replacing the file whole by a rename beside
        // it, as the config command's atomic write does. The watcher must
        // call the Bar for every one, not only the first.
        for value in [600, 900, 1200] {
            let before = calls.value
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let replacement = folder.appendingPathComponent(".settings.json.tmp-\(UUID().uuidString)")
            try Data("{\"values\":{\"refreshSeconds\":\(value)}}".utf8).write(to: replacement)
            XCTAssertEqual(rename(replacement.path, settingsFile.path), 0)
            XCTAssertTrue(
                wait { calls.value > before },
                "the watcher calls the Bar for the set to \(value) seconds, with two folder levels missing at start"
            )
        }
        // And an in-place edit after those renames still reaches the Bar:
        // the file watcher must have reattached to the replaced file.
        let afterRenames = calls.value
        try Data(#"{"values":{"refreshSeconds":1500}}"#.utf8).write(to: settingsFile)
        XCTAssertTrue(
            wait { calls.value > afterRenames },
            "the watcher calls the Bar when the renamed file is then edited in place"
        )
    }

    // MARK: - Helpers

    /// Polls until the condition holds or a few seconds pass, so a watcher
    /// test waits for the Bar's call rather than sleeping a fixed time.
    private func wait(until condition: @escaping () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(5)
        while Date() < deadline {
            if condition() { return true }
            Thread.sleep(forTimeInterval: 0.05)
        }
        return condition()
    }

    private final class CallCount: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        var value: Int {
            lock.lock(); defer { lock.unlock() }
            return count
        }
        func increment() {
            lock.lock(); count += 1; lock.unlock()
        }
    }
}
