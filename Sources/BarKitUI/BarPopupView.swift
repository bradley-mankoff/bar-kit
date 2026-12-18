import SwiftUI
import BarSnapshot

/// The Popup view: everything the current Snapshot shows, 380 points wide
/// with a scrolling body, then "Updated <time>" from `generatedAt`, then the
/// Footer buttons the Bar passes in (its own Refresh and Quit, which are not
/// part of the Snapshot).
///
/// Figures, meters (fraction bar in the value's Color, its text, its reset
/// Ticking time and its note), links and notices are drawn here; a missing
/// figure shows its plain text ("Unavailable") rather than vanishing.
/// A `list` draws its columns aligned as the Bar sent them and its rows in
/// the Bar's order, lazily, with a Search field when it is searchable and
/// its note under it. A `groups` item with children opens and closes in
/// place, nested, showing its working and waiting Ticking times and
/// its Actions: a button calls the Bar's handler through the model, a
/// reply first asks for one line under the item, and a link opens its
/// address. An Action whose handler is still running draws its button
/// as working — a spinner and an ellipsis after its label — and cannot
/// be pressed again until the handler finishes; a reply's Send while
/// the reply is sending does the same. Every other Action stays
/// pressable. A failed Action's one plain sentence shows under the
/// scrolling body, above the footer, so it is seen wherever the person
/// has scrolled to. The interaction state behind all of this — search text, open
/// items, the pending reply — lives on the model (see `BarSnapshotModel`),
/// so this view only draws it and calls across the same seam.
///
/// Ticking times are rebuilt from their instants on a timeline redrawn
/// every 15 seconds, in the one shared wording (see `SnapshotValue.displayedText(at:)`).
/// Appearing publishes Popup-open to the model and disappearing publishes
/// Popup-closed, so the Bar's refresh schedule knows when someone is
/// Looking. A Bar shows it as its MenuBarExtra's contents:
///
///     BarPopupView(model: model) { Button("Refresh") { … }; Button("Quit") { … } }
public struct BarPopupView<Footer: View>: View {
    // Computed rather than stored: a generic type cannot hold stored
    // static properties.
    /// How wide the Popup is, in points.
    public static var width: CGFloat { 380 }

    /// How far, in points, the children of an opened group item are
    /// indented from their parent; each nested level adds it again, so
    /// a child's time still sits at the Popup's right edge.
    static var nestedIndent: CGFloat { 34 }

    /// How often Ticking times are redrawn, in seconds.
    public static var tickingRedrawInterval: TimeInterval { 15 }

    /// How tall the Popup's scrolling body may grow, in points.
    private static var maximumHeight: CGFloat { 640 }

    @ObservedObject private var model: BarSnapshotModel
    private let footer: () -> Footer

    public init(
        model: BarSnapshotModel,
        @ViewBuilder footer: @escaping () -> Footer
    ) {
        self.model = model
        self.footer = footer
    }

    public var body: some View {
        TimelineView(
            .periodic(from: Date(), by: Self.tickingRedrawInterval)
        ) { timeline in
            popup(at: timeline.date)
        }
        // The Popup's own appearing is how the Bar learns someone is Looking.
        .onAppear { model.setPopupOpen(true) }
        .onDisappear { model.setPopupOpen(false) }
    }

    // MARK: - The whole Popup

