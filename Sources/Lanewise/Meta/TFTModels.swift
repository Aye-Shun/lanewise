import Foundation

// Teamfight Tactics comps, units and items, as a reference to read before or between games. Everything here is
// static data that exists before a game starts: OP.GG's meta comps, item recipes and item statistics across everyone's
// games, MetaTFT's boards for those comps (`MetaTFT.swift`), and Riot's names and icons. Nothing reads a TFT game, which is what Riot's rules for TFT tools ask for (no
// suggestions from the current game state).

// MARK: - OP.GG payloads

/// A whole number OP.GG may send as a number or as text ("5"); anything else reads as nil instead of failing.
struct FlexibleInt: Decodable, Equatable {
    let value: Int?

    init(from decoder: Decoder) throws {
        let container = try? decoder.singleValueContainer()
        if let number = try? container?.decode(Int.self) {
            value = number
        } else if let text = try? container?.decode(String.self) {
            value = Int(text)
        } else {
            value = nil
        }
    }
}

/// `tft_list_meta_decks`.
struct TFTDecksResponse: Decodable {
    var data: [Lossy<Deck>]?
    var metadata: Metadata?

    struct Metadata: Decodable {
        /// Games behind the statistics.
        var gameStatCounts: Int?
        /// The TFT patch they are from ("19.2b").
        var patch: String?
    }

    struct Deck: Decodable {
        var id: String?
        /// The comp's name by locale ("en_US").
        var name: [String: String]?
        var units: [Lossy<Unit>]?
        var traits: Traits?
        var stat: Lossy<Stat>?
        /// The board on the way there, around level 5 and level 7.
        var early: Lossy<Stage>?
        var middle: Lossy<Stage>?
    }

    struct Unit: Decodable {
        /// The final board calls the unit `key`, the earlier boards `characterId`.
        var key: String?
        var characterId: String?
        /// Up to three item ids; an empty slot is null.
        var items: [String?]?
        /// Star level.
        var tier: Int?
        var cell: Cell?
        var isCore: Bool?
        /// 1 is the unit to give items first.
        var priority: Int?
    }

    struct Cell: Decodable {
        var x: Int?
        var y: Int?
    }

    struct Trait: Decodable {
        var key: String?
        var style: Int?
        var numUnits: Int?
    }

    /// A board's traits. Since December 2026 they are the active traits and their units, `{"DA_Jazz19": 3}`; before
    /// that they were a list that also gave each trait's tier.
    struct Traits: Decodable {
        var list: [Trait] = []

        init(from decoder: Decoder) throws {
            guard let container = try? decoder.singleValueContainer() else { return }
            if let rows = try? container.decode([Lossy<Trait>].self) {
                list = rows.compactMap(\.value).map { Trait(key: $0.key, style: $0.style ?? 0, numUnits: $0.numUnits) }
            } else if let counts = try? container.decode([String: FlexibleInt].self) {
                list = counts.map { Trait(key: $0.key, style: nil, numUnits: $0.value.value) }
            }
        }
    }

    /// The comp's tier and its numbers, which moved from `deck` to `label` in December 2026.
    struct Stat: Decodable {
        /// "OP", "S", "A", ...
        var opTier: String?
        var deck: Numbers?
        var label: Numbers?
        var numbers: Numbers? { label ?? deck }
    }

    struct Numbers: Decodable {
        var compsCount: Int?
        var avgPlacement: Double?
        var winRate: Double?
        var top4Rate: Double?
        var pickRate: Double?
    }

    struct Stage: Decodable {
        var level: FlexibleInt?
        var units: [Lossy<Unit>]?
        var traits: Traits?
    }
}

/// `tft_list_item_combinations`.
struct TFTItemsResponse: Decodable {
    var data: [Lossy<Item>]?

    struct Item: Decodable {
        var apiName: String?
        var name: String?
        /// "component", "core" (two components), "radiant", "artifact", "emblem", ...
        var category: String?
        var desc: String?
        /// The two components' names, for an item that is built.
        var composition: [String]?
    }
}

