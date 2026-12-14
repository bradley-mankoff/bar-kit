import Foundation
import XCTest
import BarSnapshot
import TestSupport

/// The seam is the public JSON coding of a Bar Settings document
/// (`bar-config/1`): what a Bar's `<source>-config get` prints and what the
/// Factory's settings window draws. These tests read the Example settings
/// document and the set cases file from the source tree, beside the Example
/// snapshots, as the settings window will.
final class ExampleSettingsTests: XCTestCase {
    /// The pattern every pattern-refusal test below gives its field, named
    /// once so the tests cannot drift apart on the expression they refuse.
    private static let httpsPattern = "^https://[^\\s]+$"

    private func exampleData(_ name: String) throws -> Data {
        try Data(contentsOf: ExamplesFolder.folder.appendingPathComponent(name))
    }

    private func exampleDocument() throws -> SettingsDocument {
        try SettingsDocument.decode(exampleData("usage-bar-settings.json"))
    }

    func testTheExampleSettingsDocumentDecodesEncodesAndDecodesToTheSameValue() throws {
        let decoded = try exampleDocument()
        XCTAssertEqual(decoded.schema, "bar-config/1")
        XCTAssertEqual(decoded.source, "usage-bar")
        let redecoded = try SettingsDocument.decode(decoded.encodedData())
        XCTAssertEqual(redecoded, decoded, "the Example settings document survives a round trip")
    }

    func testTheExampleSettingsDocumentHoldsEveryFieldKind() throws {
        let kinds = Set(allFields(in: try exampleDocument()).map(\.kind))
        XCTAssertEqual(
            kinds, [.toggle, .choice, .choices, .number, .text, .entries],
            "every field kind appears, counting the fields inside entries"
        )
    }

    func testUsageBarProvidersShareOneGroupInTheirShownOrder() throws {
        let document = try exampleDocument()
        let providers = try XCTUnwrap(document.fields.first { $0.id == "providers" })
        XCTAssertEqual(providers.kind, .choices)
        XCTAssertEqual(providers.group, "Providers")
        XCTAssertEqual(
            providers.value,
            .choices(["claude", "opencode-go", "codex", "openrouter"]),
            "the providers shown and their order"
        )
        let labelProvider = try XCTUnwrap(document.fields.first { $0.id == "labelProvider" })
        XCTAssertEqual(labelProvider.kind, .choice)
        XCTAssertEqual(labelProvider.group, "Providers", "the Label's provider sits under the same heading")
        XCTAssertEqual(labelProvider.value, .choice("claude"), "which provider the Label uses")
    }

    func testLinkCardsAreEntriesWithTitleAndAddressTextFields() throws {
        let document = try exampleDocument()
        let links = try XCTUnwrap(document.fields.first { $0.id == "links" })
        XCTAssertEqual(links.kind, .entries)
        XCTAssertEqual(
            (links.entryFields ?? []).map(\.id), ["title", "url"],
            "a link card is one entry of a title and an address"
        )
        XCTAssertEqual((links.entryFields ?? []).map(\.kind), [.text, .text])
    }

    func testTheEntriesFieldOfModelChoicesHasModelThinkingSeatsFastAndPercent() throws {
        let document = try exampleDocument()
        let entriesField = try XCTUnwrap(document.fields.first { $0.id == "chain" })
        XCTAssertEqual(entriesField.kind, .entries)
        XCTAssertEqual((entriesField.entryFields ?? []).map(\.id), ["model", "thinking", "seats", "fast", "percent"])
        XCTAssertEqual(
            (entriesField.entryFields ?? []).map(\.kind),
            [.choice, .choice, .choices, .toggle, .number],
            "model choice, thinking choice, seats choices, a fast toggle and a percent number per entry"
        )
    }

    func testAPerLoginNumberMapIsOneNumberFieldPerLoginInOneGroup() throws {
        let document = try exampleDocument()
        let thresholds = document.fields.filter { $0.group == "Move thresholds" }
        XCTAssertEqual(
            thresholds.map(\.id),
            ["moveThreshold.claudeWork", "moveThreshold.codexA", "moveThreshold.openCodeGo"],
            "one number field per login, sharing one group heading"
        )
        XCTAssertTrue(thresholds.allSatisfy { $0.kind == .number })
    }

    func testTheExampleSettingsDocumentOffersNoSignInPathOrCredential() throws {
        let text = String(decoding: try exampleData("usage-bar-settings.json"), as: UTF8.self)
            .lowercased()
        for forbidden in ["auth.json", "piauth", "password", "credential", "secret", "token", "api key"] {
            XCTAssertFalse(
                text.contains(forbidden),
                "no setting offers a sign-in path or a credential (\(forbidden) is absent)"
            )
        }
    }

