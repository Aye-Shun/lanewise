import SwiftUI

/// TFT Comps: three lists on the left (OP.GG's meta comps, the set's units, the items) with a search field, and the
/// chosen comp's board, the chosen unit's item builds or the chosen item's holders on the right. A reference to read
/// before and between games: it is the same for everyone, it never reads a TFT game, and it gives no advice during one.
struct TFTView: View {
    @Environment(Navigation.self) private var navigation
    private let store = TFTStore.shared

    static let listWidth: CGFloat = 320
    /// How often an open screen asks again for what didn't arrive.
    private static let retries = 5

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                tabs
                searchField
                caption
                Rectangle().fill(Palette.separator).frame(height: 1)
                list
            }
            .frame(width: Self.listWidth)
            Rectangle().fill(Palette.separator).frame(width: 1)
            page.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .task {
            await store.ensure()
            // While the screen is open: ask again for what didn't arrive (the recipes, one of Riot's files), and look
            // for a new patch.
            var tries = 0
            while !Task.isCancelled {
                let isRetry = !store.isComplete && tries < Self.retries
                if isRetry { tries += 1 }
                try? await Task.sleep(for: .seconds((isRetry ? TFTStore.retryAfter : store.patchCheck) + 5))
                if Task.isCancelled { break }
                await store.ensure()
            }
        }
        .onChange(of: navigation.tftTab) { _, _ in navigation.tftQuery = "" }
    }

    // MARK: - What the lists hold

    private var decks: [TFTDeck] { store.decks?.value ?? [] }
    private var shownDecks: [TFTDeck] { TFTSearch.decks(decks, query: navigation.tftQuery, statics: store.statics) }

    private var units: [TFTStatic.Unit] { store.statics.units }
    private var shownUnits: [TFTStatic.Unit] {
        let words = TFTSearch.terms(navigation.tftQuery)
        return words.isEmpty ? units : units.filter { TFTSearch.matches($0.name, words) }
    }

    private var items: [TFTItem] { store.recipes?.value?.catalog ?? [] }
    private var shownItems: [TFTItem] {
        let words = TFTSearch.terms(navigation.tftQuery)
        return words.isEmpty ? items : items.filter { TFTSearch.matches($0.name, words) }
    }

    /// The comp that's open: the one clicked, or the top of the list (of a search's matches).
    private var currentDeck: TFTDeck? {
        decks.first { $0.id == navigation.selectedDeck } ?? shownDecks.first ?? decks.first
    }

    /// The unit that's open. One opened from a comp that Riot's file doesn't list still gets its page.
    private var currentUnit: TFTStatic.Unit? {
        if let key = navigation.selectedTFTUnit {
            return units.first { $0.id == key }
                ?? TFTStatic.Unit(id: key, name: store.statics.championName(key), cost: store.statics.champions[key]?.cost ?? 0)
        }
        return shownUnits.first ?? units.first
    }

    private var currentItem: String? {
        navigation.selectedTFTItem ?? shownItems.first?.id ?? items.first?.id
    }

    // MARK: - List

    private var tabs: some View {
        @Bindable var navigation = navigation
        return Picker("List", selection: $navigation.tftTab) {
            ForEach(TFTTab.allCases) { tab in
                Text(tab.title).tag(tab)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .padding(.horizontal, 12)
        .padding(.top, 10)
        .padding(.bottom, 8)
    }

    private var searchPrompt: String {
        switch navigation.tftTab {
        case .comps: "Search comps, units or traits"
        case .units: "Search units"
        case .items: "Search items"
        }
    }

    private var searchField: some View {
        @Bindable var navigation = navigation
        return HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").font(.system(size: 12)).foregroundStyle(Palette.secondaryLabel)
            TextField(searchPrompt, text: $navigation.tftQuery)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .onSubmit { openFirstMatch() }
            if !navigation.tftQuery.isEmpty {
                Button {
                    navigation.tftQuery = ""
                } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 12)).foregroundStyle(Palette.secondaryLabel)
                }
                .buttonStyle(.plain)
                .help("Clear the search")
                .accessibilityLabel("Clear the search")
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 26)
        .background(Palette.group, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .padding(.horizontal, 12)
    }

    /// Return in the search field opens the first match.
    private func openFirstMatch() {
        switch navigation.tftTab {
        case .comps: if let deck = shownDecks.first { navigation.selectedDeck = deck.id }
        case .units: if let unit = shownUnits.first { navigation.selectedTFTUnit = unit.id }
        case .items: if let item = shownItems.first { navigation.selectedTFTItem = item.id }
        }
    }

    /// "12 of 31 comps" on the left, and for the comps the games and the patch behind OP.GG's numbers on the right.
    private var caption: some View {
        let searching = !TFTSearch.terms(navigation.tftQuery).isEmpty
        let counts: (shown: Int, all: Int, noun: String)
        switch navigation.tftTab {
        case .comps: counts = (shownDecks.count, decks.count, "comps")
        case .units: counts = (shownUnits.count, units.count, "units")
        case .items: counts = (shownItems.count, items.count, "items")
        }
        return HStack {
            Text(searching ? "\(counts.shown) of \(counts.all) \(counts.noun)" : "\(counts.all) \(counts.noun)")
            Spacer()
            if navigation.tftTab == .comps {
                let facts = [store.sampleGames.map { "\(Format.compact($0)) games" }, store.patch.map { "Patch \($0)" }]
                Text(facts.compactMap { $0 }.joined(separator: " · "))
            }
        }
        .font(.system(size: 11))
        .monospacedDigit()
        .foregroundStyle(Palette.secondaryLabel)
        .padding(.horizontal, 12)
        .frame(height: 28)
    }

    @ViewBuilder private var list: some View {
        switch navigation.tftTab {
        case .comps: compList
        case .units: unitList
        case .items: itemList
        }
    }

    @ViewBuilder private var compList: some View {
        switch store.decks {
        case .loaded(let all)? where !all.isEmpty:
            let shown = shownDecks
            if shown.isEmpty {
                noMatch("No comp has “\(typed)” in its name, its units or its traits.")
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(shown.enumerated()), id: \.element.id) { index, deck in
                            TFTDeckRow(deck: deck, statics: store.statics, selected: deck.id == currentDeck?.id)
                                .background(index.isMultiple(of: 2) ? Color.clear : Palette.groupAlt.opacity(0.5))
                                .contentShape(Rectangle())
                                .onTapGesture { navigation.selectedDeck = deck.id }
                                .accessibilityAddTraits(.isButton)
                        }
                    }
                    .padding(.bottom, 8)
                }
            }
        case .failed(let message)?:
            note(message, symbol: "exclamationmark.circle")
        case .loaded?:
            note("OP.GG lists no comps right now.", symbol: "exclamationmark.circle")
        default:
            loading("Loading comps…")
        }
    }

    @ViewBuilder private var unitList: some View {
        if units.isEmpty {
            if store.isLoading {
                loading("Loading units…")
            } else {
                note("Riot's list of units couldn't be loaded.", symbol: "exclamationmark.circle")
            }
        } else {
            let shown = shownUnits
            if shown.isEmpty {
                noMatch("No unit is called “\(typed)”.")
            } else {
                let costs: [Int] = Array(Set(shown.map(\.cost))).sorted()
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(costs, id: \.self) { cost in
                            sectionTitle("\(cost) cost", color: TFTStyle.cost(cost))
                            ForEach(shown.filter { $0.cost == cost }) { unit in
                                TFTUnitRow(unit: unit, statics: store.statics, selected: unit.id == currentUnit?.id)
                                    .contentShape(Rectangle())
                                    .onTapGesture { navigation.selectedTFTUnit = unit.id }
                                    .accessibilityAddTraits(.isButton)
                            }
                        }
                    }
                    .padding(.bottom, 8)
                }
            }
        }
    }

    @ViewBuilder private var itemList: some View {
        switch store.recipes {
        case .loaded?:
            let shown = shownItems
            if shown.isEmpty {
                noMatch(items.isEmpty ? "OP.GG lists no items right now." : "No item is called “\(typed)”.")
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(TFTItemCategory.allCases) { category in
                            let group = shown.filter { $0.category == category }
                            if !group.isEmpty {
                                sectionTitle(category.title, color: Palette.secondaryLabel)
                                ForEach(group) { item in
                                    TFTItemRow(item: item, statics: store.statics, selected: item.id == currentItem)
                                        .contentShape(Rectangle())
                                        .onTapGesture { navigation.selectedTFTItem = item.id }
                                        .accessibilityAddTraits(.isButton)
                                }
                            }
                        }
                    }
                    .padding(.bottom, 8)
                }
            }
        case .failed(let message)?:
            note(message, symbol: "exclamationmark.circle")
        default:
            loading("Loading items…")
        }
    }

    private var typed: String { navigation.tftQuery.trimmingCharacters(in: .whitespaces) }

    private func sectionTitle(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(color)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12)
            .padding(.top, 10)
            .padding(.bottom, 4)
            .accessibilityAddTraits(.isHeader)
    }

    private func loading(_ text: String) -> some View {
        VStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text(text).font(.system(size: 12)).foregroundStyle(Palette.secondaryLabel)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private func noMatch(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(Palette.secondaryLabel)
            .multilineTextAlignment(.center)
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private func note(_ text: String, symbol: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: 20)).foregroundStyle(Palette.secondaryLabel)
            Text(text).font(.system(size: 12)).foregroundStyle(Palette.secondaryLabel).multilineTextAlignment(.center)
            // Asks now, whatever the wait after a failed load.
            Button("Try Again") { Task { await store.ensure(force: true) } }.controlSize(.small)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    // MARK: - Page

    @ViewBuilder private var page: some View {
        switch navigation.tftTab {
        case .comps:
            if let deck = currentDeck {
                TFTDeckPage(base: deck, layout: store.layouts[deck.id], statics: store.statics, recipes: store.recipes?.value)
                    .task(id: deck.id + store.edition) { await store.ensureLayout(deck) }
                    // A different comp starts at the top, on its final board.
                    .id(deck.id)
            } else if case .failed? = store.decks {
                ContentUnavailableView("Comps Unavailable", systemImage: "hexagon",
                                       description: Text("OP.GG's TFT comps couldn't be loaded. Lanewise tries again in a moment."))
            } else {
                ContentUnavailableView("TFT Comps", systemImage: "hexagon",
                                       description: Text("Boards, items and traits of the comps that are doing well, from OP.GG and MetaTFT."))
            }
        case .units:
            if let unit = currentUnit {
                TFTUnitPage(unit: unit, statics: store.statics, recipes: store.recipes?.value, decks: decks)
                    .id(unit.id)
            } else {
                ContentUnavailableView("Units", systemImage: "hexagon",
                                       description: Text("The items each unit ends games with most, from OP.GG."))
            }
        case .items:
            if let item = currentItem {
                TFTItemPage(id: item, entry: store.recipes?.value?.entry(item), statics: store.statics, recipes: store.recipes?.value, decks: decks)
                    .id(item)
            } else {
                ContentUnavailableView("Items", systemImage: "hexagon",
                                       description: Text("What each item does, what it is built from and which units hold it most, from OP.GG."))
            }
        }
    }
}

