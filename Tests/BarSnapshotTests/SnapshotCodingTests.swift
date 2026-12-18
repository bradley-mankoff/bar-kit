import Foundation
import XCTest
import BarSnapshot

/// The seam is the public JSON coding of a Bar Snapshot: a newer Bar must not
/// break an older renderer, and a Snapshot of the wrong schema is refused in
/// plain words rather than drawn wrongly.
final class SnapshotCodingTests: XCTestCase {
    func testASnapshotWithAnUnknownSectionKindDecodesSkippingIt() throws {
        let snapshot = try Snapshot.decode(Data(json.utf8))
        XCTAssertEqual(snapshot.sections.map(\.kind), [.meters, .notice])
        XCTAssertEqual(snapshot.source, "usage-bar")
    }

    func testUnknownFieldsAreIgnored() throws {
        let snapshot = try Snapshot.decode(Data(json.utf8))
        XCTAssertEqual(snapshot.title, "Usage")
        XCTAssertEqual(snapshot.label.text, "12% · 40%")
    }

    func testAWrongSchemaIsRefusedWithAPlainMessage() {
        let wrong = json.replacingOccurrences(of: "bar-snapshot/1", with: "bar-snapshot/99")
        XCTAssertThrowsError(try Snapshot.decode(Data(wrong.utf8))) { error in
            XCTAssertEqual(
                error.localizedDescription,
                "Expected a bar-snapshot/1 snapshot, but the schema was \"bar-snapshot/99\".",
                "the refusal is one plain sentence a caller can show as-is"
            )
        }
    }

    func testAnUnknownLabelColorWordDecodesAsNoColor() throws {
        let snapshot = try Snapshot.decode(Data(unknownWordsJson.utf8))
        XCTAssertNil(snapshot.label.color, "an unknown Label color word is no color, not a refusal")
    }

    func testAnUnknownValueColorWordDecodesAsNoColor() throws {
        let snapshot = try Snapshot.decode(Data(unknownWordsJson.utf8))
        guard case .meters(let meters) = snapshot.sections[0] else {
            return XCTFail("the first section is the meters section of the fixture")
        }
        XCTAssertNil(meters.items[0].value.color, "an unknown value color word is no color")
    }

    func testAnUnknownNoticeColorWordDecodesAsNoColor() throws {
        let snapshot = try Snapshot.decode(Data(unknownWordsJson.utf8))
        guard case .notice(let notice) = snapshot.sections[1] else {
            return XCTFail("the second section is the notice section of the fixture")
        }
        XCTAssertNil(notice.color, "an unknown notice color word is no color")
    }

    func testAnUnknownActionKindIsSkippedAndKnownActionsRemain() throws {
        let snapshot = try Snapshot.decode(Data(unknownWordsJson.utf8))
        guard case .groups(let groups) = snapshot.sections[2],
              let actions = groups.items[0].actions else {
            return XCTFail("the third section holds a group item with actions")
        }
        XCTAssertEqual(actions.map(\.id), ["approve"], "only the known Action survives")
        XCTAssertEqual(actions.first?.kind, .button)
    }

    func testAGroupItemWithStruckTrueDecodesWithTheMarkAndEncodesItBack() throws {
        let snapshot = try Snapshot.decode(Data(struckJson.utf8))
        guard case .groups(let groups) = snapshot.sections[0],
              let struckItem = groups.items[0].children?.first(where: { $0.id == "build" }) else {
            return XCTFail("the groups section holds a struck child node")
        }
        XCTAssertTrue(struckItem.struck, "a group item sent with struck: true carries the mark")

        let encoded = String(decoding: try snapshot.encodedData(), as: UTF8.self)
        XCTAssertTrue(encoded.contains("\"struck\""), "a struck group item encodes its struck key back")
        let redecoded = try Snapshot.decode(try snapshot.encodedData())
        guard case .groups(let redecodedGroups) = redecoded.sections[0],
              let redecodedStruck = redecodedGroups.items[0].children?.first(where: { $0.id == "build" }) else {
            return XCTFail("the redecoded Snapshot still holds the struck child node")
        }
        XCTAssertTrue(redecodedStruck.struck, "the mark survives a round trip")
    }

