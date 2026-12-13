import Foundation
import BarSnapshot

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

    /// Creates the model, optionally with the Snapshot from the Bar's first
    /// reading, taken before its MenuBarExtra is shown. Until a first
    /// Snapshot is handed in, the Label view draws nothing and the menu bar
    /// item is blank, so a Bar that wants a Label from its first moment
    /// passes its first Snapshot here (or calls `setSnapshot(_:)` before
    /// showing the menu bar).
    public init(snapshot: Snapshot? = nil) {
        self.snapshot = snapshot
        labelModel = BarLabelModel(label: snapshot?.label)
    }

    /// Hands the model the Snapshot from a fresh reading. Publishes the new
    /// Snapshot on this model, and on the Label model only if its text or
    /// color changed from the one already drawn.
    public func setSnapshot(_ snapshot: Snapshot) {
        self.snapshot = snapshot
        labelModel.update(label: snapshot.label)
    }

    /// Publishes whether the Popup is open, for the Bar's refresh schedule.
    /// Reporting the reading it already holds publishes nothing, so a Bar
    /// watching `isPopupOpen` is told about an opening or a closing, not
    /// about the same state handed in again.
    public func setPopupOpen(_ isOpen: Bool) {
        guard isPopupOpen != isOpen else { return }
        isPopupOpen = isOpen
    }
}
