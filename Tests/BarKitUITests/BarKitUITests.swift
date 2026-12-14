import AppKit
import Combine
import Foundation
import SwiftUI
import XCTest
import BarSnapshot
// @testable so the FlowLayout test below can lay out fixed-size boxes
// through the same Layout the Popup wraps its Action buttons in; every
// other test crosses only the public seam.
@testable import BarKitUI

/// The seams are the ones a Bar crosses: the model object it hands each new
/// Snapshot to, the Label image MenuBarExtra draws, and the Popup it shows.
/// Tests read behaviour back through those public interfaces — the published
/// Snapshot, the published Popup-open reading, the Label image itself, and
/// an image rendered from the Popup — never through a view's internals. The
/// one exception is the FlowLayout test: it lays out fixed-size boxes through
/// the internal Layout directly, because the Popup's fixed width gives no
/// public reading of the width its sizeThatFits reports.
final class BarKitUITests: XCTestCase {
    private var cancellables: Set<AnyCancellable> = []

    /// The path of the "run-1" item the Action and expansion tests put in
    /// a Snapshot's first Section, named once instead of spelling the
    /// same section-and-ids pair into every test that presses it.
    private let firstRunPath = GroupItemPath(sectionKey: .position(0), itemIds: ["run-1"])

    /// The path of archon-bar's Example working Run in its "working"
    /// Section, named once for the tests that open it or reply on it.
    private let workingRunPath = GroupItemPath(sectionKey: .id("working"), itemIds: ["run-example-working"])

    override func tearDown() {
        cancellables.removeAll()
        super.tearDown()
    }

    // MARK: - The model seam

    func testSettingANewSnapshotPublishesItToTheBar() {
        let first = makeSnapshot(title: "Usage", label: SnapshotLabel(text: "12%"))
        let second = makeSnapshot(title: "Usage, refreshed", label: SnapshotLabel(text: "13%"))
        let model = BarSnapshotModel(snapshot: first)
        var published: [String] = []
        model.$snapshot
            .compactMap { $0?.title }
            .sink { published.append($0) }
            .store(in: &cancellables)

        model.setSnapshot(second)

        XCTAssertEqual(model.snapshot, second, "the Bar reads back the Snapshot it handed in")
        XCTAssertEqual(published, ["Usage", "Usage, refreshed"])
    }

    func testOpeningAndClosingThePopupIsPublishedToTheBar() {
        let model = BarSnapshotModel(snapshot: makeSnapshot(
            title: "Usage", label: SnapshotLabel(text: "12%")
        ))
        var readings: [Bool] = []
        model.$isPopupOpen
            .sink { readings.append($0) }
            .store(in: &cancellables)

        model.setPopupOpen(true)
        model.setPopupOpen(true)
        model.setPopupOpen(false)
        model.setPopupOpen(false)

        XCTAssertEqual(readings, [false, true, false], "a Bar feeding Popup-open into its refresh schedule sees open, then closed, and is not told the same reading twice")
    }

    // MARK: - The Label seam

    func testALabelWithAColorIsDrawnIntoANonTemplateImage() throws {
        let model = BarSnapshotModel(snapshot: makeSnapshot(
            source: "memory-bar", title: "Memory", label: SnapshotLabel(text: "47G · 46%", color: .yellow)
        ))

        // The image the Label view draws: the one on the Label model it watches.
        let image = try XCTUnwrap(model.labelModel.labelImage, "memory-bar's colored Label has an image to draw")
        XCTAssertFalse(image.isTemplate, "MenuBarExtra drops a Text label's color, so a colored Label is a non-template image")
    }

    func testALabelWithoutAColorIsDrawnAsATemplateImage() throws {
        let model = BarSnapshotModel(snapshot: makeSnapshot(
            title: "Usage", label: SnapshotLabel(text: "12% · 40%")
        ))

        let image = try XCTUnwrap(model.labelModel.labelImage, "usage-bar's plain Label has an image to draw")
        XCTAssertTrue(image.isTemplate, "a Label with no Color follows the menu bar as a template")
    }

    // The Label seam is what BarLabelView watches: its objectWillChange is
    // what makes SwiftUI re-run the Label view's body (and so, in
    // MenuBarExtra, redraw the menu bar item at 35-40 ms a display). These
    // tests subscribe to that publisher, not to the whole Snapshot model,
    // whose every refresh and Popup open/close must leave the Label alone.
    func testHandingTheModelANewSnapshotWithTheSameLabelDoesNotRedrawTheMenuBarLabel() throws {
        let model = BarSnapshotModel(snapshot: makeSnapshot(
            source: "memory-bar", title: "Memory",
            label: SnapshotLabel(text: "47G · 46%", color: .yellow),
            sections: [.notice(NoticeSection(text: "First reading."))]
        ))
        let firstImage = try XCTUnwrap(model.labelModel.labelImage)
        let labelChanges = countLabelChanges(of: model) {
            model.setSnapshot(makeSnapshot(
                source: "memory-bar", title: "Memory",
                label: SnapshotLabel(text: "47G · 46%", color: .yellow),
                sections: [.notice(NoticeSection(text: "Second reading, same Label."))]
            ))
        }

        XCTAssertEqual(labelChanges, 0, "a Snapshot whose Label text and color are unchanged never fires the Label view's publisher, so its body does not run again")
        XCTAssertTrue(
            model.labelModel.labelImage === firstImage,
            "an unchanged Label text and color leave the very same image in place"
        )
    }