    func testAGroupItemWithoutStruckDecodesAsNotStruckAndWritesNoStruckKey() throws {
        let snapshot = try Snapshot.decode(Data(struckJson.utf8))
        guard case .groups(let groups) = snapshot.sections[0],
              let unstruckItem = groups.items[0].children?.first(where: { $0.id == "check" }) else {
            return XCTFail("the groups section holds an unstruck child node")
        }
        XCTAssertFalse(unstruckItem.struck, "a missing struck field means not struck")

        // Encode a Snapshot holding only that unstruck item, so no struck
        // sibling in the same document can put the key in the text.
        let unstruckOnly = Snapshot(
            source: snapshot.source, title: snapshot.title,
            generatedAt: snapshot.generatedAt, refreshSeconds: snapshot.refreshSeconds,
            label: snapshot.label,
            sections: [.groups(GroupsSection(items: [
                GroupItem(id: "run-1", title: "factory \u{00B7} fac-example", children: [unstruckItem])
            ]))]
        )
        let encoded = String(decoding: try unstruckOnly.encodedData(), as: UTF8.self)
        XCTAssertFalse(encoded.contains("struck"), "not struck is never written, so an unstruck Snapshot stays byte for byte the same")
    }

    func testAGroupItemWithADetailDecodesWithItAndEncodesItBack() throws {
        let snapshot = try Snapshot.decode(Data(detailJson.utf8))
        guard case .groups(let groups) = snapshot.sections[0],
              let detailedItem = groups.items[0].children?.first(where: { $0.id == "work" }) else {
            return XCTFail("the groups section holds a child node with a detail")
        }
        XCTAssertEqual(detailedItem.detail, "Claude Opus 5.5 \u{00B7} high", "a group item sent with a detail carries it")

        let encoded = String(decoding: try snapshot.encodedData(), as: UTF8.self)
        XCTAssertTrue(encoded.contains("\"detail\""), "a group item with a detail encodes its detail key back")
        let redecoded = try Snapshot.decode(try snapshot.encodedData())
        guard case .groups(let redecodedGroups) = redecoded.sections[0],
              let redecodedDetailed = redecodedGroups.items[0].children?.first(where: { $0.id == "work" }) else {
            return XCTFail("the redecoded Snapshot still holds the child node with a detail")
        }
        XCTAssertEqual(redecodedDetailed.detail, "Claude Opus 5.5 \u{00B7} high", "the detail survives a round trip")
    }

    func testAGroupItemWithoutADetailDecodesWithNoneAndWritesNoDetailKey() throws {
        let snapshot = try Snapshot.decode(Data(detailJson.utf8))
        guard case .groups(let groups) = snapshot.sections[0],
              let plainItem = groups.items[0].children?.first(where: { $0.id == "check" }) else {
            return XCTFail("the groups section holds a child node without a detail")
        }
        XCTAssertNil(plainItem.detail, "a missing detail field means no detail")

        // Encode a Snapshot holding only that plain item, so no detailed
        // sibling in the same document can put the key in the text.
        let plainOnly = Snapshot(
            source: snapshot.source, title: snapshot.title,
            generatedAt: snapshot.generatedAt, refreshSeconds: snapshot.refreshSeconds,
            label: snapshot.label,
            sections: [.groups(GroupsSection(items: [
                GroupItem(id: "run-1", title: "factory \u{00B7} fac-example", children: [plainItem])
            ]))]
        )
        let encoded = String(decoding: try plainOnly.encodedData(), as: UTF8.self)
        XCTAssertFalse(encoded.contains("detail"), "no detail is never written, so a Snapshot without details stays byte for byte the same")
    }

    func testAGroupItemInitializerDefaultsDetailToNone() {
        let item = GroupItem(id: "work", title: "work")
        XCTAssertNil(item.detail, "existing callers that pass no detail get none, unchanged")
    }

    func testAListCellWrittenAsASnapshotValueDecodes() throws {
        let snapshot = try Snapshot.decode(Data(unknownWordsJson.utf8))
        guard case .list(let list) = snapshot.sections[3] else {
            return XCTFail("the fourth section is the list section of the fixture")
        }
        let footprint = list.rows[0].cells["footprint"]
        XCTAssertEqual(footprint?.text, "1.2 GB")
        XCTAssertEqual(footprint?.value, 1.2)
        XCTAssertEqual(footprint?.unit, "GB")
    }

    func testAMissingListCellKeepsItsTextAndNoNumber() throws {
        let snapshot = try Snapshot.decode(Data(unknownWordsJson.utf8))
        guard case .list(let list) = snapshot.sections[3] else {
            return XCTFail("the fourth section is the list section of the fixture")
        }
        let missing = list.rows[1].cells["footprint"]
        XCTAssertEqual(missing?.text, "Unavailable")
        XCTAssertNil(missing?.value, "a missing list cell carries no number")
    }

    func testAMissingValueKeepsItsText() throws {
        let snapshot = try Snapshot.decode(Data(json.utf8))
        guard case .meters(let meters) = snapshot.sections[0] else {
            return XCTFail("the first section is the meters section of the fixture")
        }
        let missing = meters.items[0].value
        XCTAssertNil(missing.value, "a missing figure carries no number")
        XCTAssertEqual(missing.text, "Unavailable", "and keeps its plain word")
    }

