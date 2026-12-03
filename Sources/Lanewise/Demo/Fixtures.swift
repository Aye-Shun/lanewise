import Foundation

/// Small samples of real service payloads, trimmed, for the `decode-test` snapshot scene (there is
/// no test target). Shapes follow the live responses; see the notes on each.
enum Fixtures {
    /// A Live Client `allgamedata` snapshot with runes and events. Its fifth event has a bad
    /// `EventTime` and must be dropped without losing the rest.
    static let allGameData = #"""
    {
      "activePlayer": {"riotId": "Moonlit Fox#NA1", "riotIdGameName": "Moonlit Fox", "summonerName": "Moonlit Fox", "level": 12, "currentGold": 850.5,
                       "abilities": {"Passive": {"displayName": "Essence Theft", "id": "AhriPassive"},
                                     "Q": {"abilityLevel": 5, "displayName": "Orb of Deception", "id": "AhriQ"},
                                     "W": {"abilityLevel": 3, "displayName": "Fox-Fire", "id": "AhriW"},
                                     "E": {"abilityLevel": 1, "displayName": "Charm", "id": "AhriE"},
                                     "R": {"abilityLevel": 2, "displayName": "Spirit Rush", "id": "AhriR"}}},
      "allPlayers": [
        {"championName": "Ahri", "rawChampionName": "game_character_displayname_Ahri", "riotId": "Moonlit Fox#NA1",
         "riotIdGameName": "Moonlit Fox", "summonerName": "Moonlit Fox", "team": "ORDER", "level": 12, "position": "MIDDLE",
         "isDead": false, "respawnTimer": 0.0, "items": [],
         "scores": {"kills": 5, "deaths": 1, "assists": 4, "creepScore": 138, "wardScore": 9.0},
         "runes": {"keystone": {"id": 8112, "displayName": "Electrocute", "rawDisplayName": "perk_displayname_Electrocute"},
                   "primaryRuneTree": {"id": 8100, "displayName": "Domination", "rawDisplayName": "perkstyle_displayname_7200"},
                   "secondaryRuneTree": {"id": 8200, "displayName": "Sorcery", "rawDisplayName": "perkstyle_displayname_7202"}}},
        {"championName": "Yasuo", "rawChampionName": "game_character_displayname_Yasuo", "riotId": "Windwall#YAS",
         "riotIdGameName": "Windwall", "summonerName": "Windwall", "team": "CHAOS", "level": 12, "position": "MIDDLE",
         "isDead": false, "respawnTimer": 0.0, "items": [],
         "scores": {"kills": 6, "deaths": 1, "assists": 1, "creepScore": 145, "wardScore": 4.0},
         "runes": {"keystone": {"id": 8008, "displayName": "Lethal Tempo"},
                   "primaryRuneTree": {"id": 8000, "displayName": "Precision"},
                   "secondaryRuneTree": {"id": 8400, "displayName": "Resolve"}}}
      ],
      "events": {"Events": [
        {"EventID": 0, "EventName": "GameStart", "EventTime": 0.0},
        {"EventID": 1, "EventName": "ChampionKill", "EventTime": 245.2, "KillerName": "Moonlit Fox", "VictimName": "Windwall", "Assisters": ["Insec Pending"]},
        {"EventID": 2, "EventName": "FirstBlood", "EventTime": 245.2, "Recipient": "Moonlit Fox"},
        {"EventID": 3, "EventName": "DragonKill", "EventTime": 372.5, "DragonType": "Fire", "Stolen": "False", "KillerName": "Insec Pending", "Assisters": []},
        {"EventID": 4, "EventName": "BaronKill", "EventTime": "not a number", "Stolen": "False", "KillerName": "Windwall"},
        {"EventID": 5, "EventName": "TurretKilled", "EventTime": 642.0, "TurretKilled": "Turret_T2_C_05_A", "KillerName": "Moonlit Fox", "Assisters": []}
      ]},
      "gameData": {"gameMode": "CLASSIC", "gameTime": 700.0, "mapName": "Map11", "mapNumber": 11, "mapTerrain": "Default"}
    }
    """#

    /// A snapshot from a client that sends neither `events` nor `runes`.
    static let allGameDataWithoutEvents = #"""
    {
      "activePlayer": {"summonerName": "Riot Tuxedo"},
      "allPlayers": [
        {"championName": "Annie", "rawChampionName": "game_character_displayname_Annie", "summonerName": "Riot Tuxedo",
         "team": "ORDER", "level": 1, "position": "", "isDead": false, "respawnTimer": 0.0, "items": [],
         "scores": {"kills": 0, "deaths": 0, "assists": 0, "creepScore": 0, "wardScore": 0.0}}
      ],
      "gameData": {"gameMode": "CLASSIC", "gameTime": 12.0}
    }
    """#

    /// `lol_get_lane_matchup_guide` for Ahri against Yasuo in mid, trimmed. It is plain JSON; the
    /// head-to-head is the `counters` entry for the opponent (664 wins in 1,266 games). The live list
    /// has about 40 rows, one per champion; the repeated Yasuo row (a small sample) must lose to the big one.
    static let matchupGuide = #"""
    {
      "lang": "en_US", "position": "mid", "my_champion": "Ahri", "opponent_champion": "Yasuo",
      "data": {
        "summary": {"id": 103, "average_stats": {"play": 45538, "win_rate": 0.511705, "kda": 2.532797, "tier": 2, "rank": 9}},
        "summoner_spells": [{"ids": [4, 14], "ids_names": ["Flash", "Ignite"], "win": 569, "play": 1162, "pick_rate": 0.7226}],
        "core_items": [{"ids": [3118, 4645, 3157], "play": 108, "win": 59, "pick_rate": 0.1133},
                       {"ids": [3118, 3157, 4645], "play": 81, "win": 40, "pick_rate": 0.085}],
        "boots": [{"ids": [3020], "play": 857, "win": 405, "pick_rate": 0.5561}],
        "starter_items": [{"ids": [1056], "play": 1569, "win": 758, "pick_rate": 0.9905}],
        "runes": [{"id": 8112, "primary_page_id": 8100, "primary_rune_ids": [8112, 8139, 8138, 8106],
                   "secondary_page_id": 8200, "secondary_rune_ids": [8210, 8226], "stat_mod_ids": [5005, 5008, 5001],
                   "play": 753, "win": 355, "pick_rate": 0.4634}],
        "skill_masteries": [{"ids": ["Q", "W", "E"], "play": 963, "win": 532, "pick_rate": 0.9119}],
        "skills": [{"order": ["W", "Q", "E", "Q", "Q", "R"], "play": 659, "win": 364, "pick_rate": 0.6241}],
        "counters": [{"champion_id": 157, "champion_name": "Yasuo", "play": 40, "win": 10},
                     {"champion_id": 517, "champion_name": "Sylas", "play": 1562, "win": 797},
                     {"champion_id": 157, "champion_name": "Yasuo", "play": 1266, "win": 664}],
        "opponent_champion_tip": "Hold Charm until Yasuo has used his wall.",
        "lane_solo_kill_advantage_champion": "Yasuo",
        "lane_advantage_champion": "EVEN",
        "recommended_play_style": "defensive"
      }
    }
    """#

    /// `lol_list_aram_augments` for Ahri in class notation, as OP.GG sends it: four of the real list, one of
    /// them without a name or text (about a fifth of the rows), and a tier 5 row, which scores 170 with no takers
    /// (both are dropped when parsed).
    static let augments = #"""
    class LolListAramAugments: champion_id,data
    class Data: augments
    class Augment: id,name,desc,tier,performance,popular

