import Foundation

/// Bar Settings (`bar-config/1`): the one shared format in which every Bar's
/// settings can be read and safely changed. A Bar installs a
/// `<source>-config` command on this format — `get` prints a
/// `SettingsDocument`, `set` checks new values against its fields, writes the
/// Bar's own settings file atomically and prints the new document — and the
/// status page draws one generic settings window from the same document.
/// The page never writes a Bar's settings file itself.
///
/// Foundation only, like the rest of BarSnapshot, so a config command starts
/// without SwiftUI. A setting that holds a credential, or one that hides
/// every figure when mistyped (such as a sign-in file path), is never offered
/// as a field; that is each Bar's duty, as with a Snapshot.
public struct SettingsDocument: Equatable, Sendable {
    /// The one schema this reader knows.
    public static let schema = "bar-config/1"

    public var schema: String
    /// The Source the Bar publishes under: `usage-bar`, `archon-bar` or `memory-bar`.
    public var source: String
    public var title: String
    public var fields: [SettingsField]

    public init(
        schema: String = SettingsDocument.schema,
        source: String,
        title: String,
        fields: [SettingsField]
    ) {
        self.schema = schema
        self.source = source
        self.title = title
        self.fields = fields
    }

    /// Decodes one settings document from JSON data, as a settings window reads
    /// what `<source>-config get` printed. A document whose schema is not
    /// `bar-config/1` is refused with a plain message naming both schemas.
    public static func decode(_ data: Data) throws -> SettingsDocument {
        try JSONDecoder().decode(SettingsDocument.self, from: data)
    }

    /// The JSON `get` prints: pretty-printed, keys sorted.
    public func encodedData() throws -> Data {
        try encodedSettingsData(self)
    }

    /// Checks new values against every field's kind and limits, so every Bar
    /// refuses a bad value the same way: one `SettingsRefusal` naming the
    /// field and saying, in one plain sentence, what is wrong with its value.
    /// Only the fields named are checked; a set input may carry any subset.
    public func validate(_ values: [String: SettingsValue]) throws {
        _ = try applying(values)
    }

    /// The document with `values` checked and applied: each named field holds
    /// its new value, in the way its kind holds it (a choice named by its id,
    /// a number as a number), and every other field is unchanged. Throws the
    /// same refusal `validate` throws, and changes nothing when it throws.
    public func applying(_ values: [String: SettingsValue]) throws -> SettingsDocument {
        if let invalid = firstInvalidField(in: fields, allowEntriesKind: true) {
            throw SettingsRefusal(
                field: invalid.field.id,
                text: "The setting \"\(invalid.field.id)\" is offered more than once."
            )
        }
        var fieldsByID: [String: SettingsField] = [:]
        for field in fields { fieldsByID[field.id] = field }
        // Sort the ids so a refusal never depends on dictionary order.
        for (id, newValue) in values.sorted(by: { $0.key < $1.key }) {
            guard let field = fieldsByID[id] else {
                throw SettingsRefusal(
                    field: id,
                    text: "The setting \"\(id)\" is not one this Bar offers."
                )
            }
            fieldsByID[id] = try field.fieldWithValidatedValue(newValue)
        }
        return SettingsDocument(
            schema: schema,
            source: source,
            title: title,
            fields: fields.map { fieldsByID[$0.id] ?? $0 }
        )
    }
}

extension SettingsDocument: Codable {
    private enum CodingKeys: String, CodingKey { case schema, source, title, fields }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let schema = try container.decode(String.self, forKey: .schema)
        guard schema == Self.schema else {
            throw SettingsSchemaError(expected: Self.schema, actual: schema)
        }
        self.schema = schema
        source = try container.decode(String.self, forKey: .source)
        title = try container.decode(String.self, forKey: .title)
        let decodedFields = try container.decode([SettingsField].self, forKey: .fields)
        if let invalid = firstInvalidField(in: decodedFields, allowEntriesKind: true) {
            throw DecodingError.dataCorruptedError(
                forKey: .fields, in: container,
                debugDescription: "A settings document cannot offer the setting \"\(invalid.field.id)\" more than once."
            )
        }
        fields = decodedFields
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(schema, forKey: .schema)
        try container.encode(source, forKey: .source)
        try container.encode(title, forKey: .title)
        try container.encode(fields, forKey: .fields)
    }
}

