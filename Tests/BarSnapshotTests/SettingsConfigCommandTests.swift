import Foundation
import XCTest
import BarSnapshot

/// The seam is the entry point a Bar's `<source>-config` command calls with
/// its own read and write functions: `get` prints the settings document,
/// `set` checks the values, writes the Bar's settings file atomically, exits
/// 0 and prints the new document, and a refused value exits 1, prints the
/// refusal with its field and leaves the file unchanged. The Bar here is a
/// small stand-in in the test, holding its settings in its own file format in
/// a temporary folder; only that file is the system's edge.
final class SettingsConfigCommandTests: XCTestCase {
    func testGetPrintsTheSettingsDocument() throws {
        let bar = try TestBarSettings()
        let outcome = bar.run(arguments: ["test-config", "get"], input: Data())
        XCTAssertEqual(outcome.status, 0)
        let printed = try SettingsDocument.decode(outcome.output)
        XCTAssertEqual(printed, try bar.document())
    }

    func testSetWithGoodValuesWritesTheSettingsFileAtomicallyAndPrintsTheNewDocument() throws {
        let bar = try TestBarSettings()
        let input = Data(#"{"schema":"bar-config/1","values":{"labelProvider":"codex","refreshSeconds":600}}"#.utf8)
        let outcome = bar.run(arguments: ["test-config", "set"], input: input)
        XCTAssertEqual(outcome.status, 0, "set with good values exits 0")
        let printed = try SettingsDocument.decode(outcome.output)
        XCTAssertEqual(printed.fields.first { $0.id == "labelProvider" }?.value, .choice("codex"))
        XCTAssertEqual(printed.fields.first { $0.id == "refreshSeconds" }?.value, .number(600))
        XCTAssertEqual(
            try bar.document().fields.first { $0.id == "labelProvider" }?.value, .choice("codex"),
            "the Bar's own settings file now holds the new values, read back through its read function"
        )
        XCTAssertEqual(
            try FileManager.default.contentsOfDirectory(atPath: bar.folder.path).sorted(),
            ["settings.json"],
            "the atomic write leaves no temporary file behind"
        )
    }

    func testSetWithARefusedValueExits1PrintsTheRefusalWithItsFieldAndLeavesTheFileUnchanged() throws {
        let bar = try TestBarSettings()
        let before = try Data(contentsOf: bar.settingsFile)
        let input = Data(#"{"schema":"bar-config/1","values":{"labelProvider":"gemini"}}"#.utf8)
        let outcome = bar.run(arguments: ["test-config", "set"], input: input)
        XCTAssertEqual(outcome.status, 1, "a refused value exits 1")
        let refusal = try refusal(in: outcome.output)
        XCTAssertEqual(refusal.field, "labelProvider", "the refusal names its field")
        XCTAssertTrue(refusal.text.contains("labelProvider"), "the one plain sentence names the field")
        XCTAssertTrue(refusal.text.hasSuffix("."), "the refusal is one plain sentence")
        XCTAssertEqual(
            try Data(contentsOf: bar.settingsFile), before,
            "a refused value leaves the settings file unchanged"
        )
    }

    func testSetWithAWrongSchemaExits1AndLeavesTheFileUnchanged() throws {
        let bar = try TestBarSettings()
        let before = try Data(contentsOf: bar.settingsFile)
        let input = Data(#"{"schema":"bar-config/99","values":{"refreshSeconds":600}}"#.utf8)
        let outcome = bar.run(arguments: ["test-config", "set"], input: input)
        XCTAssertEqual(outcome.status, 1)
        let refusal = try refusal(in: outcome.output)
        XCTAssertNil(refusal.field, "a wrong schema refuses the whole input, with no field")
        XCTAssertEqual(try Data(contentsOf: bar.settingsFile), before)
    }

    // MARK: - Helpers

    private func refusal(in output: Data) throws -> SettingsRefusal {
        let root = try XCTUnwrap(
            try JSONSerialization.jsonObject(with: output) as? [String: Any],
            "the output is one JSON object"
        )
        XCTAssertEqual(root["schema"] as? String, "bar-config/1")
        let error = try XCTUnwrap(root["error"] as? [String: Any], "the output carries the refusal")
        return SettingsRefusal(
            field: error["field"] as? String,
            text: try XCTUnwrap(error["text"] as? String)
        )
    }

    /// A fresh temporary folder for a settings test, shared with
    /// `SettingsFileWatcherTests` in this target so the one way of making
    /// such a folder is stated once.
    static func makeTemporaryFolder(prefixed prefix: String) throws -> URL {
        let folder = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    /// A Bar's `<source>-config` command in miniature: it holds its settings
    /// in its own file format (just the values, in `settings.json`) in a
    /// temporary folder, and reads and writes that file for bar-kit's entry
    /// point.
    private struct TestBarSettings {
        var folder: URL
        var settingsFile: URL { folder.appendingPathComponent("settings.json") }

        init() throws {
            folder = try SettingsConfigCommandTests.makeTemporaryFolder(prefixed: "bar-kit-config")
            try fileData(document: Self.template).write(to: settingsFile)
        }

        /// The fields this Bar offers, with the values its file currently holds.
        /// A read or decode failure throws, so the test calling this fails
        /// instead of silently reading back the template Bar's values.
        func document() throws -> SettingsDocument {
            let data = try Data(contentsOf: settingsFile)
            let stored = try JSONDecoder().decode(StoredValues.self, from: data)
            return try Self.template.applying(stored.values)
        }

        /// This Bar's own settings file bytes for a document: its values only.
        func fileData(document: SettingsDocument) throws -> Data {
            try JSONEncoder().encode(StoredValues(values: Dictionary(
                uniqueKeysWithValues: document.fields.map { ($0.id, $0.value) }
            )))
        }

        func run(arguments: [String], input: Data) -> SettingsConfigOutcome {
            SettingsConfigCommand.run(
                arguments: arguments,
                input: input,
                settingsFile: settingsFile,
                read: { try document() },
                write: { document in try fileData(document: document) }
            )
        }

        private struct StoredValues: Codable {
            var values: [String: SettingsValue]
        }

        private static let template = SettingsDocument(
            source: "test-bar",
            title: "Test Bar Settings",
            fields: [
                SettingsField(
                    id: "labelProvider", name: "Label provider", group: "Providers",
                    kind: .choice,
                    value: .choice("claude"),
                    choices: [
                        SettingsChoice(id: "claude", text: "Claude"),
                        SettingsChoice(id: "codex", text: "Codex"),
                    ]
                ),
                SettingsField(
                    id: "refreshSeconds", name: "Refresh every", group: "Usage",
                    kind: .number, value: .number(300),
                    min: 60, max: 3600, step: 60, unit: "seconds"
                ),
            ]
        )
    }
}
