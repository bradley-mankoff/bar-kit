import Foundation
import XCTest
import BarSnapshot

/// The seam is the one Ticking time wording function, checked against the
/// wording cases file kept beside the Example snapshots: the same file the
/// status page's HTML renderer tests against, so both renderers word a
/// Ticking time alike.
final class TickingTimeTests: XCTestCase {
    private struct WordingCases: Decodable {
        struct Case: Decodable {
            var direction: String
            var seconds: Int
            var text: String
        }

        var cases: [Case]
    }

    /// The Examples folder at the package root, reached from this file so the
    /// test reads the same file the status page will read.
    private var wordingCasesURL: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()  // BarSnapshotTests
            .deletingLastPathComponent()  // Tests
            .deletingLastPathComponent()  // the package root
            .appendingPathComponent("Examples/ticking-time.json")
    }

    func testEveryWordingCaseGivesItsText() throws {
        let cases = try JSONDecoder().decode(
            WordingCases.self,
            from: Data(contentsOf: wordingCasesURL)
        ).cases
        XCTAssertFalse(cases.isEmpty, "the wording file holds cases counting up and down")
        for wordingCase in cases {
            XCTAssertEqual(
                TickingTime.text(
                    seconds: wordingCase.seconds,
                    countingDown: wordingCase.direction == "down"
                ),
                wordingCase.text,
                "\(wordingCase.direction) \(wordingCase.seconds)s is worded \"\(wordingCase.text)\""
            )
        }
    }
}