/// A settings document whose schema is not the one this reader knows. Its
/// `localizedDescription` is one plain sentence naming both schemas.
public struct SettingsSchemaError: Error, Equatable, Sendable {
    public let expected: String
    public let actual: String

    public init(expected: String, actual: String) {
        self.expected = expected
        self.actual = actual
    }

    public var message: String {
        "Expected a \(expected) settings document, but the schema was \"\(actual)\"."
    }
}

extension SettingsSchemaError: LocalizedError {
    public var errorDescription: String? { message }
}

/// One setting a Bar offers, of one kind, with its current value and the
/// limits of that kind. Fields sharing a `group` are drawn under one heading,
/// in order, so a keyed map of numbers (such as a move threshold per login)
/// is one number field per key in one group, and a role's entries sit in the
/// group their role shares.
public struct SettingsField: Equatable, Sendable {
    /// The field's kind: what its value is and how a new value is checked.
    public enum Kind: String, Codable, Sendable {
        /// A true-or-false switch. `value` is a Bool.
        case toggle
        /// One of `choices`, by id. `value` is that id.
        case choice
        /// An ordered list of ids from `choices`, in the person's order.
        case choices
        /// A number between `min` and `max`, on `step` from `min` when a step
        /// is named. `value` is the number.
        case number
        /// A string, matching `pattern` when one is named.
        case text
        /// An ordered list of entries, each checked against `entryFields`
        /// (fields of any kind but entries). `value` is the list of entries,
        /// each a map from entry field id to its value; every entry
        /// carries every entry field.
        case entries
    }

    public var id: String
    public var name: String
    public var help: String?
    /// The one heading this field is drawn under, shared in order with the
    /// fields beside it, or nil for no heading.
    public var group: String?
    public var kind: Kind
    public var value: SettingsValue
    /// The choices a `choice` or `choices` field may take, in shown order.
    public var choices: [SettingsChoice]?
    /// The smallest value a `number` field accepts.
    public var min: Double?
    /// The largest value a `number` field accepts.
    public var max: Double?
    /// The step a `number` field's value must land on, counted from `min`.
    public var step: Double?
    /// The unit a `number` field's value is spoken in, such as "seconds".
    public var unit: String?
    /// A short printed form of a `number` field's value, such as "%".
    public var text: String?
    /// The regular expression a `text` field's value must match.
    public var pattern: String?
    /// A plain phrase saying what a `text` field's value must be, such as
    /// "must be an https address", spoken in a refusal when the value fails
    /// `pattern` instead of quoting the regular expression. A field with a
    /// pattern but no patternText — or with an empty one — is refused as not
    /// in the expected form. A trailing full stop on the phrase is not
    /// repeated: the refusal is one sentence whatever the phrase ends with.
    public var patternText: String?
    /// The fields each entry of an `entries` field is checked against.
    /// Every entry must carry every one of them.
    public var entryFields: [SettingsField]?

    public init(
        id: String,
        name: String,
        help: String? = nil,
        group: String? = nil,
        kind: Kind,
        value: SettingsValue,
        choices: [SettingsChoice]? = nil,
        min: Double? = nil,
        max: Double? = nil,
        step: Double? = nil,
        unit: String? = nil,
        text: String? = nil,
        pattern: String? = nil,
        patternText: String? = nil,
        entryFields: [SettingsField]? = nil
    ) {
        self.id = id
        self.name = name
        self.help = help
        self.group = group
        self.kind = kind
        self.value = value
        self.choices = choices
        self.min = min
        self.max = max
        self.step = step
        self.unit = unit
        self.text = text
        self.pattern = pattern
        self.patternText = patternText
        self.entryFields = entryFields
    }