/// A list OP.GG sends either bare or as `{"data": [...]}`. Rows that don't read are dropped.
struct TFTRows<Row: Decodable>: Decodable {
    var rows: [Row]

    private enum Key: String, CodingKey {
        case data
    }

    init(from decoder: Decoder) throws {
        if let keyed = try? decoder.container(keyedBy: Key.self), let list = try? keyed.decode([Lossy<Row>].self, forKey: .data) {
            rows = list.compactMap(\.value)
        } else {
            rows = try decoder.singleValueContainer().decode([Lossy<Row>].self).compactMap(\.value)
        }
    }
}

/// A row of `tft_get_champion_item_build`: three items on a unit, over everyone's games.
struct TFTBuildRow: Decodable {
    var itemNames: [String]?
    /// The unit's games OP.GG counted; the same in every row.
    var totalChampionCount: Int?
    /// Games the unit ended with exactly these items.
    var itemCount: Int?
    var winRate: Double?
    var top4Rate: Double?
    var avgPlacement: Double?
}

/// A row of `tft_list_champions_for_item`: a unit that holds the item.
struct TFTHolderRow: Decodable {
    var characterId: String?
    var totalCount: Int?
    var winRate: Double?
    var top4Rate: Double?
    var avgPlacement: Double?
}

/// Riot's static TFT files (`tft-champion.json`, `tft-item.json`, `tft-trait.json`): entries by id.
struct TFTStaticFile: Decodable {
    var data: [String: Lossy<Entry>]?

    struct Entry: Decodable {
        var id: String?
        var name: String?
        var cost: Int?
        var image: Image?
    }

    struct Image: Decodable {
        var full: String?
        /// Champions also have a square icon; `full` is their wide portrait.
        var icon: String?
    }
}

// MARK: - Domain models

/// A unit on a comp's board.
struct TFTUnit: Identifiable, Equatable {
    let id: String
    let key: String
    var items: [String] = []
    var stars: Int?
    /// 1...7 from the left.
    var x: Int?
    /// 1 is the back row, 4 the front row.
    var y: Int?
    var isCore = false
    var priority: Int?
}

struct TFTTraitCount: Identifiable, Equatable {
    let key: String
    /// 0 isn't active; higher is a higher tier of the trait. nil when OP.GG lists it as active without its tier.
    var style: Int?
    var units: Int

    var id: String { key }
    var isActive: Bool { style != 0 }
}

struct TFTBoard: Equatable {
    /// The player level this board is for; nil for the final board.
    var level: Int?
    var units: [TFTUnit]
    var traits: [TFTTraitCount]
    /// How often this board wins its round, for MetaTFT's boards on the way to a comp.
    var roundWinRate: Double?

    static let columns = 7
    static let rows = 4

    /// The unit on a hex, if any.
    func unit(x: Int, y: Int) -> TFTUnit? {
        units.first { $0.x == x && $0.y == y }
    }

    /// The units of this board have hexes. OP.GG's comps come without (every unit at 0, 0, or none given).
    var hasPositions: Bool {
        units.contains { $0.x != nil && $0.y != nil }
    }

    /// Carries first (in the order to give them items), then the other core units, then the rest.
    var unitsByImportance: [TFTUnit] {
        units.enumerated().sorted { first, second in
            let left = first.element
            let right = second.element
            let leftPriority = left.priority ?? Int.max
            let rightPriority = right.priority ?? Int.max
            if leftPriority != rightPriority { return leftPriority < rightPriority }
            if left.isCore != right.isCore { return left.isCore }
            if left.items.count != right.items.count { return left.items.count > right.items.count }
            return first.offset < second.offset
        }
        .map(\.element)
    }
}

/// One of OP.GG's meta comps.
struct TFTDeck: Identifiable, Equatable {
    let id: String
    var name: String
    /// "OP", "S", "A", ...
    var tier: String?
    var avgPlacement: Double?
    var top4Rate: Double?
    var winRate: Double?
    var pickRate: Double?
    var games: Int?
    var final: TFTBoard
    /// The boards on the way there, in the order of a game.
    var earlier: [TFTBoard]