    /// A Snapshot written by a newer Bar: an unknown color word wherever a
    /// Color appears, an unknown Action kind beside a known one, and list
    /// cells written as values (the Spec's shape), one of them missing.
    private var unknownWordsJson: String {
        """
        {
          "schema": "bar-snapshot/1",
          "source": "usage-bar",
          "title": "Usage",
          "generatedAt": "2026-12-13T18:00:00Z",
          "refreshSeconds": 60,
          "label": { "text": "12% · 40%", "color": "blue" },
          "sections": [
            {
              "kind": "meters",
              "id": "claude",
              "items": [
                {
                  "id": "five_hour",
                  "name": "5 Hour",
                  "fraction": 0.12,
                  "value": { "text": "12% used", "value": 12, "unit": "%", "color": "purple" },
                  "resetsAt": "2026-12-13T21:12:00Z"
                }
              ]
            },
            {
              "kind": "notice",
              "text": "Could not read usage.",
              "color": "cerulean"
            },
            {
              "kind": "groups",
              "items": [
                {
                  "id": "run-1",
                  "title": "factory · fac-example",
                  "actions": [
                    { "id": "approve", "label": "Approve", "kind": "button" },
                    { "id": "teleport", "label": "Teleport", "kind": "warp" }
                  ]
                }
              ]
            },
            {
              "kind": "list",
              "searchable": true,
              "searchColumn": "name",
              "columns": [
                { "id": "name", "title": "Process Name" },
                { "id": "footprint", "title": "Memory footprint" }
              ],
              "rows": [
                {
                  "id": "101",
                  "cells": {
                    "name": { "text": "Safari Web Content" },
                    "footprint": { "text": "1.2 GB", "value": 1.2, "unit": "GB" }
                  }
                },
                {
                  "id": "0",
                  "cells": {
                    "name": { "text": "kernel_task" },
                    "footprint": { "text": "Unavailable", "value": null }
                  }
                }
              ]
            }
          ]
        }
        """
    }

    /// One Snapshot whose groups item holds a struck child node beside an
    /// unstruck one, so the struck tests check one item at a time.
    private var struckJson: String {
        """
        {
          "schema": "bar-snapshot/1",
          "source": "archon-bar",
          "title": "Archon",
          "generatedAt": "2026-12-13T18:00:00Z",
          "refreshSeconds": 15,
          "label": { "text": "1" },
          "sections": [
            {
              "kind": "groups",
              "id": "working",
              "items": [
                {
                  "id": "run-1",
                  "title": "factory \u{00B7} fac-example",
                  "children": [
                    { "id": "build", "title": "build", "struck": true },
                    { "id": "check", "title": "check" }
                  ]
                }
              ]
            }
          ]
        }
        """
    }

    /// One Snapshot whose groups item holds a child node with a detail
    /// beside one without, so the detail tests check one item at a time.
    private var detailJson: String {
        """
        {
          "schema": "bar-snapshot/1",
          "source": "archon-bar",
          "title": "Archon",
          "generatedAt": "2026-12-13T18:00:00Z",
          "refreshSeconds": 15,
          "label": { "text": "1" },
          "sections": [
            {
              "kind": "groups",
              "id": "working",
              "items": [
                {
                  "id": "run-1",
                  "title": "factory \u{00B7} fac-example",
                  "children": [
                    { "id": "work", "title": "work", "detail": "Claude Opus 5.5 \u{00B7} high" },
                    { "id": "check", "title": "check" }
                  ]
                }
              ]
            }
          ]
        }
        """
    }

    /// One Snapshot holding an unknown Section kind, unknown fields at every
    /// level, and a missing value, so each test above checks one behaviour
    /// against the same known-good fixture.
    private var json: String {
        """
        {
          "schema": "bar-snapshot/1",
          "source": "usage-bar",
          "title": "Usage",
          "generatedAt": "2026-12-13T18:00:00Z",
          "refreshSeconds": 60,
          "futureTopLevelField": true,
          "label": { "text": "12% · 40%", "futureLabelField": 1 },
          "sections": [
            {
              "kind": "meters",
              "id": "claude",
              "title": "Claude",
              "futureSectionField": "x",
              "items": [
                {
                  "id": "five_hour",
                  "name": "5 Hour",
                  "fraction": null,
                  "value": { "text": "Unavailable", "value": null }
                }
              ]
            },
            {
              "kind": "future-kind",
              "id": "from-a-newer-bar",
              "items": []
            },
            {
              "kind": "notice",
              "text": "Could not read usage.",
              "color": "red"
            }
          ]
        }
        """
    }
}
