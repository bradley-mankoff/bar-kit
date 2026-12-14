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
