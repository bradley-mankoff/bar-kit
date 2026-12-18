import Foundation

/// One JSON document (`bar-snapshot/1`) in which a Bar describes everything it
/// shows: its Label and its Sections. The Bar formats every figure; no renderer
/// formats a number. The one exception is a Ticking time, whose text each
/// renderer rebuilds from the instant it carries (see `SnapshotValue`).
///
/// Coding rules: a decoder ignores fields it does not know and skips a Section
/// kind it does not know, so a newer Bar never breaks an older renderer; a
/// Snapshot whose schema is not `bar-snapshot/1` is refused with a plain
/// message naming both schemas. Dates are ISO 8601 strings with or without
/// fractional seconds, whatever decoder or encoder settings the caller uses.
public struct Snapshot: Equatable, Sendable {
    /// The one schema this reader knows.
    public static let schema = "bar-snapshot/1"

    public var schema: String
    /// The Source the Bar publishes under: `usage-bar`, `archon-bar` or `memory-bar`.
    public var source: String
    public var title: String
    public var generatedAt: Date
    /// How often the Bar refreshes while someone is Looking, in seconds.
    public var refreshSeconds: Int
    public var label: SnapshotLabel
    public var sections: [SnapshotSection]

    public init(
        schema: String = Snapshot.schema,
        source: String,
        title: String,
        generatedAt: Date,
        refreshSeconds: Int,
        label: SnapshotLabel,
        sections: [SnapshotSection]
    ) {
        self.schema = schema
        self.source = source
        self.title = title
        self.generatedAt = generatedAt
        self.refreshSeconds = refreshSeconds
        self.label = label
        self.sections = sections
    }

    /// Decodes one Snapshot from JSON data, as a renderer reads a Snapshot file.
    public static func decode(_ data: Data) throws -> Snapshot {
        try JSONDecoder().decode(Snapshot.self, from: data)
    }

    /// The JSON a Bar writes to its Snapshot file: pretty-printed, keys sorted.
    public func encodedData() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }
}

extension Snapshot: Codable {
    private enum CodingKeys: String, CodingKey {
        case schema, source, title, generatedAt, refreshSeconds, label, sections
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let schema = try container.decode(String.self, forKey: .schema)
        guard schema == Snapshot.schema else {
            throw SnapshotSchemaError(expected: Snapshot.schema, actual: schema)
        }
        self.schema = schema
        source = try container.decode(String.self, forKey: .source)
        title = try container.decode(String.self, forKey: .title)
        generatedAt = try container.decodeISO8601Date(forKey: .generatedAt)
        refreshSeconds = try container.decode(Int.self, forKey: .refreshSeconds)
        label = try container.decode(SnapshotLabel.self, forKey: .label)
        // A Section kind this reader does not know is skipped, not fatal.
        let decodedSections: [Lossy<SnapshotSection>] =
            try container.decode([Lossy<SnapshotSection>].self, forKey: .sections)
        sections = decodedSections.compactMap(\.value)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(schema, forKey: .schema)
        try container.encode(source, forKey: .source)
        try container.encode(title, forKey: .title)
        try container.encodeISO8601Date(generatedAt, forKey: .generatedAt)
        try container.encode(refreshSeconds, forKey: .refreshSeconds)
        try container.encode(label, forKey: .label)
        try container.encode(sections, forKey: .sections)
    }
}

/// One value of a decoded array, or nil when its kind is not known yet, so an
/// array of these decodes a newer Bar's Snapshot by skipping what it cannot
/// draw (an unknown Section kind, an unknown Action kind) and keeping the rest.
private struct Lossy<Value: Decodable>: Decodable {
    let value: Value?

    init(from decoder: Decoder) throws {
        do {
            value = try Value(from: decoder)
        } catch is UnknownKind {
            value = nil
        }
    }
}

/// Thrown inside `SnapshotSection` and `SnapshotAction` decoding for a kind
/// with no case, and caught by `Lossy`, the place that decides to skip what
/// this reader does not know.
private struct UnknownKind: Error {}

/// A Snapshot whose schema is not the one this reader knows. Its
/// `localizedDescription` is one plain sentence naming both schemas, so a
/// caller can show the refusal as it stands.
public struct SnapshotSchemaError: Error, Equatable, Sendable {
    public let expected: String
    public let actual: String

    public init(expected: String, actual: String) {
        self.expected = expected
        self.actual = actual
    }

