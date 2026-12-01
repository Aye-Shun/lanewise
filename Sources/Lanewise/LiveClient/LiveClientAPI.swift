import Foundation

/// Riot's official in-game API, served by the game process on port 2999 while a match
/// is loaded. No authentication or API key is needed.
enum LiveClientAPI {
    static func allGameData() async -> LiveGameData? {
        guard let url = URL(string: "https://127.0.0.1:2999/liveclientdata/allgamedata") else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 3
        guard let (data, response) = try? await URLSession.loopback.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try? JSONDecoder().decode(LiveGameData.self, from: data)
    }
}

/// Every field added after the first release is optional and reads as missing when it has an unexpected
/// type, and events decode one by one, so a payload this app doesn't fully understand degrades a feature
/// instead of blanking the overlay. The fields from the first release decode as they always did.
struct LiveGameData: Decodable {
    var activePlayer: ActivePlayer?
    var allPlayers: [LivePlayer]
    var gameData: Info?
    var events: EventList?

    struct ActivePlayer: Decodable {
        var riotId: String?
        var riotIdGameName: String?
        var summonerName: String?
        var level: Int?
        var currentGold: Double?
        /// Points spent in Q, W, E and R, by key. nil unless the game reports all four.
        var abilityLevels: [String: Int]?
    }

    struct Info: Decodable {
        var gameMode: String?
        var gameTime: Double?
        var mapNumber: Int?
    }

    struct EventList: Decodable {
        var events: [Lossy<LiveEvent>]?

        enum CodingKeys: String, CodingKey { case events = "Events" }
    }
}

extension LiveGameData {
    private enum CodingKeys: String, CodingKey { case activePlayer, allPlayers, gameData, events }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        activePlayer = try c.decodeIfPresent(ActivePlayer.self, forKey: .activePlayer)
        allPlayers = try c.decode([LivePlayer].self, forKey: .allPlayers)
        gameData = try c.decodeIfPresent(Info.self, forKey: .gameData)
        events = try? c.decodeIfPresent(EventList.self, forKey: .events)
    }
}

extension LiveGameData.ActivePlayer {
    private enum CodingKeys: String, CodingKey { case riotId, riotIdGameName, summonerName, level, currentGold, abilities }

    /// One entry of `abilities` ("Q", "W", "E", "R" and "Passive", which has no level).
    private struct Ability: Decodable {
        var abilityLevel: Int?
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        riotId = try c.decodeIfPresent(String.self, forKey: .riotId)
        summonerName = try c.decodeIfPresent(String.self, forKey: .summonerName)
        riotIdGameName = try? c.decodeIfPresent(String.self, forKey: .riotIdGameName)
        level = try? c.decodeIfPresent(Int.self, forKey: .level)
        currentGold = try? c.decodeIfPresent(Double.self, forKey: .currentGold)
        if let abilities = try? c.decodeIfPresent([String: Lossy<Ability>].self, forKey: .abilities) {
            var levels: [String: Int] = [:]
            for key in SkillOrder.keys {
                if let level = abilities[key]?.value?.abilityLevel { levels[key] = level }
            }
            // Three of four would read as an unspent point that isn't there.
            if levels.count == SkillOrder.keys.count { abilityLevels = levels }
        }
    }
}

extension LiveGameData.Info {
    private enum CodingKeys: String, CodingKey { case gameMode, gameTime, mapNumber }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        gameMode = try c.decodeIfPresent(String.self, forKey: .gameMode)
        gameTime = try c.decodeIfPresent(Double.self, forKey: .gameTime)
        mapNumber = try? c.decodeIfPresent(Int.self, forKey: .mapNumber)
    }
}

extension LiveGameData.EventList {
    /// A feed that isn't the expected shape reads as empty instead of failing the whole snapshot.
    init(from decoder: Decoder) throws {
        let container = try? decoder.container(keyedBy: CodingKeys.self)
        events = try? container?.decode([Lossy<LiveEvent>].self, forKey: .events)
    }
}