    /// This field holding `newValue`, checked against this field's kind and
    /// limits and held in the way its kind holds it. The refusal names this
    /// field (or, inside an entry, the entry field it came from in its
    /// sentence), in one plain sentence.
    func fieldWithValidatedValue(_ newValue: SettingsValue) throws -> SettingsField {
        var copy = self
        do {
            copy.value = try validatedValue(newValue)
        } catch let problem as SettingsValueProblem {
            throw SettingsRefusal(
                field: id,
                text: "The setting \"\(id)\" \(problem.problem)."
            )
        }
        return copy
    }

    /// The canonical value of this field that `newValue` is acceptable as, or
    /// the refusal for it. A set input's values arrive untyped (a choice is
    /// just a string there), so each kind reads the one JSON shape it holds
    /// and refuses every other shape in the same words. The limits checked
    /// are this field's own, so inside an entry an entry field is checked
    /// against its own limits, never the outer entries field's.
    private func validatedValue(_ newValue: SettingsValue) throws -> SettingsValue {
        switch kind {
        case .toggle:
            guard case .toggle(let flag) = newValue else {
                throw SettingsValueProblem(problem: "must be true or false")
            }
            return .toggle(flag)

        case .choice:
            guard let id = newValue.choiceOrTextID else {
                throw SettingsValueProblem(problem: "must be one of the choices")
            }
            guard choices?.contains(where: { $0.id == id }) ?? false else {
                throw SettingsValueProblem(problem: "must be one of the choices")
            }
            return .choice(id)

        case .choices:
            guard case .choices(let ids) = newValue else {
                throw SettingsValueProblem(problem: "must be a list of the choices")
            }
            let offered = Set((choices ?? []).map(\.id))
            guard ids.allSatisfy(offered.contains) else {
                throw SettingsValueProblem(problem: "must be a list of the choices")
            }
            guard Set(ids).count == ids.count else {
                throw SettingsValueProblem(problem: "must not repeat a choice")
            }
            return .choices(ids)

        case .number:
            guard case .number(let number) = newValue else {
                throw SettingsValueProblem(problem: "must be a number")
            }
            if let min = min, number < min {
                throw SettingsValueProblem(problem: "must be at least \(plain(min))")
            }
            if let max = max, number > max {
                throw SettingsValueProblem(problem: "must be at most \(plain(max))")
            }
            if let step = step, step != 0 {
                let fromMin = number - (min ?? 0)
                let steps = (fromMin / step).rounded()
                guard abs(fromMin - steps * step) < 0.000_000_001 else {
                    throw SettingsValueProblem(problem: "must change by \(plain(step)) at a time")
                }
            }
            return .number(number)

        case .text:
            guard case .text(let string) = newValue else {
                throw SettingsValueProblem(problem: "must be text")
            }
            if let pattern = pattern {
                let matches = (try? NSRegularExpression(pattern: pattern))
                    .map { $0.firstMatch(in: string, range: NSRange(string.startIndex..., in: string)) != nil }
                    ?? false
                guard matches else {
                    throw SettingsValueProblem(problem: patternRefusalWording)
                }
            }
            return .text(string)

        case .entries:
            // An empty list arrives as an empty choices value, since a bare
            // JSON [] names no item kind; it is an empty list of entries here.
            let entries: [[String: SettingsValue]]
            switch newValue {
            case .entries(let sent):
                entries = sent
            case .choices(let ids) where ids.isEmpty:
                entries = []
            default:
                throw SettingsValueProblem(problem: "must be a list of entries")
            }
            // The entry fields themselves must be fields one entry can hold:
            // no repeated id, and no entries field inside them.
            if let invalid = firstInvalidField(in: entryFields ?? [], allowEntriesKind: false) {
                throw SettingsValueProblem(problem: "has \(invalid.message)")
            }
            var entryFieldsByID: [String: SettingsField] = [:]
            for entryField in entryFields ?? [] { entryFieldsByID[entryField.id] = entryField }
            var checked: [[String: SettingsValue]] = []
            for entry in entries {
                // Every entry must carry every entry field of this field,
                // so no entry is stored without one.
                for entryField in entryFields ?? [] where entry[entryField.id] == nil {
                    throw SettingsValueProblem(
                        problem: "has an entry where \"\(entryField.id)\" is missing"
                    )
                }
                var checkedEntry: [String: SettingsValue] = [:]
                for (entryID, entryValue) in entry.sorted(by: { $0.key < $1.key }) {
                    guard let entryField = entryFieldsByID[entryID] else {
                        throw SettingsValueProblem(
                            problem: "has an entry with \"\(entryID)\", which it does not offer"
                        )
                    }
                    do {
                        checkedEntry[entryID] = try entryField.validatedValue(entryValue)
                    } catch let problem as SettingsValueProblem {
                        // One sentence naming both fields: the entries field
                        // the set input named, and the entry field inside it
                        // whose value is wrong.
                        throw SettingsValueProblem(
                            problem: "has an entry where \"\(entryID)\" \(problem.problem)"
                        )
                    }
                }
                checked.append(checkedEntry)
            }
            return .entries(checked)
        }
    }

