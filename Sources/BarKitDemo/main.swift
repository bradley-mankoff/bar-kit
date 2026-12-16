// The demo harness for the Popup: it shows the Popup drawing the three
// Example snapshots (memory-bar, archon-bar, usage-bar), driven through the
// model exactly as a Bar's Popup is driven — searching the process list,
// opening Runs to their nodes, and sending back a reply by typing one line
// and sending it. Nothing internal is on screen: only the Popup itself, in
// a borderless window with no title bar.
//
// Two things the demo does to the Snapshots it is handed, because it shows
// them at a healthy moment a few minutes after they were captured, while
// the Example files themselves stay exactly as captured for the tests:
// it drops a failure notice (a red `notice` Section — the person judging
// the Popup is never shown an error, so archon-bar's "Could not read one
// Run's nodes." stays in the file but out of the video), and it moves
// every Ticking time's instant and `generatedAt` by the same shift, so
// the countdowns still count down when the demo plays instead of
// reading "resets in 0s". See `demoSnapshot` below.
//
// Run it from the package root:
//
//     swift run BarKitDemo              # a window that plays the sequence
//     swift run BarKitDemo --capture-video /tmp/bar-kit-demo-frames
//
// --capture-video plays the same sequence in its window and captures that
// window (and nothing else) about ten times a second into the given folder
// as frame%04d.png; scripts/make-demo-video.sh turns those frames into
// Examples/popup-demo.mp4 with ffmpeg. The window is captured rather than
// rendered off-screen because ImageRenderer does not draw a ScrollView's
// body, which is most of the Popup.
//
// The window does appear on screen while it plays or captures; that is the
// demo being looked at, which is the point of it. It never takes keyboard
// input from the person: every step is driven through the model.
import AppKit
import Foundation
import SwiftUI
import BarSnapshot
import BarKitUI

/// The demo window's size in points: the Popup's own width with its
/// 12-point padding on each side (24 points), and tall enough for the
/// tallest scene. The width is read from the Popup itself, and both
/// numbers are named once, so the window, the capture canvas below
/// and the video frames cannot drift apart.
let demoWindowWidth = Int(BarPopupView<EmptyView>.width) + 24
let demoWindowHeight = 720

/// Ends the demo with one plain message on stderr: the one place that
/// says how a demo failure is reported, instead of repeating the same
/// print-and-exit at every failure.
func abortDemo(_ message: String) -> Never {
    fputs("BarKitDemo: \(message)\n", stderr)
    exit(1)
}

/// Loads one Example snapshot from the package root's Examples folder, as
/// both renderers test against. The demo is run from the package root.
func loadExample(_ source: String) -> Snapshot {
    let url = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        .appendingPathComponent("Examples/\(source).json")
    do {
        return try Snapshot.decode(Data(contentsOf: url))
    } catch {
        abortDemo("could not load \(url.path): \(error)")
    }
}

/// How long after an Example's own capture moment the demo shows it: a
/// few minutes, so every countdown in usage-bar's Example still has hours
/// to run and archon-bar's working times read in minutes, exactly as
/// they did when the Example was captured.
let demoSecondsAfterCapture: TimeInterval = 4 * 60

/// The copy of one Example Snapshot the demo shows, at `now`: the same
/// Snapshot with two presentation changes. A failure notice — a red
/// `notice` Section — is dropped, because the person judging the Popup
/// from the video is never shown an error; the Example file keeps its
/// notice for the tests, which render notices on purpose. And every
/// instant the Snapshot carries — `generatedAt`, each Ticking time's
/// `since` or `until`, each meter's `resetsAt` — moves by one shift, so
/// the demo plays a few minutes after the capture moment
/// (`demoSecondsAfterCapture`) instead of whenever the video happens to
/// be recorded: played as filed, usage-bar's five-hour meters would
/// long since read "resets in 0s".
func demoSnapshot(_ snapshot: Snapshot, at now: Date) -> Snapshot {
    let captureMoment = snapshot.generatedAt.addingTimeInterval(demoSecondsAfterCapture)
    let shift = now.timeIntervalSince(captureMoment)
    var shown = snapshot
    shown.generatedAt = snapshot.generatedAt.addingTimeInterval(shift)
    shown.sections = snapshot.sections.compactMap { section -> SnapshotSection? in
        if case .notice(let notice) = section, notice.color == .red {
            return nil
        }
        return shifted(section, by: shift)
    }
    return shown
}