    LolListAramAugments(103,Data([Augment(2118,null,null,3,75.99,0.23),Augment(1063,"Outlaw's Grit","After using a Dash, Blink, or Teleport Ability you gain <scaleArmor>12 Armor<\/scaleArmor> and <scaleMR>Magic Resist<\/scaleMR> up to 5 stacks.",3,84.81,0.22),Augment(1389,"Hand of Baron","Gain <scaleAP>25% Adaptive Force<\/scaleAP>. Nearby allied minions are greatly empowered.",4,97.78,0.13),Augment(1400,"Final City Transit","When you die, launch a train towards your killer, dealing <physicalDamage>? physical damage<\/physicalDamage> to enemies it hits. The train does not stop.",5,170,0)]))
    """#

    /// `lol_list_lane_meta_champions` in class notation with the mid and top lists trimmed to a few champions.
    static let laneMeta = #"""
    class LolListLaneMetaChampions: data
    class Data: positions
    class Positions: top,mid
    class Top: champion,is_rip,play,win_rate,pick_rate,role_rate,ban_rate,tier,rank,rank_prev_patch
    class Mid: champion,is_rip,play,win_rate,pick_rate,role_rate,ban_rate,tier,rank,rank_prev_patch

    LolListLaneMetaChampions(Data(Positions([Top("Darius",false,30112,0.5,0.06,0.91,0.1,2,12,10)],[Mid("Ahri",false,43409,0.51,0.09,0.95,0.03,1,1,1),Mid("Yasuo",false,43048,0.49,0.09,0.6,0.23,1,11,6),Mid("Zed",true,37608,0.49,0.08,0.69,0.24,4,15,14)])))
    """#

    /// `lol_get_champion_analysis` for Ahri mid in class notation (ranked, default tier, fetched 2026-10-21) with
    /// `data.last_items` requested: the three most-built late items, one item per entry.
    static let analysisLateItems = #"""
    class LolGetChampionAnalysis: data
    class Data: summary,damage_type,weak_counters,core_items,boots,starter_items,last_items,fourth_items,fifth_items,sixth_items,summoner_spells,runes,skills,skill_masteries
    class Summary: average_stats,positions
    class AverageStats: play,win_rate,pick_rate,ban_rate,kda,tier,rank
    class Position: counters
    class Counter: champion_id,champion_name,play,win
    class WeakCounter: champion_id,champion_name,play,my_win_rate,counter_win_rate
    class CoreItems: ids,play,win,pick_rate
    class Runes: id,primary_page_id,primary_rune_ids,secondary_page_id,secondary_rune_ids,stat_mod_ids,play,win,pick_rate
    class Skills: order,pick_rate
    class SkillMasteries: ids,pick_rate

