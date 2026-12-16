// The test Host app: one process showing all three Bars from one process,
// each menu bar item drawing one Example snapshot (usage-bar, archon-bar,
// memory-bar) through bar-kit's own renderer — its own BarSnapshotModel,
// BarLabelView and BarPopupView — and refreshed on bar-kit's
// RefreshSchedule by reloading the same Example, so the timers and redraws
// of a real Bar run. scripts/measure-host-app.sh measures this app beside
// today's three apps to decide whether the Bars should move into one app.
//
// It is an executable target inside bar-kit only and is never installed or
// made a login item: the measurement script launches it from an
// LSUIElement bundle in the build folder and quits it afterwards.
//
// Launch arguments (the measurement drives everything through them, so it
// needs no clicks on the person's screen):
//
//     BarKitHost                          show all three Bars
//     BarKitHost --only usage-bar         show one Bar (the one-item app)
//     BarKitHost --open usage-bar         open that Bar's Popup on launch
//     BarKitHost --open-all               open each Bar's Popup in turn
//
// `--open` may be given more than once, or with a comma list. Opened in
// turn means one after another, a gap apart: opening the next closes the
// one before, as macOS allows one menu bar Popup at a time, and the last
// stays open. `--open-all` therefore leaves every Bar's Popup having been
// opened once in this process, which is the state the measurement records
// as "all three opened once each".
//
// Opening goes through a panel of this app's own, hosting the same
// BarPopupView under the Bar's menu bar item, because SwiftUI offers no
// way to open a MenuBarExtra's window from code: on macOS 27 performClick
// on the status button, an Accessibility press of the item, and a posted
// mouse event all leave the window closed (checked while building this
// Host; the SDK's MenuBarExtra interface has no opening call). A person
// clicking a Bar's item still opens the real MenuBarExtra Popup. What a
// measurement of the opened state is weighing is the Popup drawn in this
// process by bar-kit's renderer, which is the same work either way.
//
// The Example snapshots are read as filed, ticking times and all: the
// measurement is of the app drawing real Example content on a real Bar's
// schedule, not of a moment a few minutes after capture (that shift is
// BarKitDemo's, for the demo video).
import AppKit
import Combine
import Foundation
import SwiftUI
import BarSnapshot
import BarKitUI

/// The one plain message a Host failure is reported with.
func abortHost(_ message: String) -> Never {
    fputs("BarKitHost: \(message)\n", stderr)
    exit(1)
}

/// The Sources a Bar publishes under, in the order the Host shows them.
let hostSources = ["usage-bar", "archon-bar", "memory-bar"]

/// How long after launch the first `--open` Popup opens, and the gap
/// between Popups opened in turn, in seconds: long enough for each Popup
/// to appear and draw before the next one replaces it.
let openDelay: TimeInterval = 2

/// The one usage line a refused launch argument is answered with.
let hostUsage = "usage: BarKitHost [--only <source>] [--open <source>] [--open-all]"

/// Refuses a launch argument: one plain sentence on stderr, the usage
/// line, and exit 2 — the one place that says how a bad argument ends
/// the Host, instead of repeating it at every refusal.
func refuseArguments(_ message: String) -> Never {
    fputs("BarKitHost: \(message)\n", stderr)
    fputs("\(hostUsage)\n", stderr)
    exit(2)
}

/// What the measurement launched the Host with: which Bars to show, and
/// which Popups to open on launch, in the order to open them.
struct HostArguments {
    var shownSources: [String]
    var popupsToOpen: [String]

    init(arguments: [String]) {
        var only: String?
        var openList: [String] = []
        var openAll = false

        func source(_ name: String, in flag: String) -> String {
            guard hostSources.contains(name) else {
                refuseArguments("\(flag) names '\(name)', not one of \(hostSources.joined(separator: ", ")).")
            }
            return name
        }

        // The value a `--flag=value` argument carries, or nil when the
        // argument is not that flag in linked form.
        func linkedValue(of flag: String, in argument: String) -> String? {
            guard argument.hasPrefix("\(flag)=") else { return nil }
            return String(argument.dropFirst(flag.count + 1))
        }

        var index = arguments.startIndex
        while index < arguments.endIndex {
            let argument = arguments[index]
            index += 1
            let onlyValue = linkedValue(of: "--only", in: argument)
            let openValue = linkedValue(of: "--open", in: argument)
            if argument == "--only" || onlyValue != nil {
                let value = onlyValue ?? nextValue(after: argument, arguments: arguments, index: &index)
                only = source(value, in: "--only")
            } else if argument == "--open" || openValue != nil {
                let value = openValue ?? nextValue(after: argument, arguments: arguments, index: &index)
                for name in value.split(separator: ",") {
                    openList.append(source(String(name), in: "--open"))
                }
            } else if argument == "--open-all" {
                openAll = true
            } else {
                refuseArguments("'\(argument)' is not an argument of this Host app.")
            }
        }

        shownSources = only.map { [$0] } ?? hostSources
        // `--open-all` opens every shown Bar once each, in shown order,
        // after any Popups named one by one.
        if openAll {
            openList += shownSources.filter { !openList.contains($0) }
        }
        popupsToOpen = openList
    }
}

