import AppKit
import Combine
import Foundation
import SwiftUI
import XCTest
import BarSnapshot
import BarKitUI

/// The seams are the ones a Bar crosses: the model object it hands each new
/// Snapshot to, the Label image MenuBarExtra draws, and the Popup it shows.
/// Tests read behaviour back through those public interfaces — the published
/// Snapshot, the published Popup-open reading, the Label image itself, and
/// an image rendered from the Popup — never through a view's internals.
final class BarKitUITests: XCTestCase {
    private var cancellables: Set<AnyCancellable> = []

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

    // MARK: - Helpers

    /// The Examples folder at the package root, as the BarSnapshot tests read it.
    private var examplesFolder: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()  // BarKitUITests
            .deletingLastPathComponent()  // Tests
            .deletingLastPathComponent()  // the package root
            .appendingPathComponent("Examples", isDirectory: true)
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
