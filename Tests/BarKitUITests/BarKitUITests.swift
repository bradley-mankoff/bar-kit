import AppKit
import Combine
import Foundation
import SwiftUI
import XCTest
import BarSnapshot
// @testable so the FlowLayout test below can lay out fixed-size boxes
// through the same Layout the Popup wraps its Action buttons in, and so
// the nested-indent test can read the Popup's internal indent value;
// every other test crosses only the public seam.
@testable import BarKitUI
import TestSupport

/// The seams are the ones a Bar crosses: the model object it hands each new
/// Snapshot to, the Label image MenuBarExtra draws, and the Popup it shows.
/// Tests read behaviour back through those public interfaces — the published
/// Snapshot, the published Popup-open reading, the Label image itself, and
/// an image rendered from the Popup — never through a view's internals. The
/// one exception is the FlowLayout test: it lays out fixed-size boxes through
/// the internal Layout directly, because the Popup's fixed width gives no
/// public reading of the width its sizeThatFits reports. A second exception
/// is the nested-indent test: it reads BarPopupView's internal indent value
/// directly, because that value has no public reading and measuring text
/// origins from rendered pixels would be brittle. The Snapshot model
/// runs on the main actor, so these tests cross its seam from there too.
@MainActor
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

    func testPressingAButtonActionCallsTheBarsHandlerWithTheItemAndActionIds() async {
        let handler = GatedActionHandler(result: nil)
        handler.release()
        let model = BarSnapshotModel(actionHandler: handler.actionHandler)
        let item = GroupItem(id: "run-1", title: "factory \u{00B7} fac-1")
        let approve = SnapshotAction(id: "approve", label: "Approve", kind: .button)

        model.activate(approve, on: item, at: firstRunPath)
        await waitUntil("the handler to finish") { handler.finishedCount == 1 }

        XCTAssertEqual(handler.requests, [BarActionRequest(itemId: "run-1", actionId: "approve")], "a button calls the one handler the Bar passed in, with the item id and the action id and no text")
        XCTAssertNil(model.actionErrorMessage, "a handler that reports no failure leaves no sentence to show")
    }

    func testAReplyActionFirstAsksForOneLineAndThenPassesItToTheHandler() async {
        let handler = GatedActionHandler(result: nil)
        handler.release()
        let model = BarSnapshotModel(actionHandler: handler.actionHandler)
        let item = GroupItem(id: "run-1", title: "factory \u{00B7} fac-1")
        let sendBack = SnapshotAction(id: "send-back", label: "Send back", kind: .reply, prompt: "What should change?")

        model.activate(sendBack, on: item, at: firstRunPath)

        XCTAssertEqual(model.pendingReply, BarPendingReply(itemId: "run-1", path: firstRunPath, actionId: "send-back", prompt: "What should change?"), "a reply first asks for one line, on its item at its path, with the Snapshot's prompt")
        XCTAssertEqual(handler.requests, [], "the handler is not called until the person sends the line")

        model.setReplyText("Please add a screenshot.")
        model.submitReply()
        await waitUntil("the handler to finish") { handler.finishedCount == 1 }
        await waitUntil("the reply field to close") { model.pendingReply == nil }

        XCTAssertEqual(handler.requests, [BarActionRequest(itemId: "run-1", actionId: "send-back", text: "Please add a screenshot.")], "sending passes the typed line to the handler with the item id and action id")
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

    func testAFailedActionShowsTheOnePlainSentenceTheHandlerReturns() async {
        let model = BarSnapshotModel(actionHandler: { _ in
            "That Run has already landed, so it cannot be approved."
        })
        let item = GroupItem(id: "run-1", title: "Run")
        let approve = SnapshotAction(id: "approve", label: "Approve", kind: .button)

        model.activate(approve, on: item, at: firstRunPath)
        await waitUntil("the handler's sentence to be published") { model.actionErrorMessage == "That Run has already landed, so it cannot be approved." }

        XCTAssertEqual(model.actionErrorMessage, "That Run has already landed, so it cannot be approved.", "the Popup shows the handler's one plain sentence")
    }

    func testARefreshDoesNotClearAFailedActionsSentence() async {
        let snapshot = makeSnapshot(title: "Archon", label: SnapshotLabel(text: "1"))
        let model = BarSnapshotModel(
            snapshot: snapshot,
            actionHandler: { _ in "That Run has already landed, so it cannot be approved." }
        )
        let item = GroupItem(id: "run-1", title: "Run")
        let approve = SnapshotAction(id: "approve", label: "Approve", kind: .button)
        model.activate(approve, on: item, at: firstRunPath)
        await waitUntil("the handler's sentence to be published") { model.actionErrorMessage == "That Run has already landed, so it cannot be approved." }
        XCTAssertEqual(model.actionErrorMessage, "That Run has already landed, so it cannot be approved.")

        // The Popup refreshes every 15 seconds while it is open; the next
        // reading must not wipe the sentence the person has not read yet.
        model.setSnapshot(makeSnapshot(title: "Archon, refreshed", label: SnapshotLabel(text: "1")))

        XCTAssertEqual(model.actionErrorMessage, "That Run has already landed, so it cannot be approved.", "a refresh keeps a failed Action's sentence until it is dismissed or the next Action supersedes it")
    }

    func testASuccessfulActionAfterAFailureClearsItsSentence() async {
        let handler = GatedActionHandler(result: "No.")
        handler.release()
        let model = BarSnapshotModel(actionHandler: handler.actionHandler)
        let item = GroupItem(id: "run-1", title: "Run")
        let approve = SnapshotAction(id: "approve", label: "Approve", kind: .button)

        model.activate(approve, on: item, at: firstRunPath)
        await waitUntil("the handler's sentence to be published") { model.actionErrorMessage == "No." }
        handler.result = nil
        model.activate(approve, on: item, at: firstRunPath)
        await waitUntil("the handler to finish again") { handler.finishedCount == 2 }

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

    func testARefreshDoesNotClearAReplyThatFailedToSend() async {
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
        await waitUntil("the handler's sentence to be published") { model.actionErrorMessage == "That Run has already landed, so it cannot be sent back." }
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

    func testPressingAButtonReturnsAtOnceAndTheHandlerIsCalledWithTheItemAndActionIds() async {
        let handler = GatedActionHandler(result: nil)
        let model = BarSnapshotModel(actionHandler: handler.actionHandler)
        let item = GroupItem(id: "run-1", title: "Run")
        let approve = SnapshotAction(id: "approve", label: "Approve", kind: .button)

        model.activate(approve, on: item, at: firstRunPath)

        await waitUntil("the handler to be called") { !handler.requests.isEmpty }

        XCTAssertEqual(handler.requests, [BarActionRequest(itemId: "run-1", actionId: "approve")], "pressing the button calls the handler with the item id and the action id and no text")
        XCTAssertEqual(handler.finishedCount, 0, "activate returned while the handler was still working: it had been called and had not finished, so the Popup was not frozen waiting for it")
        XCTAssertNil(model.actionErrorMessage, "no sentence shows while the handler is still working")

        handler.release()
        await waitUntil("the handler to finish") { handler.finishedCount == 1 }
        await waitUntil("the running mark to clear") { !model.isActionRunning(approve.id, at: firstRunPath) }
    }

    func testAHandlerThatFinishesLaterWithASentencePublishesItAsTheActionErrorMessage() async {
        let sentence = "That Run has already landed, so it cannot be approved."
        let handler = GatedActionHandler(result: sentence)
        let model = BarSnapshotModel(actionHandler: handler.actionHandler)
        let item = GroupItem(id: "run-1", title: "Run")
        let approve = SnapshotAction(id: "approve", label: "Approve", kind: .button)

        model.activate(approve, on: item, at: firstRunPath)
        await waitUntil("the handler to be called") { !handler.requests.isEmpty }
        XCTAssertNil(model.actionErrorMessage, "no sentence shows while the handler is still working")

        handler.release()

        await waitUntil("the handler's sentence to be published") { model.actionErrorMessage == sentence }
        XCTAssertEqual(model.actionErrorMessage, sentence, "when the handler finishes later with a sentence, the model publishes it as actionErrorMessage, exactly as a synchronous handler's sentence was published")
    }

    func testASentReplyStaysOpenWithItsTypedLineWhileTheHandlerRunsAndAfterAFailure() async {
        let sentence = "That Run has already landed, so it cannot be sent back."
        let handler = GatedActionHandler(result: sentence)
        let model = BarSnapshotModel(actionHandler: handler.actionHandler)
        let item = GroupItem(id: "run-1", title: "Run")
        let sendBack = SnapshotAction(id: "send-back", label: "Send back", kind: .reply, prompt: "What should change?")
        let expectedReply = BarPendingReply(itemId: "run-1", path: firstRunPath, actionId: "send-back", prompt: "What should change?")

        model.activate(sendBack, on: item, at: firstRunPath)
        model.setReplyText("Please add a screenshot.")
        model.submitReply()
        await waitUntil("the handler to be called") { !handler.requests.isEmpty }

        XCTAssertEqual(handler.requests, [BarActionRequest(itemId: "run-1", actionId: "send-back", text: "Please add a screenshot.")], "sending passes the typed line to the handler with the item id and action id")
        XCTAssertEqual(model.pendingReply, expectedReply, "the reply field stays open while the handler runs")
        XCTAssertEqual(model.replyText, "Please add a screenshot.", "and the typed line stays while the handler runs")

        handler.release()

        await waitUntil("the handler's sentence to be published") { model.actionErrorMessage == sentence }

        XCTAssertEqual(model.actionErrorMessage, sentence, "the failure sentence shows when the handler finishes")
        XCTAssertEqual(model.pendingReply, expectedReply, "a failed reply stays open so the line can be sent again")
        XCTAssertEqual(model.replyText, "Please add a screenshot.", "and the typed line stays after the failure, so the person does not retype it")
    }

    func testASentReplyClosesOnlyAfterTheHandlerReportsSuccess() async {
        let handler = GatedActionHandler(result: nil)
        let model = BarSnapshotModel(actionHandler: handler.actionHandler)
        let item = GroupItem(id: "run-1", title: "Run")
        let sendBack = SnapshotAction(id: "send-back", label: "Send back", kind: .reply)

        model.activate(sendBack, on: item, at: firstRunPath)
        model.setReplyText("Please add a screenshot.")
        model.submitReply()
        await waitUntil("the handler to be called") { !handler.requests.isEmpty }

        XCTAssertEqual(handler.requests, [BarActionRequest(itemId: "run-1", actionId: "send-back", text: "Please add a screenshot.")], "sending passes the typed line to the handler with the item id and action id")
        XCTAssertNotNil(model.pendingReply, "the reply field stays open while the handler runs")
        XCTAssertEqual(model.replyText, "Please add a screenshot.", "and the typed line stays while the handler runs")

        handler.release()

        await waitUntil("the reply field to close") { model.pendingReply == nil }

        XCTAssertNil(model.pendingReply, "the reply field closes after the handler reports success")
        XCTAssertEqual(model.replyText, "", "and the typed line is cleared when the field closes")
        XCTAssertNil(model.actionErrorMessage, "a handler that reports no failure leaves no sentence to show")
    }

    func testASuccessFromACancelledReplyDoesNotCloseAReplyOpenedSinceOnTheSameItem() async {
        let handler = GatedActionHandler(result: nil)
        let model = BarSnapshotModel(actionHandler: handler.actionHandler)
        let item = GroupItem(id: "run-1", title: "Run")
        let sendBack = SnapshotAction(id: "send-back", label: "Send back", kind: .reply)
        let expectedReply = BarPendingReply(itemId: "run-1", path: firstRunPath, actionId: "send-back")

        model.activate(sendBack, on: item, at: firstRunPath)
        model.setReplyText("First line.")
        model.submitReply()
        await waitUntil("the handler to be called") { !handler.requests.isEmpty }

        // While the first send is still running, the person cancels it and
        // opens the reply on the same item and Action again, typing a new
        // line. The reopened reply has the same values as the cancelled
        // one; only the submission differs.
        model.cancelReply()
        model.activate(sendBack, on: item, at: firstRunPath)
        model.setReplyText("Second line.")

        handler.release()
        await waitUntil("the handler to finish") { handler.finishedCount == 1 }
        await waitUntil("the running mark to clear") { !model.isActionRunning(sendBack.id, at: firstRunPath) }

        XCTAssertEqual(model.pendingReply, expectedReply, "the first send's success does not close the reply opened since, even on the same item and Action")
        XCTAssertEqual(model.replyText, "Second line.", "and the line typed into the reopened reply is still there")

        model.submitReply()
        await waitUntil("the reply field to close") { model.pendingReply == nil }

        XCTAssertEqual(handler.requests, [
            BarActionRequest(itemId: "run-1", actionId: "send-back", text: "First line."),
            BarActionRequest(itemId: "run-1", actionId: "send-back", text: "Second line.")
        ], "each send reached the handler with its own typed line")
        XCTAssertNil(model.pendingReply, "sending the reopened reply closes its field when its handler reports success")
    }

    func testAHandlerThatFinishesLaterWithNilLeavesNoSentence() async {
        let handler = GatedActionHandler(result: nil)
        let model = BarSnapshotModel(actionHandler: handler.actionHandler)
        let item = GroupItem(id: "run-1", title: "Run")
        let approve = SnapshotAction(id: "approve", label: "Approve", kind: .button)

        model.activate(approve, on: item, at: firstRunPath)
        await waitUntil("the handler to be called") { !handler.requests.isEmpty }
        XCTAssertNil(model.actionErrorMessage, "no sentence shows while the handler is still working")

        // A nil result clears nothing and publishes no new value, so
        // the test waits for the handler to finish and for its running
        // mark to clear, which happens only in the model's finish pass,
        // then reads the sentence back.
        handler.release()
        await waitUntil("the handler to finish") { handler.finishedCount == 1 }
        await waitUntil("the running mark to clear") { !model.isActionRunning(approve.id, at: firstRunPath) }

        XCTAssertNil(model.actionErrorMessage, "a handler that finishes later with nil leaves no sentence")
    }

    func testAHandlerThatFinishesAfterASnapshotWithoutItsItemStillPublishesItsSentence() async {
        let sentence = "That Run has already landed, so it cannot be approved."
        let handler = GatedActionHandler(result: sentence)
        let item = GroupItem(id: "run-1", title: "Run")
        let model = BarSnapshotModel(
            snapshot: makeSnapshot(
                source: "archon-bar", title: "Archon", label: SnapshotLabel(text: "1"),
                sections: [.groups(GroupsSection(items: [item]))]
            ),
            actionHandler: handler.actionHandler
        )
        let approve = SnapshotAction(id: "approve", label: "Approve", kind: .button)

        model.activate(approve, on: item, at: firstRunPath)
        await waitUntil("the handler to be called") { !handler.requests.isEmpty }

        // A refresh hands in a Snapshot that no longer holds the item
        // while the handler is still working.
        model.setSnapshot(makeSnapshot(title: "Archon, refreshed", label: SnapshotLabel(text: "1")))

        handler.release()

        await waitUntil("the handler's sentence to be published") { model.actionErrorMessage == sentence }
        XCTAssertEqual(model.actionErrorMessage, sentence, "a result is published even though the fresh Snapshot no longer holds the item, because the sentence is about what the person did")
    }

    func testALateSuccessFromAnEarlierActionDoesNotClearALaterActionsSentence() async {
        let sentence = "That Run has already landed, so it cannot be approved."
        let earlierHandler = GatedActionHandler(result: nil)
        let laterHandler = GatedActionHandler(result: sentence)
        let model = makeModelWithTwoGatedRunHandlers(earlierHandler: earlierHandler, laterHandler: laterHandler)
        let approve = SnapshotAction(id: "approve", label: "Approve", kind: .button)

        model.activate(approve, on: GroupItem(id: "run-1", title: "Run"), at: firstRunPath)
        model.activate(approve, on: GroupItem(id: "run-2", title: "Run"), at: GroupItemPath(sectionKey: .position(0), itemIds: ["run-2"]))

        laterHandler.release()
        await waitUntil("the later Action's sentence to be published") { model.actionErrorMessage == sentence }

        earlierHandler.release()
        await waitUntil("the earlier handler to finish") { earlierHandler.finishedCount == 1 }
        await waitUntil("the earlier Action's running mark to clear") { !model.isActionRunning(approve.id, at: firstRunPath) }

        XCTAssertEqual(model.actionErrorMessage, sentence, "the earlier Action's late success does not clear the sentence the later Action published")
    }

    func testALateFailureFromAnEarlierActionDoesNotReplaceALaterActionsSentence() async {
        let earlierSentence = "The first Run could not be approved."
        let sentence = "That Run has already landed, so it cannot be approved."
        let earlierHandler = GatedActionHandler(result: earlierSentence)
        let laterHandler = GatedActionHandler(result: sentence)
        let model = makeModelWithTwoGatedRunHandlers(earlierHandler: earlierHandler, laterHandler: laterHandler)
        let approve = SnapshotAction(id: "approve", label: "Approve", kind: .button)

        model.activate(approve, on: GroupItem(id: "run-1", title: "Run"), at: firstRunPath)
        model.activate(approve, on: GroupItem(id: "run-2", title: "Run"), at: GroupItemPath(sectionKey: .position(0), itemIds: ["run-2"]))

        laterHandler.release()
        await waitUntil("the later Action's sentence to be published") { model.actionErrorMessage == sentence }

        earlierHandler.release()
        await waitUntil("the earlier handler to finish") { earlierHandler.finishedCount == 1 }
        await waitUntil("the earlier Action's running mark to clear") { !model.isActionRunning(approve.id, at: firstRunPath) }

        XCTAssertEqual(model.actionErrorMessage, sentence, "the earlier Action's late failure does not replace the sentence the later Action published")
    }

    func testALateFailureFromAnEarlierActionShowsWhenTheLaterActionSucceeded() async {
        let earlierSentence = "The first Run could not be approved."
        let earlierHandler = GatedActionHandler(result: earlierSentence)
        let laterHandler = GatedActionHandler(result: nil)
        let model = makeModelWithTwoGatedRunHandlers(earlierHandler: earlierHandler, laterHandler: laterHandler)
        let approve = SnapshotAction(id: "approve", label: "Approve", kind: .button)

        model.activate(approve, on: GroupItem(id: "run-1", title: "Run"), at: firstRunPath)
        model.activate(approve, on: GroupItem(id: "run-2", title: "Run"), at: GroupItemPath(sectionKey: .position(0), itemIds: ["run-2"]))

        // The later Action finishes first, with success. Its nil clears
        // nothing and publishes no visible change, so the test waits for
        // its handler to finish and for its running mark to clear before
        // releasing the earlier Action, rather than racing it.
        laterHandler.release()
        await waitUntil("the later handler to finish") { laterHandler.finishedCount == 1 }
        await waitUntil("the later Action's running mark to clear") { !model.isActionRunning(approve.id, at: GroupItemPath(sectionKey: .position(0), itemIds: ["run-2"])) }

        XCTAssertNil(model.actionErrorMessage, "the later Action succeeded, so no sentence is on screen")

        earlierHandler.release()

        await waitUntil("the earlier Action's late failure sentence to be published") { model.actionErrorMessage == earlierSentence }
        XCTAssertEqual(model.actionErrorMessage, earlierSentence, "the earlier Action's late failure still shows when the later Action succeeded and left no sentence on screen, so the person learns it failed")
    }

    func testALateFailureFromAnEarlierActionShowsWhileTheLaterActionIsStillRunning() async {
        let earlierSentence = "The first Run could not be approved."
        let earlierHandler = GatedActionHandler(result: earlierSentence)
        let laterHandler = GatedActionHandler(result: nil)
        let model = makeModelWithTwoGatedRunHandlers(earlierHandler: earlierHandler, laterHandler: laterHandler)
        let approve = SnapshotAction(id: "approve", label: "Approve", kind: .button)

        model.activate(approve, on: GroupItem(id: "run-1", title: "Run"), at: firstRunPath)
        model.activate(approve, on: GroupItem(id: "run-2", title: "Run"), at: GroupItemPath(sectionKey: .position(0), itemIds: ["run-2"]))
        await waitUntil("both handlers to be called") { earlierHandler.requests.count == 1 && laterHandler.requests.count == 1 }

        earlierHandler.release()

        await waitUntil("the earlier Action's late failure sentence to be published") { model.actionErrorMessage == earlierSentence }
        XCTAssertEqual(model.actionErrorMessage, earlierSentence, "the earlier Action's failure shows even though the later Action is still running, because no later Action's sentence is on screen")
        XCTAssertEqual(laterHandler.finishedCount, 0, "the later Action had not finished")
    }

    func testALaterActionThatSucceedsDoesNotClearAnEarlierActionsLateFailureSentence() async {
        let earlierSentence = "The first Run could not be approved."
        let earlierHandler = GatedActionHandler(result: earlierSentence)
        let laterHandler = GatedActionHandler(result: nil)
        let model = makeModelWithTwoGatedRunHandlers(earlierHandler: earlierHandler, laterHandler: laterHandler)
        let approve = SnapshotAction(id: "approve", label: "Approve", kind: .button)

        model.activate(approve, on: GroupItem(id: "run-1", title: "Run"), at: firstRunPath)
        model.activate(approve, on: GroupItem(id: "run-2", title: "Run"), at: GroupItemPath(sectionKey: .position(0), itemIds: ["run-2"]))
        await waitUntil("both handlers to be called") { earlierHandler.requests.count == 1 && laterHandler.requests.count == 1 }

        earlierHandler.release()
        await waitUntil("the earlier Action's late failure sentence to be published") { model.actionErrorMessage == earlierSentence }

        // The later Action then succeeds. Its nil clears nothing: the
        // sentence on screen belongs to the earlier Action, whose press
        // came first, and B finishing is not a press that supersedes it.
        // The person still learns the earlier Action failed.
        laterHandler.release()
        await waitUntil("the later handler to finish") { laterHandler.finishedCount == 1 }
        await waitUntil("the later Action's running mark to clear") { !model.isActionRunning(approve.id, at: GroupItemPath(sectionKey: .position(0), itemIds: ["run-2"])) }
        XCTAssertEqual(model.actionErrorMessage, earlierSentence, "the earlier Action's late failure sentence stays after the later Action succeeds, because a success clears no sentence")
    }

    func testWhileAHandlerRunsTheModelMarksThePressedActionAsRunningAndClearsTheMarkWhenItSucceeds() async {
        let handler = GatedActionHandler(result: nil)
        let model = BarSnapshotModel(actionHandler: handler.actionHandler)
        let item = GroupItem(id: "run-1", title: "Run")
        let approve = SnapshotAction(id: "approve", label: "Approve", kind: .button)

        model.activate(approve, on: item, at: firstRunPath)
        await waitUntil("the handler to be called") { !handler.requests.isEmpty }

        XCTAssertTrue(model.isActionRunning(approve.id, at: firstRunPath), "while the handler runs, the model marks that Action on that item's path as running")
        XCTAssertFalse(model.isActionRunning("send-back", at: firstRunPath), "an Action that was not pressed is not marked running")

        handler.release()
        await waitUntil("the handler to finish") { handler.finishedCount == 1 }
        await waitUntil("the running mark to clear") { !model.isActionRunning(approve.id, at: firstRunPath) }

        XCTAssertFalse(model.isActionRunning(approve.id, at: firstRunPath), "the running mark clears when the handler finishes with success")
    }

    func testWhileAHandlerRunsTheModelMarksThePressedActionAsRunningAndClearsTheMarkWhenItFailsWithASentence() async {
        let sentence = "That Run has already landed, so it cannot be approved."
        let handler = GatedActionHandler(result: sentence)
        let model = BarSnapshotModel(actionHandler: handler.actionHandler)
        let item = GroupItem(id: "run-1", title: "Run")
        let approve = SnapshotAction(id: "approve", label: "Approve", kind: .button)

        model.activate(approve, on: item, at: firstRunPath)
        await waitUntil("the handler to be called") { !handler.requests.isEmpty }

        XCTAssertTrue(model.isActionRunning(approve.id, at: firstRunPath), "while the handler runs, the model marks that Action on that item's path as running")

        handler.release()

        await waitUntil("the handler's sentence to be published") { model.actionErrorMessage == sentence }
        XCTAssertEqual(model.actionErrorMessage, sentence, "the failure sentence shows when the handler finishes")
        XCTAssertFalse(model.isActionRunning(approve.id, at: firstRunPath), "the running mark clears when the handler finishes with a sentence")
    }

    func testPressingARunningActionAgainDoesNotCallTheHandlerAgainWhileOtherActionsStillCanBePressed() async {
        let handler = GatedActionHandler(result: nil)
        let model = BarSnapshotModel(actionHandler: handler.actionHandler)
        let item = GroupItem(id: "run-1", title: "Run")
        let approve = SnapshotAction(id: "approve", label: "Approve", kind: .button)
        let goToManagerPane = SnapshotAction(id: "go-to-manager-pane", label: "Go to pm-bar-kit in herdr", kind: .button)
        let otherRunPath = GroupItemPath(sectionKey: .position(0), itemIds: ["run-2"])

        model.activate(approve, on: item, at: firstRunPath)
        await waitUntil("the handler to be called") { !handler.requests.isEmpty }

        model.activate(approve, on: item, at: firstRunPath)
        // Give a wrongly-started second call its turn to record itself.
        await giveModelTurn()

        XCTAssertEqual(handler.requests, [BarActionRequest(itemId: "run-1", actionId: "approve")], "a second press of the running Action does not call the handler again")
        XCTAssertTrue(model.isActionRunning(approve.id, at: firstRunPath), "the first press is still running")

        model.activate(goToManagerPane, on: item, at: firstRunPath)
        await waitUntil("the handler to be called for another Action on the same item") { handler.requests.count == 2 }

        XCTAssertTrue(model.isActionRunning(goToManagerPane.id, at: firstRunPath), "another Action on the same item can still be pressed and runs")
        XCTAssertTrue(model.isActionRunning(approve.id, at: firstRunPath), "and the first Action is still running beside it")

        model.activate(approve, on: GroupItem(id: "run-2", title: "Run"), at: otherRunPath)
        await waitUntil("the handler to be called for the same Action on another item") { handler.requests.count == 3 }

        XCTAssertEqual(handler.requests, [
            BarActionRequest(itemId: "run-1", actionId: "approve"),
            BarActionRequest(itemId: "run-1", actionId: "go-to-manager-pane"),
            BarActionRequest(itemId: "run-2", actionId: "approve")
        ], "the same Action on another item can still be pressed")
        XCTAssertTrue(model.isActionRunning(approve.id, at: otherRunPath), "and it is marked running on that other item")

        handler.release()
        await waitUntil("every running mark to clear") {
            !model.isActionRunning(approve.id, at: firstRunPath)
                && !model.isActionRunning(goToManagerPane.id, at: firstRunPath)
                && !model.isActionRunning(approve.id, at: otherRunPath)
        }
    }

    func testSendingAReplyAgainWhileItsSendIsRunningDoesNotCallTheHandlerAgain() async {
        let handler = GatedActionHandler(result: nil)
        let model = BarSnapshotModel(actionHandler: handler.actionHandler)
        let item = GroupItem(id: "run-1", title: "Run")
        let sendBack = SnapshotAction(id: "send-back", label: "Send back", kind: .reply, prompt: "What should change?")
        let expectedReply = BarPendingReply(itemId: "run-1", path: firstRunPath, actionId: "send-back", prompt: "What should change?")

        model.activate(sendBack, on: item, at: firstRunPath)
        model.setReplyText("Please add a screenshot.")
        model.submitReply()
        await waitUntil("the handler to be called") { !handler.requests.isEmpty }

        model.submitReply()
        // Give a wrongly-started second call its turn to record itself.
        await giveModelTurn()

        XCTAssertEqual(handler.requests, [BarActionRequest(itemId: "run-1", actionId: "send-back", text: "Please add a screenshot.")], "sending the reply again while its send is running does not call the handler again")
        XCTAssertTrue(model.isActionRunning(sendBack.id, at: firstRunPath), "the reply's Action is marked running while its send runs")
        XCTAssertEqual(model.pendingReply, expectedReply, "and the reply field stays open while the send runs")
        XCTAssertEqual(model.replyText, "Please add a screenshot.", "and the typed line stays while the send runs")

        handler.release()
        await waitUntil("the reply field to close") { model.pendingReply == nil }

        XCTAssertFalse(model.isActionRunning(sendBack.id, at: firstRunPath), "the running mark clears when the send finishes")
    }

    func testTheSameActionOnAnotherItemWithTheSameItemIdIsNotMarkedRunning() async throws {
        // archon-bar's Example repeats the child id "work": one under
        // run-example-working and one under run-example-done-node, both
        // in the working Section. The running mark is keyed by the
        // item's path, not its bare id, so pressing an Action on one
        // "work" never marks the other's.
        let snapshot = try exampleSnapshot("archon-bar")
        let handler = GatedActionHandler(result: nil)
        let model = BarSnapshotModel(snapshot: snapshot, actionHandler: handler.actionHandler)
        guard case .groups(let working) = snapshot.sections[1],
              let workingRun = working.items.first(where: { $0.id == "run-example-working" }),
              let workingWork = workingRun.children?.first(where: { $0.id == "work" }),
              let doneRun = working.items.first(where: { $0.id == "run-example-done-node" }),
              doneRun.children?.contains(where: { $0.id == "work" }) == true
        else { return XCTFail("archon-bar's Example has a work item under two working Runs") }
        let workingWorkPath = GroupItemPath(sectionKey: .id("working"), itemIds: ["run-example-working", "work"])
        let doneWorkPath = GroupItemPath(sectionKey: .id("working"), itemIds: ["run-example-done-node", "work"])
        let approve = SnapshotAction(id: "approve", label: "Approve", kind: .button)

        model.activate(approve, on: workingWork, at: workingWorkPath)
        await waitUntil("the handler to be called") { !handler.requests.isEmpty }

        XCTAssertEqual(handler.requests, [BarActionRequest(itemId: "work", actionId: "approve")], "the pressed item carries the bare id work, which the other Run's work item shares")
        XCTAssertTrue(model.isActionRunning(approve.id, at: workingWorkPath), "the pressed Action is running on that work item at its path")
        XCTAssertFalse(model.isActionRunning(approve.id, at: doneWorkPath), "the same Action on the other Run's work item, with the same item id, is not marked running")

        handler.release()
        await waitUntil("the running mark to clear") { !model.isActionRunning(approve.id, at: workingWorkPath) }
    }

    func testAFreshSnapshotHandedInWhileAnActionRunsKeepsItsRunningMarkWhileItsItemIsStillInIt() async {
        let item = GroupItem(id: "run-1", title: "Run")
        let snapshot = makeSnapshot(
            source: "archon-bar", title: "Archon", label: SnapshotLabel(text: "1"),
            sections: [.groups(GroupsSection(items: [item]))]
        )
        let handler = GatedActionHandler(result: nil)
        let model = BarSnapshotModel(snapshot: snapshot, actionHandler: handler.actionHandler)
        let approve = SnapshotAction(id: "approve", label: "Approve", kind: .button)

        model.activate(approve, on: item, at: firstRunPath)
        await waitUntil("the handler to be called") { !handler.requests.isEmpty }
        XCTAssertTrue(model.isActionRunning(approve.id, at: firstRunPath), "the pressed Action is running before the refresh")

        model.setSnapshot(makeSnapshot(
            source: "archon-bar", title: "Archon, refreshed", label: SnapshotLabel(text: "1"),
            sections: [.groups(GroupsSection(items: [item]))]
        ))

        XCTAssertTrue(model.isActionRunning(approve.id, at: firstRunPath), "a fresh Snapshot handed in mid-run keeps the running mark while its item is still in it")

        handler.release()
        await waitUntil("the running mark to clear") { !model.isActionRunning(approve.id, at: firstRunPath) }
    }

    func testARunningMarkIsDroppedWhenAFreshSnapshotNoLongerHoldsItsItem() async {
        let item = GroupItem(id: "run-1", title: "Run")
        let snapshot = makeSnapshot(
            source: "archon-bar", title: "Archon", label: SnapshotLabel(text: "1"),
            sections: [.groups(GroupsSection(items: [item]))]
        )
        let handler = GatedActionHandler(result: nil)
        let model = BarSnapshotModel(snapshot: snapshot, actionHandler: handler.actionHandler)
        let approve = SnapshotAction(id: "approve", label: "Approve", kind: .button)

        model.activate(approve, on: item, at: firstRunPath)
        await waitUntil("the handler to be called") { !handler.requests.isEmpty }
        XCTAssertTrue(model.isActionRunning(approve.id, at: firstRunPath), "the pressed Action is running before the refresh")

        model.setSnapshot(makeSnapshot(title: "Archon, refreshed", label: SnapshotLabel(text: "1")))

        XCTAssertFalse(model.isActionRunning(approve.id, at: firstRunPath), "the running mark is dropped when the fresh Snapshot no longer holds its item")

        handler.release()
        await waitUntil("the handler to finish") { handler.finishedCount == 1 }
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
    func testThePopupDrawsAGroupItemsDetailOnItsTitleLine() throws {
        let plainItem = GroupItem(id: "work", title: "work", value: SnapshotValue(text: "21m"))
        let detailedItem = GroupItem(
            id: "work", title: "work", detail: "Claude Opus 5.5 \u{00B7} high",
            value: SnapshotValue(text: "21m")
        )

        let plainImage = try groupPopupImage(for: plainItem)
        let detailedImage = try groupPopupImage(for: detailedItem)

        XCTAssertEqual(
            detailedImage.size.height, plainImage.size.height,
            "the detail sits on the title's line rather than under it, so the row is no taller than without it; a detail drawn on its own line, as a subtitle is, would make the Popup taller"
        )
        XCTAssertNotEqual(
            try hostedGroupPopupTiff(for: detailedItem), try hostedGroupPopupTiff(for: plainItem),
            "the detail is drawn, so the Popup with it differs from the Popup without it"
        )
    }

    @MainActor
    func testAGroupItemWhoseTitleAndDetailOverflowThePopupIsStillOneTitleLineTall() throws {
        let plainItem = GroupItem(
            id: "work", title: "spec-review-and-building-the-thing",
            value: SnapshotValue(text: "21m")
        )
        let overflowingItem = GroupItem(
            id: "work", title: "spec-review-and-building-the-thing",
            detail: "Claude Opus 5.5 \u{00B7} high \u{00B7} a model and thinking level with a great deal more text after it that keeps going and going and going",
            value: SnapshotValue(text: "21m")
        )

        let subtitledItem = GroupItem(
            id: "work", title: "spec-review-and-building-the-thing",
            subtitle: "Claude Opus 5.5 \u{00B7} high",
            value: SnapshotValue(text: "21m")
        )

        let plainImage = try groupPopupImage(for: plainItem)
        let overflowingImage = try groupPopupImage(for: overflowingItem)
        let subtitledImage = try groupPopupImage(for: subtitledItem)

        XCTAssertGreaterThan(
            subtitledImage.size.height, plainImage.size.height,
            "the same text as a subtitle is one line taller, so this measurement can tell one title line from two"
        )
        XCTAssertEqual(
            overflowingImage.size.height, plainImage.size.height,
            "a title and detail that together overflow the Popup still render one title line tall, rather than wrapping the detail onto a second line"
        )
        XCTAssertNotEqual(
            try hostedGroupPopupTiff(for: overflowingItem), try hostedGroupPopupTiff(for: plainItem),
            "the overflowing detail is still drawn, cut at its end, so the Popup with it differs from the Popup without it"
        )
    }

    @MainActor
    func testThePopupDrawsTheDetailOfAStruckGroupItemAsUsual() throws {
        let plainItem = GroupItem(
            id: "review", title: "review", value: SnapshotValue(text: "Skipped"), struck: true
        )
        let detailedItem = GroupItem(
            id: "review", title: "review", detail: "Claude Opus 5.5 \u{00B7} high",
            value: SnapshotValue(text: "Skipped"), struck: true
        )

        let plainImage = try groupPopupImage(for: plainItem)
        let detailedImage = try groupPopupImage(for: detailedItem)

        XCTAssertEqual(
            detailedImage.size.height, plainImage.size.height,
            "a struck item's detail sits on its title's line like any other, so the row is no taller"
        )
        XCTAssertNotEqual(
            try hostedGroupPopupTiff(for: detailedItem), try hostedGroupPopupTiff(for: plainItem),
            "a struck item's detail is drawn as usual, so the Popup with it differs from the Popup without it"
        )
    }

    @MainActor
    func testThePopupDrawsAGroupItemsDetailWithItsSubtitleWithoutMakingTheRowTaller() throws {
        let subtitleOnlyItem = GroupItem(
            id: "work", title: "work", subtitle: "DeepSeek V4.1 Flash",
            value: SnapshotValue(text: "4m")
        )
        let detailedItem = GroupItem(
            id: "work", title: "work", subtitle: "DeepSeek V4.1 Flash",
            detail: "Claude Opus 5.5 \u{00B7} high", value: SnapshotValue(text: "4m")
        )

        let subtitleOnlyImage = try groupPopupImage(for: subtitleOnlyItem)
        let detailedImage = try groupPopupImage(for: detailedItem)

        XCTAssertEqual(
            detailedImage.size.height, subtitleOnlyImage.size.height,
            "the subtitle keeps its own line under a title with a detail, so the row is no taller than with the subtitle alone"
        )
        XCTAssertNotEqual(
            try hostedGroupPopupTiff(for: detailedItem), try hostedGroupPopupTiff(for: subtitleOnlyItem),
            "the detail is drawn beside the subtitle, so the Popup with both differs from the Popup with the subtitle alone"
        )
    }

    @MainActor
    func testThePopupDrawsAnOpenedReplyFieldAndAFailedActionSentence() async throws {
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
        await waitUntil("the failed approve's sentence to be published") { model.actionErrorMessage == failureSentence }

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
        await waitUntil("the failed approve's sentence to be published") { failureOnlyModel.actionErrorMessage == failureSentence }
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

    // One Popup per drawing, each on its own model, as in the
    // reply-and-failure drawing test above: a renderer asked twice
    // for the same Popup may hand back its first drawing.
    @MainActor
    func testThePopupDrawsARunningActionAsWorking() async throws {
        let snapshot = try exampleSnapshot("archon-bar")
        guard let waiting = waitingRunActions(in: snapshot) else { return }

        let (plainModel, _) = gatedExpandedModel(for: snapshot)
        let plainImage = try popupImage(of: plainModel)

        let (runningModel, runningHandler) = gatedExpandedModel(for: snapshot)
        runningModel.activate(waiting.approve, on: waiting.item, at: waiting.path)
        await waitUntil("the handler to be called") { !runningHandler.requests.isEmpty }
        XCTAssertTrue(runningModel.isActionRunning(waiting.approve.id, at: waiting.path), "the pressed approve Action is running, for the Popup to draw it as working")

        XCTAssertNotEqual(
            try popupImage(of: runningModel).tiffRepresentation,
            plainImage.tiffRepresentation,
            "the drawn Popup with approve still running differs from the Popup with nothing running, so its button is drawn as working rather than as a pressable button"
        )
        runningHandler.release()
    }

    @MainActor
    func testThePopupDrawsASendingReplyAsWorking() async throws {
        let snapshot = try exampleSnapshot("archon-bar")
        guard let waiting = waitingRunActions(in: snapshot) else { return }

        let (replyOpenModel, _) = gatedExpandedModel(for: snapshot)
        replyOpenModel.activate(waiting.sendBack, on: waiting.item, at: waiting.path)
        replyOpenModel.setReplyText("Please add a screenshot.")
        XCTAssertNotNil(replyOpenModel.pendingReply, "the reply-only Popup has the reply open and not sending")
        let replyOpenImage = try popupImage(of: replyOpenModel)

        let (sendingModel, sendingHandler) = gatedExpandedModel(for: snapshot)
        sendingModel.activate(waiting.sendBack, on: waiting.item, at: waiting.path)
        sendingModel.setReplyText("Please add a screenshot.")
        sendingModel.submitReply()
        await waitUntil("the handler to be called for the reply") { !sendingHandler.requests.isEmpty }
        XCTAssertTrue(sendingModel.isActionRunning(waiting.sendBack.id, at: waiting.path), "the reply's Action is running, for the Popup to draw its Send as working")

        XCTAssertNotEqual(
            try popupImage(of: sendingModel).tiffRepresentation,
            replyOpenImage.tiffRepresentation,
            "the drawn Popup while the reply is sending differs from the Popup with the reply open but not sending, so Send is drawn as working rather than as a pressable Send"
        )
        sendingHandler.release()
    }

    // MARK: - The nested-row indent (a named value, not a rendered check)

    func testTheIndentOfAnOpenedGroupItemsChildrenIs34Points() {
        XCTAssertEqual(
            BarPopupView<EmptyView>.nestedIndent, 34,
            "BarPopupView's named indent for an opened group item's children is 34 points"
        )
    }

    // MARK: - The FlowLayout seam

    @MainActor
    func testFlowLayoutReportsTheWidestRowsWidthWhenItsRowsDiffer() throws {
        // Boxes of 50, 40 and 20 points in a 100-point proposal with
        // 6 points of spacing: the first row holds 50 + 6 + 40 = 96
        // points, the second row holds the 20-point box alone.
        // The boxes are clear — transparent, with no visible colour —
        // because only their sizes matter to the layout being tested.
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

    /// Waits, up to five seconds, until `condition` holds, reading the state
    /// a Bar reads back through the model's public interface. An
    /// asynchronous handler finishes on its own task, so a test cannot
    /// assert the published result in the same breath as the press that
    /// started it; it waits here for the result to be published instead.
    private func waitUntil(_ waitingFor: String, _ condition: () -> Bool) async {
        if await pollUntil(condition) { return }
        XCTFail("timed out after five seconds waiting for \(waitingFor)")
    }

    /// Gives the model — and any task it started — its turn, so a
    /// handler call a press that should have started nothing wrongly
    /// started has its bounded hundred milliseconds to record itself
    /// before the test asserts that no second call happened. Kept only
    /// for those negative second-press assertions, where no state in
    /// the model signals the absence of a call: wherever a test asserts
    /// model state after a handler finishes, it instead waits until
    /// `isActionRunning` goes false, which happens only inside the
    /// model's finish pass for that handler.
    private func giveModelTurn() async {
        try? await Task.sleep(nanoseconds: 100_000_000)
    }

    /// One model whose one handler routes the Action on "run-1" to
    /// `earlierHandler` and every other Run's Action to `laterHandler`,
    /// so a test can press two Actions and finish their handlers in
    /// either order, releasing each gate on its own. Routing lives here
    /// once, instead of in every overlapping-Action test.
    private func makeModelWithTwoGatedRunHandlers(
        earlierHandler: GatedActionHandler, laterHandler: GatedActionHandler
    ) -> BarSnapshotModel {
        let earlierRunActionHandler = earlierHandler.actionHandler
        let laterRunActionHandler = laterHandler.actionHandler
        return BarSnapshotModel(actionHandler: { request in
            if request.itemId == "run-1" {
                return await earlierRunActionHandler(request)
            }
            return await laterRunActionHandler(request)
        })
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
            contentsOf: ExamplesFolder.folder.appendingPathComponent("\(source).json")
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

    /// A model for `snapshot`, every group item opened, with its own
    /// gated handler that stays running until released: one Popup per
    /// drawing in the running-Action test, so a press on it is still
    /// running when its Popup is drawn.
    private func gatedExpandedModel(for snapshot: Snapshot) -> (BarSnapshotModel, GatedActionHandler) {
        let handler = GatedActionHandler(result: nil)
        let model = BarSnapshotModel(snapshot: snapshot, actionHandler: handler.actionHandler)
        expandEveryGroupItem(in: model)
        return (model, handler)
    }

    /// archon-bar's Example waiting Run, its approve and send-back
    /// Actions, and its path: the one waiting Run the running-Action
    /// drawing tests press, read back out of the Example Snapshot they
    /// hand the Popup, so neither test rebuilds that lookup.
    private func waitingRunActions(in snapshot: Snapshot) -> (
        item: GroupItem, approve: SnapshotAction, sendBack: SnapshotAction, path: GroupItemPath
    )? {
        guard case .groups(let waiting) = snapshot.sections[0],
              let waitingItem = waiting.items.first,
              let approve = waitingItem.actions?.first(where: { $0.id == "approve" }),
              let sendBack = waitingItem.actions?.first(where: { $0.id == "send-back" })
        else {
            XCTFail("archon-bar's Example has a waiting Run with approve and send-back Actions")
            return nil
        }
        return (
            waitingItem, approve, sendBack,
            GroupItemPath(sectionKey: .id("waiting"), itemIds: [waitingItem.id])
        )
    }

    /// The Popup drawn for a Snapshot holding only `item` in one groups
    /// Section, so the detail drawing tests compare two Popups that
    /// differ only in the one item they were handed.
    @MainActor
    private func groupPopupImage(for item: GroupItem) throws -> NSImage {
        let model = BarSnapshotModel(snapshot: makeSnapshot(
            source: "archon-bar", title: "Archon", label: SnapshotLabel(text: "1"),
            sections: [.groups(GroupsSection(items: [item]))]
        ))
        return try popupImage(of: model)
    }

    /// The Popup for a Snapshot holding only `item`, drawn through a
    /// hosting view and returned as TIFF data, for the detail tests'
    /// pixel comparisons. ImageRenderer leaves the scrolling body's
    /// contents undrawn in a test process -- a drawing of the Popup made
    /// through it shows the footer and divider but no section rows -- so
    /// two Popups differing only inside the body, as a detail on the
    /// title's line, compare equal through it however the body changed.
    /// A hosting view drawn to a bitmap after the runloop has turned
    /// draws the body. The spin polls until drawn pixels appear above
    /// the footer (bitmap rows at high y, where the body sits) rather
    /// than sleeping a fixed spell and trusting the body drew by then.
    @MainActor
    private func hostedGroupPopupTiff(for item: GroupItem) throws -> Data {
        let model = BarSnapshotModel(snapshot: makeSnapshot(
            source: "archon-bar", title: "Archon", label: SnapshotLabel(text: "1"),
            sections: [.groups(GroupsSection(items: [item]))]
        ))
        let hosting = NSHostingView(rootView: BarPopupView(model: model))
        let fitting = hosting.fittingSize
        hosting.frame = NSRect(x: 0, y: 0, width: fitting.width, height: fitting.height)
        let bounds = NSRect(x: 0, y: 0, width: fitting.width, height: fitting.height)
        var drawn: NSBitmapImageRep?
        let deadline = Date().addingTimeInterval(2)
        while Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
            hosting.layoutSubtreeIfNeeded()
            guard let rep = hosting.bitmapImageRepForCachingDisplay(in: bounds) else { continue }
            hosting.cacheDisplay(in: bounds, to: rep)
            drawn = rep
            var bodyDrawn = false
            for y in stride(from: Int(fitting.height) - 2, through: Int(fitting.height) - 24, by: -4) {
                for x in stride(from: 4, to: Int(fitting.width) - 4, by: 8) {
                    if (rep.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.05 { bodyDrawn = true; break }
                }
                if bodyDrawn { break }
            }
            if bodyDrawn { break }
        }
        return try XCTUnwrap(drawn?.tiffRepresentation, "the Popup renders to an image")
    }

    /// The Popup drawn to an image at scale 1, so two drawings of it can be
    /// compared pixel for pixel.
    @MainActor
    private func popupImage(of model: BarSnapshotModel) throws -> NSImage {
        let renderer = ImageRenderer(content: BarPopupView(model: model))
        renderer.scale = 1
        return try XCTUnwrap(renderer.nsImage, "the Popup renders to an image")
    }

    /// Opens every group item, nested, so the smoke render draws the
    /// children and the Actions a closed item would hide. The paths are
    /// the model's own `collectPaths(in:)` — the same walk it uses to keep
    /// opened items pointed at the current Snapshot — rather than paths
    /// rebuilt here.
    private func expandEveryGroupItem(in model: BarSnapshotModel) {
        guard let snapshot = model.snapshot else { return }
        for path in BarSnapshotModel.collectPaths(in: snapshot) {
            model.toggleExpanded(at: path)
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

/// Polls `condition` every two milliseconds for up to about five
/// seconds, returning whether it held: the one polling loop the tests
/// and the gated handler below both wait on, so the bound on waiting
/// is spelled once.
private func pollUntil(_ condition: () -> Bool) async -> Bool {
    for _ in 0..<2_500 {
        if condition() { return true }
        try? await Task.sleep(nanoseconds: 2_000_000)
    }
    return condition()
}

/// A stand-in Action handler for the Action tests: it records every request
/// it is called with, then waits until the test releases it before
/// finishing with the result the test gave it, so a test can look at the
/// model while the handler is still working — the moment a slow handler
/// used to freeze the Popup. Releasing it before a press makes it finish
/// at once, which is how the fast-handler tests use it. The wait is bounded
/// (about five seconds) so a handler that blocked its caller would fail
/// the test instead of hanging it: no test holds the gate anywhere near
/// that long.
private final class GatedActionHandler: @unchecked Sendable {
    private let lock = NSLock()
    private var recordedRequests: [BarActionRequest] = []
    private var released = false
    private var finished = 0
    private var resultValue: String?

    init(result: String?) {
        resultValue = result
    }

    /// The handler a test hands the model: records the request, waits for
    /// the release, then finishes with `result`.
    var actionHandler: BarActionHandler {
        { request in await self.handle(request) }
    }

    /// Every request the handler has been called with, in call order.
    var requests: [BarActionRequest] {
        lock.lock()
        defer { lock.unlock() }
        return recordedRequests
    }

    /// How many calls have finished past the gate.
    var finishedCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return finished
    }

    /// The sentence a call made now returns when it finishes, or nil
    /// for success. Each call takes the sentence current when it is
    /// made, so a test changes it between presses to script a failure
    /// then a success without the earlier call changing its answer.
    var result: String? {
        get {
            lock.lock()
            defer { lock.unlock() }
            return resultValue
        }
        set {
            lock.lock()
            defer { lock.unlock() }
            resultValue = newValue
        }
    }

    /// Lets every waiting — and future — call finish at once.
    func release() {
        lock.lock()
        defer { lock.unlock() }
        released = true
    }

    private func handle(_ request: BarActionRequest) async -> String? {
        record(request)
        let result = self.result
        await waitUntilReleased()
        markFinished()
        return result
    }

    private func waitUntilReleased() async {
        _ = await pollUntil { self.isReleased }
    }

    // The locked sections are synchronous helpers of their own, called
    // from the asynchronous handler above: NSLock itself is unavailable
    // from an asynchronous context.
    private func record(_ request: BarActionRequest) {
        lock.lock()
        defer { lock.unlock() }
        recordedRequests.append(request)
    }

    private func markFinished() {
        lock.lock()
        defer { lock.unlock() }
        finished += 1
    }

    private var isReleased: Bool {
        lock.lock()
        defer { lock.unlock() }
        return released
    }
}













