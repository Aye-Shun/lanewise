import SwiftUI

// Objective timers and ARAM augments. Filled in by the HUD track; until then these render nothing
// and the overlay manager never shows them.

struct ObjectiveTimersPanel: View {
    var body: some View {
        EmptyView()
    }
}

struct AugmentsPanel: View {
    var body: some View {
        EmptyView()
    }
}

/// The Game Plan screen's objectives and augments sections.
struct GamePlanHUDSections: View {
    var body: some View {
        EmptyView()
    }
}

enum ObjectiveDiagnostics {
    /// The `objective-test` snapshot scene.
    @MainActor
    static func run() async {
        print("objective-test: not implemented yet")
    }
}
