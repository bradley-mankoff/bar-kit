// swift-tools-version: 5.9
import PackageDescription

// bar-kit: the shared Swift package behind the three menu bar apps (usage-bar,
// archon-bar, memory-bar). BarSnapshot is Foundation only, so a Bar's
// <source>-snapshot command can link it alone and start without SwiftUI.
// BarKitUI is the SwiftUI renderer: a model object a Bar hands each new
// Snapshot to, the menu bar Label view, and the Popup view.
let package = Package(
    name: "bar-kit",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "BarSnapshot", targets: ["BarSnapshot"]),
        .library(name: "BarKitUI", targets: ["BarKitUI"]),
        // No BarKitDemo product: the demo harness below is an executable
        // target inside this repository only, so a Bar depending on bar-kit
        // never sees it, and `swift run BarKitDemo` still works here.
    ],
    targets: [
        .target(name: "BarSnapshot", path: "Sources/BarSnapshot"),
        .target(name: "BarKitUI", dependencies: ["BarSnapshot"], path: "Sources/BarKitUI"),
        // The demo harness: a window (or, with --capture-video, still frames)
        // showing the Popup drawing the three Example snapshots, driven
        // through the model exactly as a Bar's Popup is. Nothing internal
        // is shown; it exists so the renderer can be judged by eye.
        .executableTarget(
            name: "BarKitDemo", dependencies: ["BarKitUI", "BarSnapshot"],
            path: "Sources/BarKitDemo"
        ),
        // Shared test support: the one Examples-folder lookup every test
        // target that reads an Example snapshot or settings document uses.
        .target(name: "TestSupport", path: "Tests/TestSupport"),
        .testTarget(
            name: "BarSnapshotTests", dependencies: ["BarSnapshot", "TestSupport"],
            path: "Tests/BarSnapshotTests"
        ),
        // The renderer seam: these tests cross the interfaces a Bar crosses —
        // the model it hands Snapshots to, the Label image MenuBarExtra
        // draws, and the Popup rendered to an image.
        .testTarget(
            name: "BarKitUITests", dependencies: ["BarKitUI", "TestSupport"],
            path: "Tests/BarKitUITests"
        ),
        // The build is its own seam: these tests build the package with only the
        // Command Line Tools, so a source that uses a SwiftUI macro fails there.
        .testTarget(name: "CommandLineToolsTests", path: "Tests/CommandLineToolsTests"),
        // The install seam: these tests run the shared install script on a
        // temporary Mac with stand-ins for swift, codesign and launchctl.
        .testTarget(name: "InstallTests", path: "Tests/InstallTests"),
    ]
)
