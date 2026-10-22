import Foundation

/// Team damage profile and crowd-control context, plus a defensive item shortlist.
struct TeamComposition {
    var physical = 0.0
    var magic = 0.0
    var hardCCChampions: [Int] = []
    var healers: [Int] = []
    /// Champions that stand in front of the team (see `isFrontline`).
    var frontline: [Int] = []
    var count = 0

    var adShare: Double { count > 0 ? physical / Double(count) : 0 }
    var apShare: Double { count > 0 ? magic / Double(count) : 0 }

    var ccLevel: String {
        switch hardCCChampions.count {
        case 0...1: "Low"
        case 2...3: "Medium"
        default: "High"
        }
    }

    /// Damage type comes from OP.GG when loaded, otherwise from Data Dragon's class tags.
    @MainActor
    init(champions: [Int], damageTypes: [Int: DamageType]) {
        for key in champions {
            count += 1
            switch damageTypes[key] ?? Self.estimatedType(key) {
            case .ad: physical += 1
            case .ap: magic += 1
            case .hybrid:
                physical += 0.5
                magic += 0.5
            }
            if let id = DataDragon.shared.champion(key)?.id {
                if Self.hardCC.contains(id) { hardCCChampions.append(key) }
                if Self.healing.contains(id) { healers.append(key) }
            }
            if Self.isFrontline(key) { frontline.append(key) }
        }
    }

    @MainActor
    private static func estimatedType(_ key: Int) -> DamageType {
        let tags = DataDragon.shared.champion(key)?.tags ?? []
        if tags.first == "Mage" || (tags.contains("Mage") && !tags.contains("Marksman")) { return .ap }
        if tags.first == "Tank" || tags.first == "Support" { return .hybrid }
        return .ad
    }

    /// A Tank, or a Fighter (their first class tag in Data Dragon) that isn't also an Assassin or a Marksman: the
    /// champions that take the front of a fight, not the skirmishers (Yasuo, Viego) who dive in and out.
    @MainActor
    static func isFrontline(_ key: Int) -> Bool {
        let tags = DataDragon.shared.champion(key)?.tags ?? []
        return tags.first == "Tank" || (tags.first == "Fighter" && !["Assassin", "Marksman"].contains(tags.dropFirst().first))
    }

    /// How a champion would round out this team (the teammates already picked): a damage type it's short on,
    /// a frontline, hard crowd control. Higher is better; the reasons are short phrases, strongest first.
    /// From Data Dragon tags and the lists above only, so it never needs a request per champion.
    @MainActor
    func fit(adding key: Int) -> (Double, [String]) {
        // One teammate says little about a team's shape.
        guard count >= 2 else { return (0, []) }
        var parts: [(weight: Double, reason: String)] = []
        let type = Self.estimatedType(key)
        if type == .ap || type == .hybrid {
            if apShare < 0.34 { parts.append((type == .ap ? 1 : 0.5, "Adds magic damage")) }
            if type == .ap && apShare >= 0.7 { parts.append((-1, "Team is already mostly magic damage")) }
        }
        if type == .ad || type == .hybrid {
            if adShare < 0.34 { parts.append((type == .ad ? 1 : 0.5, "Adds physical damage")) }
            if type == .ad && adShare >= 0.7 { parts.append((-1, "Team is already mostly physical damage")) }
        }
        if Self.isFrontline(key) {
            if frontline.isEmpty { parts.append((1.5, "Adds a frontline")) }
            if frontline.count >= 3 { parts.append((-0.5, "Team already has plenty of frontline")) }
        }
        if let id = DataDragon.shared.champion(key)?.id, Self.hardCC.contains(id), hardCCChampions.count < 2 {
            parts.append((0.5, "Adds hard crowd control"))
        }
        let ordered = parts.sorted { abs($0.weight) > abs($1.weight) }
        return (parts.reduce(0) { $0 + $1.weight }, ordered.map(\.reason))
    }

    /// Champions with reliable hard crowd control (stun, root, knock-up, charm, fear, suppression, pull).
    static let hardCC: Set<String> = [
        "Aatrox", "Ahri", "Alistar", "Amumu", "Anivia", "Annie", "Ashe", "AurelionSol", "Azir", "Bard",
        "Blitzcrank", "Brand", "Braum", "Caitlyn", "Camille", "Cassiopeia", "Chogath", "Diana", "Draven", "Ekko",
        "Elise", "Fiddlesticks", "Fizz", "Galio", "Gnar", "Gragas", "Hecarim", "Heimerdinger", "Hwei", "Irelia",
        "Ivern", "Janna", "JarvanIV", "Jax", "Jayce", "Jhin", "Jinx", "Karma", "Kalista", "Kennen", "KSante",
        "Leblanc", "LeeSin", "Leona", "Lillia", "Lissandra", "Lulu", "Lux", "Malphite", "Malzahar", "Maokai",
        "MonkeyKing", "Morgana", "Nami", "Nautilus", "Neeko", "Nocturne", "Nunu", "Orianna", "Ornn", "Pantheon",
        "Poppy", "Pyke", "Qiyana", "Rakan", "Rammus", "RekSai", "Rell", "Renata", "Renekton", "Riven", "Ryze",
        "Sejuani", "Senna", "Seraphine", "Sett", "Shaco", "Shen", "Singed", "Sion", "Skarner", "Sona", "Soraka",
        "Swain", "Sylas", "Syndra", "TahmKench", "Taliyah", "Taric", "Thresh", "Tristana", "Trundle", "TwistedFate",
        "Udyr", "Urgot", "Varus", "Vayne", "Veigar", "Velkoz", "Vex", "Vi", "Viktor", "Volibear", "Warwick",
        "Xayah", "Xerath", "XinZhao", "Yasuo", "Yone", "Yuumi", "Zac", "Zilean", "Zoe", "Zyra",
    ]

    /// Champions whose healing makes Grievous Wounds worth buying.
    static let healing: Set<String> = [
        "Aatrox", "Briar", "DrMundo", "Fiddlesticks", "Illaoi", "Nami", "Olaf", "Renata", "Sona", "Soraka",
        "Swain", "Sylas", "Vladimir", "Warwick", "Yuumi", "Milio", "Seraphine", "Maokai", "Kayn", "Trundle",
    ]
}
