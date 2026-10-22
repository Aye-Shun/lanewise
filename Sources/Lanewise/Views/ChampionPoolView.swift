import SwiftUI

/// Your champions by role, with what's strong this patch. Filled in by the history track.
struct ChampionPoolView: View {
    var body: some View {
        ContentUnavailableView("Champion Pool", systemImage: "chart.pie",
                               description: Text("Your games and mastery by role will appear here."))
    }
}
