import Foundation

/// Which rank's games the builds, runes and matchups come from.
enum BuildTierPreference: String, CaseIterable, Identifiable {
    case mine, emeraldPlus, all

    var id: String { rawValue }

    var label: String {
        switch self {
        case .mine: "My rank"
        case .emeraldPlus: "Emerald and above"
        case .all: "All ranks"
        }
    }
}

/// How the champ select pick board orders its candidates.
enum PickBoardSort: String, CaseIterable, Identifiable {
    case meta, matchup, teamFit, mine

    var id: String { rawValue }

    var label: String {
        switch self {
        case .meta: "Meta"
        case .matchup: "Matchup"
        case .teamFit: "Team fit"
        case .mine: "Mine"
        }
    }
}