    init?(_ deck: TFTDecksResponse.Deck) {
        guard let id = deck.id, let board = Self.board(units: deck.units, traits: deck.traits, level: nil), !board.units.isEmpty else { return nil }
        self.id = id
        name = deck.name?["en_US"] ?? deck.name?.values.sorted().first ?? "Comp"
        let stat = deck.stat?.value
        tier = stat?.opTier
        let numbers = stat?.numbers
        avgPlacement = numbers?.avgPlacement
        top4Rate = numbers?.top4Rate
        winRate = numbers?.winRate
        pickRate = numbers?.pickRate
        games = numbers?.compsCount
        final = board
        earlier = [deck.early, deck.middle].compactMap { $0?.value }.compactMap {
            Self.board(units: $0.units, traits: $0.traits, level: $0.level?.value)
        }
    }

    private static func board(units: [Lossy<TFTDecksResponse.Unit>]?, traits: TFTDecksResponse.Traits?, level: Int?) -> TFTBoard? {
        guard let units else { return nil }
        var result: [TFTUnit] = []
        for (index, unit) in units.compactMap(\.value).enumerated() {
            guard let key = unit.key ?? unit.characterId else { continue }
            // A hex off the board (OP.GG sends 0, 0 when it has no position) is no position.
            var x: Int? = unit.cell?.x
            var y: Int? = unit.cell?.y
            if let column = x, let row = y, (1...TFTBoard.columns).contains(column), (1...TFTBoard.rows).contains(row) {
                // On the board.
            } else {
                x = nil
                y = nil
            }
            result.append(TFTUnit(id: "\(index)-\(key)", key: key, items: (unit.items ?? []).compactMap { $0 }, stars: unit.tier,
                                  x: x, y: y, isCore: unit.isCore ?? false, priority: unit.priority))
        }
        guard !result.isEmpty else { return nil }
        var counts: [TFTTraitCount] = []
        for trait in traits?.list ?? [] {
            guard let key = trait.key else { continue }
            counts.append(TFTTraitCount(key: key, style: trait.style, units: trait.numUnits ?? 0))
        }
        // The highest tier first, then the most units, then by id (the ones that come as an object have no order).
        counts.sort { first, second in
            let left = first.style ?? 0
            let right = second.style ?? 0
            if left != right { return left > right }
            if first.units != second.units { return first.units > second.units }
            return first.key < second.key
        }
        return TFTBoard(level: level, units: result, traits: counts)
    }

    /// The comp with MetaTFT's hexes and earlier boards, where OP.GG gives none of its own.
    func adding(_ layout: TFTLayout) -> TFTDeck {
        var deck = self
        if !final.hasPositions {
            let spots = layout.arrange(final.units.map(\.key))
            var placed: Set<String> = []
            for index in deck.final.units.indices {
                let key = deck.final.units[index].key
                // A second copy of a unit has no hex of its own.
                guard let spot = spots[key], placed.insert(key).inserted else { continue }
                deck.final.units[index].x = spot.x
                deck.final.units[index].y = spot.y
            }
        }
        if earlier.isEmpty {
            let core = Set(final.units.filter(\.isCore).map(\.key))
            deck.earlier = layout.earlier.map { board in
                var board = board
                for index in board.units.indices { board.units[index].isCore = core.contains(board.units[index].key) }
                return board
            }
        }
        return deck
    }

    /// Where the tier sorts: OP first, then S, A, B...; an unknown tier last.
    static func tierRank(_ tier: String?) -> Int {
        ["OP", "S", "A", "B", "C", "D"].firstIndex(of: tier?.uppercased() ?? "") ?? 99
    }
}

