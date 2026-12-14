import AppKit
import Foundation
import BarSnapshot

/// The Label model: the one ObservableObject the Label view watches.
///
/// A Bar never builds this itself. `BarSnapshotModel` owns one and hands it
/// each new Snapshot's Label, and `BarLabelView` observes only this model,
/// so SwiftUI re-runs the Label view's body only when this model publishes.
/// That matters because each menu bar redraw costs about 35 to 40
/// milliseconds of CPU per display (memory-bar, measured 2026-12-13), and a
/// Bar hands in a fresh Snapshot every 15 or 60 seconds whether or not its
/// Label changed.
///
/// `labelImage` is published only when the Label's text or color actually
/// changed: handing in a new Snapshot with the same Label keeps the very
/// same image and fires nothing, so the menu bar is left untouched. Until
/// the first Snapshot arrives there is no image at all, and the Label view
/// draws nothing.
public final class BarLabelModel: ObservableObject {
    /// The point size of the Bars' menu bar font, after memory_bar's
    /// `MenuBarAppearance.swift`.
    private static let labelFontSize: CGFloat = 11

    /// The Label drawn as an image: drawn into a non-template image when the
    /// Label has a Color (MenuBarExtra drops a Text label's color, so this
    /// is the only way the color reaches the menu bar), and as a template
    /// otherwise, following the menu bar. Nil until the first Snapshot.
    /// The same instance is kept until the Label text or color changes.
    @Published public private(set) var labelImage: NSImage?

    /// The Label `labelImage` was drawn from, so a new Snapshot with the
    /// same Label does not redraw it.
    private var drawnLabel: SnapshotLabel?

    init(label: SnapshotLabel? = nil) {
        if let label {
            drawnLabel = label
            labelImage = Self.makeLabelImage(label)
        }
    }

    /// Redraws the Label image only if `label`'s text or color changed from
    /// the one already drawn. An unchanged Label assigns nothing, so this
    /// model publishes nothing and the Label view's body does not run again.
    func update(label: SnapshotLabel) {
        guard drawnLabel != label else { return }
        drawnLabel = label
        labelImage = Self.makeLabelImage(label)
    }

    /// Draws the Label text into an image, after memory_bar's
    /// `MenuBarAppearance.swift`: the Bars' menu bar font, in the Label's
    /// color when it has one. A colored image is not a template, so its
    /// color survives MenuBarExtra; an uncolored one is a template, so the
    /// system tints it to match the menu bar.
    private static func makeLabelImage(_ label: SnapshotLabel) -> NSImage {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: Self.labelFontSize, weight: .medium),
            .foregroundColor: label.color?.nsColor ?? NSColor.black,
        ]
        let attributed = NSAttributedString(string: label.text, attributes: attributes)
        let image = NSImage(size: attributed.size(), flipped: false) { _ in
            attributed.draw(at: .zero)
            return true
        }
        image.isTemplate = label.color == nil
        return image
    }
}
