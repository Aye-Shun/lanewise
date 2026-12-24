import SwiftUI

// The Units and Items lists of TFT Comps, and the page of a unit and of an item. Like the comps, all of it is static:
// OP.GG's counts over everyone's games, the same for every player, with nothing read from a TFT game.

enum TFTCopy {
    static let reference = "From OP.GG, counted over everyone's games and the same for everyone. A reference for before and between games: Lanewise never reads a TFT game and gives no advice during one."

    /// "41%", or "under 1%" for a sliver.
    static func share(_ value: Double?) -> String {
        guard let value else { return "—" }
        return value < 0.005 ? "under 1%" : Format.percent(value)
    }

    static func placement(_ value: Double?) -> String {
        value.map { String(format: "%.2f", $0) } ?? "—"
    }
}

struct TFTUnitRow: View {
    let unit: TFTStatic.Unit
    let statics: TFTStatic
    let selected: Bool

    var body: some View {
        HStack(spacing: 10) {
            TFTUnitIcon(key: unit.id, statics: statics, size: 26)
            Text(unit.name).font(.system(size: 13, weight: selected ? .semibold : .regular)).lineLimit(1)
            Spacer(minLength: 4)
        }
        .padding(.horizontal, 12)
        .frame(height: 38)
        .background(selected ? Color.accentColor.opacity(0.18) : .clear)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(unit.name), \(unit.cost) cost")
    }
}

struct TFTItemRow: View {
    let item: TFTItem
    let statics: TFTStatic
    let selected: Bool

    var body: some View {
        HStack(spacing: 10) {
            TFTItemIcon(key: item.id, statics: statics, size: 26)
            Text(item.name).font(.system(size: 13, weight: selected ? .semibold : .regular)).lineLimit(1)
            Spacer(minLength: 4)
            // What it is built from.
            HStack(spacing: 2) {
                ForEach(Array(item.parts.enumerated()), id: \.offset) { _, part in
                    TFTItemIcon(key: part, statics: statics, size: 16).opacity(0.85)
                }
            }
            .accessibilityHidden(true)
        }
        .padding(.horizontal, 12)
        .frame(height: 38)
        .background(selected ? Color.accentColor.opacity(0.18) : .clear)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.name)
    }
}

/// An average placement with the top-four rate under it.
private struct TFTPlacement: View {
    let avgPlacement: Double?
    let top4Rate: Double?

    var body: some View {
        VStack(alignment: .trailing, spacing: 1) {
            Text(TFTCopy.placement(avgPlacement)).font(.numeral(13))
            Text("top 4 \(Format.percent(top4Rate))").font(.system(size: 10)).monospacedDigit().foregroundStyle(Palette.secondaryLabel)
        }
        .frame(minWidth: 62, alignment: .trailing)
    }
}

private struct TFTChevron: View {
    var body: some View {
        Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(Palette.tertiaryLabel)
    }
}

/// A meta comp as a row that opens it, with the items it gives a unit or the units that hold an item.
private struct TFTCompLink: View {
    let deck: TFTDeck
    let statics: TFTStatic
    var items: [String] = []
    var units: [String] = []

    var body: some View {
        InsetRow(minHeight: 42) {
            TFTTierTag(tier: deck.tier)
            Text(deck.name).font(.system(size: 13)).lineLimit(1)
            Spacer(minLength: 8)
            HStack(spacing: 3) {
                ForEach(Array(units.enumerated()), id: \.offset) { _, unit in
                    TFTUnitIcon(key: unit, statics: statics, size: 22)
                }
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    TFTItemIcon(key: item, statics: statics, size: 22)
                }
            }
            VStack(alignment: .trailing, spacing: 1) {
                Text(TFTCopy.placement(deck.avgPlacement)).font(.numeral(13, .regular))
                Text("avg place").font(.system(size: 10)).foregroundStyle(Palette.secondaryLabel)
            }
            .frame(minWidth: 54, alignment: .trailing)
            TFTChevron()
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}

// MARK: - A unit's page

/// A unit: the sets of three items it ended games with most, the single items in them, and the meta comps it is in.
struct TFTUnitPage: View {
    @Environment(Navigation.self) private var navigation
    let unit: TFTStatic.Unit
    let statics: TFTStatic
    let recipes: TFTRecipes?
    let decks: [TFTDeck]
    private let store = TFTStore.shared

    var body: some View {
        let load = store.unitBuilds[unit.id]
        DetailPage {
            header(load?.value)
            buildsSection(load)
            if let builds = load?.value, !builds.items.isEmpty {
                itemsSection(builds)
            }
            compsSection
        }
        .task(id: unit.id + store.edition) { await store.ensureBuilds(unit: unit.id) }
    }

    private func header(_ builds: TFTUnitBuilds?) -> some View {
        let games: String? = builds.flatMap { $0.games > 0 ? "\(Format.grouped($0.games)) games" : nil }
        return InsetSection("Unit", trailing: games, footer: TFTCopy.reference) {
            InsetRow(minHeight: 56) {
                TFTUnitIcon(key: unit.id, statics: statics, size: 42)
                VStack(alignment: .leading, spacing: 2) {
                    Text(unit.name).font(.system(size: 17, weight: .semibold)).lineLimit(1)
                    if unit.cost > 0 {
                        Text("\(unit.cost) cost").font(.system(size: 11, weight: .medium)).foregroundStyle(TFTStyle.cost(unit.cost))
                    }
                }
            }
        }
    }