    LolGetChampionAnalysis(Data(Summary(AverageStats(13889,0.51,0.1,0.03,2.54,1,8),[Position([Counter(10,"Kayle",42,14),Counter(69,"Cassiopeia",64,27),Counter(136,"Aurelion Sol",74,33)])]),"AP",[WeakCounter(55,"Katarina",355,0.45,0.55),WeakCounter(99,"Lux",215,0.46,0.54),WeakCounter(166,"Akshan",146,0.46,0.54)],CoreItems([3118,4645,3157],971,502,0.13),CoreItems([3020],7253,3743,0.58),CoreItems([1056,2003,2003],12729,6517,0.99),[CoreItems([3118],8332,4277,0.66),CoreItems([4645],5927,3095,0.47),CoreItems([3100],4060,2230,0.32)],[CoreItems([3089],950,540,0.32),CoreItems([3157],739,446,0.25),CoreItems([3135],247,138,0.08)],[CoreItems([3089],148,96,0.2),CoreItems([3135],126,64,0.17),CoreItems([3157],116,64,0.16)],[CoreItems([3102],3,1,0.21),CoreItems([4629],3,2,0.21),CoreItems([3100],2,2,0.14)],CoreItems([4,14],8890,4576,0.69),Runes(8112,8100,[8112,8139,8140,8106],8200,[8210,8226],[5005,5008,5001],6015,3050,0.47),Skills(["W","Q","E","Q","Q","R","Q","W","Q","W","R","W","W","E","E"],0.58),SkillMasteries(["Q","W","E"],0.92)))
    """#

    /// `lol_get_champion_analysis` for Ahri mid in class notation (ranked, default tier, fetched 2026-12-02), asked for
    /// the champions it beats and its partners in all five roles: OP.GG leaves out Ahri's own role and says so in
    /// `_field_diagnostics`, and one class (`Top`) serves every role's list.
    static let analysisPartners = #"""
    class LolGetChampionAnalysis: data,_field_diagnostics
    class Data: summary,strong_counters,synergies
    class Summary: average_stats
    class AverageStats: play,win_rate
    class StrongCounter: champion_id,champion_name,play,my_win_rate,counter_win_rate
    class Synergies: top,jungle,adc,support
    class Top: champion_id,synergy_champion_id,synergy_champion_name,score_rank,play,win_rate
    class FieldDiagnostics: unmatched_fields,hint

