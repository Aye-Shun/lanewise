import Foundation

/// Writes the common build into League's in-game shop as one Lanewise item set.
///
/// The client's item-set endpoint replaces *all* of a player's sets at once, so the player's
/// existing sets are read and written back as raw JSON (nothing they contain is dropped), with only
/// the set being written (matched by `uid`) replaced. Another Lanewise set, such as a pro build, takes
/// its own uid so it sits beside the common build.
struct ItemSetWriter {
    static let uid = "lanewise-build"
    /// The set's uid before the app was renamed; dropped on write so the old set doesn't linger.
    private static let legacyUID = "recall-build"

    let client: LCUClient

    func apply(_ meta: ChampionMeta, champion: ChampionInfo, position: MetaPosition?, mode: GameMode,
               summonerId: Int) async throws {
        try await apply(Self.itemSet(meta, champion: champion, position: position, mode: mode), summonerId: summonerId)
    }

    /// Writes `set` (from `itemSet(uid:...)`), replacing the one with the same `uid`.
    func apply(_ set: [String: Any], summonerId: Int) async throws {
        // Without a uid there's nothing to match on, and the player's own uid-less sets must stay.
        guard let uid = set["uid"] as? String, !uid.isEmpty else { throw LocalAPIError.noData }
        let path = "/lol-item-sets/v1/item-sets/\(summonerId)/sets"
        // Any read error (even a 404) is thrown: never write back without the player's sets.
        let data = try await client.data(path)
        guard var root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw LocalAPIError.noData
        }

        // If the sets aren't in the shape we expect, don't write: we'd lose the player's sets.
        guard root["itemSets"] == nil || root["itemSets"] is [[String: Any]] else { throw LocalAPIError.noData }
        var sets = root["itemSets"] as? [[String: Any]] ?? []
        sets.removeAll { old in
            let oldUID = old["uid"] as? String
            return oldUID == uid || (oldUID == Self.legacyUID && (old["title"] as? String)?.hasPrefix("Recall: ") == true)
        }
        sets.append(set)
        root["itemSets"] = sets
        root["timestamp"] = Int(Date().timeIntervalSince1970 * 1000)
        try await client.send("PUT", path, json: root)
    }

    static func itemSet(_ meta: ChampionMeta, champion: ChampionInfo, position: MetaPosition?, mode: GameMode) -> [String: Any] {
        let role = mode.isAram ? "ARAM" : position?.label
        return itemSet(uid: uid, title: "Lanewise: \(champion.name)" + (role.map { " (\($0))" } ?? ""), champion: champion, mode: mode, blocks: [
            ("Starter", meta.starter?.items ?? []),
            ("Core build", meta.core?.items ?? []),
            ("Boots", meta.boots?.items ?? []),
            ("4th item options", meta.fourth.prefix(3).compactMap(\.items.first)),
            ("5th item options", meta.fifth.prefix(3).compactMap(\.items.first)),
            ("6th item options", meta.sixth.prefix(3).compactMap(\.items.first)),
        ])
    }

    /// A Lanewise item set with its own `uid`; `blocks` are (title, item ids), empty ones left out.
    static func itemSet(uid: String, title: String, champion: ChampionInfo, mode: GameMode,
                        blocks groups: [(String, [Int])]) -> [String: Any] {
        var blocks: [[String: Any]] = []
        for (name, items) in groups where !items.isEmpty {
            // Repeated items (e.g. two potions) become one entry with a count.
            var counts: [(Int, Int)] = []
            for id in items {
                if let index = counts.firstIndex(where: { $0.0 == id }) { counts[index].1 += 1 } else { counts.append((id, 1)) }
            }
            blocks.append(["type": name, "items": counts.map { ["id": String($0.0), "count": $0.1] }])
        }
        return [
            "uid": uid,
            "title": title,
            "type": "custom",
            "map": "any",
            "mode": "any",
            "sortrank": 0,
            "startedFrom": "blank",
            "associatedChampions": [champion.key],
            "associatedMaps": [mode.isAram ? 12 : 11],
            "preferredItemSlots": [[String: Any]](),
            "blocks": blocks,
        ]
    }
}

/// Sets your two summoner spells in champ select, keeping Flash on the key you use.
struct SpellWriter {
    static let flash = 4

    let client: LCUClient

    func apply(_ spells: [Int], flashOnF: Bool) async throws {
        guard spells.count == 2 else { return }
        var d = spells[0], f = spells[1]
        if (d == Self.flash && flashOnF) || (f == Self.flash && !flashOnF) { swap(&d, &f) }
        try await client.send("PATCH", "/lol-champ-select/v1/session/my-selection", json: ["spell1Id": d, "spell2Id": f])
    }
}
