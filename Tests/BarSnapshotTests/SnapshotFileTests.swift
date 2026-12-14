import Foundation
import XCTest
import BarSnapshot

/// The seam is the Snapshot file in a temporary home: what a Bar writes whole
/// after each refresh, and whether someone is Looking at it. The clock is
/// fixed, so no test waits for real time.
final class SnapshotFileTests: XCTestCase {
    private var home: URL!
    private var file: SnapshotFile!
    /// A fixed instant, so Wanted marker ages are set against the same clock
    /// the Looking check is asked with.
    private let now = Date(timeIntervalSince1970: 1_700_000_000)

    override func setUpWithError() throws {
        home = FileManager.default.temporaryDirectory
            .appendingPathComponent("bar-kit-tests-\(UUID().uuidString)", isDirectory: true)
        file = SnapshotFile(homeDirectory: home)
    }

    override func tearDownWithError() throws {
        if let home {
            try? FileManager.default.removeItem(at: home)
        }
    }

    func testWritingASnapshotCreatesTheFolderAndLeavesExactlyOneWholeFile() throws {
        let snapshot = makeSnapshot(title: "Usage")

        try file.write(snapshot)

        let folder = folderContents()
        XCTAssertEqual(folder, ["usage-bar.json"], "only the whole Snapshot file is left behind")
        let written = try Snapshot.decode(Data(contentsOf: file.url(forSource: "usage-bar")))
        XCTAssertEqual(written, snapshot, "the file holds the Snapshot whole")
    }

    func testASecondWriteReplacesTheSnapshotFileWhole() throws {
        try file.write(makeSnapshot(title: "Usage"))
        let second = makeSnapshot(title: "Usage, refreshed")

        try file.write(second)

        XCTAssertEqual(folderContents(), ["usage-bar.json"], "still exactly one file")
        let written = try Snapshot.decode(Data(contentsOf: file.url(forSource: "usage-bar")))
        XCTAssertEqual(written, second, "the second write replaced the first whole")
    }

    func testWritingAnEncodedSnapshotWithABarsOwnExtraFieldLeavesTheBytesExactlyAsWritten() throws {
        // piProviders is usage-bar's own field on a meters section: the
        // Snapshot decoder ignores it, so re-encoding the decoded value
        // would drop it. The bytes must reach the file exactly as given,
        // spacing, key order and all.
        let encoded = Data("""
        {
            "schema": "bar-snapshot/1",
            "source": "usage-bar",
            "title": "Usage",
            "generatedAt": "2023-11-14T22:13:20Z",
            "refreshSeconds": 60,
            "label": { "text": "12%" },
            "sections": [
                {
                    "kind": "meters",
                    "id": "claude",
                    "title": "Claude",
                    "piProviders": [ { "provider": "claude", "usedPercent": 12 } ],
                    "items": [
                        { "id": "five_hour", "name": "5 Hour", "fraction": 0.12, "value": { "text": "12% used" } }
                    ]
                }
            ]
        }
        """.utf8)

        try file.write(encoded: encoded, forSource: "usage-bar")

        XCTAssertEqual(
            try Data(contentsOf: file.url(forSource: "usage-bar")), encoded,
            "the Snapshot file holds the Bar's encoded bytes byte for byte, extra field kept"
        )
        XCTAssertEqual(folderContents(), ["usage-bar.json"], "only the whole Snapshot file is left behind")
    }

    func testWritingEncodedBytesThatDoNotDecodeAsASnapshotIsRefusedAndLeavesTheExistingFileUnchanged() throws {
        let existing = try writeExistingSnapshot()

        XCTAssertThrowsError(
            try file.write(encoded: Data("this is not a Snapshot".utf8), forSource: "usage-bar")
        ) { error in
            XCTAssertEqual(
                error as? EncodedSnapshotRefusal,
                .undecodable(source: "usage-bar"),
                "the refusal carries the Source the bytes could not be read for"
            )
            XCTAssertEqual(
                error.localizedDescription,
                "The encoded document could not be read as a bar-snapshot/1 Snapshot for \"usage-bar\".",
                "the refusal is one plain sentence naming the Source"
            )
        }
        try assertSnapshotFileUnchanged(existing)
    }

    func testWritingAnEncodedSnapshotWithTheWrongSchemaIsRefusedAndLeavesTheExistingFileUnchanged() throws {
        let existing = try writeExistingSnapshot()
        let encoded = encodedNoticeDocument(schema: "bar-snapshot/2", source: "usage-bar")

        XCTAssertThrowsError(try file.write(encoded: encoded, forSource: "usage-bar")) { error in
            XCTAssertEqual(
                error as? SnapshotSchemaError,
                SnapshotSchemaError(expected: "bar-snapshot/1", actual: "bar-snapshot/2"),
                "a wrong schema keeps its SnapshotSchemaError and the schemas it names"
            )
            XCTAssertEqual(
                error.localizedDescription,
                "Expected a bar-snapshot/1 snapshot, but the schema was \"bar-snapshot/2\".",
                "the refusal is one plain sentence naming both schemas"
            )
        }
        try assertSnapshotFileUnchanged(existing)
    }