    public var message: String {
        "Expected a \(expected) snapshot, but the schema was \"\(actual)\"."
    }
}

extension SnapshotSchemaError: LocalizedError {
    public var errorDescription: String? { message }
}

/// A Color as a word in the Snapshot, mapped to a real color once in SwiftUI
/// and once in CSS. No color on a Label means it is drawn as a template,
/// following the menu bar.
/// Decoded strictly when a Color is read on its own. Inside a Snapshot a color
/// word this reader does not know is read as no color instead (see
/// `decodeLossyColorIfPresent`), so a newer Bar never breaks an older renderer
/// over a word it has not learned yet.
public enum SnapshotColor: String, Codable, Sendable {
    case green, yellow, orange, red, gray
}

/// The text in the menu bar, with an optional Color.
public struct SnapshotLabel: Equatable, Sendable {
    public var text: String
    public var color: SnapshotColor?

    public init(text: String, color: SnapshotColor? = nil) {
        self.text = text
        self.color = color
    }
}

extension SnapshotLabel: Codable {
    private enum CodingKeys: String, CodingKey { case text, color }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        text = try container.decode(String.self, forKey: .text)
        color = try container.decodeLossyColorIfPresent(forKey: .color)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(text, forKey: .text)
        try container.encodeIfPresent(color, forKey: .color)
    }
}

/// One figure as the Bar formats it. `text` is what a renderer shows and no
/// renderer formats a number; `value` and `unit` ride along for a renderer
/// that wants them. A missing figure carries no `value` and the plain text
/// "Unavailable", so a failed reading never looks like a zero.
///
/// A `since` makes it a Ticking time counting up (archon-bar's working time);
/// an `until` makes it one counting down (usage-bar's reset). A working time
/// that excludes waiting is sent with `since` moved later by the time already
/// spent waiting, so no extra field is needed. A frozen time is plain text.
public struct SnapshotValue: Equatable, Sendable {
    public var text: String
    public var value: Double?
    public var unit: String?
    public var color: SnapshotColor?
    public var since: Date?
    public var until: Date?

    public init(
        text: String,
        value: Double? = nil,
        unit: String? = nil,
        color: SnapshotColor? = nil,
        since: Date? = nil,
        until: Date? = nil
    ) {
        self.text = text
        self.value = value
        self.unit = unit
        self.color = color
        self.since = since
        self.until = until
    }
}

extension SnapshotValue: Codable {
    private enum CodingKeys: String, CodingKey {
        case text, value, unit, color, since, until
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        text = try container.decode(String.self, forKey: .text)
        value = try container.decodeIfPresent(Double.self, forKey: .value)
        unit = try container.decodeIfPresent(String.self, forKey: .unit)
        color = try container.decodeLossyColorIfPresent(forKey: .color)
        since = try container.decodeISO8601DateIfPresent(forKey: .since)
        until = try container.decodeISO8601DateIfPresent(forKey: .until)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(text, forKey: .text)
        try container.encodeIfPresent(value, forKey: .value)
        try container.encodeIfPresent(unit, forKey: .unit)
        try container.encodeIfPresent(color, forKey: .color)
        try container.encodeISO8601DateIfPresent(since, forKey: .since)
        try container.encodeISO8601DateIfPresent(until, forKey: .until)
    }
}

/// One block of the Popup, of one kind from a fixed list. Every kind may carry
/// an `id`, a `title` and a `subtitle`, which head the section, as usage-bar's
/// provider cards do. A new kind is added to both renderers together.
public enum SnapshotSection: Equatable, Sendable {
    case figures(FiguresSection)
    case meters(MetersSection)
    case list(ListSection)
    case groups(GroupsSection)
    case links(LinksSection)
    case notice(NoticeSection)

    /// The kind's word in the JSON.
    public enum Kind: String, Codable, Sendable {
        case figures, meters, list, groups, links, notice
    }

    public var kind: Kind {
        switch self {
        case .figures: return .figures
        case .meters: return .meters
        case .list: return .list
        case .groups: return .groups
        case .links: return .links
        case .notice: return .notice
        }
    }

    public var id: String? {
        switch self {
        case .figures(let section): return section.id
        case .meters(let section): return section.id
        case .list(let section): return section.id
        case .groups(let section): return section.id
        case .links(let section): return section.id
        case .notice(let section): return section.id
        }
    }

