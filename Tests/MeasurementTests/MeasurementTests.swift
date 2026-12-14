import Foundation
import XCTest

/// The seam is measurement: these tests run bar-kit's measurement script with
/// stand-ins on PATH for the commands it reaches outside the package (the
/// Swift toolchain, footprint, codesign, sysctl and sw_vers), and read back
/// the results file it writes and the log of what it launched. The stand-in
/// BarKitHost binary records its own pid and then sleeps, so a test can tell
/// whether the script quit what it launched. The real measurement — building
/// the Host app in release and taking footprint numbers on this Mac — is run
/// by a person after landing, not by a test.
private let hostFootprint = "52 MB"
private let usageFootprint = "40 MB"
private let archonFootprint = "43 MB"
private let memoryFootprint = "20 MB"

/// This file's folder, the Tests folder's, and the package root.
private let packageFolder = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()  // MeasurementTests
    .deletingLastPathComponent()  // Tests
    .deletingLastPathComponent()  // the package root

/// A stand-in at one edge of the system: a command that writes down how it was called.
private func writeStub(at path: URL, _ body: String) throws {
    try FileManager.default.createDirectory(
        at: path.deletingLastPathComponent(), withIntermediateDirectories: true
    )
    try ("#!/bin/sh\n" + body + "\n").write(to: path, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes(
        [.posixPermissions: 0o755], ofItemAtPath: path.path
    )
}

/// One temporary Mac: a bin folder of stand-ins and the folders the script
/// builds and writes into.
private struct TemporaryMac {
    let root: URL
    let bin: URL
    let logs: URL
    let build: URL
    let results: URL
    let runs: URL

    init() throws {
        root = URL(fileURLWithPath: NSTemporaryDirectory()).resolvingSymlinksInPath()
            .appendingPathComponent("bar-kit-measure-\(UUID().uuidString)")
        bin = root.appendingPathComponent("bin")
        logs = root.appendingPathComponent("logs")
        build = root.appendingPathComponent("build")
        results = root.appendingPathComponent("results/host-app-memory.md")
        runs = root.appendingPathComponent("launched-pids")
        for folder in [bin, logs] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }

        // Swift, as far as the script can tell: a build leaves the BarKitHost
        // product in the scratch path's release folder. The stand-in product
        // records the pid it was launched with, then sleeps until quit.
        try writeStub(
            at: bin.appendingPathComponent("swift"),
            """
            printf '%s\\n' "$*" >> "\(logs.appendingPathComponent("swift").path)"
            scratch=
            previous=
            for argument in "$@"; do
            \tcase $previous in --scratch-path) scratch=$argument ;; esac
            \tprevious=$argument
            done
            [ -n "$scratch" ] || exit 1
            mkdir -p "$scratch/release"
            printf '#!/bin/sh\\nprintf "%%s\\\\n" $$ >> "$MEASURE_RUNS_FILE"\\nexec sleep 300\\n' > "$scratch/release/BarKitHost"
            chmod +x "$scratch/release/BarKitHost"
            """
        )

        // footprint, as far as the script can tell: the summary line it
        // reads, with a known footprint for each process it is asked about.
        try writeStub(
            at: bin.appendingPathComponent("footprint"),
            """
            printf '%s\\n' "$*" >> "\(logs.appendingPathComponent("footprint").path)"
            case " $* " in
            *" UsageBar "*) echo "UsageBar [111]:  64-bit    Footprint: \(usageFootprint) (16384 bytes per page)" ;;
            *" ArchonBar "*) echo "ArchonBar [222]:  64-bit    Footprint: \(archonFootprint) (16384 bytes per page)" ;;
            *" MemoryBar "*) echo "MemoryBar [333]:  64-bit    Footprint: \(memoryFootprint) (16384 bytes per page)" ;;
            *) echo "BarKitHost [444]:  64-bit    Footprint: \(hostFootprint) (16384 bytes per page)" ;;
            esac
            """
        )

        try writeStub(
            at: bin.appendingPathComponent("codesign"),
            """
            printf '%s\\n' "$*" >> "\(logs.appendingPathComponent("codesign").path)"
            """
        )

        try writeStub(
            at: bin.appendingPathComponent("sysctl"),
            """
            case "$*" in
            *hw.model*) echo "MacBookPro18,2" ;;
            *brand_string*) echo "Apple M1 Max" ;;
            *) echo "stub" ;;
            esac
            """
        )

        try writeStub(
            at: bin.appendingPathComponent("sw_vers"),
            """
            case "$*" in
            *-productVersion*) echo "27.2.1" ;;
            *-buildVersion*) echo "26B131" ;;
            *) echo "stub" ;;
            esac
            """
        )
    }

    /// The measurement script in this package.
    var script: URL { packageFolder.appendingPathComponent("scripts/measure-host-app.sh") }

    /// The PATH a shell running the script on this Mac has: the stand-ins
    /// first, then the system folders.
    var path: String { "\(bin.path):/usr/bin:/bin:/usr/sbin:/sbin" }

    /// Runs the measurement script with short settles: zero would quit a
    /// stand-in Host app before its shell has started and recorded its pid,
    /// so the settle is a second and the all-opened extra is zero (the
    /// stand-in opens nothing, so there is nothing extra to wait for).
    @discardableResult
    func measure() throws -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = [script.path]
        process.currentDirectoryURL = root
        process.environment = [
            "HOME": root.path,
            "PATH": path,
            "MEASURE_RESULTS_FILE": results.path,
            "MEASURE_BUILD_DIR": build.path,
            "MEASURE_SETTLE_SECONDS": "1",
            "MEASURE_ALL_OPEN_EXTRA_SECONDS": "0",
            "MEASURE_RUNS_FILE": runs.path,
        ]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = output
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }

    /// What a stand-in was called with, one call a line. A stand-in never run
    /// leaves no log.
    func calls(_ name: String) throws -> [String] {
        let path = logs.appendingPathComponent(name)
        guard let text = try? String(contentsOf: path, encoding: .utf8) else { return [] }
        return text.split(separator: "\n").map(String.init)
    }

    /// The pids the stand-in Host app says it was launched with, one a line.
    var launchedPids: [pid_t] {
        guard let text = try? String(contentsOf: runs, encoding: .utf8) else { return [] }
        return text.split(separator: "\n").compactMap { pid_t(String($0)) }
    }

    /// Takes down any stand-in Host app a failed measurement left sleeping,
    /// so a test never leaves processes behind.
    func killLaunched() {
        for pid in launchedPids {
            Darwin.kill(pid, SIGTERM)
        }
    }

    func remove() {
        killLaunched()
        try? FileManager.default.removeItem(at: root)
    }
}

