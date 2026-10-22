import Foundation

/// What the enemy team stacks (healing, shields, a frontline, mostly one damage type) and the items from a
/// champion's own late builds that answer it. Facts about the enemy team plus a short list of options; it never
/// says what to buy.
struct SituationalThreat: Identifiable {
    enum Kind: Hashable {
        case healing, shields, physical, magic, frontline
    }

    struct Option: Identifiable {
        let item: Int
        /// This item's record in the champion's late builds (the games it was built in).
        let winRate: Double?
        let games: Int?

        var id: Int { item }
    }

    let kind: Kind
    /// "3 healers: anti-heal", "Mostly magic damage: magic resist".
    let title: String
    /// The enemy champions behind it.
    let detail: String
    let options: [Option]

    var id: Kind { kind }
}

@MainActor
enum SituationalItems {
    /// Summoner's Rift items that cut healing (Grievous Wounds): Executioner's Calling, Oblivion Orb, Morellonomicon,
    /// Mortal Reminder, Chempunk Chainsword, Thornmail, Bramble Vest. Data Dragon has no tag for it.
    static let antiHeal: Set<Int> = [3123, 3916, 3165, 3033, 6609, 3075, 3076]
    /// Serpent's Fang, which cuts the shields an enemy gets.
    static let shieldReducers: Set<Int> = [6695]

    /// Champions (Data Dragon ids) whose kits lean on shields for themselves or their allies.
    static let shielders: Set<String> = [
        "Braum", "Diana", "Galio", "Ivern", "Janna", "Karma", "Lulu", "Lux", "Malphite", "Milio", "Mordekaiser",
        "Orianna", "Rakan", "Renata", "Seraphine", "Sett", "Shen", "Sona", "TahmKench", "Taric", "Yone", "Yuumi",
    ]

    /// How many of each need to be on the enemy team to count as a threat.
    static let minHealers = 2, minShielders = 2, minFrontline = 2
    /// Damage mix needs this share of the team's damage and at least three champions to judge by.
    static let mostlyShare = 0.7, minForMix = 3
    /// The champion's own late-game items considered, most played first.
    static let poolSize = 12
    /// An item's win rate is only shown with at least this many games behind it.
    static let minGames = 30
    static let optionsPerThreat = 4

    /// The late-game items this champion's players build: `data.last_items` (the three most built final items) and the
    /// fourth to sixth slots, which is where the situational ones (Banshee's Veil, Zhonya's, Void Staff) show up.
    static func pool(_ meta: ChampionMeta) -> [SituationalThreat.Option] {
        var best: [Int: OPItemSet] = [:]
        for set in meta.lateItems + meta.fourth + meta.fifth + meta.sixth {
            guard let id = set.items.first else { continue }
            if (set.play ?? 0) >= (best[id]?.play ?? -1) { best[id] = set }
        }
        return best.sorted { ($0.value.play ?? 0, $1.key) > ($1.value.play ?? 0, $0.key) }
            .prefix(poolSize)
            .map { SituationalThreat.Option(item: $0.key, winRate: $0.value.winRate, games: $0.value.play) }
    }

    /// The threats among `enemies`, strongest signal first, each with up to four options from the champion's pool.
    /// `damageTypes` are OP.GG's where loaded (Data Dragon's class tags stand in for the rest).
    static func threats(enemies: [Int], meta: ChampionMeta, damageTypes: [Int: DamageType]) -> [SituationalThreat] {
        let team = TeamComposition(champions: enemies, damageTypes: damageTypes)
        let pool = pool(meta)
        var threats: [SituationalThreat] = []

        func options(_ matches: (ItemInfo?, Int) -> Bool) -> [SituationalThreat.Option] {
            Array(pool.filter { matches(DataDragon.shared.item($0.item), $0.item) }.prefix(optionsPerThreat))
        }
        func names(_ champions: [Int]) -> String {
            champions.compactMap { DataDragon.shared.champion($0)?.name }.joined(separator: ", ")
        }

        if team.healers.count >= minHealers {
            threats.append(SituationalThreat(kind: .healing, title: "\(team.healers.count) healers: anti-heal", detail: names(team.healers),
                                             options: options { _, id in antiHeal.contains(id) }))
        }
        let shielding = enemies.filter { key in DataDragon.shared.champion(key).map { shielders.contains($0.id) } ?? false }
        if shielding.count >= minShielders {
            threats.append(SituationalThreat(kind: .shields, title: "\(shielding.count) shield users: shield reduction", detail: names(shielding),
                                             options: options { _, id in shieldReducers.contains(id) }))
        }
        if enemies.count >= minForMix {
            if team.adShare >= mostlyShare {
                threats.append(SituationalThreat(kind: .physical, title: "Mostly physical damage: armor", detail: "\(Format.percent(team.adShare)) of the enemy team's damage",
                                                 options: options { info, _ in info?.tags.contains("Armor") == true }))
            }
            if team.apShare >= mostlyShare {
                threats.append(SituationalThreat(kind: .magic, title: "Mostly magic damage: magic resist", detail: "\(Format.percent(team.apShare)) of the enemy team's damage",
                                                 options: options { info, _ in info?.tags.contains("SpellBlock") == true }))
            }
        }
        if team.frontline.count >= minFrontline {
            // Magic penetration for an AP champion, armor penetration for an AD one, both when it's mixed or unknown.
            let wanted: Set<String> = switch meta.damageType {
            case .ap?: ["MagicPenetration"]
            case .ad?: ["ArmorPenetration"]
            default: ["MagicPenetration", "ArmorPenetration"]
            }
            threats.append(SituationalThreat(kind: .frontline, title: "\(team.frontline.count) frontline champions: penetration", detail: names(team.frontline),
                                             options: options { info, _ in info.map { !wanted.isDisjoint(with: $0.tags) } ?? false }))
        }
        return threats
    }
}