/// The value after a `--flag` that takes one, or the refusal when it is missing.
private func nextValue(
    after flag: String, arguments: [String], index: inout Array<String>.Index
) -> String {
    guard index < arguments.endIndex else {
        refuseArguments("\(flag) needs a source name after it.")
    }
    let value = arguments[index]
    index += 1
    return value
}

/// One thread-safe reading a refresh schedule is handed: whether a Popup
/// is open, and (shared, below) whether the displays are asleep. The
/// schedule's readings are `@Sendable` closures called from its own task,
/// while the Popup reading changes on the main thread, so both go through
/// this lock.
final class SharedFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var stored = false

    var value: Bool {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }

    func set(_ newValue: Bool) {
        lock.lock()
        stored = newValue
        lock.unlock()
    }
}

/// The folder holding the Example snapshots, found once by walking up
/// from where the Host app itself runs: the measurement launches it from
/// a bundle inside this package's build folder, and a person may run it
/// from the package root, so no single relative path is promised. The
/// `BAR_KIT_EXAMPLES_DIR` environment variable, when set, wins. Found
/// once, because a refresh reloads its Example every 15 or 60 seconds
/// and the folder does not move between reloads.
let examplesFolder: URL? = {
    func search(upFrom start: URL) -> URL? {
        var folder = start
        // Levels walked up from a starting folder before giving up: the
        // deepest start (the bundle's executable folder in the build
        // tree) reaches the package root well within it.
        let levelsToSearch = 12
        for _ in 0..<levelsToSearch {
            let candidate = folder.appendingPathComponent("Examples", isDirectory: true)
            if FileManager.default.fileExists(
                atPath: candidate.appendingPathComponent("usage-bar.json").path
            ) {
                return candidate
            }
            let parent = folder.deletingLastPathComponent().path
            if parent == folder.path { return nil }
            folder = URL(fileURLWithPath: parent)
        }
        return nil
    }

    var candidates: [URL] = []
    if let fromEnvironment = ProcessInfo.processInfo.environment["BAR_KIT_EXAMPLES_DIR"] {
        candidates.append(URL(fileURLWithPath: fromEnvironment))
    }
    candidates.append(Bundle.main.bundleURL)
    candidates.append(URL(fileURLWithPath: FileManager.default.currentDirectoryPath))
    // Where this source file sits in a development build, so `swift run
    // BarKitHost` from anywhere finds the package's Examples.
    candidates.append(URL(fileURLWithPath: #filePath))
    for candidate in candidates {
        if let found = search(upFrom: candidate) { return found }
    }
    return nil
}()

/// Loads one Example snapshot, or ends the Host with why it could not: a
/// Host that cannot draw its Example is not measuring what it claims.
func loadExample(_ source: String) -> Snapshot {
    guard let folder = examplesFolder else {
        abortHost("could not find an Examples folder holding \(source).json (set BAR_KIT_EXAMPLES_DIR to name one)")
    }
    let url = folder.appendingPathComponent("\(source).json")
    do {
        return try Snapshot.decode(Data(contentsOf: url))
    } catch {
        abortHost("could not load \(url.path): \(error)")
    }
}

/// One Bar inside the Host: its Source, the model its Label and Popup draw
/// from, and the refresh schedule that reloads its Example — every 15
/// seconds while its Popup is open, every 60 seconds otherwise, exactly as
/// a real Bar's schedule runs. It runs on the main actor with its model:
/// the schedule's refresh closure awaits `reload()` back onto it.
@MainActor
final class HostBar {
    let source: String
    let model: BarSnapshotModel
    private let popupOpen = SharedFlag()
    private var popupOpenSubscription: AnyCancellable?
    private var refreshTask: Task<Void, Never>?

    init(source: String) {
        self.source = source
        model = BarSnapshotModel(
            snapshot: loadExample(source),
            actionHandler: { _ in nil }
        )
    }

    /// Starts this Bar's schedule. The schedule reads Looking itself — the
    /// Popup-open reading mirrored here from the model, and the Wanted
    /// marker SnapshotFile checks — and the shared displays-asleep reading.
    func start() {
        popupOpenSubscription = model.$isPopupOpen.sink { [popupOpen] isOpen in
            popupOpen.set(isOpen)
        }
        // The flag itself is thread-safe and handed to the schedule's
        // reading; the main-actor static it is shared through is not
        // reached from that reading's closure.
        let displaysAsleep = Host.displaysAsleep
        let schedule = RefreshSchedule(
            source: source,
            popupOpen: { [popupOpen] in popupOpen.value },
            displaysAsleep: { displaysAsleep.value }
        )
        refreshTask = Task { [weak self] in
            try? await schedule.run { [weak self] in
                if let self { await self.reload() }
            }
        }
    }

    /// Reloads this Bar's Example into its model, as a Bar's refresh hands
    /// its fresh Snapshot to its model. The Host bar and its model both
    /// run on the main actor, so the Snapshot is handed in there.
    func reload() {
        model.setSnapshot(loadExample(source))
    }

    /// The status bar window this Bar's menu bar item lives in, when
    /// AppKit has made it: SwiftUI names them Item-0, Item-1, ... in the
    /// order the items are shown, which is this Host's shown order.
    var statusWindowFrame: NSRect? {
        guard let index = Host.arguments.shownSources.firstIndex(of: source) else { return nil }
        for window in NSApp.windows where window.title == "Item-\(index)" {
            return window.frame
        }
        return nil
    }
}

/// The Host's shared state: the launch arguments, one HostBar per shown
/// Source, and the displays-asleep reading every Bar's schedule shares.
/// Kept here, in the one place the App's scenes and the launch-argument
/// Popup opening both reach, instead of being rebuilt per scene.
@MainActor
enum Host {
    static let arguments = HostArguments(arguments: Array(CommandLine.arguments.dropFirst()))
    static let displaysAsleep = SharedFlag()
    static let bars: [HostBar] = arguments.shownSources.map { HostBar(source: $0) }

    /// Whether a Bar is shown, so the App can insert exactly its items:
    /// with `--only`, the two unshown items are never inserted at all.
    static func isShown(_ source: String) -> Bool {
        arguments.shownSources.contains(source)
    }

    static func bar(for source: String) -> HostBar? {
        bars.first { $0.source == source }
    }

    /// Starts every shown Bar's schedule and watches the displays for the
    /// sleep reading the schedules share: asleep while they sleep, awake
    /// again when they wake, so no Bar refreshes while the displays sleep.
    static func start() {
        for bar in bars {
            bar.start()
        }
        let center = NSWorkspace.shared.notificationCenter
        // As in `HostBar.start`: the thread-safe flag goes to the
        // observers, not the main-actor static it is shared through.
        let displaysAsleep = displaysAsleep
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification] {
            center.addObserver(forName: name, object: nil, queue: .main) { _ in
                displaysAsleep.set(true)
            }
        }
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification] {
            center.addObserver(forName: name, object: nil, queue: .main) { _ in
                displaysAsleep.set(false)
            }
        }
    }
}