/// One entry of the game's event feed (kills, objectives, structures).
struct LiveEvent: Decodable, Hashable {
    var id: Int
    var name: String
    var time: Double
    var killer: String?
    var victim: String?
    var assisters: [String]?
    var dragonType: String?
    /// The feed sends "True"/"False".
    var stolen = false
    /// The turret or inhibitor involved, e.g. `Turret_T2_C_05_A` or `Barracks_T1_L1` (T1 is ORDER, T2 is CHAOS).
    var structure: String?
    var acingTeam: String?
    var result: String?
    var recipient: String?

    enum CodingKeys: String, CodingKey {
        case id = "EventID", name = "EventName", time = "EventTime"
        case killer = "KillerName", victim = "VictimName", assisters = "Assisters"
        case dragonType = "DragonType", stolen = "Stolen"
        case turretKilled = "TurretKilled", inhibKilled = "InhibKilled"
        case inhibRespawned = "InhibRespawned", inhibRespawningSoon = "InhibRespawningSoon"
        case acingTeam = "AcingTeam", result = "Result", recipient = "Recipient"
    }

    /// Only the id, name and time are required; anything else that's missing or oddly typed is left out.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        time = try c.decode(Double.self, forKey: .time)
        killer = try? c.decodeIfPresent(String.self, forKey: .killer)
        victim = try? c.decodeIfPresent(String.self, forKey: .victim)
        assisters = try? c.decodeIfPresent([String].self, forKey: .assisters)
        dragonType = try? c.decodeIfPresent(String.self, forKey: .dragonType)
        if let text = try? c.decodeIfPresent(String.self, forKey: .stolen) {
            stolen = text.lowercased() == "true"
        } else if let flag = try? c.decodeIfPresent(Bool.self, forKey: .stolen) {
            stolen = flag
        }
        // Inhibitor respawn events name the structure under their own keys.
        structure = [CodingKeys.turretKilled, .inhibKilled, .inhibRespawned, .inhibRespawningSoon]
            .lazy.compactMap { try? c.decodeIfPresent(String.self, forKey: $0) }.first
        acingTeam = try? c.decodeIfPresent(String.self, forKey: .acingTeam)
        result = try? c.decodeIfPresent(String.self, forKey: .result)
        recipient = try? c.decodeIfPresent(String.self, forKey: .recipient)
    }

    init(id: Int, name: String, time: Double, killer: String? = nil, victim: String? = nil, assisters: [String]? = nil,
         dragonType: String? = nil, stolen: Bool = false, structure: String? = nil, acingTeam: String? = nil,
         result: String? = nil, recipient: String? = nil) {
        self.id = id
        self.name = name
        self.time = time
        self.killer = killer
        self.victim = victim
        self.assisters = assisters
        self.dragonType = dragonType
        self.stolen = stolen
        self.structure = structure
        self.acingTeam = acingTeam
        self.result = result
        self.recipient = recipient
    }
}

struct LivePlayer: Decodable, Identifiable {
    var championName: String
    var rawChampionName: String?
    var riotId: String?
    var riotIdGameName: String?
    var summonerName: String?
    /// "ORDER" (blue side) or "CHAOS" (red side).
    var team: String
    var level: Int?
    var position: String?
    var isDead: Bool?
    var respawnTimer: Double?
    var items: [LiveItem]
    var scores: LiveScores
    var summonerSpells: LiveSummonerSpells?
    /// Public once the game is live (the loading screen shows them to everyone).
    var runes: LiveRunes?

    var id: String { riotId ?? summonerName ?? championName }
    var displayName: String { riotId ?? summonerName ?? championName }
    var isBlueSide: Bool { team == "ORDER" }