    public var title: String? {
        switch self {
        case .figures(let section): return section.title
        case .meters(let section): return section.title
        case .list(let section): return section.title
        case .groups(let section): return section.title
        case .links(let section): return section.title
        case .notice(let section): return section.title
        }
    }

    public var subtitle: String? {
        switch self {
        case .figures(let section): return section.subtitle
        case .meters(let section): return section.subtitle
        case .list(let section): return section.subtitle
        case .groups(let section): return section.subtitle
        case .links(let section): return section.subtitle
        case .notice(let section): return section.subtitle
        }
    }
}

extension SnapshotSection: Codable {
    private enum CodingKeys: String, CodingKey {
        case kind, id, title, subtitle, items
        case searchable, searchColumn, note, columns, rows, text, color
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let kind = try container.decode(String.self, forKey: .kind)
        let id = try container.decodeIfPresent(String.self, forKey: .id)
        let title = try container.decodeIfPresent(String.self, forKey: .title)
        let subtitle = try container.decodeIfPresent(String.self, forKey: .subtitle)
        switch kind {
        case Kind.figures.rawValue:
            self = .figures(FiguresSection(
                id: id, title: title, subtitle: subtitle,
                items: try container.decode([FigureItem].self, forKey: .items)
            ))
        case Kind.meters.rawValue:
            self = .meters(MetersSection(
                id: id, title: title, subtitle: subtitle,
                items: try container.decode([MeterItem].self, forKey: .items)
            ))
        case Kind.list.rawValue:
            self = .list(ListSection(
                id: id, title: title, subtitle: subtitle,
                searchable: try container.decode(Bool.self, forKey: .searchable),
                searchColumn: try container.decodeIfPresent(String.self, forKey: .searchColumn),
                note: try container.decodeIfPresent(String.self, forKey: .note),
                columns: try container.decode([ListColumn].self, forKey: .columns),
                rows: try container.decode([ListRow].self, forKey: .rows)
            ))
        case Kind.groups.rawValue:
            self = .groups(GroupsSection(
                id: id, title: title, subtitle: subtitle,
                items: try container.decode([GroupItem].self, forKey: .items)
            ))
        case Kind.links.rawValue:
            self = .links(LinksSection(
                id: id, title: title, subtitle: subtitle,
                items: try container.decode([LinkItem].self, forKey: .items)
            ))
        case Kind.notice.rawValue:
            self = .notice(NoticeSection(
                id: id, title: title, subtitle: subtitle,
                text: try container.decode(String.self, forKey: .text),
                color: try container.decodeLossyColorIfPresent(forKey: .color)
            ))
        default:
            throw UnknownKind()
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(kind.rawValue, forKey: .kind)
        try container.encodeIfPresent(id, forKey: .id)
        try container.encodeIfPresent(title, forKey: .title)
        try container.encodeIfPresent(subtitle, forKey: .subtitle)
        switch self {
        case .figures(let section):
            try container.encode(section.items, forKey: .items)
        case .meters(let section):
            try container.encode(section.items, forKey: .items)
        case .list(let section):
            try container.encode(section.searchable, forKey: .searchable)
            try container.encodeIfPresent(section.searchColumn, forKey: .searchColumn)
            try container.encodeIfPresent(section.note, forKey: .note)
            try container.encode(section.columns, forKey: .columns)
            try container.encode(section.rows, forKey: .rows)
        case .groups(let section):
            try container.encode(section.items, forKey: .items)
        case .links(let section):
            try container.encode(section.items, forKey: .items)
        case .notice(let section):
            try container.encode(section.text, forKey: .text)
            try container.encodeIfPresent(section.color, forKey: .color)
        }
    }
}

/// A `figures` Section: name-and-value rows, as memory-bar's totals.
public struct FiguresSection: Equatable, Codable, Sendable {
    public var id: String?
    public var title: String?
    public var subtitle: String?
    public var items: [FigureItem]

    public init(id: String? = nil, title: String? = nil, subtitle: String? = nil, items: [FigureItem]) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.items = items
    }
}

public struct FigureItem: Equatable, Codable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var value: SnapshotValue

    public init(id: String, name: String, value: SnapshotValue) {
        self.id = id
        self.name = name
        self.value = value
    }
}

