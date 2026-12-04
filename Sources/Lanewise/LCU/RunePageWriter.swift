import Foundation

/// Writes one app-owned rune page ("Lanewise: <champion>") and selects it. It only runs after the
/// user turns on a switch for it or clicks Apply (or Use these runes and items).
struct RunePageWriter {
    enum WriteError: LocalizedError {
        case incompletePage
        case noFreeSlot
        case notSelected(String)

        var errorDescription: String? {
            switch self {
            case .incompletePage: "This rune page is missing runes, so it wasn't applied."
            case .noFreeSlot: "No free rune page slot. Delete a page in League, or turn on “Replace one of my rune pages when none is free” in Settings."
            case .notSelected(let name): "League added “\(name)” but kept another page selected. Pick it in League's rune page menu."
            }
        }
    }

    static let namePrefix = "Lanewise: "
    /// The prefix before the rename: only the page whose id was saved back then is still taken for Lanewise's.
    private static let legacyNamePrefix = "Recall: "
    private static let pageIDKey = "runePageID"

    let client: LCUClient
    /// The player's setting: with no free slot, one of their own pages makes way (see `pageToTakeOver`).
    var takesOverWhenFull = false
    /// What asked for the page ("lock-in", "Apply to Client"), for the diagnostics log.
    var source = "Apply to Client"

    func apply(_ page: OPRunePage, championName: String) async throws {
        guard page.isComplete, let primary = page.primaryPageId, let secondary = page.secondaryPageId else {
            throw WriteError.incompletePage
        }
        // What each step found, for the diagnostics log: counts and League's answers, never a page's name.
        var steps: [String] = []
        defer { ActivityLog.shared.record("Rune import (\(source)): " + steps.joined(separator: "; ")) }

        // Every page Lanewise made goes, so the new one always has its slot. They are known by their name, not by an
        // id kept on this Mac: that id is one account's, and after signing in to another account it matched nothing,
        // so Lanewise's page there was never replaced and, with the slots full, the import was refused.
        let listed = try? await client.get("/lol-perks/v1/pages", as: [LCUPerkPage].self)
        let pages = listed ?? []
        let own = Self.ownPages(pages, savedID: UserDefaults.standard.object(forKey: Self.pageIDKey) as? Int)
        steps.append(listed == nil ? "pages not read" : Self.census(pages, own: own.count))
        var removed = 0
        for old in own {
            if (try? await client.send("DELETE", "/lol-perks/v1/pages/\(old.id)")) != nil { removed += 1 }
        }
        if !own.isEmpty { steps.append("removed \(removed) of Lanewise's") }
        if removed == 0 {
            let inventory = try? await client.get("/lol-perks/v1/inventory", as: LCUPerkInventory.self)
            steps.append("free slot: \(inventory?.canAddCustomPage.map { $0 ? "yes" : "no" } ?? "not reported")")
            if inventory?.canAddCustomPage == false {
                // No slot, and no page of Lanewise's to replace. With the player's say-so one of their pages makes
                // way: once, since the page that takes its place is Lanewise's and is the one replaced from then on.
                guard takesOverWhenFull else {
                    steps.append("replacing one of your pages is off: refused")
                    throw WriteError.noFreeSlot
                }
                let selected = (try? await client.get("/lol-perks/v1/currentpage", as: LCUPerkPage.self))?.id
                guard let taken = Self.pageToTakeOver(pages, selectedID: selected) else {
                    steps.append("no page of yours can be replaced")
                    throw WriteError.noFreeSlot
                }
                guard (try? await client.send("DELETE", "/lol-perks/v1/pages/\(taken.id)")) != nil else {
                    steps.append("League refused to remove your page")
                    throw WriteError.noFreeSlot
                }
                steps.append(taken.id == selected ? "replaced your selected page" : "replaced your first page (the selected one can't be removed)")
            }
        }

        let name = String((Self.namePrefix + championName).prefix(25)) // the client's name limit
        let body: [String: Any] = [
            "name": name,
            "primaryStyleId": primary,
            "subStyleId": secondary,
            "selectedPerkIds": page.allPerkIDs,
            "current": true,
        ]
        let created: Data
        do {
            created = try await client.send("POST", "/lol-perks/v1/pages", json: body)
        } catch {
            steps.append("create failed: \(ActivityLog.scrub(error.localizedDescription, champion: championName))")
            throw error
        }
        guard let made = try? JSONDecoder().decode(LCUPerkPage.self, from: created) else {
            steps.append("created, but League's answer couldn't be read")
            return
        }
        steps.append("created")
        UserDefaults.standard.set(made.id, forKey: Self.pageIDKey)

        // "current" asks League to select the page. Whether it did is read back, and if another page is still
        // selected League is told once more; if that doesn't take either, the player hears about it instead of
        // loading in with the wrong runes.
        guard let current = try? await client.get("/lol-perks/v1/currentpage", as: LCUPerkPage.self) else {
            steps.append("League didn't say which page is selected")
            return
        }
        guard current.id != made.id else {
            steps.append("selected")
            return
        }
        let asked = (try? await client.send("PUT", "/lol-perks/v1/currentpage", json: made.id)) != nil
        try? await Task.sleep(for: .milliseconds(400))
        if let after = try? await client.get("/lol-perks/v1/currentpage", as: LCUPerkPage.self), after.id != made.id {
            steps.append("another page stayed selected, also after asking again\(asked ? "" : " (League refused)")")
            throw WriteError.notSelected(name)
        }
        steps.append("selected after asking again")
    }

    /// "5 pages (1 Lanewise's, 2 yours, 2 presets)".
    static func census(_ pages: [LCUPerkPage], own: Int) -> String {
        let removable = pages.filter { $0.isDeletable != false }.count
        return "\(pages.count) pages (\(own) Lanewise's, \(removable - own) yours, \(pages.count - removable) presets)"
    }

    /// Whether `apply` has somewhere to put the page: a page of Lanewise's own (it gets replaced), a free slot, or,
    /// when the player allows it, one of their pages. True when the client doesn't say, so nobody is warned on a guess.
    func hasRoom() async -> Bool {
        let pages = (try? await client.get("/lol-perks/v1/pages", as: [LCUPerkPage].self)) ?? []
        if !Self.ownPages(pages, savedID: UserDefaults.standard.object(forKey: Self.pageIDKey) as? Int).isEmpty { return true }
        if takesOverWhenFull, Self.pageToTakeOver(pages, selectedID: nil) != nil { return true }
        guard let inventory = try? await client.get("/lol-perks/v1/inventory", as: LCUPerkInventory.self) else { return true }
        return inventory.canAddCustomPage != false
    }

    /// The pages `apply` replaces: the ones named "Lanewise: …" that League lets be deleted, on whichever account
    /// they were made, and the page saved under the app's earlier name.
    static func ownPages(_ pages: [LCUPerkPage], savedID: Int?) -> [LCUPerkPage] {
        pages.filter { page in
            guard page.isDeletable != false, let name = page.name else { return false }
            return name.hasPrefix(namePrefix) || (page.id == savedID && name.hasPrefix(legacyNamePrefix))
        }
    }

    /// The page that makes way when no slot is free and the player allows it: the one they have selected, or, when
    /// that is one of League's presets (they can't be removed and take no slot), the first of their own.
    static func pageToTakeOver(_ pages: [LCUPerkPage], selectedID: Int?) -> LCUPerkPage? {
        let removable = pages.filter { $0.isDeletable != false }
        return removable.first { $0.id == selectedID } ?? removable.first
    }
}
