import Foundation
import XCTest
import BarSnapshot
import TestSupport

/// The seam is the public JSON coding of a Bar Snapshot: what a Bar writes and
/// what a renderer (the SwiftUI Popup or the status page) reads back. These
/// tests read the three Example snapshots from the source tree, as the status
/// page will, and check behaviour a caller can see through that coding.
final class ExampleSnapshotTests: XCTestCase {
    private static let sources = ["usage-bar", "archon-bar", "memory-bar"]

    private func exampleData(_ source: String) throws -> Data {
        try Data(contentsOf: ExamplesFolder.folder.appendingPathComponent("\(source).json"))
    }

    private func example(_ source: String) throws -> Snapshot {
        try Snapshot.decode(exampleData(source))
    }

    private func allExamples() throws -> [Snapshot] {
        try Self.sources.map(example)
    }

    func testEachExampleSnapshotDecodesEncodesAndDecodesToTheSameValue() throws {
        for source in Self.sources {
            let decoded = try example(source)
            XCTAssertEqual(decoded.source, source, "\(source) publishes under its own Source name")
            XCTAssertEqual(decoded.schema, Snapshot.schema)
            let redecoded = try Snapshot.decode(decoded.encodedData())
            XCTAssertEqual(redecoded, decoded, "\(source) survives a round trip")
        }
    }

    func testExamplesTogetherHoldEverySectionKind() throws {
        let kinds = Set(try allExamples().flatMap { $0.sections.map(\.kind) })
        XCTAssertEqual(
            kinds,
            [.figures, .meters, .list, .groups, .links, .notice],
            "every Section kind appears in at least one Example snapshot"
        )
    }

    func testExamplesTogetherHoldEveryActionKind() throws {
        let kinds = Set(try allExamples().flatMap { actions(in: $0).map(\.kind) })
        XCTAssertEqual(
            kinds, [.button, .link, .reply],
            "every Action kind appears in at least one Example snapshot"
        )
    }

    func testExamplesHoldAMissingValueWithItsText() throws {
        let missing = try allExamples().flatMap { values(in: $0) }
            .filter { $0.value == nil }
        XCTAssertTrue(
            missing.contains { $0.text == "Unavailable" },
            "a missing figure shows the plain word Unavailable rather than vanishing"
        )
    }

    func testExamplesHoldATickingTimeCountingUp() throws {
        let values = try allExamples().flatMap { values(in: $0) }
        XCTAssertTrue(
            values.contains { $0.since != nil },
            "a Ticking time counting up (since) appears, as archon-bar's working time"
        )
    }

    func testExamplesHoldATickingTimeCountingDown() throws {
        let values = try allExamples().flatMap { values(in: $0) }
        XCTAssertTrue(
            values.contains { $0.until != nil },
            "a Ticking time counting down (until) appears, as usage-bar's reset figure"
        )
    }

    func testExamplesHoldTagsOnGroupItems() throws {
        let tagged = try allExamples().flatMap { groupItems(in: $0) }
            .filter { $0.tags != nil }
        XCTAssertFalse(tagged.isEmpty, "a group item carries tags")
        for tagName in ["project", "pane", "bead"] {
            XCTAssertTrue(
                tagged.contains { $0.tags?[tagName] != nil },
                "archon-bar sends a \(tagName) tag so the status page can group Runs"
            )
        }
    }

    func testTheArchonBarExampleHoldsADetailOnOneChildNode() throws {
        let archon = try example("archon-bar")
        let detailed = groupItems(in: archon).filter { $0.detail != nil }
        XCTAssertEqual(
            detailed.map(\.id), ["build"],
            "archon-bar's Example holds one child node with a detail — the build step, showing its model on its title's line — for both renderers to test against"
        )
        XCTAssertEqual(
            detailed.first?.detail, "Muse Spark \u{00B7} max",
            "the one detailed child node carries its model and thinking level as the detail"
        )
    }

    func testTheArchonBarExampleHoldsAStruckChildNode() throws {
        let archon = try example("archon-bar")
        let struck = groupItems(in: archon).filter(\.struck)
        XCTAssertEqual(
            struck.map(\.id), ["review"],
            "archon-bar's Example holds one struck child node — the skipped review step — for both renderers to test against"
        )
    }

