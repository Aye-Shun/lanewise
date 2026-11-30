import Foundation

/// Features are gated per mode so the app never shows a misleading number
/// (e.g. lane CS targets in ARAM, or gold in Arena where augments distort it).
enum GameMode: String {
    case summonersRift, flex, aram, aramMayhem, urf, nexusBlitz, arena, tft, unsupported

    /// Rotating modes that don't play like normal Summoner's Rift.
    private static let rotatingQueues: Set<Int> = [72, 73, 75, 76, 78, 83, 98, 310, 313, 317, 318, 325, 920, 1020, 1400]

    /// Teamfight Tactics queues (normal, ranked, Hyper Roll, Double Up, the tutorial and the revival and event queues).
    /// It runs through the same client and the same game phases, but it isn't League: nothing in the app applies to it.
    private static let tftQueues: Set<Int> = [1090, 1100, 1110, 1111, 1130, 1150, 1160, 1170, 1180, 1190, 1200, 1210, 1220,
                                              6000, 6100, 6110, 6120]
    /// Convergence, the Teamfight Tactics map.
    private static let tftMap = 22

    init(mapId: Int?, queueId: Int?) {
        if mapId == Self.tftMap || queueId.map(Self.tftQueues.contains) == true {
            self = .tft
            return
        }
        // The queue decides first: Flex, Mayhem, URF and Nexus Blitz share maps with other modes.
        switch queueId {
        case 1700, 1710: self = .arena; return
        case 2400: self = .aramMayhem; return
        case 440: self = .flex; return
        case 1300: self = .nexusBlitz; return
        case 900, 1010, 1900: self = .urf; return
        default: break
        }
        switch mapId {
        case 12: self = .aram
        case 30: self = .arena
        case 11, nil:
            self = queueId.map { Self.rotatingQueues.contains($0) } == true ? .unsupported : .summonersRift
        default: self = .unsupported
        }
    }

    /// Summoner's Rift with assigned roles (the features that assume lanes).
    var isRift: Bool { self == .summonersRift || self == .flex }
    var isAram: Bool { self == .aram || self == .aramMayhem }
    var hasAugments: Bool { self == .aramMayhem }
    /// Champions are assigned at random, so there's no lock-in.
    var isAllRandom: Bool { isAram || self == .urf }

    /// OP.GG `game_mode` argument, or nil when popular data shouldn't be shown.
    var metaMode: String? {
        switch self {
        case .summonersRift: "ranked"
        case .flex: "flex"
        case .aram, .aramMayhem: "aram"
        case .urf: "urf"
        case .nexusBlitz: "nexus_blitz"
        case .arena, .tft, .unsupported: nil
        }
    }

    /// URF and Nexus Blitz have no roles.
    var hasRoles: Bool { self != .urf && self != .nexusBlitz }

    /// OP.GG `position` argument.
    func metaPositionArgument(_ position: MetaPosition) -> String {
        hasRoles ? position.rawValue : "none"
    }

    /// Key for per-mode saved panel positions.
    var layoutKey: String {
        if isAram { return "aram" }
        return self == .arena ? "arena" : "sr"
    }

    var label: String {
        switch self {
        case .summonersRift: "Summoner's Rift"
        case .flex: "Ranked Flex"
        case .aram: "ARAM"
        case .aramMayhem: "ARAM Mayhem"
        case .urf: "URF"
        case .nexusBlitz: "Nexus Blitz"
        case .arena: "Arena"
        case .tft: "Teamfight Tactics"
        case .unsupported: "Rotating mode"
        }
    }

    var showsGold: Bool { self != .arena && self != .tft }
    var showsCooldowns: Bool { isRift }
    var showsBuilds: Bool { metaMode != nil }
}