/// A `meters` Section: one meter per provider window, as usage-bar's cards.
/// `fraction` is the used share for the bar's length, or nil (JSON null) when
/// the provider reported no window; the item's `value` then carries the plain
/// text instead. `resetsAt` carries the reset instant for a reader that
/// wants it; the percentage `value` itself is plain text, never a Ticking
/// time, so no renderer replaces "12% used" with a countdown.
public struct MetersSection: Equatable, Codable, Sendable {
    public var id: String?
    public var title: String?
    public var subtitle: String?
    public var items: [MeterItem]

    public init(id: String? = nil, title: String? = nil, subtitle: String? = nil, items: [MeterItem]) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.items = items
    }
}

public struct MeterItem: Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var fraction: Double?
    public var value: SnapshotValue
    public var resetsAt: Date?
    public var note: String?

    public init(
        id: String, name: String, fraction: Double?, value: SnapshotValue,
        resetsAt: Date? = nil, note: String? = nil
    ) {
        self.id = id
        self.name = name
        self.fraction = fraction
        self.value = value
        self.resetsAt = resetsAt
        self.note = note
    }
}

extension MeterItem: Codable {
    private enum CodingKeys: String, CodingKey {
        case id, name, fraction, value, resetsAt, note
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        fraction = try container.decodeIfPresent(Double.self, forKey: .fraction)
        value = try container.decode(SnapshotValue.self, forKey: .value)
        resetsAt = try container.decodeISO8601DateIfPresent(forKey: .resetsAt)
        note = try container.decodeIfPresent(String.self, forKey: .note)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        // A missing fraction is written as an explicit null, as the shape shows:
        // the meter has no bar to draw, which is not the same as a zero bar.
        try container.encode(fraction, forKey: .fraction)
        try container.encode(value, forKey: .value)
        try container.encodeISO8601DateIfPresent(resetsAt, forKey: .resetsAt)
        try container.encodeIfPresent(note, forKey: .note)
    }
}

/// A `list` Section: rows in the order the Bar sent them (a renderer never
/// sorts), drawn lazily and, when `searchable`, filtered case-insensitively
/// on `searchColumn` as the person types. `note` sits under the list, as
/// memory-bar's "Sizes approximate". Each cell is a `SnapshotValue`, as
/// every other figure in a Snapshot is: its `text` is the Bar's formatted
/// word, and a missing cell carries no `value` with the text "Unavailable".
public struct ListSection: Equatable, Codable, Sendable {
    public var id: String?
    public var title: String?
    public var subtitle: String?
    public var searchable: Bool
    public var searchColumn: String?
    public var note: String?
    public var columns: [ListColumn]
    public var rows: [ListRow]

    public init(
        id: String? = nil, title: String? = nil, subtitle: String? = nil,
        searchable: Bool, searchColumn: String? = nil, note: String? = nil,
        columns: [ListColumn], rows: [ListRow]
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.searchable = searchable
        self.searchColumn = searchColumn
        self.note = note
        self.columns = columns
        self.rows = rows
    }

    /// Whether this list can actually be searched: the Bar marked it
    /// `searchable` and named the column to search on. A searchable list
    /// with no search column has nothing to filter on, so it is not
    /// searchable in any way a renderer or the Popup can act on.
    public var searchableWithSearchColumn: Bool { searchable && searchColumn != nil }
}

public struct ListColumn: Equatable, Codable, Sendable, Identifiable {
    public var id: String
    public var title: String
    /// The column's alignment as a word ("left", "right", "center"), if the Bar names one.
    public var align: String?

    public init(id: String, title: String, align: String? = nil) {
        self.id = id
        self.title = title
        self.align = align
    }
}

public struct ListRow: Equatable, Codable, Sendable, Identifiable {
    public var id: String
    /// The row's cells by column id, each a `SnapshotValue` for that column.
    public var cells: [String: SnapshotValue]

    public init(id: String, cells: [String: SnapshotValue]) {
        self.id = id
        self.cells = cells
    }
}

/// A `groups` Section: items that open in place to their children, as
/// archon-bar's Runs open to their nodes.
public struct GroupsSection: Equatable, Codable, Sendable {
    public var id: String?
    public var title: String?
    public var subtitle: String?
    public var items: [GroupItem]

    public init(id: String? = nil, title: String? = nil, subtitle: String? = nil, items: [GroupItem]) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.items = items
    }
}

