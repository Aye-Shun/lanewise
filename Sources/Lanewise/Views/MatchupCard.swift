import SwiftUI

/// The lane matchup card (Draft and Game Plan). Filled in by the lanes and draft track.
struct MatchupCardSection: View {
    enum Context {
        case draft, gamePlan
    }

    let context: Context

    var body: some View {
        EmptyView()
    }
}

/// One HUD line with the matchup for the Lanes tile. Filled in by the lanes and draft track.
struct LaneMatchupStrip: View {
    var body: some View {
        EmptyView()
    }
}