final class MeasurementTests: XCTestCase {
    /// The results file holds every row the measurement takes: the Host app
    /// with its menus closed, with each menu open, and with all three opened
    /// once each; the one-item app closed and open; and the three Bars
    /// running today — under the date, the Mac's model and the macOS version.
    func testTheResultsFileHoldsEveryRowWithTheMacAndMacOSVersion() throws {
        let mac = try TemporaryMac()
        defer { mac.remove() }

        let result = try mac.measure()
        XCTAssertEqual(result.status, 0, result.output)

        let results = try String(contentsOf: mac.results, encoding: .utf8)
        XCTAssertTrue(
            results.contains("MacBookPro18,2") && results.contains("Apple M1 Max"),
            "the Mac's model is in the results file:\n\(results)"
        )
        XCTAssertTrue(
            results.contains("27.2.1") && results.contains("26B131"),
            "the macOS version is in the results file:\n\(results)"
        )
        for row in [
            "three Bars | closed | \(hostFootprint)",
            "three Bars | usage-bar open | \(hostFootprint)",
            "three Bars | archon-bar open | \(hostFootprint)",
            "three Bars | memory-bar open | \(hostFootprint)",
            "three Bars | all three opened once each | \(hostFootprint)",
            "one Bar | closed | \(hostFootprint)",
            "one Bar | usage-bar open | \(hostFootprint)",
            "UsageBar | running today | \(usageFootprint)",
            "ArchonBar | running today | \(archonFootprint)",
            "MemoryBar | running today | \(memoryFootprint)",
            "Today's three Bars total: 103 MB",  // 40 + 43 + 20, the stand-ins' figures above
        ] {
            XCTAssertTrue(results.contains(row), "the results file holds the row '\(row)':\n\(results)")
        }
    }

    /// The script builds the Host app in release and launches it from
    /// LSUIElement bundles in its build folder, never as a login item.
    func testTheScriptBuildsReleaseLSUIElementBundlesInItsBuildFolder() throws {
        let mac = try TemporaryMac()
        defer { mac.remove() }

        let result = try mac.measure()
        XCTAssertEqual(result.status, 0, result.output)

        XCTAssertFalse(
            try mac.calls("swift").filter({ $0.contains("build") && $0.contains("release") }).isEmpty,
            "the Host app is built in release"
        )
        for app in ["BarKitHostThree.app", "BarKitHostOne.app"] {
            let info = mac.build.appendingPathComponent("apps/\(app)/Contents/Info.plist")
            let plist = try String(contentsOf: info, encoding: .utf8)
            XCTAssertTrue(
                plist.contains("<key>LSUIElement</key><true/>"),
                "\(app) is an LSUIElement bundle, launched from the build folder:\n\(plist)"
            )
        }
    }

    /// The script launches each state to measure it and quits what it
    /// launched: no stand-in Host app is left sleeping afterwards.
    func testTheScriptQuitsWhatItLaunched() throws {
        let mac = try TemporaryMac()
        defer { mac.remove() }

        let result = try mac.measure()
        XCTAssertEqual(result.status, 0, result.output)

        let launched = mac.launchedPids
        XCTAssertEqual(launched.count, 7, "seven launches were measured: closed, three opens, all opened, and the one-item app twice")
        for pid in launched {
            XCTAssertNotEqual(
                Darwin.kill(pid, 0), 0,
                "the launched Host app pid \(pid) was quit by the script"
            )
        }
    }

}