/// One Section of the demo's copy, with every instant it carries moved by
/// `shift`; Sections that carry no instant pass through unchanged.
func shifted(_ section: SnapshotSection, by shift: TimeInterval) -> SnapshotSection {
    switch section {
    case .figures(var figures):
        figures.items = figures.items.map { item in
            var item = item
            item.value = shifted(item.value, by: shift)
            return item
        }
        return .figures(figures)
    case .meters(var meters):
        meters.items = meters.items.map { item in
            var item = item
            item.value = shifted(item.value, by: shift)
            item.resetsAt = item.resetsAt?.addingTimeInterval(shift)
            return item
        }
        return .meters(meters)
    case .list(var list):
        list.rows = list.rows.map { row in
            var row = row
            row.cells = row.cells.mapValues { shifted($0, by: shift) }
            return row
        }
        return .list(list)
    case .groups(var groups):
        groups.items = groups.items.map { shifted($0, by: shift) }
        return .groups(groups)
    case .links, .notice:
        return section
    }
}

/// One group item, recursively, with its working and waiting Ticking
/// times moved by `shift`.
func shifted(_ item: GroupItem, by shift: TimeInterval) -> GroupItem {
    var item = item
    item.value = item.value.map { shifted($0, by: shift) }
    item.waiting = item.waiting.map { shifted($0, by: shift) }
    item.children = item.children?.map { shifted($0, by: shift) }
    return item
}

/// One value, with its `since` and `until` instants moved by `shift`; a
/// value carrying neither passes through unchanged.
func shifted(_ value: SnapshotValue, by shift: TimeInterval) -> SnapshotValue {
    var value = value
    value.since = value.since?.addingTimeInterval(shift)
    value.until = value.until?.addingTimeInterval(shift)
    return value
}

func listSection(in snapshot: Snapshot) -> ListSection {
    for section in snapshot.sections {
        if case .list(let list) = section { return list }
    }
    fatalError("Example snapshot has no list section")
}

func groupItem(id: String, in snapshot: Snapshot) -> (item: GroupItem, path: GroupItemPath) {
    func find(_ item: GroupItem, sectionKey: GroupItemPath.SectionKey, ancestors: [String]) -> (GroupItem, GroupItemPath)? {
        let itemIds = ancestors + [item.id]
        if item.id == id {
            return (item, GroupItemPath(sectionKey: sectionKey, itemIds: itemIds))
        }
        for child in item.children ?? [] {
            if let found = find(child, sectionKey: sectionKey, ancestors: itemIds) {
                return found
            }
        }
        return nil
    }
    for (sectionIndex, section) in snapshot.sections.enumerated() {
        if case .groups(let groups) = section {
            let sectionKey = GroupItemPath.sectionKey(for: section, at: sectionIndex)
            for item in groups.items {
                if let found = find(item, sectionKey: sectionKey, ancestors: []) {
                    return found
                }
            }
        }
    }
    fatalError("Example snapshot has no group item \(id)")
}

/// One moment of the played sequence: apply it to the model, then hold the
/// resulting Popup for `hold` seconds.
struct DemoStep {
    var hold: TimeInterval
    // The model runs on the main actor, so a step applies on it too:
    // `play` is main-actor isolated and applies each step there.
    var apply: @MainActor () -> Void
}

