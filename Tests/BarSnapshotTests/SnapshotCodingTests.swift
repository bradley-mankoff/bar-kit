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
