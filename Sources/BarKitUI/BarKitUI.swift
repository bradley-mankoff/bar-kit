import SwiftUI
import BarSnapshot

/// The SwiftUI renderer for a Bar Snapshot. Later Beads fill this target in;
/// it is here from the start so the package builds with only the Command Line
/// Tools, which means ObservableObject-era SwiftUI and no SwiftUI macros.
public enum BarKitUI {}