    LolGetChampionAnalysis(Data(Summary(AverageStats(321285,0.51)),[StrongCounter(901,"Smolder",405,0.58,0.42),StrongCounter(54,"Malphite",511,0.61,0.39),StrongCounter(81,"Ezreal",5048,0.56,0.44)],Synergies([Top(103,41,"Gangplank",10,1609,0.55),Top(103,58,"Renekton",7,1851,0.55),Top(103,54,"Malphite",6,1874,0.53)],[Top(103,62,"Wukong",6,2232,0.52),Top(103,59,"Jarvan IV",4,2254,0.54),Top(103,950,"Naafiri",5,2240,0.53)],[Top(103,21,"Miss Fortune",10,1989,0.55),Top(103,498,"Xayah",4,3710,0.54),Top(103,222,"Jinx",9,2036,0.52)],[Top(103,89,"Leona",6,2513,0.54),Top(103,497,"Rakan",9,1844,0.54),Top(103,12,"Alistar",7,2148,0.53)])),FieldDiagnostics(["data.synergies.mid[].champion_id","data.synergies.mid[].win_rate"],"These field names did not match the response and were skipped. Array fields need \"[]\" before the dot (e.g. \"strong_counters[].win\", not \"strong_counters.win\")."))
    """#

    // MARK: - Teamfight Tactics

    /// `tft_list_meta_decks`, trimmed: an S comp with its board and an earlier board (the level comes as text), an OP
    /// comp OP.GG has no positions for (every unit at 0, 0, one of them unreadable), and an entry without an id.
    static let tftDecks = #"""
    {"data": [
      {"id": "deck-s", "name": {"en_US": "Slayer Viego", "ko_KR": "학살자 비에고"},
       "units": [
         {"key": "DA_Braum19", "items": [], "tier": 2, "cell": {"x": 4, "y": 4}, "isCore": false, "priority": null},
         {"key": "DA_Viego19", "items": ["DA_Bloodthirster", "DA_InfinityEdge", "DA_GiantSlayer"], "tier": 2, "cell": {"x": 2, "y": 3}, "isCore": true, "priority": 1},
         {"key": "DA_Mel19", "items": ["DA_BlueBuff", null, null], "tier": 3, "cell": {"x": 7, "y": 1}, "isCore": true, "priority": 2}],
       "traits": [{"key": "DA_Jazz19", "style": 1, "numUnits": 2}, {"key": "DA_Slayer19", "style": 3, "numUnits": 4}, {"key": "DA_Mosher19", "style": 0, "numUnits": 1}],
       "badge": [{"key": "difficulty", "value": 2}, {"key": "honey", "value": false}, {"key": "ppm", "value": "high"}],
       "stat": {"opTier": "S", "deck": {"compsCount": 6560, "avgPlacement": 3.04, "winRate": 0.18, "top4Rate": 0.802, "pickRate": 0.021}},
       "early": {"level": "5", "units": [{"characterId": "DA_Braum19", "items": [null, null, null], "cell": {"x": 5, "y": 4}}], "traits": []},
       "middle": null},
      {"id": "deck-op", "name": {"en_US": "Classical Jhin"},
       "units": [
         {"key": "DA_Jhin19", "items": ["DA_InfinityEdge"], "tier": 2, "cell": {"x": 0, "y": 0}, "isCore": true, "priority": 1},
         {"key": 7, "items": "none"},
         {"key": "DA_Braum19", "items": [], "tier": 2, "cell": {"x": 0, "y": 0}, "isCore": false}],
       "traits": [{"key": "DA_Jazz19", "style": 3, "numUnits": 3}],
       "stat": {"opTier": "OP", "deck": {"compsCount": 13254, "avgPlacement": 2.7, "winRate": 0.25, "top4Rate": 0.8563, "pickRate": 0.04}}},
      {"name": {"en_US": "No id"}, "units": [{"key": "DA_Jhin19"}]}
    ], "metadata": {"gameStatCounts": 761944, "gameStatDateTime": "2026-12-02T15:32:21.000Z"}}
    """#

    /// `tft_list_item_combinations`, trimmed: two basic components and the Spatula, the three items the two basics make,
    /// a Spatula item (not on the sheet) and a radiant item (not built).
    static let tftItems = #"""
    {"set": 19, "version": "19.1", "data": [
      {"apiName": "DA_Component_RecurveBow", "name": "Recurve Bow", "category": "component", "desc": "", "composition": []},
      {"apiName": "DA_Component_BFSword", "name": "B.F. Sword", "category": "component", "desc": "", "composition": []},
      {"apiName": "DA_Component_Spatula", "name": "Spatula", "category": "component", "desc": "", "composition": []},
      {"apiName": "DA_Deathblade", "name": "Deathblade", "category": "core", "desc": "Gain 55% Attack Damage.<br><br>Deal 10% bonus damage.", "composition": ["B.F. Sword", "B.F. Sword"]},
      {"apiName": "DA_GiantSlayer", "name": "Giant Slayer", "category": "core", "desc": "Deal <b>more</b> damage to tanks.", "composition": ["B.F. Sword", "Recurve Bow"]},
      {"apiName": "DA_RedBuff", "name": "Red Buff", "category": "core", "desc": "Burn.", "composition": ["Recurve Bow", "Recurve Bow"]},
      {"apiName": "DA_TacticiansCrown", "name": "Tactician's Crown", "category": "core", "desc": "+1 team size.", "composition": ["Spatula", "Spatula"]},
      {"apiName": "DA_DeathbladeRadiant", "name": "Radiant Deathblade", "category": "radiant", "desc": "More.", "composition": []},
      "not an item"
    ]}
    """#

    /// `tft_get_champion_item_build`, trimmed and with round numbers: the unit's most played build (not listed first), a
    /// build with one item twice, a build listed a second time, a build nobody played and a row that isn't one.
    static let tftUnitBuilds = #"""
    {"data": [
      {"characterId": "DA_Jinx19", "itemNames": ["DA_Deathblade", "DA_GuinsoosRageblade", "DA_InfinityEdge"], "totalChampionCount": 1000, "itemCount": 100, "winCount": 13, "top4Count": 58, "winRate": 0.13, "top4Rate": 0.58, "avgPlacement": 4.1},
      {"characterId": "DA_Jinx19", "itemNames": ["DA_GuinsoosRageblade", "DA_InfinityEdge", "DA_LastWhisper"], "totalChampionCount": 1000, "itemCount": 400, "winCount": 60, "top4Count": 240, "winRate": 0.15, "top4Rate": 0.6, "avgPlacement": 3.9},
      {"characterId": "DA_Jinx19", "itemNames": ["DA_GuinsoosRageblade", "DA_GuinsoosRageblade", "DA_InfinityEdge"], "totalChampionCount": 1000, "itemCount": 50, "winRate": 0.1, "top4Rate": 0.5, "avgPlacement": 4.5},
      {"characterId": "DA_Jinx19", "itemNames": ["DA_GuinsoosRageblade", "DA_InfinityEdge", "DA_LastWhisper"], "totalChampionCount": 1000, "itemCount": 7},
      {"characterId": "DA_Jinx19", "itemNames": ["DA_RedBuff", "DA_RedBuff", "DA_RedBuff"], "totalChampionCount": 1000, "itemCount": 0},
      "not a build"
    ]}
    """#

    /// `tft_list_champions_for_item`: a bare list, here with a unit twice, a unit without games and a row that isn't one.
    static let tftItemHolders = #"""
    [{"characterId": "DA_Vayne19", "totalCount": 530, "winCount": 54, "top4Count": 305, "winRate": 0.1, "top4Rate": 0.58, "avgPlacement": 4.17},
     {"characterId": "DA_Jinx19", "totalCount": 912, "winRate": 0.13, "top4Rate": 0.56, "avgPlacement": 4.18},
     {"characterId": "DA_Jinx19", "totalCount": 12},
     {"characterId": "DA_Ziggs19", "totalCount": 0},
     7]
    """#

    /// Riot's static TFT files, trimmed. One champion is keyed by a path, the way some patches' files are.
    static let tftChampions = #"""
    {"type": "tft-champion", "data": {
      "DA_Viego19": {"id": "DA_Viego19", "name": "Viego", "tier": 4, "cost": 4, "image": {"full": "DA_Viego19_Splash.png", "icon": "DA_Viego19.png"}},
      "Maps/Shipping/Map22/Sets/Set19/Characters/DA_Braum19": {"id": "DA_Braum19", "name": "Braum", "cost": 3, "image": {"full": "DA_Braum19_Splash.png", "icon": "DA_Braum19.png"}},
      "broken": 5}}
    """#
    static let tftItemsStatic = #"""
    {"type": "tft-item", "data": {
      "DA_InfinityEdge": {"id": "DA_InfinityEdge", "name": "Infinity Edge", "image": {"full": "DA_InfinityEdge.png"}},
      "DA_Component_BFSword": {"id": "DA_Component_BFSword", "name": "B.F. Sword", "image": {"full": "DA Component BFSword.png"}}}}
    """#
    static let tftTraits = #"""
    {"type": "tft-trait", "data": {"DA_RnB19": {"id": "DA_RnB19", "name": "R&B", "image": {"full": "DA_RnB19.png"}}}}
    """#
}