    func testChangingTheLabelTextRedrawsTheMenuBarLabelOnce() throws {
        let model = BarSnapshotModel(snapshot: makeSnapshot(
            source: "memory-bar", title: "Memory", label: SnapshotLabel(text: "47G · 46%", color: .yellow)
        ))
        let firstImage = try XCTUnwrap(model.labelModel.labelImage)
        var redrawnImage: NSImage?
        let labelChanges = countLabelChanges(of: model) {
            model.setSnapshot(makeSnapshot(
                source: "memory-bar", title: "Memory", label: SnapshotLabel(text: "48G · 47%", color: .yellow)
            ))
            redrawnImage = model.labelModel.labelImage
        }
        let secondImage = try XCTUnwrap(redrawnImage)

        XCTAssertFalse(secondImage === firstImage, "changed Label text draws a fresh image")
        XCTAssertEqual(labelChanges, 1, "changed Label text fires the Label view's publisher exactly once")
        let laterChanges = countLabelChanges(of: model) {
            model.setSnapshot(makeSnapshot(
                source: "memory-bar", title: "Memory", label: SnapshotLabel(text: "48G · 47%", color: .yellow)
            ))
        }
        XCTAssertTrue(model.labelModel.labelImage === secondImage, "handing that same Label again does not redraw a second time")
        XCTAssertEqual(laterChanges, 0, "and does not fire the publisher a second time")
    }

    func testChangingTheLabelColorRedrawsTheMenuBarLabelOnce() throws {
        let model = BarSnapshotModel(snapshot: makeSnapshot(
            source: "memory-bar", title: "Memory", label: SnapshotLabel(text: "47G · 46%", color: .yellow)
        ))
        let firstImage = try XCTUnwrap(model.labelModel.labelImage)
        var redrawnImage: NSImage?
        let labelChanges = countLabelChanges(of: model) {
            model.setSnapshot(makeSnapshot(
                source: "memory-bar", title: "Memory", label: SnapshotLabel(text: "47G · 46%", color: .red)
            ))
            redrawnImage = model.labelModel.labelImage
        }
        let secondImage = try XCTUnwrap(redrawnImage)

        XCTAssertFalse(secondImage === firstImage, "changed Label color draws a fresh image")
        XCTAssertEqual(labelChanges, 1, "changed Label color fires the Label view's publisher exactly once")
        XCTAssertFalse(secondImage.isTemplate, "the redrawn image is still the colored, non-template one")
    }

    func testOpeningAndClosingThePopupDoesNotRedrawTheMenuBarLabel() throws {
        let model = BarSnapshotModel(snapshot: makeSnapshot(
            source: "memory-bar", title: "Memory", label: SnapshotLabel(text: "47G · 46%", color: .yellow)
        ))
        _ = try XCTUnwrap(model.labelModel.labelImage)
        let labelChanges = countLabelChanges(of: model) {
            model.setPopupOpen(true)
            model.setPopupOpen(false)
        }

        XCTAssertEqual(labelChanges, 0, "Popup open/close publishes on the Snapshot model, not on the Label the menu bar view watches")
    }

    // MARK: - The searchable list seam

    func testSearchingAListFiltersRowsCaseInsensitivelyOnItsSearchColumnKeepingTheBarsOrder() {
        let list = makeProcessList()
        let model = makeModelWithListSection(list)

        model.setSearchText("SAF", for: list)

        XCTAssertEqual(
            model.visibleRows(in: list).map(\.id), ["101", "103"],
            "typing filters case-insensitively on the searchColumn, in the order the Bar sent the rows"
        )
    }

    func testSearchingAListDoesNotMatchTextInAnotherColumn() {
        let list = makeProcessList()
        let model = makeModelWithListSection(list)

        model.setSearchText("1.2", for: list)

        XCTAssertEqual(
            model.visibleRows(in: list).map(\.id), [],
            "a word that only appears in another column does not match: the search is on the named column only"
        )
    }

