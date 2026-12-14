import Foundation
import XCTest

/// The seam is installation: these tests run bar-kit's shared install script on a
/// temporary Mac, with stand-ins on PATH for the commands install reaches outside
/// the Bar's checkout (the Swift toolchain, codesign and launchd), and read back
/// the app bundle, the login job, the commands in ~/.local/bin and what install
/// asked of launchd. Nothing here looks inside the script, and the live launchd
/// is never called: the stand-in answers every `launchctl` call. This is the
/// seam archon-bar's InstallTests proved for its own install.sh.
private let appName = "TestBar"
private let label = "com.example.test-bar"
private let commandName = "test-bar-snapshot"

/// An older install a Bar names for removal: its login job label and its app,
/// as a file name inside ~/Applications.
private struct OlderInstall {
    let label: String
    let appFileName: String
    static let old = OlderInstall(
        label: "com.example.test-bar-old", appFileName: "OldTestBar.app"
    )
    static let older = OlderInstall(
        label: "com.example.test-bar-older", appFileName: "OlderTestBar.app"
    )
    static let all: [OlderInstall] = [.old, .older]
}

/// Where the launchd stand-in remembers the jobs it has loaded, one label a line.
private let loadedJobsFile = ".launchctl-loaded"
/// Where the launchd stand-in counts down a delayed bootout: launchd returning
/// from bootout before the job is actually gone, as it does on a real Mac.
private let pendingBootoutFile = ".launchctl-pending"

/// This file's folder, the Tests folder's, and the package root.
private let packageFolder = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()  // InstallTests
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

/// One temporary Mac: a HOME with the files a Mac already has, a fake Bar checkout
/// for the script to build, and a bin folder whose commands answer for the Swift
/// toolchain, codesign and launchd. A test reads the files install left in HOME
/// and the log each stand-in wrote.
private struct TemporaryMac {
    let root: URL
    let home: URL
    let barCheckout: URL
    let bin: URL
    let logs: URL

