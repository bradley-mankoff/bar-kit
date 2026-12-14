import AppKit
import Foundation
import BarSnapshot

/// What one pressed Action asks the Bar to do: the group item it sits on,
/// the Action itself, and — for a reply Action — the one line the person
/// typed before sending. A button Action carries no text.
public struct BarActionRequest: Equatable, Sendable {
    public var itemId: String
    public var actionId: String
    public var text: String?

    public init(itemId: String, actionId: String, text: String? = nil) {
        self.itemId = itemId
        self.actionId = actionId
        self.text = text
    }
}

/// The one handler a Bar passes to the model to perform its Actions. It
/// returns nil when the Action succeeded, or the one plain sentence the
/// Popup shows when it failed.
public typealias BarActionHandler = (BarActionRequest) -> String?

/// Where one group item sits in a Snapshot: its `groups` Section, then
/// the item ids from the Section's top item down to the item itself.
/// A bare item id does not say where an item is — archon-bar's Example
/// repeats the child id "work" under two Runs — so opened items and a
/// pending reply are kept by their path, and opening one "work" never
/// opens the other. A path is read against the Snapshot the model
/// currently holds; a refresh that keeps the same Sections and items in
/// the same places keeps the same paths.
public struct GroupItemPath: Hashable, Sendable {
    /// Which `groups` Section an item sits in.
    ///
    /// A Section with an id is keyed by that id, so its items stay put
    /// when a Section before it comes or goes — archon-bar's waiting
    /// Section appears only while a Run waits on the person, and the
    /// working Section moving between positions must not close every
    /// Run the person opened. A Section without an id has nothing stabler
    /// to key by, so it is keyed by its position.
    public enum SectionKey: Hashable, Sendable {
        case id(String)
        case position(Int)
    }

    /// The item's Section, keyed as above.
    public var sectionKey: SectionKey
    /// Item ids from the Section's top item down to this item, inclusive.
    public var itemIds: [String]

    public init(sectionKey: SectionKey, itemIds: [String]) {
        self.sectionKey = sectionKey
        self.itemIds = itemIds
    }

    /// The key for one Section of a Snapshot: its id when it has one,
    /// otherwise its position in the Snapshot's Sections.
    public static func sectionKey(for section: SnapshotSection, at position: Int) -> SectionKey {
        section.id.map(SectionKey.id) ?? .position(position)
    }

    /// The path of a child of the item at this path.
    public func appending(_ itemId: String) -> GroupItemPath {
        GroupItemPath(sectionKey: sectionKey, itemIds: itemIds + [itemId])
    }
}

/// A reply Action the person has pressed and not yet sent: which item — by
/// its path, since ids repeat — and Action it belongs to, and the prompt
/// the Snapshot gave it, if any. The line being typed is the model's
/// `replyText`.
public struct BarPendingReply: Equatable, Sendable {
    public var itemId: String
    public var path: GroupItemPath
    public var actionId: String
    public var prompt: String?

    public init(itemId: String, path: GroupItemPath, actionId: String, prompt: String? = nil) {
        self.itemId = itemId
        self.path = path
        self.actionId = actionId
        self.prompt = prompt
    }
}

