import SwiftUI

/// Late items that answer what the enemy team stacks (healing, shields, tanks, one damage type), on Draft
/// and Game Plan. Filled in by the lanes and draft track.
struct SituationalItemsSection: View {
    enum Context {
        case draft, gamePlan
    }

    let context: Context

    var body: some View {
        EmptyView()
    }
}