    init() throws {
        root = URL(fileURLWithPath: NSTemporaryDirectory()).resolvingSymlinksInPath()
            .appendingPathComponent("bar-kit-install-\(UUID().uuidString)")
        home = root.appendingPathComponent("home")
        barCheckout = root.appendingPathComponent("TestBarCheckout")
        bin = root.appendingPathComponent("bin")
        logs = root.appendingPathComponent("logs")
        for folder in [home.appendingPathComponent("Library/LaunchAgents"), barCheckout, bin, logs] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        // The Bar checkout the script builds: the script needs the folder, and
        // the swift stand-in below is what a build in it leaves behind.
        try "// swift-tools-version: 5.9\n".write(
            to: barCheckout.appendingPathComponent("Package.swift"),
            atomically: true, encoding: .utf8
        )

        // Swift, as far as install can tell: a release build leaves each product
        // where SwiftPM's scratch path says. SWIFT_PRODUCT is what the built
        // binaries say, so a test can ask for a new build; SWIFT_FAIL makes it a
        // Mac that cannot build. STUB_APP and STUB_COMMANDS name the products.
        try writeStub(
            at: bin.appendingPathComponent("swift"),
            """
            [ -z "${SWIFT_FAIL:-}" ] || exit 1
            scratch=
            previous=
            for argument in "$@"; do
            \tcase $previous in --scratch-path) scratch=$argument ;; esac
            \tprevious=$argument
            done
            [ -n "$scratch" ] || exit 1
            mkdir -p "$scratch/release"
            for product in $STUB_APP $STUB_COMMANDS; do
            \tprintf '#!/bin/sh\\nexit 0\\n# %s %s\\n' "$product" "${SWIFT_PRODUCT:-first}" > "$scratch/release/$product"
            \tchmod +x "$scratch/release/$product"
            done
            """
        )

        try writeStub(
            at: bin.appendingPathComponent("codesign"),
            """
            printf '%s\\n' "$*" >> "\(logs.appendingPathComponent("codesign").path)"
            [ -z "${CODESIGN_FAIL:-}" ] || exit 1
            """
        )

        // launchd, as far as install can tell: a job it bootstraps is loaded until
        // it is booted out, so a second install can see the job it left loaded,
        // and bootstrapping a job that is still loaded fails with 5, as real
        // launchctl does. LAUNCHCTL_DELAY keeps a booted-out job loaded for that
        // many more `print` asks, so a test can prove install waits for launchd
        // to let the old job go before starting the new one. The log is what
        // install asked; the state files are what the Mac has loaded.
        try writeStub(
            at: bin.appendingPathComponent("launchctl"),
            """
            printf '%s\\n' "$*" >> "\(logs.appendingPathComponent("launchctl").path)"
            loaded=$HOME/\(loadedJobsFile)
            pending=$HOME/\(pendingBootoutFile)
            touch "$loaded"
            case $1 in
            print)
            \tlabel=$(printf '%s' "$2" | sed 's|.*/||')
            \tif [ -f "$pending" ]; then
            \t\tcount=$(cat "$pending")
            \t\tif [ "$count" -gt 1 ]; then
            \t\t\tprintf '%s' $((count - 1)) > "$pending"
            \t\t\tgrep -qxF "$label" "$loaded"
            \t\t\texit
            \t\tfi
            \t\trm -f "$pending"
            \t\tgrep -vxF "$label" "$loaded" > "$loaded.new" || true
            \t\tmv -f "$loaded.new" "$loaded"
            \t\texit 1
            \tfi
            \tgrep -qxF "$label" "$loaded"
            \texit
            \t;;
            bootstrap)
            \tlabel=$(basename "$3" .plist)
            \tif grep -qxF "$label" "$loaded"; then exit 5; fi
            \tprintf '%s\\n' "$label" >> "$loaded"
            \t;;
            bootout)
            \tlabel=$(printf '%s' "$2" | sed 's|.*/||')
            \tif [ -n "${LAUNCHCTL_DELAY:-}" ]; then
            \t\tprintf '%s' "$LAUNCHCTL_DELAY" > "$pending"
            \telse
            \t\tgrep -vxF "$label" "$loaded" > "$loaded.new" || true
            \t\tmv -f "$loaded.new" "$loaded"
            \tfi
            \t;;
            esac
            exit 0
            """
        )
    }

    /// The stand-in for the user's login shell, named through `SHELL` in a test.
    var loginShell: URL { bin.appendingPathComponent("login-shell") }

    /// Writes the stand-in login shell to run `setup` in its own shell, then run
    /// the command install asks it to run, as a real login shell runs the `-c`
    /// command after reading the profile files. Running install's command,
    /// rather than printing a fixed answer, is what lets a test see the
    /// environment install hands the shell: a shell that prints a fixed string
    /// cannot show what it inherited.
    private func writeLoginShell(setup: String) throws {
        try writeStub(
            at: loginShell,
            """
            [ "${1:-}" = "-lc" ] || exit 1
            \(setup)
            eval "$2"
            """
        )
    }

    /// A login shell whose PATH is the given one, as a login shell that set its
    /// PATH in a profile file would leave it.
    func writeLoginShell(withPath path: String) throws {
        try writeLoginShell(setup: "PATH='\(path)'; export PATH")
    }

    /// A login shell whose profile files only add a folder in front of the PATH
    /// it inherited, as `/etc/zprofile`'s `path_helper` and a typical
    /// `~/.zprofile` do. Whatever folder the shell that ran install had on its
    /// PATH survives into this shell's PATH unless install hands it a cleaned
    /// environment.
    func writeLoginShellAddingToItsInheritedPath(_ folder: String) throws {
        try writeLoginShell(setup: "PATH=\"\(folder):$PATH\"; export PATH")
    }