/// The model object one Bar hands each new Snapshot to, in memory, after
/// each refresh — the same Snapshot value it saves to its Snapshot file, with
/// no JSON or file in between. The Label view and the Popup draw from it.
///
/// The Bar also crosses this interface the other way: `isPopupOpen` publishes
/// whether somebody is Looking at the Popup, so the Bar can feed it straight
/// into `RefreshSchedule`'s Popup-open reading and refresh every 15 seconds
/// while the Popup is open and every 60 seconds otherwise. The Popup view
/// itself reports opening and closing (in `BarPopupView`); a Bar that knows
/// its Popup some other way may call `setPopupOpen(_:)` directly.
///
/// The Popup's own interaction state also lives here, behind the calls the
/// Popup view makes, so a caller crosses the same seam the view crosses:
/// the text typed into a searchable list (`setSearchText(_:for:)`, read
/// back through `visibleRows(in:)`), which group items are open
/// (`toggleExpanded(at:)`), and the Actions on group items
/// (`activate(_:on:at:)`, `submitReply()`, `cancelReply()`), which reach the
/// one `BarActionHandler` the Bar passed in. A failed Action publishes its
/// one plain sentence as `actionErrorMessage`, kept until it is dismissed
/// or the next Action supersedes it. Handing in a fresh Snapshot keeps the
/// search text, the open items, a reply being typed and a failure sentence
/// for as long as their list or item is still in the Snapshot — a refresh
/// every 15 seconds while the Popup is open must not wipe what the person
/// is doing or has just been told — and drops the search text, open items
/// and pending reply when their list or item has gone.
///
/// The Label is deliberately not drawn from this model. The model owns a
/// `labelModel` (see `BarLabelModel`), and `BarLabelView` watches only that,
/// so handing in a new Snapshot — or opening and closing the Popup — leaves
/// the menu bar untouched unless the Label's text or color actually changed,
/// because each menu bar redraw costs about 35 to 40 milliseconds of CPU per
/// display (memory-bar, measured 2026-12-13). A caller that needs to know
/// when the Label itself changed subscribes to `labelModel`, not to this
/// model.
public final class BarSnapshotModel: ObservableObject {
    /// The current Snapshot, or nil before the Bar's first refresh.
    @Published public private(set) var snapshot: Snapshot?

    /// Whether the Popup is open right now — the Looking signal a Bar feeds
    /// its refresh schedule. Published, so a Bar can read every change.
    @Published public private(set) var isPopupOpen = false

    /// The Label model: publishes a new Label image only when a Snapshot's
    /// Label text or color changed. This is the object `BarLabelView`
    /// watches, and the seam a caller crosses to learn that the menu bar
    /// Label changed.
    public let labelModel: BarLabelModel

    /// The one plain sentence a failed Action returned last, shown in the
    /// Popup until the next Action is pressed or it is dismissed — a fresh
    /// Snapshot does not clear it (see `setSnapshot(_:)`). Nil when the last
    /// Action succeeded (or none was pressed yet).
    @Published public private(set) var actionErrorMessage: String?

    /// The reply being typed, if the person pressed a reply Action and has
    /// not sent or cancelled it yet.
    @Published public private(set) var pendingReply: BarPendingReply?

    /// The one line typed into the pending reply so far.
    @Published public private(set) var replyText = ""

    /// Group items opened in place, by their path in the Snapshot: item
    /// ids repeat between parents, so a bare id would open every namesake.
    @Published private var expandedPaths: Set<GroupItemPath> = []

    /// Search text by list: keyed by the list's id, or its title when it
    /// has no id, so two lists in one Snapshot keep separate text.
    @Published private var searchTextByList: [String: String] = [:]

    /// The plain sentence shown when an Action is pressed but the Bar
    /// passed in no handler to perform it.
    private static let missingHandlerMessage = "This Bar cannot perform that action."

    private let actionHandler: BarActionHandler?
    private let openURL: (URL) -> Void

    /// Creates the model, optionally with the Snapshot from the Bar's first
    /// reading, taken before its MenuBarExtra is shown. Until a first
    /// Snapshot is handed in, the Label view draws nothing and the menu bar
    /// item is blank, so a Bar that wants a Label from its first moment
    /// passes its first Snapshot here (or calls `setSnapshot(_:)` before
    /// showing the menu bar).
    ///
    /// `actionHandler` is the one handler the Bar's Actions reach; a Bar
    /// whose Snapshot carries no button or reply Actions may leave it nil,
    /// and button and reply Actions are then not offered at all (see
    /// `availableActions(on:)`). `openURL` is the
    /// edge a link Action crosses to open its address — the system default
    /// opens it in the default browser; a test passes its own stand-in.
    public init(
        snapshot: Snapshot? = nil,
        actionHandler: BarActionHandler? = nil,
        openURL: @escaping (URL) -> Void = { NSWorkspace.shared.open($0) }
    ) {
        self.snapshot = snapshot
        labelModel = BarLabelModel(label: snapshot?.label)
        self.actionHandler = actionHandler
        self.openURL = openURL
    }

