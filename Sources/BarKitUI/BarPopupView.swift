import SwiftUI
import BarSnapshot

/// The Popup view: everything the current Snapshot shows, 380 points wide
/// with a scrolling body, then "Updated <time>" from `generatedAt`, then the
/// Footer buttons the Bar passes in (its own Refresh and Quit, which are not
/// part of the Snapshot).
///
/// Figures, meters (fraction bar in the value's Color, its text, its reset
/// Ticking time and its note), links and notices are drawn here; a missing
/// figure shows its plain text ("Unavailable") rather than vanishing. The
/// `list` and `groups` kinds and the Actions on group items come in a later
/// Bead (bar-kit-ssb.1.5); until then this view skips them, as it skips any
/// Section kind it does not know, without failing.
///
/// Ticking times are rebuilt from their instants on a timeline redrawn
/// every 15 seconds, in the one shared wording (see `TickingText`).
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
                        ) { _, section in
                            sectionView(section, at: now)
                        }
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(width: Self.width)
            .frame(maxHeight: Self.maximumHeight)
            .fixedSize(horizontal: false, vertical: true)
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
    private func sectionView(_ section: SnapshotSection, at now: Date) -> some View {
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
                            .foregroundColor(valueColor(item.value))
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
        case .list, .groups:
            // Searchable lists and expanding groups, with their Actions, are
            // drawn by the next Bead (bar-kit-ssb.1.5). Until then they are
            // skipped here, as any unknown kind is, without failing.
            EmptyView()
        }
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
                    .foregroundColor(valueColor(item.value))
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

    /// A value's own Color when it carries one; a missing value (no number)
    /// in the secondary color, so "Unavailable" reads as no reading rather
    /// than as a figure; otherwise the primary color.
    private func valueColor(_ value: SnapshotValue) -> Color {
        if let color = value.color { return color.color }
        return value.value == nil ? .secondary : .primary
    }
}

public extension BarPopupView where Footer == EmptyView {
    /// A Popup with no Footer buttons: just "Updated <time>" under the
    /// Sections. A Bar with Refresh and Quit uses the other initializer.
    init(model: BarSnapshotModel) {
        self.init(model: model) { EmptyView() }
    }
}