    /// A login shell that prints a banner line to standard output, as a profile
    /// file that echoes something would, and whose PATH is the given one.
    func writeLoginShell(printingBanner banner: String, withPath path: String) throws {
        try writeLoginShell(
            setup: "printf '%s\\n' '\(banner)'; PATH='\(path)'; export PATH"
        )
    }

    /// The PATH a shell running install on this Mac has: the stand-ins first,
    /// then the system folders, as `install` below sets it.
    var installPath: String { "\(bin.path):/usr/bin:/bin:/usr/sbin:/sbin" }

    /// The install script in this package, as a Bar's install.sh runs it from
    /// the bar-kit checkout SwiftPM resolved for it.
    var script: URL { packageFolder.appendingPathComponent("scripts/install-bar.sh") }

    /// Runs the install script on this Mac with this Bar's app name, login job
    /// label, older install and command, as a Bar's own install.sh passes them.
    @discardableResult
    func install(_ environment: [String: String] = [:]) throws -> (status: Int32, output: String) {
        try runScript(arguments: [
            script.path, appName, label, barCheckout.path,
            "--remove-old", OlderInstall.old.label, OlderInstall.old.appFileName,
            "--remove-old", OlderInstall.older.label, OlderInstall.older.appFileName,
            "--command", commandName,
        ], environment: environment)
    }

    /// Runs the install script on this Mac with the given arguments, so a
    /// test can pass an older app name the usual install never passes.
    @discardableResult
    func runScript(arguments: [String], environment: [String: String] = [:]) throws -> (status: Int32, output: String) {
        var values = [
            "HOME": home.path,
            "PATH": installPath,
            "STUB_APP": appName,
            "STUB_COMMANDS": commandName,
        ]
        for (key, value) in environment { values[key] = value }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = arguments
        process.currentDirectoryURL = home
        process.environment = values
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

    /// What install asked launchd with one verb, such as `bootout` or `bootstrap`.
    func launchctlCalls(_ verb: String) throws -> [String] {
        try calls("launchctl").filter { $0.hasPrefix("\(verb) ") }
    }

    func read(_ file: URL) throws -> String {
        try String(contentsOf: file, encoding: .utf8)
    }

    var app: URL { home.appendingPathComponent("Applications/\(appName).app") }
    var binary: URL { app.appendingPathComponent("Contents/MacOS/\(appName)") }
    var jobPath: URL { home.appendingPathComponent("Library/LaunchAgents/\(label).plist") }
    var installedCommand: URL { home.appendingPathComponent(".local/bin/\(commandName)") }
    func olderApp(_ older: OlderInstall) -> URL {
        home.appendingPathComponent("Applications/\(older.appFileName)")
    }
    func olderJobPath(_ older: OlderInstall) -> URL {
        home.appendingPathComponent("Library/LaunchAgents/\(older.label).plist")
    }

    /// The launchd domain the login job lives in: this user's GUI session.
    var launchdDomain: String { "gui/\(getuid())" }

    /// The install an older version of this Bar left: its app in ~/Applications,
    /// its login job's plist, and the job the stand-in launchd has loaded.
    func installOlder() throws {
        var loadedLabels = ""
        for older in OlderInstall.all {
            let app = olderApp(older)
            try FileManager.default.createDirectory(
                at: app.appendingPathComponent("Contents/MacOS"),
                withIntermediateDirectories: true
            )
            try "the old app\n".write(
                to: app.appendingPathComponent("Contents/MacOS/OldTestBar"),
                atomically: true, encoding: .utf8
            )
            try "the old login job\n".write(
                to: olderJobPath(older), atomically: true, encoding: .utf8
            )
            loadedLabels += "\(older.label)\n"
        }
        let loaded = home.appendingPathComponent(loadedJobsFile)
        try loadedLabels.write(to: loaded, atomically: true, encoding: .utf8)
    }

    func remove() {
        try? FileManager.default.removeItem(at: root)
    }
}

final class InstallTests: XCTestCase {
    /// The app lands where a Mac keeps its apps, with an Info.plist naming
    /// the Bar and no Dock icon, signed ad hoc so macOS opens it.
    func testInstallLeavesTheAppInItsBundleWithItsInfoPlistAndAdHocSignature() throws {
        let mac = try TemporaryMac()
        defer { mac.remove() }

        let result = try mac.install()
        XCTAssertEqual(result.status, 0, result.output)

        XCTAssertTrue(
            FileManager.default.isExecutableFile(atPath: mac.binary.path),
            "the built app is in the bundle"
        )
        let info = try mac.read(mac.app.appendingPathComponent("Contents/Info.plist"))
        XCTAssertTrue(info.contains("<key>CFBundleIdentifier</key><string>\(label)</string>"))
        XCTAssertTrue(
            info.contains("<key>LSUIElement</key><true/>"),
            "no Dock icon: the menu bar item is the app"
        )
        XCTAssertEqual(
            try mac.calls("codesign"), ["--force --sign - \(mac.app.path)"],
            "the app is signed ad hoc, so macOS opens it without a developer certificate"
        )
    }