    /// Hands the model the Snapshot from a fresh reading. Publishes the new
    /// Snapshot on this model, and on the Label model only if its text or
    /// color changed from the one already drawn. Search text, open group
    /// items and a reply being typed survive while their list or item is
    /// still in the new Snapshot, and are dropped when it has gone. A
    /// failure sentence from an Action also survives: the Popup refreshes
    /// every 15 seconds while it is open, and the sentence must not vanish
    /// before the person has read it — it stays until it is dismissed or
    /// the next Action supersedes it.
    public func setSnapshot(_ snapshot: Snapshot) {
        self.snapshot = snapshot
        labelModel.update(label: snapshot.label)
        pruneInteractionState(to: snapshot)
    }

    /// Publishes whether the Popup is open, for the Bar's refresh schedule.
    /// Reporting the reading it already holds publishes nothing, so a Bar
    /// watching `isPopupOpen` is told about an opening or a closing, not
    /// about the same state handed in again.
    public func setPopupOpen(_ isOpen: Bool) {
        guard isPopupOpen != isOpen else { return }
        isPopupOpen = isOpen
    }

    // MARK: - Searchable lists

    /// The text typed into one list's Search field, or "" when nothing has
    /// been typed into it yet.
    public func searchText(for section: ListSection) -> String {
        searchTextByList[Self.listKey(for: section)] ?? ""
    }

    /// Types into one list's Search field, as the person types.
    public func setSearchText(_ text: String, for section: ListSection) {
        guard section.searchableWithSearchColumn else { return }
        searchTextByList[Self.listKey(for: section)] = text
    }

    /// The rows of one list to draw: every row, in the order the Bar sent
    /// them, when the list is not searchable, has no search column, or its
    /// Search field is empty; otherwise the rows whose search column's text
    /// contains the typed text, case-insensitively, in the Bar's order. A
    /// renderer never sorts.
    public func visibleRows(in section: ListSection) -> [ListRow] {
        guard section.searchableWithSearchColumn, let column = section.searchColumn else {
            return section.rows
        }
        let query = searchText(for: section)
        guard !query.isEmpty else { return section.rows }
        return section.rows.filter { row in
            guard let text = row.cells[column]?.text else { return false }
            return text.range(of: query, options: .caseInsensitive) != nil
        }
    }

    private static func listKey(for section: ListSection) -> String {
        section.id ?? section.title ?? ""
    }

    // MARK: - Expanding groups

    /// Whether the group item at `path` is open to its children.
    public func isExpanded(at path: GroupItemPath) -> Bool {
        expandedPaths.contains(path)
    }

    /// Opens the group item at `path` if it is closed, and closes it if it
    /// is open, in place. Children may themselves open the same way,
    /// nested, each at its own path — opening one item never opens another
    /// item that only shares its id.
    public func toggleExpanded(at path: GroupItemPath) {
        if expandedPaths.contains(path) {
            expandedPaths.remove(path)
        } else {
            expandedPaths.insert(path)
        }
    }

    // MARK: - Actions

    /// The Actions on one group item that the Popup can actually perform,
    /// in the order the Bar sent them: a link only when it has an address
    /// to open, and a button or reply only when the Bar passed a handler
    /// in. An Action the Popup cannot perform is not offered, rather than
    /// drawn as a button that does nothing.
    public func availableActions(on item: GroupItem) -> [SnapshotAction] {
        (item.actions ?? []).filter { action in
            switch action.kind {
            case .link:
                return action.url != nil
            case .button, .reply:
                return actionHandler != nil
            }
        }
    }

