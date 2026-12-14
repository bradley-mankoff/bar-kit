import AppKit
import SwiftUI
import BarSnapshot

/// The one place a Snapshot Color word becomes a real color in SwiftUI (the
/// status page maps the same words once in CSS). A missing color is the
/// caller's to interpret — a Label with no color is a template, a figure
/// with no color is the primary color — so there is no default here.
public extension SnapshotColor {
    var color: Color { colors.color }

    var nsColor: NSColor { colors.nsColor }

    /// The one mapping of each Color word in this renderer, so the SwiftUI
    /// and AppKit colors for a word cannot drift apart when a word is added.
    private var colors: (color: Color, nsColor: NSColor) {
        switch self {
        case .green: return (.green, .systemGreen)
        case .yellow: return (.yellow, .systemYellow)
        case .orange: return (.orange, .systemOrange)
        case .red: return (.red, .systemRed)
        case .gray: return (.gray, .systemGray)
        }
    }
}