    /// The login job install writes runs the installed app, opens it at
    /// login, and starts it again if it dies, but not when it quits cleanly.
    func testInstallWritesALoginJobThatRunsTheAppAtLoginAndRestartsItAfterACrash() throws {
        let mac = try TemporaryMac()
        defer { mac.remove() }

        let result = try mac.install()
        XCTAssertEqual(result.status, 0, result.output)

        let job = try mac.read(mac.jobPath)
        XCTAssertTrue(job.contains("<string>\(mac.binary.path)</string>"), "the job runs the installed app")
        XCTAssertTrue(job.contains("<key>RunAtLoad</key><true/>"), "it opens at login")
        XCTAssertTrue(
            job.contains("<key>KeepAlive</key><dict><key>SuccessfulExit</key><false/></dict>"),
            "a crash starts it again, while quitting it does not"
        )
    }

    /// Install loads the login job now, so the app starts at once instead of
    /// waiting for the next login.
    func testInstallLoadsTheLoginJobNow() throws {
        let mac = try TemporaryMac()
        defer { mac.remove() }

        let result = try mac.install()
        XCTAssertEqual(result.status, 0, result.output)

        XCTAssertEqual(
            try mac.launchctlCalls("bootstrap"),
            ["bootstrap \(mac.launchdDomain) \(mac.jobPath.path)"],
            "the job is loaded now, not at the next login"
        )
    }

    /// A Bar is started by its login job, whose PATH launchd sets to a bare
    /// system PATH, so tools a terminal finds are missing. The job carries the
    /// PATH the user's login shell prints, as a terminal has it.
    func testTheLoginJobCarriesThePathTheLoginShellPrints() throws {
        let mac = try TemporaryMac()
        defer { mac.remove() }
        let loginPath = "/opt/homebrew/bin:/opt/homebrew/opt/node@22/bin:/usr/bin:/bin"
        try mac.writeLoginShell(withPath: loginPath)

        let result = try mac.install(["SHELL": mac.loginShell.path])
        XCTAssertEqual(result.status, 0, result.output)

        let job = try mac.read(mac.jobPath)
        XCTAssertTrue(
            job.contains("<key>PATH</key><string>\(loginPath)</string>"),
            "the login job's EnvironmentVariables carries the login shell's PATH, not the shell running install"
        )
    }