    func testClearingAListsSearchFieldShowsEveryRowAgain() {
        let list = makeProcessList()
        let model = makeModelWithListSection(list)
        model.setSearchText("SAF", for: list)

        model.setSearchText("", for: list)

        XCTAssertEqual(
            model.visibleRows(in: list).map(\.id), ["101", "102", "103"],
            "clearing the Search field shows every row again, in the Bar's order"
        )
    }

    func testSearchingAListOfAboutAThousandRowsFindsItsMatches() {
        var rows = (0..<1_000).map { index in
            ListRow(id: "\(index)", cells: [
                "name": SnapshotValue(text: "process-\(index)"),
                "footprint": SnapshotValue(text: "1 MB")
            ])
        }
        rows[777] = ListRow(id: "777", cells: [
            "name": SnapshotValue(text: "NeedleApp"),
            "footprint": SnapshotValue(text: "1 MB")
        ])
        let list = ListSection(
            id: "processes", searchable: true, searchColumn: "name",
            columns: [ListColumn(id: "name", title: "Process Name")], rows: rows
        )
        let model = makeModelWithListSection(list)

        model.setSearchText("needle", for: list)

        XCTAssertEqual(model.visibleRows(in: list).map(\.id), ["777"], "one process is found among about 1,000 rows")
    }

    func testAListThatIsNotSearchableShowsEveryRow() {
        let list = ListSection(
            id: "plain", searchable: false, searchColumn: "name",
            columns: [ListColumn(id: "name", title: "Name")],
            rows: [ListRow(id: "1", cells: ["name": SnapshotValue(text: "Alpha")])]
        )
        let model = makeModelWithListSection(list)

        model.setSearchText("zzz", for: list)

        XCTAssertEqual(model.visibleRows(in: list).map(\.id), ["1"], "a list the Bar did not mark searchable is never filtered")
    }

    // MARK: - The Action handler seam

    func testPressingAButtonActionCallsTheBarsHandlerWithTheItemAndActionIds() {
        var requests: [BarActionRequest] = []
        let model = BarSnapshotModel(actionHandler: { request in
            requests.append(request)
            return nil
        })
        let item = GroupItem(id: "run-1", title: "factory \u{00B7} fac-1")
        let approve = SnapshotAction(id: "approve", label: "Approve", kind: .button)

        model.activate(approve, on: item, at: firstRunPath)

        XCTAssertEqual(requests, [BarActionRequest(itemId: "run-1", actionId: "approve")], "a button calls the one handler the Bar passed in, with the item id and the action id and no text")
        XCTAssertNil(model.actionErrorMessage, "a handler that reports no failure leaves no sentence to show")
    }

    func testAReplyActionFirstAsksForOneLineAndThenPassesItToTheHandler() {
        var requests: [BarActionRequest] = []
        let model = BarSnapshotModel(actionHandler: { request in
            requests.append(request)
            return nil
        })
        let item = GroupItem(id: "run-1", title: "factory \u{00B7} fac-1")
        let sendBack = SnapshotAction(id: "send-back", label: "Send back", kind: .reply, prompt: "What should change?")

        model.activate(sendBack, on: item, at: firstRunPath)

        XCTAssertEqual(model.pendingReply, BarPendingReply(itemId: "run-1", path: firstRunPath, actionId: "send-back", prompt: "What should change?"), "a reply first asks for one line, on its item at its path, with the Snapshot's prompt")
        XCTAssertEqual(requests, [], "the handler is not called until the person sends the line")

        model.setReplyText("Please add a screenshot.")
        model.submitReply()

        XCTAssertEqual(requests, [BarActionRequest(itemId: "run-1", actionId: "send-back", text: "Please add a screenshot.")], "sending passes the typed line to the handler with the item id and action id")
        XCTAssertNil(model.pendingReply, "sending closes the reply field")
    }

    func testCancellingAReplyClosesItWithoutCallingTheHandler() {
        var requests: [BarActionRequest] = []
        let model = BarSnapshotModel(actionHandler: { request in
            requests.append(request)
            return nil
        })
        let item = GroupItem(id: "run-1", title: "Run")
        let sendBack = SnapshotAction(id: "send-back", label: "Send back", kind: .reply)

        model.activate(sendBack, on: item, at: firstRunPath)
        model.setReplyText("Never mind")
        model.cancelReply()

        XCTAssertNil(model.pendingReply, "cancelling closes the reply field")
        XCTAssertEqual(requests, [], "cancelling never reaches the handler")
    }

    func testALinkActionOpensItsAddressWithoutCallingTheHandler() {
        var requests: [BarActionRequest] = []
        var opened: [URL] = []
        let model = BarSnapshotModel(
            actionHandler: { request in requests.append(request); return nil },
            openURL: { opened.append($0) }
        )
        let item = GroupItem(id: "run-1", title: "Run")
        let openRun = SnapshotAction(id: "open-run", label: "Open this Run", kind: .link, url: URL(string: "https://example.invalid/runs/run-1")!)

        model.activate(openRun, on: item, at: firstRunPath)

        XCTAssertEqual(opened, [URL(string: "https://example.invalid/runs/run-1")!], "a link opens its address")
        XCTAssertEqual(requests, [], "a link is opened, not handed to the Bar's handler")
    }