/// The Popup panel the `--open` launch argument opens for one Bar, and the
/// one being open now: opening a Bar's panel closes the previous Bar's, as
/// macOS allows one menu bar Popup at a time. A panel hosts the same
/// BarPopupView the Bar's MenuBarExtra shows when a person clicks its item.
@MainActor
enum PopupOpener {
    private static var panels: [String: NSPanel] = [:]

    static func open(_ source: String) {
        guard let bar = Host.bar(for: source) else { return }
        for (otherSource, panel) in panels where otherSource != source {
            panel.orderOut(nil)
        }
        if let panel = panels[source] {
            panel.orderFrontRegardless()
            print("BarKitHost: opened \(source)'s Popup")
            return
        }

        let width = CGFloat(BarPopupView<EmptyView>.width) + 24
        let hosting = NSHostingView(rootView: AnyView(hostPopup(for: bar)))
        hosting.frame = NSRect(x: 0, y: 0, width: width, height: 100)
        let height = max(hosting.fittingSize.height, 200)
        hosting.frame = NSRect(x: 0, y: 0, width: width, height: height)

        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: width, height: height),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.backgroundColor = .windowBackgroundColor
        panel.hasShadow = true
        panel.contentView = hosting
        place(panel, under: bar)
        panels[source] = panel
        panel.orderFrontRegardless()
        print("BarKitHost: opened \(source)'s Popup")
    }

    /// Places a panel under its Bar's menu bar item: its right edge at the
    /// item's right edge, its top at the bottom of the menu bar, kept on
    /// the item's screen. Without an item frame it opens at screen centre.
    private static func place(_ panel: NSPanel, under bar: HostBar) {
        let panelSize = panel.frame.size
        guard let itemFrame = bar.statusWindowFrame,
              let screen = NSScreen.screens.first(where: { $0.frame.contains(itemFrame.origin) })
                ?? NSScreen.main
        else {
            panel.center()
            return
        }
        let visible = screen.visibleFrame
        var origin = NSPoint(
            x: itemFrame.maxX - panelSize.width,
            y: visible.maxY - panelSize.height
        )
        origin.x = min(max(origin.x, visible.minX + 4), visible.maxX - panelSize.width - 4)
        panel.setFrameOrigin(origin)
    }
}