    func testTheExampleLinkAddressCarriesPatternText() throws {
        XCTAssertEqual(
            try exampleLinkAddress().patternText, "must be an https address",
            "usage-bar's Example settings gives its link address a patternText"
        )
    }

    func testPatternTextAppearsInTheGetDocument() throws {
        let get = String(decoding: try exampleDocument().encodedData(), as: UTF8.self)
        XCTAssertTrue(
            get.contains("\"patternText\" : \"must be an https address\""),
            "patternText appears in the get document the settings window draws: \(get)"
        )
    }

    func testPatternTextDecodesAndEncodesOnAField() throws {
        let redecoded = try SettingsDocument.decode(exampleDocument().encodedData())
        XCTAssertEqual(
            try exampleLinkAddress(in: redecoded).patternText,
            "must be an https address",
            "patternText decodes and encodes on a field"
        )
    }

    /// The `url` entry field of the Example settings' link cards.
    private func exampleLinkAddress(in document: SettingsDocument? = nil) throws -> SettingsField {
        let document = try document ?? exampleDocument()
        let links = try XCTUnwrap(document.fields.first { $0.id == "links" })
        return try XCTUnwrap((links.entryFields ?? []).first { $0.id == "url" })
    }

    func testTheExampleSettingsOfferAPatternedTextFieldWithNoPatternText() throws {
        let document = try exampleDocument()
        let homepage = try XCTUnwrap(
            document.fields.first { $0.id == "homepage" },
            "the Example settings offer a top-level text field the fallback wording can be tested against"
        )
        XCTAssertEqual(homepage.kind, .text)
        XCTAssertEqual(homepage.pattern, "^https://[^\\s]+$")
        XCTAssertNil(
            homepage.patternText,
            "this field carries a pattern but no patternText, so its refusal is the fallback sentence"
        )
    }

    /// Every case in the set cases file, read as the settings window reads it:
    /// a set input is decoded (its schema checked), then its values are checked
    /// against the Example settings document's fields. An accepted case is
    /// applied; a refused case names the field it was refused on.
    func testEverySetCaseIsAcceptedOrRefusedOnTheFieldItNames() throws {
        let document = try exampleDocument()
        let patterns = allFields(in: document).compactMap(\.pattern)
        let cases = try setCases()
        XCTAssertFalse(cases.isEmpty, "the set cases file holds cases")
        for testCase in cases {
            let input = try setInputData(testCase)
            if testCase.accepted {
                XCTAssertNoThrow(
                    try document.applying(try SettingsSetInput.decode(input).values),
                    testCase.name
                )
            } else {
                XCTAssertThrowsError(
                    try document.applying(try SettingsSetInput.decode(input).values),
                    testCase.name
                ) { error in
                    let refusal = error as? SettingsRefusal
                    XCTAssertEqual(
                        refusal?.field, testCase.field,
                        "\(testCase.name): refused on the field it names"
                    )
                    XCTAssertTrue(
                        refusal?.text.hasSuffix(".") ?? false,
                        "\(testCase.name): the refusal is one plain sentence"
                    )
                    XCTAssertFalse(refusal?.text.isEmpty ?? true, testCase.name)
                    if let expectedText = testCase.text {
                        XCTAssertEqual(
                            refusal?.text, expectedText,
                            "\(testCase.name): the refusal is the exact sentence the set case names"
                        )
                    }
                    for pattern in patterns {
                        XCTAssertFalse(
                            refusal?.text.contains(pattern) ?? true,
                            "\(testCase.name): no refusal sentence contains the pattern \(pattern)"
                        )
                    }
                    if let field = testCase.field, let text = refusal?.text {
                        XCTAssertTrue(
                            text.hasPrefix("The setting \"\(field)\" "),
                            "\(testCase.name): the sentence opens by naming its field: \(text)"
                        )
                        XCTAssertEqual(
                            text.components(separatedBy: "The setting").count - 1, 1,
                            "\(testCase.name): the sentence is not two sentences glued together: \(text)"
                        )
                    }
                }
            }
        }
    }