    private func popup(at now: Date) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let snapshot = model.snapshot {
                        ForEach(
                            Array(snapshot.sections.enumerated()), id: \.offset
                        ) { sectionIndex, section in
                            sectionView(section, sectionIndex: sectionIndex, at: now)
                        }
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(width: Self.width)
            .frame(maxHeight: Self.maximumHeight)
            .fixedSize(horizontal: false, vertical: true)
            // Outside the scrolling body, so a failed Action's sentence is
            // seen wherever the person has scrolled to, until dismissed.
            if let message = model.actionErrorMessage {
                HStack(alignment: .top, spacing: 6) {
                    Text(message)
                        .font(.callout)
                        .foregroundColor(SnapshotColor.red.color)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button(action: { model.dismissActionError() }) {
                        Image(systemName: "xmark")
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Dismiss")
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .frame(width: Self.width)
            }
            Divider()
            footerRow()
        }
    }

    /// "Updated <time>" from `generatedAt`, then the Bar's Footer buttons.
    private func footerRow() -> some View {
        HStack(alignment: .firstTextBaseline) {
            if let snapshot = model.snapshot {
                Text("Updated \(snapshot.generatedAt.formatted(date: .omitted, time: .standard))")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            Spacer()
            footer()
        }
        .padding(8)
    }

    // MARK: - Sections

    @ViewBuilder
    private func sectionView(_ section: SnapshotSection, sectionIndex: Int, at now: Date) -> some View {
        switch section {
        case .figures(let figures):
            VStack(alignment: .leading, spacing: 4) {
                sectionHeader(section)
                ForEach(figures.items) { item in
                    HStack(alignment: .firstTextBaseline) {
                        Text(item.name)
                            .font(.callout)
                        Spacer(minLength: 8)
                        // A missing figure carries its plain text ("Unavailable").
                        Text(item.value.displayedText(at: now))
                            .font(.callout)
                            .monospacedDigit()
                            .foregroundColor(item.value.valueColor)
                    }
                }
            }
        case .meters(let meters):
            VStack(alignment: .leading, spacing: 8) {
                sectionHeader(section)
                ForEach(meters.items) { item in
                    meterRow(item, at: now)
                }
            }
        case .links(let links):
            VStack(alignment: .leading, spacing: 4) {
                sectionHeader(section)
                ForEach(links.items) { item in
                    Link(destination: item.url) {
                        HStack(alignment: .firstTextBaseline) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(item.title)
                                if let subtitle = item.subtitle {
                                    Text(subtitle)
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                }
                            }
                            Spacer(minLength: 8)
                            Image(systemName: "arrow.up.forward.square")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }
                }
            }
        case .notice(let notice):
            VStack(alignment: .leading, spacing: 4) {
                sectionHeader(section)
                // Red for a failure: the notice's own Color, as mapped once.
                Text(notice.text)
                    .font(.callout)
                    .foregroundColor(notice.color?.color ?? .primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        case .list(let list):
            listSectionView(list, section: section, at: now)
        case .groups(let groups):
            VStack(alignment: .leading, spacing: 8) {
                sectionHeader(section)
                ForEach(groups.items) { item in
                    groupItemView(
                        item,
                        path: GroupItemPath(
                            sectionKey: GroupItemPath.sectionKey(for: section, at: sectionIndex),
                            itemIds: [item.id]
                        ),
                        at: now
                    )
                }
            }
        }
    }

    // MARK: - Lists

    /// One `list` Section: a Search field when searchable, the column
    /// headings aligned as the Bar named them, then the rows the model
    /// keeps — in the Bar's order, filtered on the search column as the
    /// person types — drawn lazily so a list of about 1,000 rows stays
    /// responsive, and the list's note under it. A cell with no value
    /// shows its plain text ("Unavailable").
    private func listSectionView(_ list: ListSection, section: SnapshotSection, at now: Date) -> some View {
        // Read once per drawing: filtering a list of about 1,000 rows two
        // or three times for the rows, the Search text and the empty check
        // would redo the same work for one frame.
        let rows = model.visibleRows(in: list)
        let searchText = model.searchText(for: list)
        // One alignment per column for this drawing, shared by the headings
        // and every row's cells, rather than re-reading each column's word
        // for every cell.
        let columnAlignments = list.columns.map { ColumnAlignment(align: $0.align) }
        return VStack(alignment: .leading, spacing: 4) {
            sectionHeader(section)
            // A searchable list with no search column has nothing to filter
            // on, so it draws no Search field that could never filter.
            if list.searchableWithSearchColumn {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .foregroundColor(.secondary)
                    TextField(
                        "Search",
                        text: Binding(
                            get: { model.searchText(for: list) },
                            set: { model.setSearchText($0, for: list) }
                        )
                    )
                    .textFieldStyle(.roundedBorder)
                }
            }
            HStack(spacing: 12) {
                ForEach(Array(list.columns.enumerated()), id: \.element.id) { columnIndex, column in
                    Text(column.title)
                        .font(.caption)
                        .fontWeight(.semibold)
                        .foregroundColor(.secondary)
                        .frame(maxWidth: .infinity, alignment: columnAlignments[columnIndex].alignment)
                }
            }
            LazyVStack(alignment: .leading, spacing: 2) {
                ForEach(rows) { row in
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        ForEach(Array(list.columns.enumerated()), id: \.element.id) { columnIndex, column in
                            Text(row.cells[column.id]?.displayedText(at: now) ?? "Unavailable")
                                .font(.callout)
                                .monospacedDigit()
                                .multilineTextAlignment(columnAlignments[columnIndex].textAlignment)
                                .frame(maxWidth: .infinity, alignment: columnAlignments[columnIndex].alignment)
                        }
                    }
                }
                if list.searchableWithSearchColumn, !searchText.isEmpty,
                   rows.isEmpty {
                    Text("No matches")
                        .font(.callout)
                        .foregroundColor(.secondary)
                }
            }
            if let note = list.note {
                Text(note)
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        }
    }

    // MARK: - Groups and their Actions

    /// One group item, and recursively its children when it is open: its
    /// title — greyed, with its strikethrough line in the primary color,
    /// when the item is `struck` — with its detail on the same line after
    /// the title, its subtitle on its own line under the title, the
    /// working Ticking time against its waiting time, and its Actions —
    /// and, for the item a reply is pending on, the one-line field the
    /// reply asks for. The item's tags are not drawn: they exist so the
    /// status page can group Runs, and the person in the Popup never needs
    /// the raw `bead: … · pane: …` line. A child whose own children are
    /// open shows them nested under it, indented under their parent.
    // AnyView rather than some View: this row recurses into its children,
    // and Swift cannot infer an opaque type that names itself.
    private func groupItemView(_ item: GroupItem, path: GroupItemPath, at now: Date) -> AnyView {
        let children = item.children ?? []
        // Only Actions the Popup can perform are drawn: a link with no
        // address, or a button or reply with no handler, would be a button
        // that does nothing.
        let actions = model.availableActions(on: item)
        let expanded = model.isExpanded(at: path)
        return AnyView(VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if !children.isEmpty {
                    Button(action: { model.toggleExpanded(at: path) }) {
                        Image(systemName: expanded ? "chevron.down" : "chevron.right")
                            .font(.caption)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(expanded ? "Close \(item.title)" : "Open \(item.title)")
                }
                VStack(alignment: .leading, spacing: 1) {
                    // A struck item's title alone is struck through and greyed:
                    // its text stays in the secondary color, while the
                    // strikethrough line itself is drawn in the primary
                    // color so the line stands out against the greyed title.
                    // Its detail, subtitle, times, Actions and children are
                    // drawn exactly as for any other item, and the mark does
                    // not reach its children. The title keeps its full width
                    // before the detail gets any: when the row runs short of
                    // room the detail is cut, never the title for its sake.
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(item.title)
                            .font(.callout)
                            .strikethrough(item.struck, color: .primary)
                            .foregroundColor(item.struck ? .secondary : .primary)
                            .layoutPriority(1)
                        if let detail = item.detail {
                            Text(detail)
                                .font(.caption)
                                .foregroundColor(.secondary)
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                    }
                    if let subtitle = item.subtitle {
                        Text(subtitle).font(.caption).foregroundColor(.secondary)
                    }
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 1) {
                    if let value = item.value {
                        Text(value.displayedText(at: now))
                            .font(.callout)
                            .monospacedDigit()
                            .foregroundColor(value.valueColor)
                    }
                    if let waiting = item.waiting {
                        Text("waiting \(waiting.displayedText(at: now))")
                            .font(.caption)
                            .monospacedDigit()
                            .foregroundColor(waiting.color?.color ?? SnapshotColor.orange.color)
                    }
                }
            }
            if !actions.isEmpty {
                // Actions wrap onto a second row rather than truncating:
                // a Run waiting on the person carries five of them.
                FlowLayout(spacing: 6) {
                    ForEach(actions) { action in
                        actionButton(action, on: item, at: path)
                    }
                }
            }
            if let pending = model.pendingReply, pending.path == path {
                HStack(spacing: 6) {
                    TextField(
                        pending.prompt ?? "Reply",
                        text: Binding(
                            get: { model.replyText },
                            set: { model.setReplyText($0) }
                        )
                    )
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { model.submitReply() }
                    replySendButton(for: pending)
                    Button("Cancel", action: { model.cancelReply() })
                        .buttonStyle(.borderless)
                        .controlSize(.small)
                }
            }
            if expanded {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(children) { child in
                        groupItemView(child, path: path.appending(child.id), at: now)
                    }
                }
                .padding(.leading, Self.nestedIndent)
            }
        })
    }