    func testAFailedActionShowsTheOnePlainSentenceTheHandlerReturns() {
        let model = BarSnapshotModel(actionHandler: { _ in
            "That Run has already landed, so it cannot be approved."
        })
        let item = GroupItem(id: "run-1", title: "Run")
        let approve = SnapshotAction(id: "approve", label: "Approve", kind: .button)

        model.activate(approve, on: item, at: firstRunPath)

        XCTAssertEqual(model.actionErrorMessage, "That Run has already landed, so it cannot be approved.", "the Popup shows the handler's one plain sentence")
    }

    func testARefreshDoesNotClearAFailedActionsSentence() {
        let snapshot = makeSnapshot(title: "Archon", label: SnapshotLabel(text: "1"))
        let model = BarSnapshotModel(
            snapshot: snapshot,
            actionHandler: { _ in "That Run has already landed, so it cannot be approved." }
        )
        let item = GroupItem(id: "run-1", title: "Run")
        let approve = SnapshotAction(id: "approve", label: "Approve", kind: .button)
        model.activate(approve, on: item, at: firstRunPath)
        XCTAssertEqual(model.actionErrorMessage, "That Run has already landed, so it cannot be approved.")

        // The Popup refreshes every 15 seconds while it is open; the next
        // reading must not wipe the sentence the person has not read yet.
        model.setSnapshot(makeSnapshot(title: "Archon, refreshed", label: SnapshotLabel(text: "1")))

        XCTAssertEqual(model.actionErrorMessage, "That Run has already landed, so it cannot be approved.", "a refresh keeps a failed Action's sentence until it is dismissed or the next Action supersedes it")
    }

    func testASuccessfulActionAfterAFailureClearsItsSentence() {
        var shouldFail = true
        let model = BarSnapshotModel(actionHandler: { _ in shouldFail ? "No." : nil })
        let item = GroupItem(id: "run-1", title: "Run")
        let approve = SnapshotAction(id: "approve", label: "Approve", kind: .button)

        model.activate(approve, on: item, at: firstRunPath)
        shouldFail = false
        model.activate(approve, on: item, at: firstRunPath)

        XCTAssertNil(model.actionErrorMessage, "the next Action replaces the failure sentence")
    }

    func testOpeningAndClosingAGroupItemInPlaceByItsPath() {
        let child = GroupItem(id: "work", title: "work")
        let run = GroupItem(id: "run-1", title: "Run", children: [child])
        let model = BarSnapshotModel(snapshot: makeSnapshot(
            source: "archon-bar", title: "Archon", label: SnapshotLabel(text: "1"),
            sections: [.groups(GroupsSection(items: [run]))]
        ))
        let childPath = GroupItemPath(sectionKey: .position(0), itemIds: ["run-1", "work"])
        XCTAssertFalse(model.isExpanded(at: firstRunPath), "a group item starts closed")
        model.toggleExpanded(at: firstRunPath)
        XCTAssertTrue(model.isExpanded(at: firstRunPath), "toggling opens the item in place")
        model.toggleExpanded(at: childPath)
        XCTAssertTrue(model.isExpanded(at: childPath), "a nested child opens independently of its parent")
        model.toggleExpanded(at: firstRunPath)
        XCTAssertFalse(model.isExpanded(at: firstRunPath), "toggling again closes the item")
    }

    func testOpeningOneRunsWorkNodeDoesNotOpenTheOtherRunsWorkNode() throws {
        // archon-bar's Example repeats the child id "work": one under
        // run-example-working and one under run-example-done-node, both in
        // the working Section. Bare ids cannot tell them apart; paths can.
        let model = BarSnapshotModel(snapshot: try exampleSnapshot("archon-bar"))
        let workingWork = GroupItemPath(sectionKey: .id("working"), itemIds: ["run-example-working", "work"])
        let doneWork = GroupItemPath(sectionKey: .id("working"), itemIds: ["run-example-done-node", "work"])

        model.toggleExpanded(at: workingWork)

        XCTAssertTrue(model.isExpanded(at: workingWork), "toggling opens that work node")
        XCTAssertFalse(model.isExpanded(at: doneWork), "the other Run's work node, with the same id, stays closed")
    }