/// The played sequence, crossing only the model's public seam — the calls a
/// Bar's Popup makes. One model is reused across scenes: handing in the next
/// Bar's Snapshot drops the previous Bar's search text, open items and
/// pending reply, exactly as a real refresh does.
@MainActor
func makeDemoSteps(model: BarSnapshotModel) -> [DemoStep] {
    // The demo's copy of each Example (see `demoSnapshot`): no failure
    // notice on screen, and Ticking times as they read a few minutes
    // after capture. Everything the steps look up — the process list,
    // the Runs, the send-back Action — comes from these copies, so the
    // paths they hand the model match the Snapshots the model holds.
    let shownAt = Date()
    let memory = demoSnapshot(loadExample("memory-bar"), at: shownAt)
    let archon = demoSnapshot(loadExample("archon-bar"), at: shownAt)
    let usage = demoSnapshot(loadExample("usage-bar"), at: shownAt)
    let processes = listSection(in: memory)
    let waitingRun = groupItem(id: "run-example-waiting", in: archon)
    let workingRun = groupItem(id: "run-example-working", in: archon)
    guard let sendBack = waitingRun.item.actions?.first(where: { $0.id == "send-back" }) else {
        fatalError("archon-bar's Example waiting Run has no send-back reply Action")
    }
    let replyLine = "Please add a screenshot."

    var steps: [DemoStep] = [
        DemoStep(hold: 1.0) { model.setSnapshot(memory) },
    ]
    // memory-bar: search the process list, as the person types.
    for prefix in ["s", "sa", "saf"] {
        steps.append(DemoStep(hold: 0.45) { model.setSearchText(prefix, for: processes) })
    }
    steps.append(DemoStep(hold: 1.2) {})
    steps.append(DemoStep(hold: 0.5) { model.setSearchText("", for: processes) })
    for prefix in ["w", "wi", "win"] {
        steps.append(DemoStep(hold: 0.45) { model.setSearchText(prefix, for: processes) })
    }
    steps.append(DemoStep(hold: 1.2) {})
    // archon-bar: open the Runs to their nodes, then send one back.
    steps.append(DemoStep(hold: 0.8) { model.setSnapshot(archon) })
    steps.append(DemoStep(hold: 0.8) { model.toggleExpanded(at: workingRun.path) })
    steps.append(DemoStep(hold: 1.0) {})
    steps.append(DemoStep(hold: 0.8) { model.toggleExpanded(at: waitingRun.path) })
    steps.append(DemoStep(hold: 1.0) {})
    steps.append(DemoStep(hold: 0.7) { model.activate(sendBack, on: waitingRun.item, at: waitingRun.path) })
    for count in 1...replyLine.count {
        let prefix = String(replyLine.prefix(count))
        steps.append(DemoStep(hold: 0.2) { model.setReplyText(prefix) })
    }
    steps.append(DemoStep(hold: 0.9) {})
    steps.append(DemoStep(hold: 0.7) { model.submitReply() })
    steps.append(DemoStep(hold: 1.4) {})
    // usage-bar: its meters and links, as they stand.
    steps.append(DemoStep(hold: 0.8) { model.setSnapshot(usage) })
    steps.append(DemoStep(hold: 2.4) {})
    return steps
}

@MainActor
func demoPopup(model: BarSnapshotModel) -> some View {
    BarPopupView(model: model) {
        HStack(spacing: 6) {
            Button("Refresh") {}
            Button("Quit") { NSApp.terminate(nil) }
        }
    }
}

/// The model the demo drives. Its handler does what a Bar's would — it
/// receives the request — and reports success; the printed line goes to the
/// terminal, never on screen. A link Action opens its address for real.
@MainActor
func makeDemoModel() -> BarSnapshotModel {
    BarSnapshotModel(actionHandler: { request in
        print("Bar action: item \(request.itemId), action \(request.actionId), text \(request.text ?? "-")")
        return nil
    })
}

/// The demo's borderless window at a known place on screen: the Popup and
/// nothing else, so a capture of the window is a capture of the Popup.
@MainActor
func makeDemoWindow(model: BarSnapshotModel) -> NSWindow {
    let hosting = NSHostingView(rootView: AnyView(demoPopup(model: model)))
    hosting.frame = NSRect(x: 0, y: 0, width: demoWindowWidth, height: demoWindowHeight)
    let window = NSWindow(
        contentRect: hosting.frame, styleMask: [],
        backing: .buffered, defer: false
    )
    window.contentView = hosting
    window.setFrame(NSRect(x: 100, y: 100, width: demoWindowWidth, height: demoWindowHeight), display: true)
    window.backgroundColor = .windowBackgroundColor
    return window
}