    /// The plain words spoken when this field's pattern is missed, without
    /// the sentence's opening or its final full stop. Never quotes the
    /// regular expression: a refusal is one plain sentence a person can act
    /// on, so it speaks the field's own `patternText` when it has one and a
    /// plain fallback when it does not. A `patternText` that is absent,
    /// empty, or nothing but whitespace is no wording at all, and at most
    /// one trailing full stop is stripped, because the sentence adds its own.
    private var patternRefusalWording: String {
        var wording = (patternText ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if wording.hasSuffix(".") {
            wording.removeLast()
            wording = wording.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return wording.isEmpty ? "is not in the expected form" : wording
    }

    /// A number as it is spoken in a refusal: whole numbers without a decimal
    /// tail, so "at least 60" rather than "at least 60.0".
    private func plain(_ number: Double) -> String {
        number == number.rounded() && abs(number) < 1e15
            ? String(Int(number))
            : String(number)
    }
}

extension SettingsField: Codable {
    private enum CodingKeys: String, CodingKey {
        case id, name, help, group, kind, value, choices, min, max, step, unit, text,
             pattern, patternText, entryFields
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        help = try container.decodeIfPresent(String.self, forKey: .help)
        group = try container.decodeIfPresent(String.self, forKey: .group)
        let kindWord = try container.decode(String.self, forKey: .kind)
        guard let decodedKind = Kind(rawValue: kindWord) else {
            throw DecodingError.dataCorruptedError(
                forKey: .kind, in: container,
                debugDescription: "Unknown settings field kind \"\(kindWord)\"."
            )
        }
        kind = decodedKind
        choices = try container.decodeIfPresent([SettingsChoice].self, forKey: .choices)
        min = try container.decodeIfPresent(Double.self, forKey: .min)
        max = try container.decodeIfPresent(Double.self, forKey: .max)
        step = try container.decodeIfPresent(Double.self, forKey: .step)
        unit = try container.decodeIfPresent(String.self, forKey: .unit)
        text = try container.decodeIfPresent(String.self, forKey: .text)
        pattern = try container.decodeIfPresent(String.self, forKey: .pattern)
        patternText = try container.decodeIfPresent(String.self, forKey: .patternText)
        let decodedEntryFields = try container.decodeIfPresent([SettingsField].self, forKey: .entryFields)
        if let decodedEntryFields,
           let invalid = firstInvalidField(in: decodedEntryFields, allowEntriesKind: false) {
            throw DecodingError.dataCorruptedError(
                forKey: .entryFields, in: container,
                debugDescription: "Invalid entry fields of \"\(id)\": \(invalid.message)."
            )
        }
        entryFields = decodedEntryFields
        // The value is read in the way this field's kind holds it, so a choice
        // field's value is a .choice however the JSON spelled it.
        let rawValue = try container.decode(SettingsValue.self, forKey: .value)
        value = try Self.canonical(rawValue, forKind: kind, entryFields: entryFields)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encodeIfPresent(help, forKey: .help)
        try container.encodeIfPresent(group, forKey: .group)
        try container.encode(kind.rawValue, forKey: .kind)
        try container.encode(value, forKey: .value)
        try container.encodeIfPresent(choices, forKey: .choices)
        try container.encodeIfPresent(min, forKey: .min)
        try container.encodeIfPresent(max, forKey: .max)
        try container.encodeIfPresent(step, forKey: .step)
        try container.encodeIfPresent(unit, forKey: .unit)
        try container.encodeIfPresent(text, forKey: .text)
        try container.encodeIfPresent(pattern, forKey: .pattern)
        try container.encodeIfPresent(patternText, forKey: .patternText)
        try container.encodeIfPresent(entryFields, forKey: .entryFields)
    }

    /// A value decoded without its kind in hand, held the way `kind` holds it.
    /// A value of the wrong shape is a malformed document, refused by the
    /// decoder rather than by the checking a set input goes through.
    private static func canonical(
        _ rawValue: SettingsValue, forKind kind: Kind, entryFields: [SettingsField]?
    ) throws -> SettingsValue {
        switch (kind, rawValue) {
        case (.choice, .text(let id)), (.choice, .choice(let id)):
            return .choice(id)
        case (.entries, .choices(let ids)) where ids.isEmpty:
            return .entries([])
        case (.entries, .entries(let entries)):
            // Each entry's values are held the way their entry field's kind
            // holds them, as the field's own value is.
            if let invalid = firstInvalidField(in: entryFields ?? [], allowEntriesKind: false) {
                throw DecodingError.dataCorrupted(
                    DecodingError.Context(
                        codingPath: [],
                        debugDescription: "Invalid entry fields: \(invalid.message)."
                    )
                )
            }
            var byID: [String: SettingsField] = [:]
            for entryField in entryFields ?? [] { byID[entryField.id] = entryField }
            return .entries(try entries.map { entry in
                var canonicalEntry: [String: SettingsValue] = [:]
                for (entryID, entryValue) in entry {
                    if let entryField = byID[entryID] {
                        canonicalEntry[entryID] = try Self.canonical(
                            entryValue, forKind: entryField.kind,
                            entryFields: entryField.entryFields
                        )
                    } else {
                        canonicalEntry[entryID] = entryValue
                    }
                }
                return canonicalEntry
            })
        case (.toggle, .toggle), (.choices, .choices),
             (.number, .number), (.text, .text):
            return rawValue
        default:
            throw DecodingError.dataCorrupted(
                DecodingError.Context(
                    codingPath: [], debugDescription: "A \(kind.rawValue) settings field cannot hold the value \(rawValue)."
                )
            )
        }
    }

}

/// One choice a `choice` or `choices` field may take: its id, which a set
/// input sends, and its text, which a settings window shows.
public struct SettingsChoice: Equatable, Codable, Sendable, Identifiable {
    public var id: String
    public var text: String

    public init(id: String, text: String) {
        self.id = id
        self.text = text
    }
}

/// The first field in a list that cannot be offered as it stands — a reused
/// id, or (where `allowEntriesKind` is false, as inside an entry) a field of
/// kind entries — or nil when the list is sound. The one place this rule is
/// stated, so decoding a document, decoding a field and checking a set input
/// refuse the same list the same way. It returns the message for an invalid
/// entry field, worded once here, so every caller that checks entry fields
/// says the same thing in the same words; a caller checking top-level
/// fields words its own refusal from `field`, as those fields are not
/// entry fields.
private func firstInvalidField(
    in fields: [SettingsField], allowEntriesKind: Bool
) -> (field: SettingsField, message: String)? {
    var seenIDs: Set<String> = []
    for field in fields {
        if !allowEntriesKind, field.kind == .entries {
            return (field, "an entry field \"\(field.id)\" of kind entries, which entry fields cannot be")
        }
        guard seenIDs.insert(field.id).inserted else {
            return (field, "an entry field \"\(field.id)\" offered more than once")
        }
    }
    return nil
}

/// The JSON `get` prints: pretty-printed, keys sorted. The one encoder setup
/// every settings document and refusal goes through.
private func encodedSettingsData<Value: Encodable>(_ value: Value) throws -> Data {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    return try encoder.encode(value)
}

/// Why one field's value is not acceptable, spoken without its opening:
/// `fieldWithValidatedValue` puts `The setting "<id>"` in front of it, so a
/// refusal read inside an entry stays one sentence instead of two glued ones.
private struct SettingsValueProblem: Error {
    var problem: String
}

/// One setting's value, in the JSON shape its field's kind holds: a Bool for
/// a toggle, an id for a choice, a list of ids for choices, a number, a
/// string for text, and for entries a list of maps from entry field id to
/// the entry's value for that field.
///
/// Decoded on its own (as in a set input, where the field's kind is known
/// only to the document being checked against) a string reads as `.text`;
/// the checking reads it as the choice it is when the field is a choice.
public enum SettingsValue: Equatable, Sendable {
    case toggle(Bool)
    case choice(String)
    case choices([String])
    case number(Double)
    case text(String)
    case entries([[String: SettingsValue]])

    /// The id a choice value carries, spelled `.choice` by a Bar that built
    /// the value and `.text` by a set input that sent it as a string.
    var choiceOrTextID: String? {
        switch self {
        case .choice(let id), .text(let id): return id
        default: return nil
        }
    }
}

extension SettingsValue: Codable {
    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let flag = try? container.decode(Bool.self) {
            self = .toggle(flag)
        } else if let number = try? container.decode(Double.self) {
            self = .number(number)
        } else if let string = try? container.decode(String.self) {
            self = .text(string)
        } else if let ids = try? container.decode([String].self) {
            self = .choices(ids)
        } else if let entries = try? container.decode([[String: SettingsValue]].self) {
            self = .entries(entries)
        } else {
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "A settings value must be true or false, a number, text, a list of ids, or a list of entries."
            )
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .toggle(let flag): try container.encode(flag)
        case .choice(let id): try container.encode(id)
        case .choices(let ids): try container.encode(ids)
        case .number(let number): try container.encode(number)
        case .text(let string): try container.encode(string)
        case .entries(let entries): try container.encode(entries)
        }
    }
}