    /// One Action's button: its label as the Bar sent it, or — while
    /// its handler is still running — that label with an ellipsis after
    /// it and a spinner beside it, disabled so it cannot be pressed
    /// again. The mark comes from the model (`isActionRunning(_:at:)`),
    /// keyed by this item's path and the Action's id, so another item's
    /// namesake button keeps its normal drawing.
    private func actionButton(
        _ action: SnapshotAction, on item: GroupItem, at path: GroupItemPath
    ) -> some View {
        let isRunning = model.isActionRunning(action.id, at: path)
        let label = isRunning ? "\(action.label)…" : action.label
        return workingButton(isWorking: isRunning, action: {
            model.activate(action, on: item, at: path)
        }) {
            if let symbol = action.symbol {
                Label(label, systemImage: symbol)
            } else {
                Text(label)
            }
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    /// A pending reply's Send button: "Send", or — while the reply is
    /// sending — "Sending…" with a spinner beside it, disabled so the
    /// reply cannot be sent twice. The field and its typed line stay as
    /// they are either way (see `BarSnapshotModel.submitReply()`).
    private func replySendButton(for pending: BarPendingReply) -> some View {
        let isSending = model.isActionRunning(pending.actionId, at: pending.path)
        return workingButton(isWorking: isSending, action: { model.submitReply() }) {
            Text(isSending ? "Sending…" : "Send")
        }
    }

    /// A bordered small button drawn as working while its work runs: a
    /// spinner beside `content`, and disabled so it cannot be pressed
    /// again. The one place that drawing is made, so an Action's button
    /// and a reply's Send cannot drift apart on what "working" looks
    /// like or whether it can be pressed.
    private func workingButton<Content: View>(
        isWorking: Bool, action: @escaping () -> Void,
        @ViewBuilder content: () -> Content
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if isWorking {
                    ProgressView()
                        .controlSize(.small)
                }
                content()
            }
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .disabled(isWorking)
    }

    @ViewBuilder
    private func sectionHeader(_ section: SnapshotSection) -> some View {
        if section.title != nil || section.subtitle != nil {
            VStack(alignment: .leading, spacing: 1) {
                if let title = section.title {
                    Text(title).font(.headline)
                }
                if let subtitle = section.subtitle {
                    Text(subtitle).font(.caption).foregroundColor(.secondary)
                }
            }
        }
    }

    // MARK: - Meters

    private func meterRow(_ item: MeterItem, at now: Date) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline) {
                Text(item.name).font(.callout)
                Spacer(minLength: 8)
                Text(item.value.displayedText(at: now))
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundColor(item.value.valueColor)
            }
            // A missing fraction (nil) has no bar to draw, which is not the
            // same as a zero bar; the value's text above carries the word.
            if let fraction = item.fraction {
                let clampedFraction = min(max(fraction, 0), 1)
                GeometryReader { geometry in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.primary.opacity(0.12))
                        Capsule()
                            .fill(item.value.color?.color ?? .accentColor)
                            .frame(
                                width: max(
                                    geometry.size.width * CGFloat(clampedFraction),
                                    4
                                )
                            )
                    }
                }
                .frame(height: 6)
            }
            HStack(spacing: 6) {
                if let reset = item.resetText(at: now) {
                    Text(reset)
                }
                if let note = item.note {
                    Text(note)
                }
            }
            .font(.caption2)
            .foregroundColor(.secondary)
        }
    }
}