    func testAnOpenedItemInTheWorkingSectionStaysOpenWhenTheWaitingSectionGoes() throws {
        // archon-bar's Example puts its working Runs in the Section with
        // id "working", after the waiting Section: when no Run is waiting
        // that first Section is gone and the working Section is first, so
        // a path keyed by position would point at nothing on the refresh.
        let snapshot = try exampleSnapshot("archon-bar")
        let model = BarSnapshotModel(snapshot: snapshot)
        model.toggleExpanded(at: workingRunPath)

        model.setSnapshot(snapshotWithoutWaitingSection(snapshot))

        XCTAssertTrue(model.isExpanded(at: workingRunPath), "an opened Run stays open when the section before its own comes or goes")
    }

    func testAReplyOpenedInTheWorkingSectionSurvivesTheWaitingSectionGoing() throws {
        let snapshot = try exampleSnapshot("archon-bar")
        let model = BarSnapshotModel(snapshot: snapshot, actionHandler: { _ in nil })
        guard case .groups(let working) = snapshot.sections[1],
              let workingRun = working.items.first(where: { $0.id == "run-example-working" })
        else { return XCTFail("archon-bar's Example has a working Run in its working Section") }
        let sendBack = SnapshotAction(id: "send-back", label: "Send back", kind: .reply, prompt: "What should change?")
        model.activate(sendBack, on: workingRun, at: workingRunPath)
        model.setReplyText("Please add a screenshot.")

        model.setSnapshot(snapshotWithoutWaitingSection(snapshot))

        XCTAssertEqual(model.pendingReply, BarPendingReply(itemId: "run-example-working", path: workingRunPath, actionId: "send-back", prompt: "What should change?"), "a reply being typed stays on its Run when the section before its own comes or goes")
        XCTAssertEqual(model.replyText, "Please add a screenshot.", "and the typed line is still there")
    }

    func testAReplyIsPendingOnlyOnTheWorkNodeItWasPressedOn() throws {
        let snapshot = try exampleSnapshot("archon-bar")
        let model = BarSnapshotModel(snapshot: snapshot, actionHandler: { _ in nil })
        guard case .groups(let working) = snapshot.sections[1],
              let doneRun = working.items.last,
              let work = doneRun.children?.first
        else { return XCTFail("archon-bar's Example has a second working Run with a work node") }
        let sendBack = SnapshotAction(id: "send-back", label: "Send back", kind: .reply, prompt: "What should change?")

        model.activate(sendBack, on: work, at: GroupItemPath(sectionKey: .id("working"), itemIds: ["run-example-done-node", "work"]))

        XCTAssertEqual(
            model.pendingReply,
            BarPendingReply(itemId: "work", path: GroupItemPath(sectionKey: .id("working"), itemIds: ["run-example-done-node", "work"]), actionId: "send-back", prompt: "What should change?"),
            "the reply field belongs to the pressed work node at its path, not to the other Run's work node with the same id"
        )
    }

    func testARefreshDoesNotClearAReplyThatFailedToSend() {
        let item = GroupItem(id: "run-1", title: "Run")
        let snapshot = makeSnapshot(
            source: "archon-bar", title: "Archon", label: SnapshotLabel(text: "1"),
            sections: [.groups(GroupsSection(items: [item]))]
        )
        let model = BarSnapshotModel(
            snapshot: snapshot,
            actionHandler: { _ in "That Run has already landed, so it cannot be sent back." }
        )
        let path = firstRunPath
        let sendBack = SnapshotAction(id: "send-back", label: "Send back", kind: .reply)
        model.activate(sendBack, on: item, at: path)
        model.setReplyText("Please add a screenshot.")
        model.submitReply()
        XCTAssertEqual(model.actionErrorMessage, "That Run has already landed, so it cannot be sent back.")
        XCTAssertEqual(model.pendingReply?.path, path, "a failed reply stays open so the line can be sent again")

        model.setSnapshot(snapshot)

        XCTAssertEqual(model.actionErrorMessage, "That Run has already landed, so it cannot be sent back.", "a refresh does not clear the sentence of a reply that failed to send")
        XCTAssertEqual(model.pendingReply?.path, path, "and the reply field stays open on its item")
        XCTAssertEqual(model.replyText, "Please add a screenshot.", "and the typed line is still there")
    }

    func testOnlyPerformableActionsAreAvailableWithoutAHandler() {
        let model = BarSnapshotModel()

        XCTAssertEqual(model.availableActions(on: runItemWithEveryKindOfAction()).map(\.id), ["open-run"], "with no handler passed in, button and reply Actions are not offered, and neither is a link with no address")
    }

    func testALinkWithNoAddressIsNotAvailableEvenWithAHandler() {
        let model = BarSnapshotModel(actionHandler: { _ in nil })

        XCTAssertEqual(model.availableActions(on: runItemWithEveryKindOfAction()).map(\.id), ["approve", "send-back", "open-run"], "a handler makes buttons and replies available, but a link with no address is never offered")
    }

    // MARK: - Ticking times

    func testTickingTimesAreRedrawnEvery15Seconds() {
        XCTAssertEqual(
            BarPopupView<EmptyView>.tickingRedrawInterval, 15,
            "the Popup's timeline redraws Ticking times every 15 seconds"
        )
    }