/// What `<source>-config set` reads on stdin: the schema and any subset of
/// the settings' values, by field id. A wrong schema is refused with no
/// field, as a `SettingsRefusal` naming both schemas.
public struct SettingsSetInput: Equatable, Sendable {
    public var schema: String
    public var values: [String: SettingsValue]

    public init(schema: String = SettingsDocument.schema, values: [String: SettingsValue]) {
        self.schema = schema
        self.values = values
    }

    public static func decode(_ data: Data) throws -> SettingsSetInput {
        try JSONDecoder().decode(SettingsSetInput.self, from: data)
    }
}

extension SettingsSetInput: Codable {
    private enum CodingKeys: String, CodingKey { case schema, values }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let schema = try container.decode(String.self, forKey: .schema)
        guard schema == SettingsDocument.schema else {
            throw SettingsRefusal(
                field: nil,
                text: SettingsSchemaError(expected: SettingsDocument.schema, actual: schema).message
            )
        }
        self.schema = schema
        values = try container.decode([String: SettingsValue].self, forKey: .values)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(schema, forKey: .schema)
        try container.encode(values, forKey: .values)
    }
}

/// Why a set of settings values was refused: the field it was refused on
/// (nil when the whole input was refused, such as a wrong schema), and one
/// plain sentence naming that field. This is the `error` a config command
/// prints, under the schema, when it exits 1.
public struct SettingsRefusal: Error, Equatable, Sendable {
    public var field: String?
    public var text: String

    public init(field: String?, text: String) {
        self.field = field
        self.text = text
    }
}

extension SettingsRefusal: Codable {
    private enum CodingKeys: String, CodingKey { case field, text }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        field = try container.decodeIfPresent(String.self, forKey: .field)
        text = try container.decode(String.self, forKey: .text)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        // A refusal with no field is written with an explicit null, as the
        // shape shows: the whole input was refused, not one field of it.
        try container.encode(field, forKey: .field)
        try container.encode(text, forKey: .text)
    }
}

/// The JSON a config command prints for a refusal:
/// `{ schema, error: { field, text } }`.
struct SettingsRefusalDocument: Codable {
    var schema: String
    var error: SettingsRefusal

    func encodedData() throws -> Data {
        try encodedSettingsData(self)
    }
}