    /// A login shell adds its folders in front of the PATH it inherited, so
    /// install must hand it a cleaned environment: otherwise the folders of
    /// the shell running install survive into the login job's PATH.
    func testTheLoginJobPathDoesNotCarryFoldersFromTheShellRunningInstall() throws {
        let mac = try TemporaryMac()
        defer { mac.remove() }
        try mac.writeLoginShellAddingToItsInheritedPath("/opt/homebrew/bin")

        let result = try mac.install(["SHELL": mac.loginShell.path])
        XCTAssertEqual(result.status, 0, result.output)

        let job = try mac.read(mac.jobPath)
        XCTAssertFalse(job.contains(mac.bin.path), "the login job's PATH carries no folder from the shell running install")
        XCTAssertTrue(
            job.contains("<key>PATH</key><string>/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin</string>"),
            "the login shell adds its folder in front of the clean system PATH it was given"
        )
    }

    /// Whatever a login shell prints on its way to its PATH is not its PATH:
    /// only the PATH between the markers install asks it to print belongs in
    /// the job.
    func testTheLoginJobPathIgnoresWhatTheLoginShellPrintsBesidesItsPath() throws {
        let mac = try TemporaryMac()
        defer { mac.remove() }
        let loginPath = "/opt/homebrew/bin:/usr/bin:/bin"
        try mac.writeLoginShell(printingBanner: "a banner ~/.zprofile prints", withPath: loginPath)

        let result = try mac.install(["SHELL": mac.loginShell.path])
        XCTAssertEqual(result.status, 0, result.output)

        let job = try mac.read(mac.jobPath)
        XCTAssertTrue(
            job.contains("<key>PATH</key><string>\(loginPath)</string>"),
            "the login job carries only the login shell's PATH, not its banner"
        )
        XCTAssertFalse(job.contains("a banner"), "no part of the banner reaches the job")
    }

    /// A PATH folder with `&`, `<` or `>` in its name is legal on this Mac.
    /// Written raw into the plist those characters would make a plist launchd
    /// cannot load, so the job carries them escaped and reads back as the PATH
    /// the login shell printed.
    func testTheLoginJobCarriesAnEscapedPathAsALoadablePlist() throws {
        let mac = try TemporaryMac()
        defer { mac.remove() }
        let loginPath = "/opt/a&b/bin:/opt/c<d/bin:/opt/e>f/bin:/usr/bin:/bin"
        try mac.writeLoginShell(withPath: loginPath)

        let result = try mac.install(["SHELL": mac.loginShell.path])
        XCTAssertEqual(result.status, 0, result.output)

        let job = try mac.read(mac.jobPath)
        XCTAssertTrue(
            job.contains("/opt/a&amp;b/bin:/opt/c&lt;d/bin:/opt/e&gt;f/bin:/usr/bin:/bin"),
            "the PATH's &, < and > are escaped in the job's text"
        )
        let plist = try PropertyListSerialization.propertyList(
            from: Data(job.utf8), format: nil
        ) as? [String: Any]
        let environment = plist?["EnvironmentVariables"] as? [String: Any]
        XCTAssertEqual(
            environment?["PATH"] as? String, loginPath,
            "the job loads as a plist carrying the PATH the login shell printed"
        )
    }

    /// launchd pins a loaded job to the binary it first saw (macOS 27), so only
    /// a new build may reload it: a second install of the same build leaves the
    /// running app alone.
    func testASecondInstallWithAnUnchangedBuildChangesNothingAndDoesNotRestartTheJob() throws {
        let mac = try TemporaryMac()
        defer { mac.remove() }

        XCTAssertEqual(try mac.install().status, 0)
        let jobAfterFirst = try mac.read(mac.jobPath)
        let bootoutCalls = try mac.launchctlCalls("bootout")
        let bootstrapCalls = try mac.launchctlCalls("bootstrap")
        let signCalls = try mac.calls("codesign")

        let second = try mac.install()
        XCTAssertEqual(second.status, 0, second.output)
        XCTAssertEqual(try mac.read(mac.jobPath), jobAfterFirst, "the second install writes the same job")
        XCTAssertEqual(try mac.launchctlCalls("bootout"), bootoutCalls, "no job is stopped again")
        XCTAssertEqual(try mac.launchctlCalls("bootstrap"), bootstrapCalls, "and none is loaded again")
        XCTAssertEqual(try mac.calls("codesign"), signCalls, "and the app is not signed again")
    }