    func testACountingDownTickingFigureRewordsItselfFromItsInstant() {
        // usage-bar's 5 Hour reset: 21:12 counted down from 18:00 is 3h12m.
        let value = SnapshotValue(
            text: "in 3h12m",
            until: Date(timeIntervalSince1970: 1_700_000_000 + 11_520)
        )
        let atStart = Date(timeIntervalSince1970: 1_700_000_000)

        XCTAssertEqual(value.displayedText(at: atStart), "in 3h12m")
        XCTAssertEqual(
            value.displayedText(at: atStart.addingTimeInterval(60)), "in 3h11m",
            "a minute later the same Snapshot figure reads 3h11m, in the shared wording"
        )
    }

    func testACountingUpTickingFigureRewordsItselfFromItsInstant() {
        let value = SnapshotValue(
            text: "4m",
            since: Date(timeIntervalSince1970: 1_700_000_000 - 240)
        )
        let atStart = Date(timeIntervalSince1970: 1_700_000_000)

        XCTAssertEqual(value.displayedText(at: atStart), "4m")
        XCTAssertEqual(
            value.displayedText(at: atStart.addingTimeInterval(3_600)), "1h4m",
            "an hour later the working time reads 1h4m, in the shared wording"
        )
    }

    func testAMeterShowsItsResetAsATickingTime() {
        let item = MeterItem(
            id: "five_hour", name: "5 Hour", fraction: 0.12,
            value: SnapshotValue(text: "12% used", value: 12, unit: "%", color: .green),
            resetsAt: Date(timeIntervalSince1970: 1_700_000_000 + 11_520)
        )
        let atStart = Date(timeIntervalSince1970: 1_700_000_000)

        XCTAssertEqual(item.resetText(at: atStart), "resets in 3h12m")
        XCTAssertEqual(
            item.resetText(at: atStart.addingTimeInterval(60)), "resets in 3h11m",
            "the reset line ticks down with the clock between Snapshot refreshes"
        )
    }

    func testAPlainFigureShowsTheBarsOwnTextUnchanged() {
        let value = SnapshotValue(text: "47.21 GB", value: 47.21, unit: "GB")

        XCTAssertEqual(
            value.displayedText(at: Date(timeIntervalSince1970: 1_700_000_000)), "47.21 GB",
            "no renderer formats a number: a frozen figure is the Bar's text as sent"
        )
    }

    // MARK: - The Popup, rendered to an image (the smoke seam)

    @MainActor
    func testThePopupRendersEachExampleSnapshotToAnImageWithoutFailing() throws {
        for source in ["usage-bar", "archon-bar", "memory-bar"] {
            let snapshot = try exampleSnapshot(source)
            let model = BarSnapshotModel(snapshot: snapshot)
            expandEveryGroupItem(in: model)
            let popup = BarPopupView(model: model) {
                Button("Refresh") {}
                Button("Quit") {}
            }
            let renderer = ImageRenderer(content: popup)
            renderer.scale = 1

            let image = try XCTUnwrap(
                renderer.nsImage,
                "\(source)'s Popup — figures, meters, links and notices — renders to an image"
            )
            XCTAssertEqual(
                image.size.width, 380,
                "\(source)'s Popup is 380 points wide"
            )
        }
    }

    @MainActor
    func testThePopupSkipsASectionKindItDoesNotKnowWithoutFailing() throws {
        let json = """
        {
          "schema": "bar-snapshot/1",
          "source": "usage-bar",
          "title": "Usage",
          "generatedAt": "2026-12-13T18:00:00Z",
          "refreshSeconds": 60,
          "label": { "text": "12%" },
          "sections": [
            { "kind": "from-a-newer-bar", "id": "future", "items": [] },
            { "kind": "notice", "text": "Known notice still shows." }
          ]
        }
        """
        let model = BarSnapshotModel(snapshot: try Snapshot.decode(Data(json.utf8)))
        let renderer = ImageRenderer(content: BarPopupView(model: model))

        XCTAssertNotNil(
            renderer.nsImage,
            "an unknown Section kind is skipped rather than failing the Popup"
        )
    }