/// Plays the steps through the model on the main run loop: apply a step,
/// wait its hold, apply the next. With `loops`, the sequence repeats.
@MainActor
func play(
    steps: [DemoStep], from index: Int = 0, loops: Bool,
    whenFinished: @escaping () -> Void = {}
) {
    let step = steps[index]
    step.apply()
    let next = index + 1
    DispatchQueue.main.asyncAfter(deadline: .now() + step.hold) {
        if next < steps.count {
            play(steps: steps, from: next, loops: loops, whenFinished: whenFinished)
        } else if loops {
            play(steps: steps, from: 0, loops: loops, whenFinished: whenFinished)
        } else {
            whenFinished()
        }
    }
}

/// Captures one PNG of the demo window — the window's own backing surface,
/// so the frame holds the Popup and nothing behind or around it.
@MainActor
func captureFrame(of window: NSWindow, index: Int, into folder: URL) {
    guard let captured = CGWindowListCreateImage(
        .null, .optionIncludingWindow, CGWindowID(window.windowNumber),
        [.boundsIgnoreFraming, .nominalResolution]
    ) else {
        abortDemo("the demo window did not capture for frame \(index)")
    }
    // The window hugs the Popup, whose height changes from scene to scene;
    // pad every frame on its own window-background canvas to the window's
    // full window proportions, so the video frames share one size.
    let canvasWidth = captured.width
    let canvasHeight = max(captured.height, canvasWidth * demoWindowHeight / demoWindowWidth)
    guard let context = CGContext(
        data: nil, width: canvasWidth, height: canvasHeight,
        bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else {
        abortDemo("frame \(index) canvas did not create")
    }
    context.setFillColor(NSColor.windowBackgroundColor.cgColor)
    context.fill(CGRect(x: 0, y: 0, width: canvasWidth, height: canvasHeight))
    context.draw(
        captured,
        in: CGRect(x: 0, y: canvasHeight - captured.height, width: captured.width, height: captured.height)
    )
    guard let image = context.makeImage() else {
        abortDemo("frame \(index) did not compose")
    }
    let bitmap = NSBitmapImageRep(cgImage: image)
    guard let png = bitmap.representation(using: .png, properties: [:]) else {
        abortDemo("frame \(index) did not encode as a PNG")
    }
    let url = folder.appendingPathComponent(String(format: "frame%04d.png", index))
    do {
        try png.write(to: url)
    } catch {
        abortDemo("could not write \(url.path): \(error)")
    }
}

// The whole demo runs on the main actor, as the window does.
MainActor.assumeIsolated {
    let arguments = CommandLine.arguments
    let capturing = arguments.count > 1 && arguments[1] == "--capture-video"
    var framesFolder: URL?
    if capturing {
        guard arguments.count == 3 else {
            fputs("Usage: BarKitDemo --capture-video <frames-folder>\n", stderr)
            exit(2)
        }
        framesFolder = URL(fileURLWithPath: arguments[2])
    }
    let app = NSApplication.shared
    app.setActivationPolicy(.regular)
    let model = makeDemoModel()
    let steps = makeDemoSteps(model: model)
    let window = makeDemoWindow(model: model)
    window.makeKeyAndOrderFront(nil)
    app.activate(ignoringOtherApps: true)

    if let framesFolder {
        try? FileManager.default.createDirectory(
            at: framesFolder, withIntermediateDirectories: true
        )
        var index = 0
        let timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { _ in
            MainActor.assumeIsolated {
                index += 1
                captureFrame(of: window, index: index, into: framesFolder)
            }
        }
        play(steps: steps, loops: false) {
            timer.invalidate()
            print("Captured \(index) frames to \(framesFolder.path)")
            exit(0)
        }
    } else {
        play(steps: steps, loops: true)
    }
    app.run()
}
