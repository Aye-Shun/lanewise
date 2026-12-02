import Foundation

// Teamfight Tactics comps, as a reference to read before or between games. Everything here is static data that
// exists before a game starts: OP.GG's meta comps and item recipes, and Riot's names and icons. Nothing reads a
// TFT game, which is what Riot's rules for TFT tools ask for (no suggestions from the current game state).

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
    }

    struct Deck: Decodable {
        var id: String?
        /// The comp's name by locale ("en_US").
        var name: [String: String]?
        var units: [Lossy<Unit>]?
        var traits: [Lossy<Trait>]?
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

    struct Stat: Decodable {
        /// "OP", "S", "A", ...
        var opTier: String?
        var deck: Numbers?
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
        var traits: [Lossy<Trait>]?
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
    /// 0 isn't active; higher is a higher tier of the trait.
    var style: Int
    var units: Int

    var id: String { key }
    var isActive: Bool { style > 0 }
}

struct TFTBoard: Equatable {
    /// The player level this board is for; nil for the final board.
    var level: Int?
    var units: [TFTUnit]
    var traits: [TFTTraitCount]

    static let columns = 7
    static let rows = 4

    /// The unit on a hex, if any.
    func unit(x: Int, y: Int) -> TFTUnit? {
        units.first { $0.x == x && $0.y == y }
    }

    /// OP.GG has a hex for the units of this board. About half the comps come without (every unit at 0, 0).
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
    var early: TFTBoard?
    var middle: TFTBoard?

    init?(_ deck: TFTDecksResponse.Deck) {
        guard let id = deck.id, let board = Self.board(units: deck.units, traits: deck.traits, level: nil), !board.units.isEmpty else { return nil }
        self.id = id
        name = deck.name?["en_US"] ?? deck.name?.values.sorted().first ?? "Comp"
        let stat = deck.stat?.value
        tier = stat?.opTier
        avgPlacement = stat?.deck?.avgPlacement
        top4Rate = stat?.deck?.top4Rate
        winRate = stat?.deck?.winRate
        pickRate = stat?.deck?.pickRate
        games = stat?.deck?.compsCount
        final = board
        early = (deck.early?.value).flatMap { Self.board(units: $0.units, traits: $0.traits, level: $0.level?.value) }
        middle = (deck.middle?.value).flatMap { Self.board(units: $0.units, traits: $0.traits, level: $0.level?.value) }
    }

    private static func board(units: [Lossy<TFTDecksResponse.Unit>]?, traits: [Lossy<TFTDecksResponse.Trait>]?, level: Int?) -> TFTBoard? {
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
        for trait in (traits ?? []).compactMap(\.value) {
            guard let key = trait.key else { continue }
            counts.append(TFTTraitCount(key: key, style: trait.style ?? 0, units: trait.numUnits ?? 0))
        }
        // The highest tier first, then the most units.
        counts.sort { first, second in
            if first.style != second.style { return first.style > second.style }
            return first.units > second.units
        }
        return TFTBoard(level: level, units: result, traits: counts)
    }

    /// The boards there are, in the order of a game.
    var stages: [TFTStage] {
        var stages: [TFTStage] = []
        if early != nil { stages.append(.early) }
        if middle != nil { stages.append(.middle) }
        stages.append(.final)
        return stages
    }

    func board(_ stage: TFTStage) -> TFTBoard {
        switch stage {
        case .early: early ?? final
        case .middle: middle ?? final
        case .final: final
        }
    }

    /// Where the tier sorts: OP first, then S, A, B...; an unknown tier last.
    static func tierRank(_ tier: String?) -> Int {
        ["OP", "S", "A", "B", "C", "D"].firstIndex(of: tier?.uppercased() ?? "") ?? 99
    }
}

enum TFTStage: String, CaseIterable, Identifiable {
    case early, middle, final

    var id: String { rawValue }
}

/// What two components make: the classic eight-by-eight sheet.
struct TFTRecipes: Equatable {
    /// The eight basic components (item ids), in the sheet's order.
    var components: [String] = []
    /// The item two components make, by "a|b" with the ids in alphabetical order.
    private(set) var combined: [String: String] = [:]
    /// What an item does, as plain text, by id.
    var descriptions: [String: String] = [:]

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
            guard item.category == "core", let parts = item.composition, parts.count == 2,
                  let first = idsByName[parts[0].lowercased()], let second = idsByName[parts[1].lowercased()],
                  basicIDs.contains(first), basicIDs.contains(second) else { continue }
            combined[Self.pair(first, second)] = id
        }
    }

    func item(_ first: String, _ second: String) -> String? {
        combined[Self.pair(first, second)]
    }

    var isEmpty: Bool { components.isEmpty || combined.isEmpty }

    private static func pair(_ first: String, _ second: String) -> String {
        first < second ? "\(first)|\(second)" : "\(second)|\(first)"
    }

    /// OP.GG's descriptions carry line breaks as HTML.
    static func plain(_ text: String) -> String {
        var result = text.replacingOccurrences(of: "<br>", with: "\n", options: .caseInsensitive)
        while let open = result.firstIndex(of: "<"), let close = result[open...].firstIndex(of: ">") {
            result.removeSubrange(open...close)
        }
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
