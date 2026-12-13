import Foundation

/// The one wording of a Ticking time, shared by both renderers so a countdown
/// or a working time reads the same in the Popup and on the status page.
/// The wording cases beside the Example snapshots (`Examples/
/// ticking-time.json`) are the contract both renderers test against:
/// under a minute "42s", under an hour "4m", then "1h4m", then days as
/// "2d3h"; a countdown reads "in 3h12m". Each renderer rebuilds the text
/// from the clock every 15 seconds.
public enum TickingTime {
    /// The wording for a duration in seconds. `countingDown` prefixes the
    /// duration with "in ", for a time counted to (`until`); otherwise the
    /// duration is counted up from (`since`) with no prefix. A negative
    /// duration — a clock reading taken just past the instant — is worded
    /// as zero, so a renderer never shows a negative time.
    private static let secondsPerMinute = 60
    private static let secondsPerHour = 60 * secondsPerMinute
    private static let secondsPerDay = 24 * secondsPerHour

    public static func text(seconds: Int, countingDown: Bool = false) -> String {
        let seconds = max(0, seconds)
        let wording: String
        switch seconds {
        case Self.secondsPerMinute..<Self.secondsPerHour:
            wording = "\(seconds / Self.secondsPerMinute)m"
        case Self.secondsPerHour..<Self.secondsPerDay:
            wording = "\(seconds / Self.secondsPerHour)h\((seconds % Self.secondsPerHour) / Self.secondsPerMinute)m"
        case Self.secondsPerDay...:
            wording = "\(seconds / Self.secondsPerDay)d\((seconds % Self.secondsPerDay) / Self.secondsPerHour)h"
        default:
            wording = "\(seconds)s"
        }
        return countingDown ? "in \(wording)" : wording
    }
}