/// The Popup a Bar shows: the same BarPopupView its MenuBarExtra
/// shows, with the same Footer buttons a Bar adds under its Popup.
/// Both the MenuBarExtra contents and the panel `--open` opens draw
/// this, so the two ways of opening a Popup draw the one thing.
@MainActor
func hostPopup(for bar: HostBar) -> some View {
    BarPopupView(model: bar.model) {
        hostFooter(for: bar)
    }
}

/// The Footer buttons every Popup in the Host carries, as a Bar's own
/// Footer buttons sit under its Popup: Refresh reloads the Bar's Example
/// now, and Quit ends the Host process.
@MainActor
func hostFooter(for bar: HostBar) -> some View {
    HStack(spacing: 6) {
        Button("Refresh") { bar.reload() }
        Button("Quit") { NSApp.terminate(nil) }
    }
}

/// Starts the Bars' schedules and, for each Popup the launch arguments
/// named, opens it in turn a gap apart.
final class HostDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        // AppKit calls this delegate on the main thread, which is where
        // the Host and its models run.
        let popupsToOpen = MainActor.assumeIsolated { () -> [String] in
            let sourcesToOpen = Host.arguments.popupsToOpen
            Host.start()
            return sourcesToOpen
        }
        for (index, source) in popupsToOpen.enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + openDelay * TimeInterval(index + 1)) {
                MainActor.assumeIsolated { PopupOpener.open(source) }
            }
        }
    }
}

@main
struct BarKitHostApp: App {
    @NSApplicationDelegateAdaptor(HostDelegate.self) private var delegate

    // The inserted set is fixed at launch — which Bars the Host shows is
    // decided by its launch arguments, before any scene exists — so each
    // item's binding is a constant. (A `@State` here would need the
    // SwiftUI macro plugin, which only Xcode ships; this package must
    // build with only the Command Line Tools, as CommandLineToolsTests
    // checks.)
    var body: some Scene {
        MenuBarExtra(isInserted: .constant(Host.isShown("usage-bar"))) {
            popup(for: "usage-bar")
        } label: {
            label(for: "usage-bar")
        }
        .menuBarExtraStyle(.window)
        MenuBarExtra(isInserted: .constant(Host.isShown("archon-bar"))) {
            popup(for: "archon-bar")
        } label: {
            label(for: "archon-bar")
        }
        .menuBarExtraStyle(.window)
        MenuBarExtra(isInserted: .constant(Host.isShown("memory-bar"))) {
            popup(for: "memory-bar")
        } label: {
            label(for: "memory-bar")
        }
        .menuBarExtraStyle(.window)
    }

    /// One Bar's menu bar Label, drawn through BarLabelView from its
    /// model. A Bar the Host was not launched showing has no model and
    /// draws nothing; its item is not inserted either.
    @ViewBuilder
    private func label(for source: String) -> some View {
        if let bar = Host.bar(for: source) {
            BarLabelView(model: bar.model)
        }
    }

    /// One Bar's Popup, drawn through BarPopupView from its model, with
    /// the Host's Footer buttons under it.
    @ViewBuilder
    private func popup(for source: String) -> some View {
        if let bar = Host.bar(for: source) {
            hostPopup(for: bar)
        }
    }
}