    private func buildsSection(_ load: MetaLoad<TFTUnitBuilds>?) -> some View {
        InsetSection("Most played item builds", trailing: "Average place",
                     footer: "The three items the unit ended games with, most played first. Most played isn't the same as best: compare the average place, and give little weight to a build with few games.") {
            switch load {
            case .loaded(let builds)?:
                if builds.isEmpty {
                    InsetRow { Text("OP.GG has no item builds for this unit yet.").font(.system(size: 13)).foregroundStyle(Palette.secondaryLabel) }
                }
                ForEach(Array(builds.builds.enumerated()), id: \.element.id) { index, build in
                    if index > 0 { RowDivider(inset: 10) }
                    buildRow(build)
                }
            case .failed(let message)?:
                InsetRow {
                    Text(message).font(.system(size: 13)).foregroundStyle(Palette.secondaryLabel)
                    Spacer()
                    Button("Try Again") { Task { await store.ensureBuilds(unit: unit.id) } }.controlSize(.small)
                }
            default:
                LoadingRow(text: "Loading item builds…")
            }
        }
    }

    private func buildRow(_ build: TFTUnitBuilds.Build) -> some View {
        let names: String = build.items.map { statics.itemName($0) }.joined(separator: " · ")
        let share: String = build.share != nil ? " · \(TFTCopy.share(build.share)) of its games" : ""
        let played: String = "\(Format.grouped(build.games)) games" + share
        return InsetRow(minHeight: 46) {
            HStack(spacing: 4) {
                ForEach(Array(build.items.enumerated()), id: \.offset) { _, item in
                    TFTItemIcon(key: item, statics: statics, size: 30, detail: recipes?.descriptions[item])
                        .onTapGesture { navigation.showTFTItem(item) }
                }
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(names).font(.system(size: 12)).lineLimit(1)
                Text(played).font(.system(size: 10)).monospacedDigit().foregroundStyle(Palette.secondaryLabel)
            }
            Spacer(minLength: 8)
            TFTPlacement(avgPlacement: build.avgPlacement, top4Rate: build.top4Rate)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(names): \(played), average place \(TFTCopy.placement(build.avgPlacement))")
    }

    private func itemsSection(_ builds: TFTUnitBuilds) -> some View {
        InsetSection("Items it holds most", trailing: "Share of its games",
                     footer: "Counted over every build, the uncommon ones too. Click an item for the units that hold it most.") {
            ForEach(Array(builds.items.enumerated()), id: \.element.id) { index, use in
                if index > 0 { RowDivider(inset: 46) }
                InsetRow(minHeight: 40) {
                    TFTItemIcon(key: use.item, statics: statics, size: 28, detail: recipes?.descriptions[use.item])
                    Text(statics.itemName(use.item)).font(.system(size: 13)).lineLimit(1)
                    Spacer(minLength: 8)
                    VStack(alignment: .trailing, spacing: 1) {
                        Text(TFTCopy.share(use.share)).font(.numeral(13))
                        Text("avg place \(TFTCopy.placement(use.avgPlacement))").font(.system(size: 10)).monospacedDigit().foregroundStyle(Palette.secondaryLabel)
                    }
                    TFTChevron()
                }
                .contentShape(Rectangle())
                .onTapGesture { navigation.showTFTItem(use.item) }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isButton)
            }
        }
    }

    private var compsSection: some View {
        let with: [TFTDeck] = decks.filter { $0.finalUnit(unit.id) != nil }
        return InsetSection("Meta comps with this unit", trailing: with.isEmpty ? nil : "\(with.count)") {
            if with.isEmpty {
                InsetRow {
                    Text(decks.isEmpty ? "The comps haven't loaded." : "None of OP.GG's meta comps has this unit on its final board.")
                        .font(.system(size: 13))
                        .foregroundStyle(Palette.secondaryLabel)
                }
            }
            ForEach(Array(with.enumerated()), id: \.element.id) { index, deck in
                if index > 0 { RowDivider(inset: 48) }
                TFTCompLink(deck: deck, statics: statics, items: deck.finalUnit(unit.id)?.items ?? [])
                    .onTapGesture { navigation.showTFTDeck(deck.id) }
            }
        }
    }
}

// MARK: - An item's page

/// An item: what it does and what it is built from, the units that held it most, and the meta comps that use it.
struct TFTItemPage: View {
    @Environment(Navigation.self) private var navigation
    let id: String
    /// OP.GG's entry for it; nil for an item its list leaves out (a trait's own item on a comp's unit).
    let entry: TFTItem?
    let statics: TFTStatic
    let recipes: TFTRecipes?
    let decks: [TFTDeck]
    private let store = TFTStore.shared

    private var name: String { entry?.name ?? statics.itemName(id) }