/// One item of a `groups` Section, and recursively one of its children.
/// `tags` are free strings; archon-bar sends project, pane and bead on each
/// Run so the status page can group Runs. `waiting`, when present, is the
/// item's waiting time as its own value beside its working `value`.
///
/// `struck`, when true, marks this item alone — not its children: a renderer
/// draws the item's title greyed, in the secondary text color, with the
/// strikethrough line drawn in the primary text color so the line stands
/// out against the greyed title, and draws its detail, its subtitle, its
/// times, its Actions and its children exactly as for any other item. In the
/// JSON the mark is an optional `struck` Boolean: a missing field means not
/// struck, and not struck is never written, so a Snapshot with no struck
/// items stays byte for byte the same.
///
/// `detail` is one short text a renderer draws on the item's title line,
/// right after the title, in the subtitle's caption size and secondary
/// color, limited to one line and cut at its end with "…" when the row
/// runs short of room — the title keeps its full width first, and the
/// item's times stay at the right edge. An item may carry both a detail
/// and a subtitle; the subtitle keeps its own line under the title. In
/// the JSON `detail` is an optional string: a missing field means no
/// detail, and no detail is never written, so a Snapshot with no details
/// stays byte for byte the same and older Snapshots read exactly as before.
public struct GroupItem: Equatable, Sendable, Identifiable {
    public var id: String
    public var title: String
    public var subtitle: String?
    public var detail: String?
    public var value: SnapshotValue?
    public var waiting: SnapshotValue?
    public var struck: Bool
    public var tags: [String: String]?
    public var actions: [SnapshotAction]?
    public var children: [GroupItem]?

    public init(
        id: String, title: String, subtitle: String? = nil, detail: String? = nil,
        value: SnapshotValue? = nil, waiting: SnapshotValue? = nil,
        struck: Bool = false,
        tags: [String: String]? = nil, actions: [SnapshotAction]? = nil,
        children: [GroupItem]? = nil
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.detail = detail
        self.value = value
        self.waiting = waiting
        self.struck = struck
        self.tags = tags
        self.actions = actions
        self.children = children
    }
}

extension GroupItem: Codable {
    private enum CodingKeys: String, CodingKey {
        case id, title, subtitle, detail, value, waiting, struck, tags, actions, children
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        title = try container.decode(String.self, forKey: .title)
        subtitle = try container.decodeIfPresent(String.self, forKey: .subtitle)
        detail = try container.decodeIfPresent(String.self, forKey: .detail)
        value = try container.decodeIfPresent(SnapshotValue.self, forKey: .value)
        waiting = try container.decodeIfPresent(SnapshotValue.self, forKey: .waiting)
        struck = try container.decodeIfPresent(Bool.self, forKey: .struck) ?? false
        tags = try container.decodeIfPresent([String: String].self, forKey: .tags)
        // An Action kind this reader does not know is skipped, not fatal.
        actions = try container.decodeIfPresent([Lossy<SnapshotAction>].self, forKey: .actions)?
            .compactMap(\.value)
        children = try container.decodeIfPresent([GroupItem].self, forKey: .children)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(title, forKey: .title)
        try container.encodeIfPresent(subtitle, forKey: .subtitle)
        // No detail is never written, so a Snapshot with no details stays
        // byte for byte the same as one written before the field existed.
        try container.encodeIfPresent(detail, forKey: .detail)
        try container.encodeIfPresent(value, forKey: .value)
        try container.encodeIfPresent(waiting, forKey: .waiting)
        // Not struck is never written, so a Snapshot with no struck items
        // stays byte for byte the same as one written before the mark existed.
        try container.encodeIfPresent(struck ? true : nil, forKey: .struck)
        try container.encodeIfPresent(tags, forKey: .tags)
        try container.encodeIfPresent(actions, forKey: .actions)
        try container.encodeIfPresent(children, forKey: .children)
    }
}

/// A `links` Section: cards that only open an address, as usage-bar's links.
public struct LinksSection: Equatable, Codable, Sendable {
    public var id: String?
    public var title: String?
    public var subtitle: String?
    public var items: [LinkItem]

    public init(id: String? = nil, title: String? = nil, subtitle: String? = nil, items: [LinkItem]) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.items = items
    }
}

public struct LinkItem: Equatable, Codable, Sendable, Identifiable {
    public var id: String
    public var title: String
    public var subtitle: String?
    public var url: URL

    public init(id: String, title: String, subtitle: String? = nil, url: URL) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.url = url
    }
}

/// A `notice` Section: one plain sentence, red for a failure.
public struct NoticeSection: Equatable, Sendable {
    public var id: String?
    public var title: String?
    public var subtitle: String?
    public var text: String
    public var color: SnapshotColor?