/// A pointy-top hexagon, like a hex of the TFT board.
struct Hexagon: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + rect.height * 0.25))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + rect.height * 0.75))
        path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + rect.height * 0.75))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + rect.height * 0.25))
        path.closeSubpath()
        return path
    }
}

enum TFTStyle {
    /// A unit's cost, as the colour the game gives it. The cost is always written out as well.
    static func cost(_ cost: Int?) -> Color {
        switch cost ?? 0 {
        case 1: Color(light: 0x6B6560, dark: 0xA19D9A)
        case 2: Color(light: 0x12783F, dark: 0x3DDC84)
        case 3: Color(light: 0x2F5BD3, dark: 0x7AA7FF)
        case 4: Color(light: 0x8A3FC4, dark: 0xD08BFF)
        case 5: Color(light: 0x8A6400, dark: 0xF2C14E)
        default: Color(light: 0xB25000, dark: 0xFFB340)
        }
    }

    /// A trait's tier: bronze, silver, gold, then the rarer ones; grey when only its being active is known. The count is
    /// always written out as well.
    static func trait(_ style: Int?) -> Color {
        guard let style else { return Color(light: 0x5E6B78, dark: 0x8A96A3) }
        return switch style {
        case 1: Color(light: 0x8F4F2A, dark: 0xD4895A)
        case 2: Color(light: 0x5E6B78, dark: 0xB8C4CF)
        case 3: Color(light: 0x8A6400, dark: 0xF2C14E)
        case 4: Color(light: 0x8A3FC4, dark: 0xD08BFF)
        case 5: Color(light: 0xB42318, dark: 0xFF7A7A)
        default: Palette.tertiaryLabel
        }
    }