    /// True when `name` is this player under any of the formats event names use: the full Riot ID,
    /// the game name alone, or the old summoner name.
    func matches(name: String) -> Bool {
        let wanted = name.lowercased()
        guard !wanted.isEmpty else { return false }
        var known = [riotId, riotIdGameName, summonerName]
        if let riotId, let hash = riotId.lastIndex(of: "#") { known.append(String(riotId[..<hash])) }
        return known.contains { $0?.lowercased() == wanted }
    }
}

struct LiveRunes: Decodable {
    var keystone: LiveRune?
    var primaryRuneTree: LiveRune?
    var secondaryRuneTree: LiveRune?
}

extension LivePlayer {
    private enum CodingKeys: String, CodingKey {
        case championName, rawChampionName, riotId, riotIdGameName, summonerName, team, level, position
        case isDead, respawnTimer, items, scores, summonerSpells, runes
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        championName = try c.decode(String.self, forKey: .championName)
        rawChampionName = try c.decodeIfPresent(String.self, forKey: .rawChampionName)
        riotId = try c.decodeIfPresent(String.self, forKey: .riotId)
        summonerName = try c.decodeIfPresent(String.self, forKey: .summonerName)
        team = try c.decode(String.self, forKey: .team)
        level = try c.decodeIfPresent(Int.self, forKey: .level)
        position = try c.decodeIfPresent(String.self, forKey: .position)
        isDead = try c.decodeIfPresent(Bool.self, forKey: .isDead)
        respawnTimer = try c.decodeIfPresent(Double.self, forKey: .respawnTimer)
        items = try c.decode([LiveItem].self, forKey: .items)
        scores = try c.decode(LiveScores.self, forKey: .scores)
        summonerSpells = try c.decodeIfPresent(LiveSummonerSpells.self, forKey: .summonerSpells)
        riotIdGameName = try? c.decodeIfPresent(String.self, forKey: .riotIdGameName)
        runes = try? c.decodeIfPresent(LiveRunes.self, forKey: .runes)
    }
}

extension LiveRunes {
    private enum CodingKeys: String, CodingKey { case keystone, primaryRuneTree, secondaryRuneTree }

    /// Runes in an unexpected shape decode as empty (or as far as they make sense) instead of failing
    /// the player and with it the whole snapshot.
    init(from decoder: Decoder) throws {
        let container = try? decoder.container(keyedBy: CodingKeys.self)
        keystone = try? container?.decodeIfPresent(LiveRune.self, forKey: .keystone)
        primaryRuneTree = try? container?.decodeIfPresent(LiveRune.self, forKey: .primaryRuneTree)
        secondaryRuneTree = try? container?.decodeIfPresent(LiveRune.self, forKey: .secondaryRuneTree)
    }
}

struct LiveRune: Decodable {
    var id: Int?
    var displayName: String?
    var rawDisplayName: String?
}

struct LiveItem: Decodable, Identifiable {
    var itemID: Int
    var count: Int?
    var price: Int?
    var slot: Int
    var displayName: String?

    var id: Int { slot }
}

struct LiveScores: Decodable {
    var kills: Double?
    var deaths: Double?
    var assists: Double?
    var creepScore: Double?
    var wardScore: Double?
}

struct LiveSummonerSpells: Decodable {
    var summonerSpellOne: LiveSpell?
    var summonerSpellTwo: LiveSpell?

    var both: [LiveSpell?] { [summonerSpellOne, summonerSpellTwo] }
}

struct LiveSpell: Decodable {
    var displayName: String?
    /// e.g. `GeneratedTip_SummonerSpell_SummonerFlash_DisplayName`
    var rawDisplayName: String?

    /// The Data Dragon spell id, e.g. `SummonerFlash`.
    var spellID: String? {
        guard let raw = rawDisplayName,
              let start = raw.range(of: "SummonerSpell_"),
              let end = raw.range(of: "_DisplayName", range: start.upperBound..<raw.endIndex) else { return nil }
        return String(raw[start.upperBound..<end.lowerBound])
    }
}
