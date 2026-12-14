import Foundation

/// The one lookup of the Examples folder at the package root, shared by
/// every test target that reads the Example snapshots and settings from
/// the source tree, so an Example is read from the same files whichever
/// renderer a test targets. Reached from this file, which sits in
/// `Tests/TestSupport` as each test file sits in its own folder under
/// `Tests`, so the same three steps up reach the package root.
public enum ExamplesFolder {
    /// The Examples folder at the package root.
    public static let folder = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()  // TestSupport
        .deletingLastPathComponent()  // Tests
        .deletingLastPathComponent()  // the package root
        .appendingPathComponent("Examples", isDirectory: true)
}