/// How a list column's headings and cells line up, from the one word the
/// Bar sent (`align`): the frame alignment and the text alignment are two
/// views of the same choice, so the word is switched on once, here,
/// instead of once per view style.
private struct ColumnAlignment {
    var alignment: Alignment
    var textAlignment: TextAlignment

    init(align: String?) {
        switch align {
        case "right":
            alignment = .trailing
            textAlignment = .trailing
        case "center":
            alignment = .center
            textAlignment = .center
        default:
            alignment = .leading
            textAlignment = .leading
        }
    }
}

/// A layout that places its subviews left to right, starting a new row
/// when the next one does not fit, at each subview's own size. Used for a
/// group item's Actions, whose labels the Bar writes and a single row in a
/// 380-point Popup cannot always hold.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) -> CGSize {
        let maximumWidth = proposal.width ?? .infinity
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        let rows = rowIndexes(of: sizes, fitting: maximumWidth)
        let totalHeight = rows.reduce(CGFloat(0)) { total, row in
            total + (row.map { sizes[$0].height }.max() ?? 0) + spacing
        }
        // The widest row, not the last: a wrapping container takes this
        // width, so reporting the last (often shortest) row would make
        // it re-wrap the buttons narrower than they need.
        var widestRowWidth: CGFloat = 0
        for row in rows {
            var rowWidth = spacing * CGFloat(max(row.count - 1, 0))
            for index in row { rowWidth += sizes[index].width }
            widestRowWidth = max(widestRowWidth, rowWidth)
        }
        return CGSize(
            width: min(maximumWidth, widestRowWidth),
            height: rows.isEmpty ? 0 : totalHeight - spacing
        )
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        let rows = rowIndexes(of: sizes, fitting: bounds.width)
        var y = bounds.minY
        for row in rows {
            var x = bounds.minX
            for index in row {
                subviews[index].place(
                    at: CGPoint(x: x, y: y), anchor: .topLeading,
                    proposal: ProposedViewSize(sizes[index])
                )
                x += sizes[index].width + spacing
            }
            y += (row.map { sizes[$0].height }.max() ?? 0) + spacing
        }
    }

    /// Which subviews share a row, in order: a subview starts a new row
    /// when it would pass `maximumWidth` beside the ones already in the
    /// row. Both Layout passes break rows the same way, through this one
    /// place, so the size promised and the places taken cannot disagree.
    private func rowIndexes(of sizes: [CGSize], fitting maximumWidth: CGFloat) -> [[Int]] {
        var rows: [[Int]] = []
        var currentRow: [Int] = []
        var currentWidth: CGFloat = 0
        for index in sizes.indices {
            if currentWidth > 0, currentWidth + spacing + sizes[index].width > maximumWidth {
                rows.append(currentRow)
                currentRow = []
                currentWidth = 0
            }
            currentRow.append(index)
            currentWidth += (currentWidth > 0 ? spacing : 0) + sizes[index].width
        }
        if !currentRow.isEmpty { rows.append(currentRow) }
        return rows
    }
}

public extension BarPopupView where Footer == EmptyView {
    /// A Popup with no Footer buttons: just "Updated <time>" under the
    /// Sections. A Bar with Refresh and Quit uses the other initializer.
    init(model: BarSnapshotModel) {
        self.init(model: model) { EmptyView() }
    }
}