/// What two components make: the classic eight-by-eight sheet.
struct TFTRecipes: Equatable {
    /// The eight basic components (item ids), in the sheet's order.
    var components: [String] = []
    /// The item two components make, by "a|b" with the ids in alphabetical order.
    private(set) var combined: [String: String] = [:]
    /// What an item does, as plain text, by id.
    var descriptions: [String: String] = [:]
    /// Every item a unit can hold, by kind and then by name.
    private(set) var catalog: [TFTItem] = []

    /// The order players know the sheet in.
    private static let order = ["b.f. sword", "recurve bow", "needlessly large rod", "tear of the goddess",
                                "chain vest", "negatron cloak", "giant's belt", "sparring gloves"]

    init() {}

    init(_ response: TFTItemsResponse) {
        let items = (response.data ?? []).compactMap(\.value)
        var idsByName: [String: String] = [:]
        var basics: [(id: String, rank: Int)] = []
        for item in items where item.category == "component" {
            guard let id = item.apiName, let name = item.name?.lowercased() else { continue }
            idsByName[name] = id
            // Spatula and Frying Pan make emblems, not the items of the sheet.
            if let rank = Self.order.firstIndex(of: name) { basics.append((id, rank)) }
        }
        components = basics.sorted { $0.rank < $1.rank }.map(\.id)
        let basicIDs = Set(components)
        for item in items {
            guard let id = item.apiName else { continue }
            if let desc = item.desc, !desc.isEmpty { descriptions[id] = Self.plain(desc) }
            if let name = item.name, !name.isEmpty, let category = TFTItemCategory(rawValue: item.category ?? "") {
                // The two components of an item that is built, emblems (Spatula or Frying Pan and a component) included.
                let parts: [String] = (item.composition ?? []).compactMap { idsByName[$0.lowercased()] }
                catalog.append(TFTItem(id: id, name: name, category: category, parts: parts.count == 2 ? parts : []))
            }
            guard item.category == "core", let parts = item.composition, parts.count == 2,
                  let first = idsByName[parts[0].lowercased()], let second = idsByName[parts[1].lowercased()],
                  basicIDs.contains(first), basicIDs.contains(second) else { continue }
            combined[Self.pair(first, second)] = id
        }
        let kinds = TFTItemCategory.allCases
        catalog.sort { first, second in
            let left = kinds.firstIndex(of: first.category) ?? 0
            let right = kinds.firstIndex(of: second.category) ?? 0
            if left != right { return left < right }
            return first.name.localizedCaseInsensitiveCompare(second.name) == .orderedAscending
        }
    }

    func item(_ first: String, _ second: String) -> String? {
        combined[Self.pair(first, second)]
    }

    /// The catalog's entry for an item id.
    func entry(_ id: String) -> TFTItem? {
        catalog.first { $0.id == id }
    }

    /// The items a component is one half of.
    func made(from component: String) -> [TFTItem] {
        catalog.filter { $0.parts.contains(component) }
    }

    var isEmpty: Bool { components.isEmpty || combined.isEmpty }

    private static func pair(_ first: String, _ second: String) -> String {
        first < second ? "\(first)|\(second)" : "\(second)|\(first)"
    }

