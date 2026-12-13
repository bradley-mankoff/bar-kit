import Foundation
import XCTest

/// The seam is the Swift toolchain the package is built with: bar-kit must
/// build on a Mac with only the Command Line Tools, so its SwiftUI target
/// uses ObservableObject-era SwiftUI and no SwiftUI macros (State, Entry,
/// Preview and the like ship their plugin only inside Xcode.app). This test
/// builds the package with that toolchain, as archon-bar's
/// CommandLineToolsTests does; skipped on a Mac without them.
final class CommandLineToolsTests: XCTestCase {
    /// This file's folder, the package's, and the repo the package sits in.
    private let repoFolder = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()  // CommandLineToolsTests
        .deletingLastPathComponent()  // Tests
        .deletingLastPathComponent()  // the repo

    /// Where the Command Line Tools install, the toolchain with no Xcode.app behind it.
    private let commandLineTools = URL(
        fileURLWithPath: "/Library/Developer/CommandLineTools"
    )

    func testThePackageBuildsWithOnlyTheCommandLineTools() throws {
        guard FileManager.default.fileExists(
            atPath: commandLineTools.appendingPathComponent("usr/bin/swift").path
        ) else {
            throw XCTSkip("this Mac has no Command Line Tools to build with")
        }
        let scratch = URL(fileURLWithPath: NSTemporaryDirectory()).resolvingSymlinksInPath()
            .appendingPathComponent("bar-kit-clt-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: scratch) }

        let build = try runCommand(
            "/usr/bin/xcrun",
            [
                "swift", "build",
                "--package-path", repoFolder.path,
                "--scratch-path", scratch.path,
            ],
            developer: commandLineTools
        )

        XCTAssertEqual(build.status, 0, "the build failed:\n\(build.output)")
    }
}

/// Runs one command with the given toolchain as DEVELOPER_DIR, and returns its exit status
/// and everything it printed.
private func runCommand(
    _ executable: String, _ arguments: [String], developer: URL
) throws -> (status: Int32, output: String) {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: executable)
    process.arguments = arguments
    var environment = ProcessInfo.processInfo.environment
    environment["DEVELOPER_DIR"] = developer.path
    process.environment = environment
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = pipe
    try process.run()
    let output = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return (process.terminationStatus, String(decoding: output, as: UTF8.self))
}