    static func traitTier(_ style: Int?) -> String {
        guard let style else { return "Active" }
        return switch style {
        case 1: "Bronze"
        case 2: "Silver"
        case 3: "Gold"
        case 4: "Prismatic"
        case 5: "Unique"
        default: "Not active"
        }
    }

    static func tier(_ tier: String?) -> Color {
        switch tier?.uppercased() {
        case "OP": Color(light: 0xB42318, dark: 0xFF7A7A)
        case "S": Color(light: 0x8A6400, dark: 0xF2C14E)
        case "A": Color(light: 0x12783F, dark: 0x3DDC84)
        case "B": Color(light: 0x2F5BD3, dark: 0x7AA7FF)
        default: Palette.secondaryLabel
        }
    }
}

/// "OP", "S", "A": OP.GG's tier for a comp, as a small tag.
struct TFTTierTag: View {
    let tier: String?

    var body: some View {
        Text(tier ?? "–")
            .font(.system(size: 11, weight: .bold))
            .foregroundStyle(TFTStyle.tier(tier))
            .frame(width: 30, height: 20)
            .background(TFTStyle.tier(tier).opacity(0.15), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
            .accessibilityLabel("Tier \(tier ?? "unknown")")
    }
}

/// A unit's portrait in a hex, ringed in its cost colour.
struct TFTUnitIcon: View {
    let key: String
    let statics: TFTStatic
    var size: CGFloat = 30