    /// OP.GG's descriptions are the game's tooltips: line breaks as HTML, icon tokens ("%i:scaleAD%"), and a "?"
    /// where the game fills in a number as it is played ("Gold collected: ?"). The text is kept, the rest isn't.
    static func plain(_ text: String) -> String {
        var result = text.replacingOccurrences(of: "<br>", with: "\n", options: .caseInsensitive)
        while let open = result.firstIndex(of: "<"), let close = result[open...].firstIndex(of: ">") {
            result.removeSubrange(open...close)
        }
        result = result.replacingOccurrences(of: "%i:[A-Za-z0-9_]+%?", with: "", options: .regularExpression)
        result = result.replacingOccurrences(of: " ?\\(\\?+ ?[A-Za-z]*\\)", with: "", options: .regularExpression)
        var lines: [String] = []
        for raw in result.components(separatedBy: "\n") {
            var line = raw.trimmingCharacters(in: .whitespaces)
            // A counter the game keeps ("Current Hats: ?") says nothing outside a game.
            if line.hasSuffix(": ?") || line.hasSuffix(":?") { continue }
            if line.hasSuffix(".?") { line.removeLast() }
            while line.contains("  ") { line = line.replacingOccurrences(of: "  ", with: " ") }
            lines.append(line)
        }
        result = lines.joined(separator: "\n")
        while result.contains("\n\n\n") { result = result.replacingOccurrences(of: "\n\n\n", with: "\n\n") }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Riot's names and icons for the ids the comps use.
struct TFTStatic: Equatable {
    struct Entry: Equatable {
        var name: String
        var cost: Int?
        /// The image's file name on the CDN.
        var image: String?
    }

    var patch = ""
    var champions: [String: Entry] = [:]
    var items: [String: Entry] = [:]
    var traits: [String: Entry] = [:]

    static let base = "https://ddragon.leagueoflegends.com"

    var isEmpty: Bool { champions.isEmpty || items.isEmpty }
    /// Names and icons for champions, items and traits are all here.
    var isComplete: Bool { !champions.isEmpty && !items.isEmpty && !traits.isEmpty }

    /// What this has, with what it lacks taken from `other` (the same patch, loaded again).
    func filled(from other: TFTStatic) -> TFTStatic {
        var result = self
        if result.champions.isEmpty { result.champions = other.champions }
        if result.items.isEmpty { result.items = other.items }
        if result.traits.isEmpty { result.traits = other.traits }
        return result
    }

    /// A unit of the set, for the list of units.
    struct Unit: Identifiable, Equatable {
        /// The unit's key ("DA_Jinx19").
        let id: String
        let name: String
        let cost: Int
    }

    /// Every unit Riot's file gives a cost, cheapest first and by name within a cost. Two units that share a name (two
    /// forms of one champion) read by their ids instead, so they can be told apart.
    var units: [Unit] {
        var named: [String: Int] = [:]
        for entry in champions.values where (entry.cost ?? 0) > 0 { named[entry.name, default: 0] += 1 }
        var list: [Unit] = []
        for (key, entry) in champions {
            guard let cost = entry.cost, cost > 0 else { continue }
            let shared = (named[entry.name] ?? 0) > 1
            list.append(Unit(id: key, name: shared ? Self.fallbackName(key) : entry.name, cost: cost))
        }
        return list.sorted { first, second in
            if first.cost != second.cost { return first.cost < second.cost }
            if first.name != second.name { return first.name.localizedCaseInsensitiveCompare(second.name) == .orderedAscending }
            return first.id < second.id
        }
    }

    /// The entries of one static file, by id. Champions use their square icon.
    static func entries(_ data: Data, prefersIcon: Bool = false) -> [String: Entry] {
        guard let file = try? JSONDecoder().decode(TFTStaticFile.self, from: data) else { return [:] }
        var result: [String: Entry] = [:]
        for (key, wrapped) in file.data ?? [:] {
            guard let entry = wrapped.value, let name = entry.name else { continue }
            let image = prefersIcon ? (entry.image?.icon ?? entry.image?.full) : entry.image?.full
            // Riot keys some files by a path that ends in the id; the id inside is the one to go by.
            result[entry.id ?? key] = Entry(name: name, cost: entry.cost, image: image)
        }
        return result
    }

    func championName(_ key: String) -> String { champions[key]?.name ?? Self.fallbackName(key) }
    func itemName(_ key: String) -> String { items[key]?.name ?? Self.fallbackName(key) }
    func traitName(_ key: String) -> String { traits[key]?.name ?? Self.fallbackName(key) }

    func championIcon(_ key: String) -> URL? { url("tft-champion", champions[key]?.image) }
    func itemIcon(_ key: String) -> URL? { url("tft-item", items[key]?.image) }
    func traitIcon(_ key: String) -> URL? { url("tft-trait", traits[key]?.image) }

    private func url(_ group: String, _ image: String?) -> URL? {
        guard let image, !patch.isEmpty, let file = image.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else { return nil }
        return URL(string: "\(Self.base)/cdn/\(patch)/img/\(group)/\(file)")
    }

    /// A readable name out of an id Riot's files don't have: "DA_MissFortune19" reads "Miss Fortune".
    static func fallbackName(_ key: String) -> String {
        var text = key
        if let underscore = text.firstIndex(of: "_"), text[..<underscore].count <= 4 { text = String(text[text.index(after: underscore)...]) }
        text = text.filter { !$0.isNumber }.replacingOccurrences(of: "_", with: " ")
        var words = ""
        for character in text {
            if character.isUppercase, let last = words.last, last.isLowercase { words.append(" ") }
            words.append(character)
        }
        let trimmed = words.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? key : trimmed
    }
}

// MARK: - Items, and who holds them

/// The kinds of item a unit can hold, in the order the Items list shows them.
enum TFTItemCategory: String, CaseIterable, Identifiable {
    case component, core, radiant, artifact, emblem, support

    var id: String { rawValue }

    var title: String {
        switch self {
        case .component: "Components"
        case .core: "Combined items"
        case .radiant: "Radiant items"
        case .artifact: "Artifacts"
        case .emblem: "Emblems"
        case .support: "Support items"
        }
    }

    /// One of them: "Combined item".
    var singular: String {
        switch self {
        case .component: "Component"
        case .core: "Combined item"
        case .radiant: "Radiant item"
        case .artifact: "Artifact"
        case .emblem: "Emblem"
        case .support: "Support item"
        }
    }
}

struct TFTItem: Identifiable, Equatable {
    let id: String
    let name: String
    let category: TFTItemCategory
    /// The two components (ids) it is built from, when it is built.
    var parts: [String] = []
}

/// How a unit is itemised across everyone's games: the sets of three items it ended with most, and the single items
/// in them. These are counts, so the most played build isn't called the best one; each row carries its placement.
struct TFTUnitBuilds: Equatable {
    struct Build: Identifiable, Equatable {
        let items: [String]
        let games: Int
        /// The share of the unit's counted games that ended with exactly these items.
        let share: Double?
        let avgPlacement: Double?
        let top4Rate: Double?
        let winRate: Double?

        var id: String { items.joined(separator: "|") }
    }

    struct ItemUse: Identifiable, Equatable {
        let item: String
        /// Games in which the unit's three items included it.
        let games: Int
        let share: Double?
        /// The average placement over those games.
        let avgPlacement: Double?

        var id: String { item }
    }

    static let buildsShown = 8
    static let itemsShown = 10

    /// The unit's games OP.GG counted.
    let games: Int
    /// Most played first.
    let builds: [Build]
    /// Most held first.
    let items: [ItemUse]

    var isEmpty: Bool { builds.isEmpty }

    init(rows: [TFTBuildRow]) {
        let counted: Int = rows.compactMap(\.totalChampionCount).max() ?? 0
        var listed: [Build] = []
        var seen: Set<String> = []
        var held: [String: Int] = [:]
        var placed: [String: Double] = [:]
        var placedGames: [String: Int] = [:]
        var summed = 0
        for row in rows {
            guard let items = row.itemNames, !items.isEmpty, let games = row.itemCount, games > 0 else { continue }
            let share: Double? = counted > 0 ? Double(games) / Double(counted) : nil
            let build = Build(items: items, games: games, share: share, avgPlacement: row.avgPlacement, top4Rate: row.top4Rate, winRate: row.winRate)
            guard seen.insert(build.id).inserted else { continue }
            listed.append(build)
            summed += games
            // Two of one item in a build is still one game with that item.
            for item in Set(items) {
                held[item, default: 0] += games
                if let placement = row.avgPlacement {
                    placed[item, default: 0] += placement * Double(games)
                    placedGames[item, default: 0] += games
                }
            }
        }
        let total: Int = counted > 0 ? counted : summed
        games = total
        listed.sort { first, second in
            if first.games != second.games { return first.games > second.games }
            return first.id < second.id
        }
        builds = Array(listed.prefix(Self.buildsShown))
        var uses: [ItemUse] = []
        for (item, count) in held {
            let over: Int = placedGames[item] ?? 0
            let placement: Double? = over > 0 ? (placed[item] ?? 0) / Double(over) : nil
            uses.append(ItemUse(item: item, games: count, share: total > 0 ? Double(count) / Double(total) : nil, avgPlacement: placement))
        }
        uses.sort { first, second in
            if first.games != second.games { return first.games > second.games }
            return first.item < second.item
        }
        items = Array(uses.prefix(Self.itemsShown))
    }
}

/// A unit that holds an item, over everyone's games.
struct TFTItemHolder: Identifiable, Equatable {
    let unit: String
    let games: Int
    let avgPlacement: Double?
    let top4Rate: Double?
    let winRate: Double?

    var id: String { unit }

    static let shown = 12

    /// The units that hold the item most, most games first. A unit listed twice keeps its bigger row.
    static func list(_ rows: [TFTHolderRow]) -> [TFTItemHolder] {
        var byUnit: [String: TFTItemHolder] = [:]
        for row in rows {
            guard let unit = row.characterId, let games = row.totalCount, games > 0 else { continue }
            if let kept = byUnit[unit], kept.games >= games { continue }
            byUnit[unit] = TFTItemHolder(unit: unit, games: games, avgPlacement: row.avgPlacement, top4Rate: row.top4Rate, winRate: row.winRate)
        }
        let sorted = byUnit.values.sorted { first, second in
            if first.games != second.games { return first.games > second.games }
            return first.unit < second.unit
        }
        return Array(sorted.prefix(shown))
    }
}

// MARK: - Search

/// The search field of TFT Comps: a filter over the lists, by name. It reorders nothing and ranks nothing: what
/// matches stays in OP.GG's order.
enum TFTSearch {
    /// Lower case, without accents or punctuation: "Kai'Sa" reads "kaisa", "B.F. Sword" reads "bf sword".
    static func key(_ text: String) -> String {
        let folded = text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased()
        var result = ""
        for character in folded {
            if character.isLetter || character.isNumber {
                result.append(character)
            } else if character.isWhitespace || character == "," {
                if !result.hasSuffix(" ") { result.append(" ") }
            }
        }
        return result.trimmingCharacters(in: .whitespaces)
    }

    /// The words of what was typed.
    static func terms(_ query: String) -> [String] {
        key(query).split(separator: " ").map(String.init)
    }

    /// Every word typed is somewhere in the text. No words match everything.
    static func matches(_ text: String, _ terms: [String]) -> Bool {
        let haystack = key(text)
        return terms.allSatisfy { haystack.contains($0) }
    }

    /// The comps whose name, units or active traits (on the final board) have every word typed, in the order they came in.
    static func decks(_ decks: [TFTDeck], query: String, statics: TFTStatic) -> [TFTDeck] {
        let words = terms(query)
        guard !words.isEmpty else { return decks }
        return decks.filter { deck in
            var text: [String] = [deck.name]
            text += deck.final.units.map { statics.championName($0.key) }
            // A trait the board only has a unit or two of isn't what the comp is about.
            text += deck.final.traits.filter(\.isActive).map { statics.traitName($0.key) }
            return matches(text.joined(separator: " "), words)
        }
    }
}

/// The lists of the TFT Comps screen.
enum TFTTab: String, CaseIterable, Identifiable {
    case comps, units, items

    var id: String { rawValue }

    var title: String {
        switch self {
        case .comps: "Comps"
        case .units: "Units"
        case .items: "Items"
        }
    }
}

extension TFTDeck {
    /// The unit on the final board, if the comp has it.
    func finalUnit(_ key: String) -> TFTUnit? {
        final.units.first { $0.key == key }
    }

    /// The units on the final board that hold an item.
    func holders(of item: String) -> [TFTUnit] {
        final.units.filter { $0.items.contains(item) }
    }
}