    public init(
        id: String? = nil, title: String? = nil, subtitle: String? = nil,
        text: String, color: SnapshotColor? = nil
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.text = text
        self.color = color
    }
}

extension NoticeSection: Codable {
    private enum CodingKeys: String, CodingKey {
        case id, title, subtitle, text, color
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(String.self, forKey: .id)
        title = try container.decodeIfPresent(String.self, forKey: .title)
        subtitle = try container.decodeIfPresent(String.self, forKey: .subtitle)
        text = try container.decode(String.self, forKey: .text)
        color = try container.decodeLossyColorIfPresent(forKey: .color)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(id, forKey: .id)
        try container.encodeIfPresent(title, forKey: .title)
        try container.encodeIfPresent(subtitle, forKey: .subtitle)
        try container.encode(text, forKey: .text)
        try container.encodeIfPresent(color, forKey: .color)
    }
}

/// Something a person can do on a group item, named in the Snapshot and
/// performed by the Bar that wrote it; the status page offers only links.
/// A `button` acts at once, a `link` opens its `url`, and a `reply` first
/// asks for one line of text (its `prompt` is the field's placeholder).
public struct SnapshotAction: Equatable, Sendable, Identifiable {
    public enum Kind: String, Codable, Sendable {
        case button, link, reply
    }

    public var id: String
    public var label: String
    /// An SF Symbol name, when the Bar draws the action as an icon.
    public var symbol: String?
    public var kind: Kind
    public var url: URL?
    public var prompt: String?

    public init(
        id: String, label: String, symbol: String? = nil, kind: Kind,
        url: URL? = nil, prompt: String? = nil
    ) {
        self.id = id
        self.label = label
        self.symbol = symbol
        self.kind = kind
        self.url = url
        self.prompt = prompt
    }
}

extension SnapshotAction: Codable {
    private enum CodingKeys: String, CodingKey {
        case id, label, symbol, kind, url, prompt
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        label = try container.decode(String.self, forKey: .label)
        symbol = try container.decodeIfPresent(String.self, forKey: .symbol)
        let kindWord = try container.decode(String.self, forKey: .kind)
        guard let decodedKind = Kind(rawValue: kindWord) else {
            throw UnknownKind()
        }
        kind = decodedKind
        url = try container.decodeIfPresent(URL.self, forKey: .url)
        prompt = try container.decodeIfPresent(String.self, forKey: .prompt)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(label, forKey: .label)
        try container.encodeIfPresent(symbol, forKey: .symbol)
        try container.encode(kind.rawValue, forKey: .kind)
        try container.encodeIfPresent(url, forKey: .url)
        try container.encodeIfPresent(prompt, forKey: .prompt)
    }
}

// MARK: - ISO 8601 dates in the JSON, whatever the caller's decoder settings

private enum ISO8601Coding {
    static func date(from string: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: string) { return date }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: string)
    }

    static func string(from date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date)
    }
}

private extension KeyedDecodingContainer {
    /// A color word this reader does not know is no color, so a newer Bar
    /// never breaks an older renderer over an unlearned word.
    func decodeLossyColorIfPresent(forKey key: Key) throws -> SnapshotColor? {
        try decodeIfPresent(String.self, forKey: key).flatMap(SnapshotColor.init(rawValue:))
    }

    func decodeISO8601Date(forKey key: Key) throws -> Date {
        try parseISO8601Date(try decode(String.self, forKey: key), forKey: key)
    }

    func decodeISO8601DateIfPresent(forKey key: Key) throws -> Date? {
        guard let string = try decodeIfPresent(String.self, forKey: key) else { return nil }
        return try parseISO8601Date(string, forKey: key)
    }

    private func parseISO8601Date(_ string: String, forKey key: Key) throws -> Date {
        guard let date = ISO8601Coding.date(from: string) else {
            throw DecodingError.dataCorruptedError(
                forKey: key, in: self,
                debugDescription: "Expected an ISO 8601 date, but the text was \"\(string)\"."
            )
        }
        return date
    }
}

private extension KeyedEncodingContainer {
    mutating func encodeISO8601Date(_ date: Date, forKey key: Key) throws {
        try encode(ISO8601Coding.string(from: date), forKey: key)
    }

    mutating func encodeISO8601DateIfPresent(_ date: Date?, forKey key: Key) throws {
        try encodeIfPresent(date.map(ISO8601Coding.string), forKey: key)
    }
}