    /// Presses one Action on the group item at `path`, as the Popup's
    /// button does: a button calls the Bar's handler at once, a reply asks
    /// for one line of text first (see `pendingReply`, `setReplyText(_:)`
    /// and `submitReply()`), and a link opens its address without reaching
    /// the handler. The handler's failure sentence, if it returns one,
    /// becomes `actionErrorMessage`. An Action the Popup was not offered
    /// (`availableActions(on:)`) publishes why instead of doing nothing.
    public func activate(_ action: SnapshotAction, on item: GroupItem, at path: GroupItemPath) {
        switch action.kind {
        case .button:
            perform(BarActionRequest(itemId: item.id, actionId: action.id))
        case .reply:
            guard actionHandler != nil else {
                actionErrorMessage = Self.missingHandlerMessage
                return
            }
            pendingReply = BarPendingReply(
                itemId: item.id, path: path, actionId: action.id, prompt: action.prompt
            )
            replyText = ""
        case .link:
            guard let url = action.url else {
                actionErrorMessage = "This link has no address to open."
                return
            }
            openURL(url)
        }
    }

    /// Types into the pending reply, as the person types.
    public func setReplyText(_ text: String) {
        replyText = text
    }

    /// Sends the pending reply: calls the Bar's handler with the item id,
    /// the action id and the typed line. On success the reply field closes;
    /// on failure its sentence shows and the typed line stays, so the person
    /// can send it again.
    public func submitReply() {
        guard let pendingReply else { return }
        let request = BarActionRequest(
            itemId: pendingReply.itemId, actionId: pendingReply.actionId,
            text: replyText
        )
        perform(request)
        if actionErrorMessage == nil {
            self.pendingReply = nil
            replyText = ""
        }
    }

    /// Closes the pending reply without calling the handler.
    public func cancelReply() {
        pendingReply = nil
        replyText = ""
    }

    /// Dismisses the sentence a failed Action showed.
    public func dismissActionError() {
        actionErrorMessage = nil
    }

    private func perform(_ request: BarActionRequest) {
        actionErrorMessage = nil
        guard let actionHandler else {
            actionErrorMessage = Self.missingHandlerMessage
            return
        }
        actionErrorMessage = actionHandler(request)
    }

    // MARK: - Keeping interaction state pointed at the current Snapshot

    private func pruneInteractionState(to snapshot: Snapshot) {
        var currentListKeys: Set<String> = []
        for section in snapshot.sections {
            if case .list(let list) = section {
                currentListKeys.insert(Self.listKey(for: list))
            }
        }
        let groupPaths = Self.collectPaths(in: snapshot)
        searchTextByList = searchTextByList.filter { currentListKeys.contains($0.key) }
        expandedPaths.formIntersection(groupPaths)
        if let pendingReply, !groupPaths.contains(pendingReply.path) {
            self.pendingReply = nil
            replyText = ""
        }
    }

    /// Every group item path in a Snapshot, nested children included.
    /// Internal, not public: it serves pruning the model's own interaction
    /// state to the current Snapshot, and tests in this package that must
    /// open every group item. Callers hand in the Snapshot and read back
    /// the paths; walking Sections and items is the model's own work,
    /// done by the private `collectPaths(of:...)` below.
    static func collectPaths(in snapshot: Snapshot) -> Set<GroupItemPath> {
        var paths: Set<GroupItemPath> = []
        for (sectionIndex, section) in snapshot.sections.enumerated() {
            guard case .groups(let groups) = section else { continue }
            let sectionKey = GroupItemPath.sectionKey(for: section, at: sectionIndex)
            for item in groups.items {
                collectPaths(
                    of: item, inSection: sectionKey, ancestors: [], into: &paths
                )
            }
        }
        return paths
    }

    private static func collectPaths(
        of item: GroupItem, inSection sectionKey: GroupItemPath.SectionKey,
        ancestors: [String], into paths: inout Set<GroupItemPath>
    ) {
        let path = GroupItemPath(
            sectionKey: sectionKey, itemIds: ancestors + [item.id]
        )
        paths.insert(path)
        for child in item.children ?? [] {
            collectPaths(
                of: child, inSection: sectionKey,
                ancestors: path.itemIds, into: &paths
            )
        }
    }
}
