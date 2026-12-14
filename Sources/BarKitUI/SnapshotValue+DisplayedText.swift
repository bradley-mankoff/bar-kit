import Foundation
import SwiftUI
import BarSnapshot

/// What a Popup shows for one value at one instant. This is the renderer's
/// one exception to "the Bar formats every figure": a Ticking time's text is
/// rebuilt here from the instant the Snapshot carries, in the wording
/// `BarSnapshot.TickingTime` shares with the status page, redrawn every 15
/// seconds by the Popup's timeline (`BarPopupView.tickingRedrawInterval`).
/// A frozen value shows the Bar's own `text` exactly as sent.
public extension SnapshotValue {
    /// The text to show at `now`: the countdown to `until` ("in 3h12m"), the
    /// count up from `since` ("4m"), or the Bar's plain `text` when neither
    /// instant is carried.
    func displayedText(at now: Date) -> String {
        if let until {
            return TickingTime.text(
                seconds: Int(until.timeIntervalSince(now)), countingDown: true
            )
        }
        if let since {
            return TickingTime.text(
                seconds: Int(now.timeIntervalSince(since)), countingDown: false
            )
        }
        return text
    }

    /// This value's own Color when it carries one; a missing value (no number)
    /// in the secondary color, so "Unavailable" reads as no reading rather
    /// than as a figure; otherwise the primary color.
    var valueColor: Color {
        if let color { return color.color }
        return value == nil ? .secondary : .primary
    }
}

public extension MeterItem {
    /// The meter's reset line at `now` — "resets in 3h12m" counted down from
    /// `resetsAt` in the shared wording — or nil when the meter carries no
    /// reset instant. The meter's own percentage stays the Bar's plain text;
    /// only the reset ticks.
    func resetText(at now: Date) -> String? {
        resetsAt.map {
            "resets " + TickingTime.text(
                seconds: Int($0.timeIntervalSince(now)), countingDown: true
            )
        }
    }
}
