import SwiftUI

/// Progress: your LP over time, the win-rate calendar and skill radar, duo partners and improvement challenges. Each section loads
/// what it needs when this screen opens, and nothing before. (Named `ProgressScreen`: a type called
/// `ProgressView` would replace SwiftUI's spinner everywhere in this module.)
struct ProgressScreen: View {
    var body: some View {
        DetailPage {
            LPGraphSection()
            CalendarRadarSection()
            DuoStatsSection()
            ChallengesSection()
        }
    }
}