    /// A rebuild is a new binary, and launchd pins a loaded job to the binary
    /// it first saw (macOS 27), so the job is stopped and loaded again to run
    /// it, and the installed binary is the new build.
    func testAChangedBuildReplacesTheBinaryStopsTheOldJobAndStartsTheNewOne() throws {
        let mac = try TemporaryMac()
        defer { mac.remove() }

        XCTAssertEqual(try mac.install().status, 0)
        let bootoutCalls = try mac.launchctlCalls("bootout")

        let rebuilt = try mac.install(["SWIFT_PRODUCT": "rebuilt"])
        XCTAssertEqual(rebuilt.status, 0, rebuilt.output)
        XCTAssertTrue(
            try mac.read(mac.binary).contains("# TestBar rebuilt"),
            "the installed binary is the new build"
        )
        XCTAssertEqual(
            try mac.launchctlCalls("bootout").count, bootoutCalls.count + 1,
            "the old job is stopped so the new binary can run"
        )
        XCTAssertEqual(
            try mac.launchctlCalls("bootstrap").count, 2,
            "the new job is loaded, running the new binary"
        )
    }

    /// bootout returns before the job is gone, and bootstrapping too early
    /// fails. Install waits for launchd to let the old job go first: the
    /// stand-in keeps the job loaded for a few asks and refuses a bootstrap
    /// while it is loaded, so only an install that waits installs cleanly.
    func testAChangedBuildWaitsForLaunchdToLetTheOldJobGoBeforeStartingTheNewOne() throws {
        let mac = try TemporaryMac()
        defer { mac.remove() }

        XCTAssertEqual(try mac.install().status, 0)

        let rebuilt = try mac.install(["SWIFT_PRODUCT": "rebuilt", "LAUNCHCTL_DELAY": "3"])
        XCTAssertEqual(rebuilt.status, 0, rebuilt.output)
        XCTAssertEqual(try mac.launchctlCalls("bootstrap").count, 2, "the new job is loaded once the old one is gone")
    }

    /// A Mac that installed the Bar under an older name has one menu bar item
    /// when install runs again: that job is stopped and its plist and app
    /// deleted, and the new Bar is installed with its own login job.
    func testTheOlderInstallTheBarNamesIsStoppedAndRemovedAfterASuccessfulBuild() throws {
        let mac = try TemporaryMac()
        defer { mac.remove() }
        try mac.installOlder()

        let result = try mac.install()
        XCTAssertEqual(result.status, 0, result.output)
        for older in OlderInstall.all {
            XCTAssertTrue(
                try mac.launchctlCalls("bootout").contains("bootout \(mac.launchdDomain)/\(older.label)"),
                "the \(older.label) login job is stopped before its app goes"
            )
            XCTAssertFalse(
                FileManager.default.fileExists(atPath: mac.olderApp(older).path),
                "the \(older.appFileName) app is deleted, so it cannot be started again"
            )
            XCTAssertFalse(
                FileManager.default.fileExists(atPath: mac.olderJobPath(older).path),
                "the \(older.label) login job's plist is deleted, so it does not come back at login"
            )
        }
        XCTAssertTrue(
            FileManager.default.isExecutableFile(atPath: mac.binary.path),
            "and the new app is installed"
        )
    }

    /// Older installs go once the build has succeeded, so a Mac that cannot
    /// build keeps the app it has: a failed build stops and removes nothing.
    func testTheOlderInstallStaysWhenTheBuildFails() throws {
        let mac = try TemporaryMac()
        defer { mac.remove() }
        try mac.installOlder()

        let result = try mac.install(["SWIFT_FAIL": "1"])
        XCTAssertNotEqual(result.status, 0)
        XCTAssertTrue(
            FileManager.default.fileExists(atPath: mac.olderApp(.old).path),
            "the older app stays on a Mac that cannot build"
        )
        XCTAssertTrue(
            FileManager.default.fileExists(atPath: mac.olderJobPath(.old).path),
            "and so does its login job's plist"
        )
        XCTAssertTrue(
            try mac.launchctlCalls("bootout").isEmpty,
            "and no job is stopped"
        )
    }

