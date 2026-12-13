// swift-tools-version: 5.9
import PackageDescription

// bar-kit: the shared Swift package behind the three menu bar apps (usage-bar,
// archon-bar, memory-bar). BarSnapshot is Foundation only, so a Bar's
// <source>-snapshot command can link it alone and start without SwiftUI.
// BarKitUI is the SwiftUI renderer, filled in by later Beads.
let package = Package(
    name: "bar-kit",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "BarSnapshot", targets: ["BarSnapshot"]),
        .library(name: "BarKitUI", targets: ["BarKitUI"]),
    ],
    targets: [
        .target(name: "BarSnapshot", path: "Sources/BarSnapshot"),
        .target(name: "BarKitUI", dependencies: ["BarSnapshot"], path: "Sources/BarKitUI"),
        .testTarget(
            name: "BarSnapshotTests", dependencies: ["BarSnapshot"],
            path: "Tests/BarSnapshotTests"
        ),
        // The build is its own seam: these tests build the package with only the
        // Command Line Tools, so a source that uses a SwiftUI macro fails there.
        .testTarget(name: "CommandLineToolsTests", path: "Tests/CommandLineToolsTests"),
        // The install seam: these tests run the shared install script on a
        // temporary Mac with stand-ins for swift, codesign and launchctl.
        .testTarget(name: "InstallTests", path: "Tests/InstallTests"),
    ]
)