    func testSectionsMayCarryIdTitleAndSubtitle() throws {
        let usage = try example("usage-bar")
        let claude = usage.sections.first { $0.id == "claude" }
        XCTAssertEqual(claude?.kind, .meters)
        XCTAssertEqual(claude?.title, "Claude", "a provider card is headed by its title")
        XCTAssertEqual(claude?.subtitle, "Max plan", "a provider card is headed by its subtitle")
    }

    func testUsageBarMetersShowPercentagesNotTickingTimes() throws {
        let usage = try example("usage-bar")
        let meters = usage.sections.flatMap { section -> [MeterItem] in
            guard case .meters(let meters) = section else { return [] }
            return meters.items
        }
        XCTAssertFalse(meters.isEmpty, "usage-bar's provider meters are present")
        XCTAssertTrue(
            meters.allSatisfy { $0.value.since == nil && $0.value.until == nil },
            "no meter percentage is a Ticking time, so no renderer replaces it with a countdown"
        )
        XCTAssertTrue(
            meters.contains { $0.resetsAt != nil },
            "the reset instant still rides on the meter as resetsAt"
        )
    }

    func testMemoryBarListCellIsAValue() throws {
        let memory = try example("memory-bar")
        let list = try memoryList(memory)
        let safari = list.rows.first { $0.id == "101" }?.cells["footprint"]
        XCTAssertEqual(safari?.text, "1.2 GB")
        XCTAssertEqual(safari?.value, 1.2)
        XCTAssertEqual(safari?.unit, "GB")
    }

    func testMemoryBarMissingListCellCarriesNoNumber() throws {
        let memory = try example("memory-bar")
        let list = try memoryList(memory)
        let kernelTask = list.rows.first { $0.id == "0" }?.cells["footprint"]
        XCTAssertEqual(kernelTask?.text, "Unavailable", "kernel_task's missing footprint keeps its plain word")
        XCTAssertNil(kernelTask?.value, "and carries no number, so it never looks like a zero")
    }

    func testMemoryBarExampleIsASearchableProcessListWithItsNote() throws {
        let memory = try example("memory-bar")
        let list = try memoryList(memory)
        XCTAssertEqual(list.searchable, true)
        XCTAssertEqual(list.searchColumn, "name")
        XCTAssertEqual(list.note, "Sizes approximate")
    }

    func testMemoryBarLabelCarriesItsColor() throws {
        let memory = try example("memory-bar")
        XCTAssertEqual(memory.label.color, .yellow, "memory-bar's Label carries its color")
    }

    private func memoryList(_ memory: Snapshot) throws -> ListSection {
        let list = memory.sections.compactMap { section -> ListSection? in
            if case .list(let list) = section { return list }
            return nil
        }.first
        return try XCTUnwrap(list, "memory-bar's process list section is present")
    }

    // MARK: - Collecting what a caller sees, through the public types only

    private func actions(in snapshot: Snapshot) -> [SnapshotAction] {
        groupItems(in: snapshot).flatMap { $0.actions ?? [] }
    }

    private func groupItems(in snapshot: Snapshot) -> [GroupItem] {
        snapshot.sections.flatMap { section -> [GroupItem] in
            guard case .groups(let groups) = section else { return [] }
            return groups.items.flatMap { Self.itemsAndChildren($0) }
        }
    }

    private static func itemsAndChildren(_ item: GroupItem) -> [GroupItem] {
        [item] + (item.children ?? []).flatMap(itemsAndChildren)
    }

    private func values(in snapshot: Snapshot) -> [SnapshotValue] {
        var found: [SnapshotValue] = []
        for section in snapshot.sections {
            switch section {
            case .figures(let section):
                found += section.items.map(\.value)
            case .meters(let section):
                found += section.items.map(\.value)
            case .groups(let section):
                for item in section.items.flatMap({ Self.itemsAndChildren($0) }) {
                    if let value = item.value { found.append(value) }
                    if let waiting = item.waiting { found.append(waiting) }
                }
            case .list(let section):
                found += section.rows.flatMap { Array($0.cells.values) }
            case .links, .notice:
                break
            }
        }
        return found
    }
}