    var body: some View {
        RemoteImage(url: statics.championIcon(key), shape: .rounded(0), crop: 1.1)
            .frame(width: size, height: size * 1.12)
            .clipShape(Hexagon())
            .overlay(Hexagon().stroke(TFTStyle.cost(statics.champions[key]?.cost), lineWidth: max(size / 18, 1.5)))
            .help(statics.championName(key))
    }
}

struct TFTItemIcon: View {
    let key: String
    let statics: TFTStatic
    var size: CGFloat = 24
    var detail: String?

    var body: some View {
        RemoteImage(url: statics.itemIcon(key), shape: .rounded(size * 0.18))
            .frame(width: size, height: size)
            .help(detail.map { "\(statics.itemName(key))\n\($0)" } ?? statics.itemName(key))
            .accessibilityLabel(statics.itemName(key))
    }
}

private struct TFTDeckRow: View {
    let deck: TFTDeck
    let statics: TFTStatic
    let selected: Bool

    var body: some View {
        HStack(spacing: 10) {
            TFTTierTag(tier: deck.tier)
            VStack(alignment: .leading, spacing: 3) {
                Text(deck.name).font(.system(size: 13, weight: selected ? .semibold : .regular)).lineLimit(1)
                HStack(spacing: 3) {
                    ForEach(deck.final.unitsByImportance.prefix(4)) { unit in
                        TFTUnitIcon(key: unit.key, statics: statics, size: 20)
                    }
                }
            }
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 1) {
                Text(deck.avgPlacement.map { String(format: "%.2f", $0) } ?? "—").font(.numeral(13, .regular))
                Text("avg place").font(.system(size: 10)).foregroundStyle(Palette.secondaryLabel)
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 58)
        .background(selected ? Color.accentColor.opacity(0.18) : .clear)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - A comp's page

private struct TFTDeckPage: View {
    @Environment(Navigation.self) private var navigation
    private let deck: TFTDeck
    private let layout: MetaLoad<TFTLayout?>?
    private let statics: TFTStatic
    private let recipes: TFTRecipes?
    /// Which of the comp's earlier boards is shown; nil is the final one.
    @State private var earlier: Int?

    init(base: TFTDeck, layout: MetaLoad<TFTLayout?>?, statics: TFTStatic, recipes: TFTRecipes?) {
        deck = layout?.value.flatMap { $0 }.map(base.adding) ?? base
        self.layout = layout
        self.statics = statics
        self.recipes = recipes
    }

    var body: some View {
        let board = earlier.flatMap { deck.earlier.indices.contains($0) ? deck.earlier[$0] : nil } ?? deck.final
        DetailPage {
            header
            boardSection(board)
            unitsSection(board)
            if !board.traits.isEmpty { traitsSection(board) }
            if let recipes, !recipes.isEmpty {
                TFTRecipeSheet(recipes: recipes, statics: statics)
            }
        }
    }

    private var header: some View {
        let carries = deck.final.unitsByImportance.filter(\.isCore).map { statics.championName($0.key) }
        return InsetSection("Comp", trailing: deck.games.map { "\(Format.grouped($0)) games" },
                            footer: "From OP.GG, the same for everyone. A reference for before and between games: Lanewise never reads a TFT game and gives no advice during one.") {
            InsetRow(minHeight: 52) {
                TFTTierTag(tier: deck.tier)
                VStack(alignment: .leading, spacing: 1) {
                    Text(deck.name).font(.system(size: 17, weight: .semibold)).lineLimit(1)
                    if !carries.isEmpty {
                        Text("Built around \(ListFormatter.localizedString(byJoining: carries))")
                            .font(.system(size: 11))
                            .foregroundStyle(Palette.secondaryLabel)
                            .lineLimit(1)
                    }
                }
            }
            RowDivider(inset: 0)
            InfoStrip(cells: [
                .init(value: AnyView(Text(deck.avgPlacement.map { String(format: "%.2f", $0) } ?? "—").font(.numeral(17))), label: "Average place"),
                .init(value: AnyView(Text(Format.percent(deck.top4Rate)).font(.numeral(17))), label: "Top 4"),
                .init(value: AnyView(Text(Format.percent(deck.winRate)).font(.numeral(17))), label: "First place"),
                .init(value: AnyView(Text(Format.percent1(deck.pickRate)).font(.numeral(17))), label: "Played"),
            ])
        }
    }

    private func boardSection(_ board: TFTBoard) -> some View {
        InsetSection("Board", trailing: board.roundWinRate.map { "Wins \(Format.percent($0)) of its rounds" },
                     footer: boardFooter(board),
                     accessory: {
            if !deck.earlier.isEmpty {
                Picker("Stage", selection: $earlier) {
                    ForEach(deck.earlier.indices, id: \.self) { index in
                        Text(deck.earlier[index].level.map { "Level \($0)" } ?? "Early").tag(Int?.some(index))
                    }
                    Text("Final").tag(Int?.none)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.small)
                .fixedSize()
            }
        }) {
            if board.hasPositions {
                TFTBoardView(board: board, statics: statics)
                    .padding(.vertical, 14)
                    .frame(maxWidth: .infinity)
            } else {
                InsetRow {
                    Image(systemName: "hexagon").font(.system(size: 13)).foregroundStyle(Palette.secondaryLabel)
                    Text(missingBoard(board))
                        .font(.system(size: 13))
                        .foregroundStyle(Palette.secondaryLabel)
                }
            }
        }
    }

    /// What the board section says instead of a board.
    private func missingBoard(_ board: TFTBoard) -> String {
        if board.level != nil { return "MetaTFT gives the units for this level, not where they stand." }
        return switch layout {
        case .loaded(.some): "MetaTFT has no usual positions for these units."
        case .loaded(.none): "MetaTFT has no comp close enough to this one, so there is no board to show."
        case .failed: "MetaTFT, where the boards come from, isn't answering. Lanewise asks again when you reopen this comp."
        case .loading, nil: "Loading the board from MetaTFT…"
        }
    }

    private func boardFooter(_ board: TFTBoard) -> String? {
        var parts: [String] = []
        if board.hasPositions {
            parts.append("The front row is at the top, the way your side of the board looks in game. A ring marks the units the comp is built around.")
            let unplaced = board.units.filter { $0.x == nil }.map { statics.championName($0.key) }
            if !unplaced.isEmpty { parts.append("No usual position for \(ListFormatter.localizedString(byJoining: unplaced)).") }
        }
        if layout?.value.flatMap({ $0 }) != nil {
            parts.append(board.level == nil ? "Where players most often put each unit, from MetaTFT."
                                            : "The board played most at this level on the way to this comp, from MetaTFT.")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    private func unitsSection(_ board: TFTBoard) -> some View {
        InsetSection(board.level == nil ? "Units and items" : "Units", trailing: "\(board.units.count) units",
                     footer: "Click a unit for the items it is given most, or an item for the units that hold it most.") {
            ForEach(Array(board.unitsByImportance.enumerated()), id: \.element.id) { index, unit in
                if index > 0 { RowDivider(inset: 52) }
                InsetRow(minHeight: 46) {
                    TFTUnitIcon(key: unit.key, statics: statics, size: 34)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(statics.championName(unit.key)).font(.system(size: 13, weight: unit.isCore ? .semibold : .regular))
                        Text(Self.detail(unit, statics)).font(.system(size: 11)).foregroundStyle(Palette.secondaryLabel)
                    }
                    Spacer()
                    HStack(spacing: 5) {
                        ForEach(Array(unit.items.enumerated()), id: \.offset) { _, item in
                            TFTItemIcon(key: item, statics: statics, size: 28, detail: recipes?.descriptions[item])
                                .onTapGesture { navigation.showTFTItem(item) }
                        }
                    }
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(Palette.tertiaryLabel)
                }
                .contentShape(Rectangle())
                .onTapGesture { navigation.showTFTUnit(unit.key) }
                .accessibilityElement(children: .combine)
                .accessibilityLabel(Self.spoken(unit, statics))
                .accessibilityAddTraits(.isButton)
            }
        }
    }

    /// "4 cost · 2 stars · items first" for a carry.
    private static func detail(_ unit: TFTUnit, _ statics: TFTStatic) -> String {
        var parts: [String] = []
        if let cost = statics.champions[unit.key]?.cost { parts.append("\(cost) cost") }
        if let stars = unit.stars { parts.append(String(repeating: "★", count: max(min(stars, 4), 1))) }
        if let priority = unit.priority {
            parts.append(priority == 1 ? "items first" : "items \(ordinal(priority))")
        } else if unit.isCore {
            parts.append("core")
        }
        return parts.joined(separator: " · ")
    }

    private static func ordinal(_ number: Int) -> String {
        switch number {
        case 2: "second"
        case 3: "third"
        default: "after that"
        }
    }

    private static func spoken(_ unit: TFTUnit, _ statics: TFTStatic) -> String {
        var text = statics.championName(unit.key)
        if let stars = unit.stars { text += ", \(stars) stars" }
        if !unit.items.isEmpty { text += ", with " + unit.items.map(statics.itemName).joined(separator: ", ") }
        return text
    }

    private func traitsSection(_ board: TFTBoard) -> some View {
        InsetSection("Traits", trailing: "\(board.traits.filter(\.isActive).count) active") {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 132), spacing: 8, alignment: .leading)], alignment: .leading, spacing: 8) {
                ForEach(board.traits) { trait in
                    HStack(spacing: 6) {
                        RemoteImage(url: statics.traitIcon(trait.key), shape: .rounded(0))
                            .frame(width: 14, height: 14)
                            .padding(5)
                            .background(TFTStyle.trait(trait.style).opacity(trait.isActive ? 0.85 : 0.25), in: Hexagon())
                        Text("\(trait.units)").font(.numeral(13)).foregroundStyle(trait.isActive ? Palette.label : Palette.secondaryLabel)
                        Text(statics.traitName(trait.key))
                            .font(.system(size: 13))
                            .foregroundStyle(trait.isActive ? Palette.label : Palette.secondaryLabel)
                            .lineLimit(1)
                    }
                    .help("\(statics.traitName(trait.key)): \(TFTStyle.traitTier(trait.style).lowercased())")
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(trait.units) \(statics.traitName(trait.key)), \(TFTStyle.traitTier(trait.style))")
                }
            }
            .padding(10)
        }
    }
}