    @MainActor
    func testThePopupDrawsAnOpenedReplyFieldAndAFailedActionSentence() throws {
        let snapshot = try exampleSnapshot("archon-bar")
        let failureSentence = "That Run has already landed, so it cannot be approved."
        let model = BarSnapshotModel(snapshot: snapshot, actionHandler: { _ in
            failureSentence
        })
        expandEveryGroupItem(in: model)
        guard case .groups(let waiting) = snapshot.sections[0],
              let waitingItem = waiting.items.first,
              let approve = waitingItem.actions?.first(where: { $0.id == "approve" }),
              let sendBack = waitingItem.actions?.first(where: { $0.id == "send-back" })
        else { return XCTFail("archon-bar's Example has a waiting Run with approve and send-back Actions") }

        let waitingPath = GroupItemPath(sectionKey: .id("waiting"), itemIds: [waitingItem.id])
        model.activate(approve, on: waitingItem, at: waitingPath)
        model.activate(sendBack, on: waitingItem, at: waitingPath)
        model.setReplyText("Please add a screenshot.")

        XCTAssertEqual(
            model.actionErrorMessage,
            failureSentence,
            "the failed approve leaves its one plain sentence on the model, for the Popup to draw"
        )
        XCTAssertEqual(
            model.pendingReply,
            BarPendingReply(itemId: waitingItem.id, path: waitingPath, actionId: "send-back", prompt: sendBack.prompt),
            "the send-back reply is open on the waiting Run, for the Popup to draw its field"
        )
        XCTAssertEqual(model.replyText, "Please add a screenshot.", "the typed reply line is on the model")

        // The same Popup with neither the reply open nor the failure
        // sentence, and the same Popup with each one on its own: each
        // drawn image must differ from the plain one, or that piece --
        // the reply field, the failure sentence -- is not being drawn.
        let plainModel = expandedModel(for: snapshot, failureSentence: failureSentence)
        XCTAssertNil(plainModel.pendingReply, "the Popup without them has no reply open")
        XCTAssertNil(plainModel.actionErrorMessage, "the Popup without them has no failure sentence")
        let plainImage = try popupImage(of: plainModel)

        let replyOnlyModel = expandedModel(for: snapshot, failureSentence: failureSentence)
        replyOnlyModel.activate(sendBack, on: waitingItem, at: waitingPath)
        replyOnlyModel.setReplyText("Please add a screenshot.")
        XCTAssertNotNil(replyOnlyModel.pendingReply, "the reply-only Popup has the reply open")
        XCTAssertNil(replyOnlyModel.actionErrorMessage, "the reply-only Popup has no failure sentence")

        let failureOnlyModel = expandedModel(for: snapshot, failureSentence: failureSentence)
        failureOnlyModel.activate(approve, on: waitingItem, at: waitingPath)
        XCTAssertEqual(
            failureOnlyModel.actionErrorMessage,
            failureSentence,
            "the failure-only Popup has the failure sentence"
        )
        XCTAssertNil(failureOnlyModel.pendingReply, "the failure-only Popup has no reply open")

        XCTAssertNotEqual(
            try popupImage(of: model).tiffRepresentation,
            plainImage.tiffRepresentation,
            "the drawn Popup with the reply field and the failure sentence differs from the Popup without them"
        )
        XCTAssertNotEqual(
            try popupImage(of: replyOnlyModel).tiffRepresentation,
            plainImage.tiffRepresentation,
            "the drawn Popup with only the reply field open differs from the Popup without it, so the field is drawn"
        )
        XCTAssertNotEqual(
            try popupImage(of: failureOnlyModel).tiffRepresentation,
            plainImage.tiffRepresentation,
            "the drawn Popup with only the failure sentence differs from the Popup without it, so the sentence is drawn"
        )
    }

    // MARK: - The FlowLayout seam

    @MainActor
    func testFlowLayoutReportsTheWidestRowsWidthWhenItsRowsDiffer() throws {
        // Boxes of 50, 40 and 20 points in a 100-point proposal with
        // 6 points of spacing: the first row holds 50 + 6 + 40 = 96
        // points, the second row holds the 20-point box alone.
        // Clear, not a colour: only the boxes' sizes matter here, and no
        // Snapshot Color word should be spelled as a SwiftUI colour outside
        // SnapshotColor+SwiftUI.swift, even in a test.
        let renderer = ImageRenderer(content: FlowLayout(spacing: 6) {
            Color.clear.frame(width: 50, height: 10)
            Color.clear.frame(width: 40, height: 10)
            Color.clear.frame(width: 20, height: 10)
        })
        renderer.scale = 1
        renderer.proposedSize = ProposedViewSize(width: 100, height: 100)

        let image = try XCTUnwrap(renderer.nsImage, "the flowed boxes render to an image")
        XCTAssertEqual(
            image.size.width, 96,
            "the layout reports the widest row's width (50 + 6 + 40), not the last row's, so a container wraps its Action buttons at the widest row"
        )
    }

    // MARK: - Helpers

