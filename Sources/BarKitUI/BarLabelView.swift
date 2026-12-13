import SwiftUI

/// The Label view: the Label model's image, for a Bar's MenuBarExtra label
/// closure. Drawing it here rather than in each Bar is what keeps a colored
/// Label colored — MenuBarExtra drops a Text label's color, so the text
/// arrives already drawn into a non-template image (see `BarLabelModel`),
/// and an uncolored Label arrives as a template image following the menu bar.
///
/// This view observes only the Label model the Snapshot model owns, never
/// the whole Snapshot model, so a fresh Snapshot with the same Label text
/// and color — and every Popup open and close — does not re-run its body or
/// redraw the menu bar. Until the Bar hands in its first Snapshot the view
/// draws nothing (an `EmptyView`), so the menu bar item is blank until then;
/// a Bar that wants a Label from its first moment passes its first Snapshot
/// to the model when it creates it (see `BarSnapshotModel.init(snapshot:)`).
public struct BarLabelView: View {
    @ObservedObject private var labelModel: BarLabelModel

    public init(model: BarSnapshotModel) {
        self.labelModel = model.labelModel
    }

    public var body: some View {
        Group {
            if let labelImage = labelModel.labelImage {
                Image(nsImage: labelImage)
            } else {
                EmptyView()
            }
        }
    }
}