/// The four rows of seven hexes, front row on top, every other row shifted half a hex like the game's board.
private struct TFTBoardView: View {
    let board: TFTBoard
    let statics: TFTStatic

    private static let hex: CGFloat = 50
    private static let gap: CGFloat = 4

    var body: some View {
        let height = Self.hex * 1.12
        VStack(alignment: .leading, spacing: Self.gap - height * 0.25) {
            // Row 4 is the front row; rows 3 and 1 sit half a hex to the right.
            ForEach([4, 3, 2, 1], id: \.self) { row in
                HStack(spacing: Self.gap) {
                    ForEach(1...TFTBoard.columns, id: \.self) { column in
                        cell(board.unit(x: column, y: row))
                    }
                }
                .padding(.leading, row % 2 == 1 ? (Self.hex + Self.gap) / 2 : 0)
            }
        }
        .padding(.trailing, (Self.hex + Self.gap) / 2)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Board")
    }

    @ViewBuilder private func cell(_ unit: TFTUnit?) -> some View {
        let height = Self.hex * 1.12
        if let unit {
            let cost = TFTStyle.cost(statics.champions[unit.key]?.cost)
            RemoteImage(url: statics.championIcon(unit.key), shape: .rounded(0), crop: 1.1)
                .frame(width: Self.hex, height: height)
                .clipShape(Hexagon())
                .overlay(Hexagon().stroke(cost, lineWidth: unit.isCore ? 3.5 : 2))
                .overlay(alignment: .top) {
                    if let stars = unit.stars, stars > 1 {
                        Text(String(repeating: "★", count: min(stars, 4)))
                            .font(.system(size: 8, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 3)
                            .background(Color.black.opacity(0.7), in: Capsule())
                            .offset(y: 3)
                    }
                }
                .overlay(alignment: .bottom) {
                    if !unit.items.isEmpty {
                        HStack(spacing: 1) {
                            ForEach(Array(unit.items.prefix(3).enumerated()), id: \.offset) { _, item in
                                RemoteImage(url: statics.itemIcon(item), shape: .rounded(2)).frame(width: 13, height: 13)
                            }
                        }
                        .padding(1)
                        .background(Color.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 3, style: .continuous))
                        .offset(y: -2)
                    }
                }
                .help(tooltip(unit))
                .accessibilityLabel(tooltip(unit))
        } else {
            Hexagon()
                .fill(Palette.groupAlt)
                .overlay(Hexagon().stroke(Palette.separator, lineWidth: 1))
                .frame(width: Self.hex, height: height)
                .accessibilityHidden(true)
        }
    }