    func testWritingAnEncodedSnapshotForADifferentSourceIsRefusedAndLeavesTheExistingFileUnchanged() throws {
        let existing = try writeExistingSnapshot()
        let encoded = encodedNoticeDocument(schema: "bar-snapshot/1", source: "memory-bar")

        XCTAssertThrowsError(try file.write(encoded: encoded, forSource: "usage-bar")) { error in
            XCTAssertEqual(
                error as? EncodedSnapshotRefusal,
                .sourceMismatch(expected: "usage-bar", actual: "memory-bar"),
                "the refusal carries the expected and actual Sources"
            )
            XCTAssertEqual(
                error.localizedDescription,
                "Expected a Snapshot for \"usage-bar\", but the encoded document's source was \"memory-bar\".",
                "the refusal is one plain sentence naming both Sources"
            )
        }
        try assertSnapshotFileUnchanged(existing)
        XCTAssertEqual(folderContents(), ["usage-bar.json"], "no Snapshot file was written for the other Source")
    }

    func testLookingIsTrueWhenThePopupIsOpen() throws {
        try writeWantedMarker(ageSeconds: 3600)

        XCTAssertTrue(
            file.isLooking(source: "usage-bar", popupOpen: true, now: now),
            "an open Popup is Looking even when the Wanted marker is old"
        )
    }

    func testLookingIsTrueWhenTheWantedMarkerChangedLessThan60SecondsAgo() throws {
        try writeWantedMarker(ageSeconds: 30)

        XCTAssertTrue(
            file.isLooking(source: "usage-bar", popupOpen: false, now: now),
            "a Wanted marker changed 30 seconds ago is Looking"
        )
    }

    func testLookingIsFalseWhenTheWantedMarkerChanged60SecondsAgo() throws {
        try writeWantedMarker(ageSeconds: 60)

        XCTAssertFalse(
            file.isLooking(source: "usage-bar", popupOpen: false, now: now),
            "a Wanted marker changed 60 seconds ago is not under a minute old"
        )
    }

    func testLookingIsFalseWhenTheWantedMarkerIsOlderThan60Seconds() throws {
        try writeWantedMarker(ageSeconds: 300)

        XCTAssertFalse(
            file.isLooking(source: "usage-bar", popupOpen: false, now: now),
            "a Wanted marker changed 5 minutes ago is not Looking"
        )
    }

    func testLookingCountsAMarkerDatedAFewSecondsInTheFutureAsJustChanged() throws {
        // Clock skew of a few seconds between the status page and this Bar
        // must not hide a marker that was just touched.
        try writeWantedMarker(ageSeconds: -3)

        XCTAssertTrue(
            file.isLooking(source: "usage-bar", popupOpen: false, now: now),
            "a Wanted marker dated 3 seconds in the future is within clock skew and counts as just changed"
        )
    }

    func testLookingIsFalseWhenTheWantedMarkerIsDatedFarInTheFuture() throws {
        try writeWantedMarker(ageSeconds: -3600)

        XCTAssertFalse(
            file.isLooking(source: "usage-bar", popupOpen: false, now: now),
            "a Wanted marker dated an hour in the future is not a fresh touch and must not keep Looking forever"
        )
    }

    func testLookingIsFalseWhenThereIsNoWantedMarkerAndThePopupIsClosed() throws {
        XCTAssertFalse(
            file.isLooking(source: "usage-bar", popupOpen: false, now: now),
            "no marker and a closed Popup is not Looking"
        )
    }

    // MARK: - Helpers

    /// Writes the existing Snapshot file a refusal must leave unchanged,
    /// and returns its bytes as they are on disk.
    private func writeExistingSnapshot() throws -> Data {
        try file.write(makeSnapshot(title: "Usage"))
        return try Data(contentsOf: file.url(forSource: "usage-bar"))
    }

    private func assertSnapshotFileUnchanged(_ existing: Data) throws {
        XCTAssertEqual(
            try Data(contentsOf: file.url(forSource: "usage-bar")), existing,
            "the existing Snapshot file is unchanged"
        )
    }

    /// One notice-section Snapshot document as encoded bytes, for the
    /// refusal tests that vary only its schema and Source. Its title and
    /// Label are constants here because no assertion depends on them.
    private func encodedNoticeDocument(schema: String, source: String) -> Data {
        Data("""
        {
            "schema": "\(schema)",
            "source": "\(source)",
            "title": "Usage",
            "generatedAt": "2023-11-14T22:13:20Z",
            "refreshSeconds": 60,
            "label": { "text": "12%" },
            "sections": [ { "kind": "notice", "text": "Nothing to do." } ]
        }
        """.utf8)
    }

    private func folderContents() -> [String] {
        (try? FileManager.default.contentsOfDirectory(
            atPath: file.stateDirectory.path
        )) ?? []
    }

    private func writeWantedMarker(ageSeconds: TimeInterval) throws {
        try FileManager.default.createDirectory(
            at: file.stateDirectory, withIntermediateDirectories: true
        )
        let marker = file.wantedURL(forSource: "usage-bar")
        try Data().write(to: marker)
        try FileManager.default.setAttributes(
            [.modificationDate: now.addingTimeInterval(-ageSeconds)],
            ofItemAtPath: marker.path
        )
    }

    private func makeSnapshot(title: String) -> Snapshot {
        Snapshot(
            source: "usage-bar",
            title: title,
            generatedAt: now,
            refreshSeconds: 60,
            label: SnapshotLabel(text: "12%"),
            sections: [.notice(NoticeSection(text: "Nothing to do."))]
        )
    }
}