    /// An older app name that is empty, ".", ".." or contains "/" would
    /// name more than one app in ~/Applications — an empty name would make
    /// the removal take the whole Applications folder — so install refuses
    /// it with its usage text and exit 2, before any build, and the folder
    /// and an app inside it survive.
    func testAnOlderAppNameThatIsEmptyDotOrDotDotOrContainsASlashIsRefusedBeforeAnyBuild() throws {
        for badName in ["", ".", "..", "subdir/OldTestBar.app"] {
            let describedBadName = badName.isEmpty ? "empty" : badName
            let mac = try TemporaryMac()
            defer { mac.remove() }
            let applications = mac.home.appendingPathComponent("Applications", isDirectory: true)
            let survivingApp = applications.appendingPathComponent("KeepMe.app")
            try FileManager.default.createDirectory(
                at: survivingApp, withIntermediateDirectories: true
            )
            try "keep me\n".write(
                to: survivingApp.appendingPathComponent("Contents.txt"),
                atomically: true, encoding: .utf8
            )

            let result = try mac.runScript(arguments: [
                mac.script.path, appName, label, mac.barCheckout.path,
                "--remove-old", OlderInstall.old.label, badName,
            ])

            XCTAssertEqual(
                result.status, 2,
                "an older app name of \(describedBadName) is refused with exit 2: \(result.output)"
            )
            XCTAssertTrue(
                result.output.contains("usage: install-bar.sh"),
                "the refusal prints the usage text for \(describedBadName)"
            )
            XCTAssertTrue(
                FileManager.default.fileExists(atPath: applications.path),
                "the Applications folder survives a refused older app name of \(describedBadName)"
            )
            XCTAssertEqual(
                try mac.read(survivingApp.appendingPathComponent("Contents.txt")), "keep me\n",
                "and the app inside it survives untouched"
            )
            XCTAssertFalse(
                FileManager.default.fileExists(atPath: mac.app.path),
                "nothing is built or installed for a refused older app name"
            )
        }
    }

    /// A command the Bar names, such as its <source>-snapshot command, is
    /// copied into ~/.local/bin from the release build.
    func testCommandsTheBarNamesAreCopiedIntoLocalBin() throws {
        let mac = try TemporaryMac()
        defer { mac.remove() }

        let result = try mac.install()
        XCTAssertEqual(result.status, 0, result.output)
        XCTAssertTrue(
            FileManager.default.isExecutableFile(atPath: mac.installedCommand.path),
            "the named command is in ~/.local/bin"
        )
        XCTAssertTrue(
            try mac.read(mac.installedCommand).contains("# \(commandName) first"),
            "and it is the built command"
        )
    }

    /// The stored checksum that says whether a build is new is sealed by the
    /// signature, so an install whose signing failed has not installed that
    /// build: the next install signs it again instead of taking the unsigned
    /// app for the current one.
    func testAnInstallWhoseSigningFailedIsDoneAgainByTheNext() throws {
        let mac = try TemporaryMac()
        defer { mac.remove() }

        XCTAssertNotEqual(try mac.install(["CODESIGN_FAIL": "1"]).status, 0)
        let again = try mac.install()
        XCTAssertEqual(again.status, 0, again.output)
        XCTAssertEqual(try mac.calls("codesign").count, 2, "the second install signs the app again")
        XCTAssertEqual(
            try mac.launchctlCalls("bootstrap").count, 1,
            "and loads the job the failed install never reached"
        )
    }
}
