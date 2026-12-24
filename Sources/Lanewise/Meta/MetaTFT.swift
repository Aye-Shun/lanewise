import Foundation

// Where a comp's units stand and the boards on the way to it, from MetaTFT (metatft.com). OP.GG's comps come without
// either since December 2026. MetaTFT has no documented API: these are the two files its public comps page loads, so
// they can change or go away at any time, and everything here treats a missing answer as "no board to show".
// The same for everyone, like the rest of TFT Comps: nothing about the player or a game is sent.

/// One of MetaTFT's comps, as far as it is needed to find the one that is OP.GG's.
struct MetaTFTComp: Equatable {
    let id: String
    let cluster: Int
    var units: Set<String>
    /// The units and traits MetaTFT names the comp after.
    var named: Set<String>
    var games: Int
}

/// What MetaTFT adds to a comp.
struct TFTLayout: Equatable {
    struct Spot: Equatable {
        /// 1...28, from the left of the back row to the right of the front row.
        var cell: Int
        var count: Int

        var x: Int { (cell - 1) % TFTBoard.columns + 1 }
        var y: Int { (cell - 1) / TFTBoard.columns + 1 }
    }

    /// The hexes each unit stands on, with how often.
    var spots: [String: [Spot]]
    /// The most played board at levels 4 to 7, lowest level first.
    var earlier: [TFTBoard]

    /// A unit seen on fewer boards than this has no usual hex.
    static let minimumCount = 100

    /// One hex per unit and one unit per hex: the arrangement with the most units placed and, among those, the one
    /// where the units stand most often where they usually do (the share of a unit's own games, so that a unit on
    /// every board doesn't push the others around). Two units often share a favourite hex, so taking each unit's
    /// favourite in turn isn't enough. MetaTFT's page draws the same boards.
    func arrange(_ keys: [String]) -> [String: Spot] {
        // More units than a board can have would only make this slow.
        let units = Array(Set(keys)).sorted().prefix(12)
        let shares: [[Int: Double]] = units.map { key in
            let spots = spots[key] ?? []
            let total = spots.reduce(0) { $0 + $1.count }
            guard total >= Self.minimumCount else { return [:] }
            return Dictionary(spots.map { ($0.cell, Double($0.count) / Double(total)) }, uniquingKeysWith: max)
        }
        struct Plan {
            var score = 0.0
            var cells: [Int: Int] = [:]
        }
        // The best plan for every set of placed units, hex by hex.
        var plans: [Int: Plan] = [0: Plan()]
        for cell in 1...(TFTBoard.columns * TFTBoard.rows) {
            var next = plans
            for index in shares.indices {
                guard let share = shares[index][cell] else { continue }
                for (placed, plan) in plans where placed & (1 << index) == 0 {
                    let score = plan.score + share
                    let key = placed | (1 << index)
                    if let other = next[key], other.score >= score { continue }
                    var cells = plan.cells
                    cells[index] = cell
                    next[key] = Plan(score: score, cells: cells)
                }
            }
            plans = next
        }
        let best = plans.max { first, second in
            (first.key.nonzeroBitCount, first.value.score) < (second.key.nonzeroBitCount, second.value.score)
        }
        var result: [String: Spot] = [:]
        for (index, cell) in best?.value.cells ?? [:] { result[units[index]] = Spot(cell: cell, count: 0) }
        return result
    }
}

enum MetaTFT {
    private struct CompsFile: Decodable {
        struct Results: Decodable { var data: Contents }
        struct Contents: Decodable {
            var cluster_id: Int
            var cluster_details: [String: Lossy<Comp>]
        }
        struct Comp: Decodable {
            struct Overall: Decodable { var count: Int? }
            var units_string: String
            var name_string: String?
            var overall: Overall?
        }
        var results: Results
    }

    private struct CompFile: Decodable {
        struct Results: Decodable {
            var positioning: Positioning?
            var early_options: [String: [Lossy<Early>]]?
        }
        struct Positioning: Decodable { var units: [String: Lossy<Unit>]? }
        struct Unit: Decodable { var positions: [Lossy<Position>] }
        struct Position: Decodable {
            var cell: String
            var count: Int
        }
        struct Early: Decodable {
            var unit_list: String
            var count: Int
            var win: Double?
        }
        var results: Results
    }

    private struct PatchFile: Decodable {
        var patch: String
        var b_patch_version: String?
    }