    /// The Examples folder at the package root, as the BarSnapshot tests read it.
    private var examplesFolder: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()  // BarKitUITests
            .deletingLastPathComponent()  // Tests
            .deletingLastPathComponent()  // the package root
            .appendingPathComponent("Examples", isDirectory: true)
    }

    /// archon-bar's Example Snapshot without its waiting Section: the
    /// same Snapshot a refresh hands the model when no Run is waiting.
    private func snapshotWithoutWaitingSection(_ snapshot: Snapshot) -> Snapshot {
        var copy = snapshot
        copy.sections.removeAll { $0.id == "waiting" }
        return copy
    }

    private func exampleSnapshot(_ source: String) throws -> Snapshot {
        try Snapshot.decode(Data(
            contentsOf: examplesFolder.appendingPathComponent("\(source).json")
        ))
    }

    /// Counts how many times the Label model the Label view watches
    /// publishes while `body` runs, so the Label redraw tests above read
    /// as hand a Snapshot in, then check the count.
    private func countLabelChanges(
        of model: BarSnapshotModel, whileRunning body: () -> Void
    ) -> Int {
        var changes = 0
        model.labelModel.objectWillChange
            .sink { changes += 1 }
            .store(in: &cancellables)
        body()
        return changes
    }

    /// A model for `snapshot`, every group item opened, whose handler fails
    /// with `failureSentence`: the plain Popup the reply-and-failure test
    /// then reopens pieces of, one at a time.
    private func expandedModel(for snapshot: Snapshot, failureSentence: String) -> BarSnapshotModel {
        let model = BarSnapshotModel(snapshot: snapshot, actionHandler: { _ in
            failureSentence
        })
        expandEveryGroupItem(in: model)
        return model
    }

    /// The Popup drawn to an image at scale 1, so two drawings of it can be
    /// compared pixel for pixel.
    @MainActor
    private func popupImage(of model: BarSnapshotModel) throws -> NSImage {
        let renderer = ImageRenderer(content: BarPopupView(model: model))
        renderer.scale = 1
        return try XCTUnwrap(renderer.nsImage, "the Popup renders to an image")
    }

    /// Opens every group item that has children, nested, so the smoke render
    /// draws the children and the Actions a closed item would hide.
    private func expandEveryGroupItem(in model: BarSnapshotModel) {
        guard let snapshot = model.snapshot else { return }
        for (sectionIndex, section) in snapshot.sections.enumerated() {
            guard case .groups(let groups) = section else { continue }
            func open(_ item: GroupItem, ancestors: [String]) {
                let path = GroupItemPath(sectionKey: GroupItemPath.sectionKey(for: section, at: sectionIndex), itemIds: ancestors + [item.id])
                if item.children?.isEmpty == false { model.toggleExpanded(at: path) }
                item.children?.forEach { open($0, ancestors: path.itemIds) }
            }
            groups.items.forEach { open($0, ancestors: []) }
        }
    }

    private func makeModelWithListSection(_ list: ListSection) -> BarSnapshotModel {
        BarSnapshotModel(snapshot: makeSnapshot(
            source: "memory-bar", title: "Memory",
            label: SnapshotLabel(text: "47G"),
            sections: [.list(list)]
        ))
    }

    /// One searchable process list, as memory-bar's Example sends it.
    private func makeProcessList() -> ListSection {
        ListSection(
            id: "processes", title: "Processes", searchable: true, searchColumn: "name",
            note: "Sizes approximate",
            columns: [ListColumn(id: "name", title: "Process Name"), ListColumn(id: "footprint", title: "Memory footprint", align: "right")],
            rows: [
                ListRow(id: "101", cells: ["name": SnapshotValue(text: "Safari Web Content"), "footprint": SnapshotValue(text: "1.2 GB")]),
                ListRow(id: "102", cells: ["name": SnapshotValue(text: "WindowServer"), "footprint": SnapshotValue(text: "812.4 MB")]),
                ListRow(id: "103", cells: ["name": SnapshotValue(text: "safari"), "footprint": SnapshotValue(text: "240.0 MB")])
            ]
        )
    }

    /// One Run carrying a button, a reply, a link with an address and a
    /// link without one, so the availability tests read the same item.
    private func runItemWithEveryKindOfAction() -> GroupItem {
        GroupItem(id: "run-1", title: "Run", actions: [
            SnapshotAction(id: "approve", label: "Approve", kind: .button),
            SnapshotAction(id: "send-back", label: "Send back", kind: .reply),
            SnapshotAction(id: "open-run", label: "Open this Run", kind: .link, url: URL(string: "https://example.invalid/runs/run-1")!),
            SnapshotAction(id: "nowhere", label: "Nowhere", kind: .link)
        ])
    }

    private func makeSnapshot(
        source: String = "usage-bar",
        title: String,
        label: SnapshotLabel,
        sections: [SnapshotSection] = [.notice(NoticeSection(text: "Nothing to do."))]
    ) -> Snapshot {
        Snapshot(
            source: source,
            title: title,
            generatedAt: Date(timeIntervalSince1970: 1_700_000_000),
            refreshSeconds: 60,
            label: label,
            sections: sections
        )
    }
}