    var body: some View {
        let load = store.itemHolders[id]
        let made: [TFTItem] = recipes?.made(from: id) ?? []
        DetailPage {
            header
            if !made.isEmpty { makesSection(made) }
            holdersSection(load)
            compsSection
        }
        .task(id: id + store.edition) { await store.ensureHolders(item: id) }
    }

    private var header: some View {
        let parts: [String] = entry?.parts ?? []
        return InsetSection("Item", footer: TFTCopy.reference) {
            InsetRow(minHeight: 56) {
                TFTItemIcon(key: id, statics: statics, size: 42)
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).font(.system(size: 17, weight: .semibold)).lineLimit(1)
                    if let kind = entry?.category.singular {
                        Text(kind).font(.system(size: 11)).foregroundStyle(Palette.secondaryLabel)
                    }
                }
                Spacer(minLength: 8)
                if parts.count == 2 {
                    HStack(spacing: 5) {
                        part(parts[0])
                        Text("+").font(.system(size: 13, weight: .medium)).foregroundStyle(Palette.secondaryLabel)
                        part(parts[1])
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Built from \(statics.itemName(parts[0])) and \(statics.itemName(parts[1]))")
                }
            }
            if let text = recipes?.descriptions[id] {
                RowDivider(inset: 0)
                InsetRow {
                    Text(text).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func part(_ component: String) -> some View {
        TFTItemIcon(key: component, statics: statics, size: 28)
            .onTapGesture { navigation.showTFTItem(component) }
    }

    /// A component's page lists what it is one half of.
    private func makesSection(_ made: [TFTItem]) -> some View {
        InsetSection("Makes", trailing: "\(made.count) items") {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 200), spacing: 8, alignment: .leading)], alignment: .leading, spacing: 8) {
                ForEach(made) { item in
                    let other: String = item.parts.first { $0 != id } ?? id
                    HStack(spacing: 6) {
                        TFTItemIcon(key: item.id, statics: statics, size: 26, detail: recipes?.descriptions[item.id])
                        VStack(alignment: .leading, spacing: 0) {
                            Text(item.name).font(.system(size: 12)).lineLimit(1)
                            Text("with \(statics.itemName(other))").font(.system(size: 10)).foregroundStyle(Palette.secondaryLabel).lineLimit(1)
                        }
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { navigation.showTFTItem(item.id) }
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isButton)
                }
            }
            .padding(10)
        }
    }

    private func holdersSection(_ load: MetaLoad<[TFTItemHolder]>?) -> some View {
        InsetSection("Held most by", trailing: "Average place",
                     footer: "The units that ended games holding this item most. A count, not a recommendation: the units that are played most hold most of everything.") {
            switch load {
            case .loaded(let holders)?:
                if holders.isEmpty {
                    InsetRow { Text("OP.GG has no holders for this item yet.").font(.system(size: 13)).foregroundStyle(Palette.secondaryLabel) }
                }
                ForEach(Array(holders.enumerated()), id: \.element.id) { index, holder in
                    if index > 0 { RowDivider(inset: 50) }
                    holderRow(holder)
                }
            case .failed(let message)?:
                InsetRow {
                    Text(message).font(.system(size: 13)).foregroundStyle(Palette.secondaryLabel)
                    Spacer()
                    Button("Try Again") { Task { await store.ensureHolders(item: id) } }.controlSize(.small)
                }
            default:
                LoadingRow(text: "Loading units…")
            }
        }
    }

    private func holderRow(_ holder: TFTItemHolder) -> some View {
        let cost: String = statics.champions[holder.unit]?.cost.map { "\($0) cost · " } ?? ""
        let detail: String = cost + "\(Format.grouped(holder.games)) games"
        return InsetRow(minHeight: 42) {
            TFTUnitIcon(key: holder.unit, statics: statics, size: 30)
            VStack(alignment: .leading, spacing: 1) {
                Text(statics.championName(holder.unit)).font(.system(size: 13)).lineLimit(1)
                Text(detail).font(.system(size: 10)).monospacedDigit().foregroundStyle(Palette.secondaryLabel)
            }
            Spacer(minLength: 8)
            TFTPlacement(avgPlacement: holder.avgPlacement, top4Rate: holder.top4Rate)
            TFTChevron()
        }
        .contentShape(Rectangle())
        .onTapGesture { navigation.showTFTUnit(holder.unit) }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

    private var compsSection: some View {
        let with: [TFTDeck] = decks.filter { !$0.holders(of: id).isEmpty }
        return InsetSection("Meta comps that use it", trailing: with.isEmpty ? nil : "\(with.count)") {
            if with.isEmpty {
                InsetRow {
                    Text(decks.isEmpty ? "The comps haven't loaded." : "None of OP.GG's meta comps puts this item on a unit of its final board.")
                        .font(.system(size: 13))
                        .foregroundStyle(Palette.secondaryLabel)
                }
            }
            ForEach(Array(with.enumerated()), id: \.element.id) { index, deck in
                if index > 0 { RowDivider(inset: 48) }
                TFTCompLink(deck: deck, statics: statics, units: deck.holders(of: id).map(\.key))
                    .onTapGesture { navigation.showTFTDeck(deck.id) }
            }
        }
    }
}