    /// The TFT patch that is live, written as OP.GG writes it: "19.2b". Riot's Data Dragon doesn't have the letter.
    static func parsePatch(_ data: Data) -> String? {
        guard let file = try? JSONDecoder().decode(PatchFile.self, from: data) else { return nil }
        let patch = file.patch + (file.b_patch_version ?? "")
        // It goes into file names.
        let isPlain = !patch.isEmpty && patch.count <= 12 && patch.allSatisfy { $0.isASCII && ($0.isNumber || $0.isLetter || $0 == ".") }
        return isPlain ? patch : nil
    }

    /// MetaTFT's comps; nil when the answer isn't one (an empty list is no answer either).
    static func parseComps(_ data: Data) -> [MetaTFTComp]? {
        guard let contents = try? JSONDecoder().decode(CompsFile.self, from: data).results.data else { return nil }
        let comps = contents.cluster_details.compactMap { id, entry -> MetaTFTComp? in
            guard let comp = entry.value else { return nil }
            let units = list(comp.units_string, separator: ",")
            guard !units.isEmpty else { return nil }
            return MetaTFTComp(id: id, cluster: contents.cluster_id, units: Set(units),
                               named: Set(list(comp.name_string ?? "", separator: ",")), games: comp.overall?.count ?? 0)
        }
        return comps.isEmpty ? nil : comps.sorted { $0.id < $1.id }
    }

    /// A comp's hexes and earlier boards; nil when the answer has neither.
    static func parseLayout(_ data: Data) -> TFTLayout? {
        guard let results = try? JSONDecoder().decode(CompFile.self, from: data).results else { return nil }
        var spots: [String: [TFTLayout.Spot]] = [:]
        for (key, unit) in results.positioning?.units ?? [:] {
            let cells = (unit.value?.positions ?? []).compactMap(\.value).compactMap { position -> TFTLayout.Spot? in
                guard position.cell.hasPrefix("cell_"), let cell = Int(position.cell.dropFirst(5)),
                      (1...TFTBoard.columns * TFTBoard.rows).contains(cell), position.count > 0 else { return nil }
                return TFTLayout.Spot(cell: cell, count: position.count)
            }
            if !cells.isEmpty { spots[key] = cells }
        }
        var earlier: [TFTBoard] = []
        for level in 4...7 {
            let boards = (results.early_options?[String(level)] ?? []).compactMap(\.value).filter { board in
                // Boards with a training dummy or a round's monster on them aren't ones to copy.
                board.count >= TFTLayout.minimumCount
                    && !["TrainingDummy", "ElderDragon", "BlueGolem"].contains { board.unit_list.contains($0) }
            }
            guard let board = boards.max(by: { $0.count < $1.count }) else { continue }
            let units = list(board.unit_list, separator: "&").enumerated().map { TFTUnit(id: "\($0.offset)-\($0.element)", key: $0.element) }
            if !units.isEmpty { earlier.append(TFTBoard(level: level, units: units, traits: [], roundWinRate: board.win)) }
        }
        return spots.isEmpty && earlier.isEmpty ? nil : TFTLayout(spots: spots, earlier: earlier)
    }

    /// The least two boards must have in common to be the same comp: one unit swapped out of seven or more. A comp
    /// without a match shows no board, because another comp's board would be wrong.
    static let minimumOverlap = 0.75

    /// MetaTFT's comp for one of OP.GG's: the most units in common, then the one named after the unit this comp is
    /// built around (some comps differ only in that), then the most played.
    static func match(_ deck: TFTDeck, in comps: [MetaTFTComp]) -> MetaTFTComp? {
        let units = Set(deck.final.units.map(\.key))
        let carry = deck.final.unitsByImportance.first?.key ?? ""
        func isNamed(_ comp: MetaTFTComp) -> Int { comp.named.contains { $0.hasPrefix(carry) } ? 1 : 0 }
        let candidates = comps.map { comp in
            (comp: comp, overlap: Double(units.intersection(comp.units).count) / Double(max(units.union(comp.units).count, 1)))
        }
        let best = candidates.filter { $0.overlap >= minimumOverlap }.max { first, second in
            (first.overlap, isNamed(first.comp), first.comp.games) < (second.overlap, isNamed(second.comp), second.comp.games)
        }
        return best?.comp
    }