    func testARefusalInsideAnEntryIsOnePlainSentenceNamingBothFields() throws {
        let document = try exampleDocument()
        let input = Data(#"{"schema":"bar-config/1","values":{"chain":[{"model":"gemini/example","thinking":"high","seats":["codex-a"],"fast":false,"percent":50}]}}"#.utf8)
        XCTAssertThrowsError(try document.applying(try SettingsSetInput.decode(input).values)) { error in
            let refusal = error as? SettingsRefusal
            XCTAssertEqual(refusal?.field, "chain")
            XCTAssertEqual(
                refusal?.text,
                #"The setting "chain" has an entry where "model" must be one of the choices."#,
                "one plain sentence, naming the entry field inside the entries field"
            )
        }
    }

    func testADocumentWithTwoFieldsSharingAnIdThrowsInsteadOfCrashing() throws {
        let json = #"{"schema":"bar-config/1","source":"test-bar","title":"Test","fields":[{"id":"refreshSeconds","name":"Refresh","kind":"number","value":300},{"id":"refreshSeconds","name":"Refresh again","kind":"number","value":600}]}"#
        XCTAssertThrowsError(try SettingsDocument.decode(Data(json.utf8)))
    }

    func testADocumentWithTwoEntryFieldsSharingAnIdThrowsInsteadOfCrashing() throws {
        let json = #"{"schema":"bar-config/1","source":"test-bar","title":"Test","fields":[{"id":"links","name":"Links","kind":"entries","entryFields":[{"id":"title","name":"Title","kind":"text","value":""},{"id":"title","name":"Title again","kind":"text","value":""}],"value":[]}]}"#
        XCTAssertThrowsError(try SettingsDocument.decode(Data(json.utf8)))
    }

    func testApplyingValuesToADocumentWithTwoFieldsSharingAnIdIsRefusedInsteadOfCrashing() throws {
        let toggle = SettingsField(id: "show", name: "Show", kind: .toggle, value: .toggle(true))
        let document = SettingsDocument(source: "test-bar", title: "Test", fields: [toggle, toggle])
        XCTAssertThrowsError(try document.applying(["show": .toggle(false)])) { error in
            let refusal = error as? SettingsRefusal
            XCTAssertEqual(refusal?.field, "show")
            XCTAssertEqual(refusal?.text, #"The setting "show" is offered more than once."#)
        }
    }

    func testAnEntriesFieldInsideEntryFieldsIsRefusedOnSet() throws {
        let nested = SettingsField(id: "inner", name: "Inner", kind: .entries, value: .entries([]), entryFields: [])
        let entryField = SettingsField(id: "title", name: "Title", kind: .text, value: .text(""))
        let links = SettingsField(id: "links", name: "Links", kind: .entries, value: .entries([]), entryFields: [entryField, nested])
        let document = SettingsDocument(source: "test-bar", title: "Test", fields: [links])
        XCTAssertThrowsError(try document.applying(["links": .entries([["title": .text("x")]])])) { error in
            let refusal = error as? SettingsRefusal
            XCTAssertEqual(refusal?.field, "links")
            XCTAssertEqual(
                refusal?.text,
                #"The setting "links" has an entry field "inner" of kind entries, which entry fields cannot be."#
            )
        }
    }

    func testAnEntriesFieldInsideEntryFieldsIsRefusedOnDecode() throws {
        let json = #"{"schema":"bar-config/1","source":"test-bar","title":"Test","fields":[{"id":"links","name":"Links","kind":"entries","entryFields":[{"id":"inner","name":"Inner","kind":"entries","entryFields":[],"value":[]}],"value":[]}]}"#
        XCTAssertThrowsError(try SettingsDocument.decode(Data(json.utf8)))
    }

    func testATextFieldFailingItsPatternIsRefusedInItsPatternText() {
        assertTopLevelPatternRefusal(
            patternText: "must be an https address",
            expectedText: "The setting \"homepage\" must be an https address.",
            message: "a pattern miss is refused in the field's own plain words"
        )
    }

    func testATextFieldFailingItsPatternWithoutPatternTextIsRefusedInTheExpectedForm() {
        assertTopLevelPatternRefusal(
            patternText: nil,
            expectedText: "The setting \"homepage\" is not in the expected form.",
            message: "a pattern miss with no patternText gets the plain fallback"
        )
    }

    func testATextFieldFailingItsPatternWithAnEmptyPatternTextIsRefusedInTheExpectedForm() {
        assertTopLevelPatternRefusal(
            patternText: "",
            expectedText: "The setting \"homepage\" is not in the expected form.",
            message: "an empty patternText is no patternText, so the plain fallback words speak"
        )
    }

    func testATextFieldFailingItsPatternWithPatternTextEndingInAPeriodIsRefusedWithOneFullStop() {
        assertTopLevelPatternRefusal(
            patternText: "must be an https address.",
            expectedText: "The setting \"homepage\" must be an https address.",
            message: "patternText is spoken as one sentence, not with two full stops"
        )
    }

    func testATextEntryFieldFailingItsPatternIsRefusedInItsOwnPatternText() {
        assertEntryPatternRefusal(
            patternText: "must be an https address",
            expectedText: "The setting \"links\" has an entry where \"url\" must be an https address.",
            message: "an entry field's pattern miss speaks its own plain wording"
        )
    }

    func testATextEntryFieldFailingItsPatternWithoutPatternTextIsRefusedInTheExpectedForm() {
        assertEntryPatternRefusal(
            patternText: nil,
            expectedText: "The setting \"links\" has an entry where \"url\" is not in the expected form.",
            message: "an entry field with no patternText gets the plain fallback"
        )
    }

    /// Applying a value that fails its pattern to a one-field document
    /// whose text field carries `patternText` is refused on that field in
    /// `expectedText`, and the
    /// sentence never quotes the pattern.
    private func assertTopLevelPatternRefusal(
        patternText: String?,
        expectedText: String,
        message: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let field = SettingsField(
            id: "homepage", name: "Homepage", kind: .text, value: .text("https://example.com"),
            pattern: Self.httpsPattern, patternText: patternText
        )
        let document = SettingsDocument(source: "test-bar", title: "Test", fields: [field])
        XCTAssertThrowsError(
            try document.applying(["homepage": .text("http://example.com")]),
            file: file, line: line
        ) { error in
            let refusal = error as? SettingsRefusal
            XCTAssertEqual(refusal?.field, "homepage", file: file, line: line)
            XCTAssertEqual(refusal?.text, expectedText, message, file: file, line: line)
            XCTAssertFalse(
                refusal?.text.contains(Self.httpsPattern) ?? true,
                "no refusal sentence quotes the regular expression",
                file: file, line: line
            )
        }
    }

    /// Applying an entry whose `url` carries `patternText` is refused on the
    /// entries field in `expectedText`, and the sentence never quotes the
    /// pattern.
    private func assertEntryPatternRefusal(
        patternText: String?,
        expectedText: String,
        message: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let url = SettingsField(
            id: "url", name: "Address", kind: .text, value: .text(""),
            pattern: Self.httpsPattern, patternText: patternText
        )
        let title = SettingsField(id: "title", name: "Title", kind: .text, value: .text(""))
        let links = SettingsField(
            id: "links", name: "Link cards", kind: .entries, value: .entries([]),
            entryFields: [title, url]
        )
        let document = SettingsDocument(source: "test-bar", title: "Test", fields: [links])
        let values: [String: SettingsValue] = [
            "links": .entries([["title": .text("Example"), "url": .text("http://example.com")]])
        ]
        XCTAssertThrowsError(try document.applying(values), file: file, line: line) { error in
            let refusal = error as? SettingsRefusal
            XCTAssertEqual(refusal?.field, "links", file: file, line: line)
            XCTAssertEqual(refusal?.text, expectedText, message, file: file, line: line)
            XCTAssertFalse(
                refusal?.text.contains(Self.httpsPattern) ?? true,
                "no refusal sentence quotes the regular expression",
                file: file, line: line
            )
        }
    }

    // MARK: - Reading the set cases file as JSON, as any caller would

    private struct SetCase {
        var name: String
        var schema: String?
        var values: [String: Any]
        var accepted: Bool
        var field: String?
        var text: String?
    }

    private func setCases() throws -> [SetCase] {
        let root = try XCTUnwrap(
            try JSONSerialization.jsonObject(with: exampleData("usage-bar-settings-set-cases.json"))
                as? [String: Any],
            "the set cases file is one JSON object"
        )
        let rawCases = try XCTUnwrap(root["cases"] as? [[String: Any]], "the set cases file holds cases")
        return try rawCases.map { raw in
            SetCase(
                name: try XCTUnwrap(raw["name"] as? String),
                schema: raw["schema"] as? String,
                values: try XCTUnwrap(raw["values"] as? [String: Any]),
                accepted: try XCTUnwrap(raw["accepted"] as? Bool),
                field: raw["field"] as? String,
                text: raw["text"] as? String
            )
        }
    }

    /// The set input a settings window would send for one case.
    private func setInputData(_ testCase: SetCase) throws -> Data {
        try JSONSerialization.data(withJSONObject: [
            "schema": testCase.schema ?? SettingsDocument.schema,
            "values": testCase.values,
        ])
    }

    /// Every field in the document, counting the fields inside an entries
    /// field, in the order they are shown.
    private func allFields(in document: SettingsDocument) -> [SettingsField] {
        document.fields.flatMap(allFields(in:))
    }

    private func allFields(in field: SettingsField) -> [SettingsField] {
        [field] + (field.entryFields ?? []).flatMap(allFields(in:))
    }
}