    private func tooltip(_ unit: TFTUnit) -> String {
        var text = statics.championName(unit.key)
        if let stars = unit.stars { text += " " + String(repeating: "★", count: max(min(stars, 4), 1)) }
        if !unit.items.isEmpty { text += ": " + unit.items.map(statics.itemName).joined(separator: ", ") }
        return text
    }
}

/// What two components make: pick one along the top and one down the side.
private struct TFTRecipeSheet: View {
    let recipes: TFTRecipes
    let statics: TFTStatic

    private static let cell: CGFloat = 30

    var body: some View {
        InsetSection("Item recipes", footer: "One component from the top and one from the side make the item where they meet. Hover an item for what it does. Spatula and Frying Pan make emblems instead.") {
            Grid(horizontalSpacing: 5, verticalSpacing: 5) {
                GridRow {
                    Color.clear.frame(width: Self.cell, height: Self.cell)
                    ForEach(recipes.components, id: \.self) { component in
                        TFTItemIcon(key: component, statics: statics, size: Self.cell).opacity(0.85)
                    }
                }
                ForEach(recipes.components, id: \.self) { row in
                    GridRow {
                        TFTItemIcon(key: row, statics: statics, size: Self.cell).opacity(0.85)
                        ForEach(recipes.components, id: \.self) { column in
                            if let item = recipes.item(row, column) {
                                TFTItemIcon(key: item, statics: statics, size: Self.cell, detail: recipes.descriptions[item])
                            } else {
                                Color.clear.frame(width: Self.cell, height: Self.cell)
                            }
                        }
                    }
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity)
        }
    }
}