    private static func list(_ text: String, separator: Character) -> [String] {
        text.split(separator: separator).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }
}

/// Reads MetaTFT's two files: the list of comps once, and a comp's own file when that comp is opened. Both are kept
/// for six hours, and a copy up to a week old stands in when MetaTFT doesn't answer, but only within a patch: a new
/// patch asks for everything again. Which patch is live is a file of a hundred bytes, asked for every ten minutes at
/// most while TFT Comps is open.
actor MetaTFTClient {
    static let shared = MetaTFTClient()

    enum MetaTFTError: LocalizedError {
        case unavailable

        var errorDescription: String? { "MetaTFT isn't answering right now" }
    }

    private static let base = "https://api-hc.metatft.com"
    private static let maxAge: TimeInterval = 6 * 3600
    /// How long the live patch is taken for granted.
    private let patchAge: TimeInterval
    private static let patchKey = "metatft-patch"
    private var patch: (date: Date, name: String)?
    private var memory: [String: (date: Date, data: Data)] = [:]
    private var inFlight: [String: Task<Data, Error>] = [:]
    /// After an answer that wasn't one, MetaTFT is left alone until this date.
    private var pausedUntil: Date?

    init(patchAge: TimeInterval = 600) {
        self.patchAge = patchAge
    }

    /// The TFT patch that is live now. Without an answer it is the last one known, or nil if there never was one.
    func livePatch() async -> String? {
        if let patch, Date().timeIntervalSince(patch.date) < patchAge { return patch.name }
        let data = try? await get("tft-stat-api/patch", key: Self.patchKey, maxAge: patchAge) { MetaTFT.parsePatch($0) != nil }
        guard let name = data.flatMap(MetaTFT.parsePatch) else { return patch?.name }
        patch = (Date(), name)
        return name
    }

    func comps() async throws -> [MetaTFTComp] {
        let patch = await livePatch() ?? ""
        let data = try await get("tft-comps-api/comps_data?queue=1100", key: "metatft-\(patch)-comps") { MetaTFT.parseComps($0) != nil }
        guard let comps = MetaTFT.parseComps(data) else { throw MetaTFTError.unavailable }
        return comps
    }

    func layout(_ comp: MetaTFTComp) async throws -> TFTLayout {
        // The id goes into a file name and an address, and is a plain number.
        guard Int(comp.id) != nil else { throw MetaTFTError.unavailable }
        let patch = await livePatch() ?? ""
        let data = try await get("tft-comps-api/comp_details?comp=\(comp.id)&cluster_id=\(comp.cluster)", key: "metatft-\(patch)-comp-\(comp.id)") {
            MetaTFT.parseLayout($0) != nil
        }
        guard let layout = MetaTFT.parseLayout(data) else { throw MetaTFTError.unavailable }
        return layout
    }

    private func get(_ path: String, key: String, maxAge: TimeInterval = maxAge, accepts: @escaping @Sendable (Data) -> Bool) async throws -> Data {
        if let hit = memory[key], Date().timeIntervalSince(hit.date) < maxAge { return hit.data }
        if let kept = DiskCache.read(key: key, maxAge: maxAge), accepts(kept) { return kept }
        if let running = inFlight[key] { return try await running.value }
        let paused = pausedUntil.map { $0 > Date() } ?? false
        let task = Task { () throws -> Data in
            if !paused, let url = URL(string: "\(Self.base)/\(path)") {
                var request = URLRequest(url: url)
                request.timeoutInterval = 15
                let answer = try? await URLSession.shared.data(for: request)
                let http = answer?.1 as? HTTPURLResponse
                if let data = answer?.0, http?.statusCode == 200, accepts(data) {
                    self.keep(data, key: key)
                    return data
                }
                self.pausedUntil = Date().addingTimeInterval(OPGGClient.pause(http?.value(forHTTPHeaderField: "Retry-After")))
            }
            if let kept = DiskCache.read(key: key, maxAge: DiskCache.keptFor), accepts(kept) { return kept }
            throw MetaTFTError.unavailable
        }
        inFlight[key] = task
        defer { inFlight[key] = nil }
        return try await task.value
    }

    private func keep(_ data: Data, key: String) {
        memory = memory.filter { Date().timeIntervalSince($0.value.date) < Self.maxAge }
        memory[key] = (Date(), data)
        DiskCache.write(key: key, data: data)
    }
}
