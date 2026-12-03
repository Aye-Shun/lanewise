import SwiftUI

/// Champions: OP.GG's tier list for each role on the left, and on the right the chosen champion's runes (with Apply to
/// Client), spells, skills, build and hardest matchups. It needs no game and no League client; only Apply to Client
/// talks to League.
struct ChampionsView: View {
    @Environment(MetaStore.self) private var store
    @Environment(Navigation.self) private var navigation

    static let listWidth: CGFloat = 360
    /// The tier list and every page here are ranked Solo/Duo on Summoner's Rift.
    static let mode = GameMode.summonersRift

    var body: some View {
        let rows = TierList.rows(store.laneMeta, position: navigation.championsRole, sort: navigation.championsSort,
                                 query: navigation.championsQuery) { DataDragon.shared.champion($0)?.name }
        // Nothing chosen yet: the page follows the top of the list (and a search's first match).
        let current = navigation.selectedChampion ?? rows.first.map { ChampionRef(champion: $0.champion, position: $0.position) }
        HStack(spacing: 0) {
            TierListPane(rows: rows, current: current)
                .frame(width: Self.listWidth)
            Rectangle().fill(Palette.separator).frame(width: 1)
            Group {
                if let current {
                    ChampionPage(ref: current)
                } else if store.laneMeta.isEmpty {
                    ContentUnavailableView("Champions", systemImage: "list.star",
                                           description: Text("Runes, builds and matchups for any champion appear here once the tier list loads."))
                } else {
                    ContentUnavailableView("Choose a Champion", systemImage: "list.star",
                                           description: Text("Pick one from the list to see its runes, build and hardest matchups."))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        // The list needs Riot's champion names first; it asks again when they arrive, and every so often while OP.GG
        // can't be reached (the store spaces out the real requests).
        .task(id: DataDragon.shared.champions.isEmpty) {
            while !Task.isCancelled {
                await store.ensureLaneMeta()
                if !store.laneMeta.isEmpty { return }
                try? await Task.sleep(for: .seconds(30))
            }
        }
    }
}

// MARK: - Tier list

private struct TierListPane: View {
    @Environment(MetaStore.self) private var store
    @Environment(Navigation.self) private var navigation
    let rows: [LaneMetaEntry]
    let current: ChampionRef?

    var body: some View {
        @Bindable var navigation = navigation
        let searching = !TierList.searchKey(navigation.championsQuery).isEmpty
        VStack(spacing: 0) {
            VStack(spacing: 8) {
                Picker("Role", selection: $navigation.championsRole) {
                    ForEach(MetaPosition.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                HStack(spacing: 8) {
                    searchField
                    Picker("Order by", selection: $navigation.championsSort) {
                        ForEach(TierListSort.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .controlSize(.small)
                    .fixedSize()
                    .disabled(searching)
                    .help("Order the list by tier, win rate, pick rate or ban rate")
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 12)
            .padding(.bottom, 10)

            if !searching {
                let movers = TierList.movers(store.laneMeta[navigation.championsRole] ?? [])
                if !movers.up.isEmpty || !movers.down.isEmpty {
                    MoversStrip(up: movers.up, down: movers.down) { open($0) }
                }
            }

            header(searching)
            Rectangle().fill(Palette.separator).frame(height: 1)
            content(searching)
        }
        // Choosing a role leaves the search: the role's own list is what was asked for.
        .onChange(of: navigation.championsRole) { _, _ in navigation.championsQuery = "" }
    }

    private var searchField: some View {
        @Bindable var navigation = navigation
        return HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").font(.system(size: 12)).foregroundStyle(Palette.secondaryLabel)
            TextField("Search every role", text: $navigation.championsQuery)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .onSubmit { if let first = rows.first { open(first) } }
            if !navigation.championsQuery.isEmpty {
                Button {
                    navigation.championsQuery = ""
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
    }

    /// Column titles over the numbers on each row.
    private func header(_ searching: Bool) -> some View {
        HStack(spacing: TierRow.spacing) {
            Text("#").frame(width: TierRow.rankWidth, alignment: .trailing)
            Text(searching ? "Champion, every role" : "Champion")
                .lineLimit(1)
                .padding(.leading, TierRow.moveWidth + TierRow.spacing)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text("Tier").frame(width: TierRow.tierWidth, alignment: .trailing)
            Text("Win").frame(width: TierRow.winWidth, alignment: .trailing)
            Text(thirdColumn == .ban ? "Ban" : "Pick").frame(width: TierRow.rateWidth, alignment: .trailing)
        }
        .font(.system(size: 10, weight: .medium))
        .foregroundStyle(Palette.secondaryLabel)
        .padding(.horizontal, 12)
        .frame(height: 22)
    }

    /// The last column is the pick rate, or the ban rate when that is what the list is ordered by.
    private var thirdColumn: TierListSort {
        navigation.championsSort == .ban ? .ban : .pick
    }

    @ViewBuilder private func content(_ searching: Bool) -> some View {
        if rows.isEmpty {
            VStack(spacing: 8) {
                if store.laneMeta.isEmpty {
                    // Unavailable only once a try has failed; until then (another screen may be loading it) it's loading.
                    if store.laneMetaFailed {
                        Image(systemName: "exclamationmark.circle").font(.system(size: 20)).foregroundStyle(Palette.secondaryLabel)
                        Text("The tier list isn't available right now. Lanewise keeps trying.")
                    } else {
                        ProgressView().controlSize(.small)
                        Text("Loading the tier list…")
                    }
                } else if searching {
                    Text("No champion matches “\(navigation.championsQuery.trimmingCharacters(in: .whitespaces))”.")
                } else {
                    Text("OP.GG lists no champions for this role right now.")
                }
            }
            .font(.system(size: 12))
            .foregroundStyle(Palette.secondaryLabel)
            .multilineTextAlignment(.center)
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        } else {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.element) { index, entry in
                        let ref = ChampionRef(champion: entry.champion, position: entry.position)
                        TierRow(entry: entry, third: thirdColumn, showsRole: searching, selected: ref == current)
                            .background(index.isMultiple(of: 2) ? Color.clear : Palette.groupAlt.opacity(0.5))
                            .contentShape(Rectangle())
                            .onTapGesture { open(entry) }
                            .accessibilityAddTraits(.isButton)
                    }
                }
                .padding(.bottom, 8)
            }
        }
    }

    private func open(_ entry: LaneMetaEntry) {
        navigation.selectedChampion = ChampionRef(champion: entry.champion, position: entry.position)
    }
}

private struct TierRow: View {
    static let spacing: CGFloat = 6
    static let rankWidth: CGFloat = 20
    static let moveWidth: CGFloat = 26
    static let tierWidth: CGFloat = 28
    static let winWidth: CGFloat = 54
    static let rateWidth: CGFloat = 36

    let entry: LaneMetaEntry
    /// `.pick` or `.ban`: what the last column shows.
    let third: TierListSort
    /// A search lists every role, so each row says which one it is.
    let showsRole: Bool
    let selected: Bool

    var body: some View {
        let info = DataDragon.shared.champion(entry.champion)
        let rating = Rating(winrate: entry.winRate, games: entry.play ?? 0)
        HStack(spacing: Self.spacing) {
            Text(entry.rank.map(String.init) ?? "—")
                .font(.numeral(12, .regular))
                .foregroundStyle(Palette.secondaryLabel)
                .frame(width: Self.rankWidth, alignment: .trailing)
            // A champion that didn't move shows nothing here, and the column keeps its width.
            Color.clear
                .frame(width: Self.moveWidth, height: 1)
                .overlay(alignment: .leading) { MovementMark(movement: TierList.movement(entry)).fixedSize() }
            Avatar(champion: entry.champion, size: 26)
            VStack(alignment: .leading, spacing: 0) {
                Text(info?.name ?? "Champion").font(.system(size: 13, weight: selected ? .semibold : .regular)).lineLimit(1)
                if showsRole {
                    Text(entry.position.label).font(.system(size: 10)).foregroundStyle(Palette.secondaryLabel)
                }
            }
            .help(info?.name ?? "")
            Spacer(minLength: 0)
            HStack(spacing: 2) {
                if let tier = entry.tier, tier <= 2 { Image(systemName: "star.fill").font(.system(size: 8)) }
                Text(entry.tier.map(String.init) ?? "—").font(.numeral(13, .regular))
            }
            .frame(width: Self.tierWidth, alignment: .trailing)
            glyphText(Format.percent1(entry.winRate), glyph: rating.glyph, size: 13, weight: .regular)
                .foregroundStyle(rating.color)
                .frame(width: Self.winWidth, alignment: .trailing)
            Text(Format.percent(third == .ban ? entry.banRate : entry.pickRate))
                .font(.numeral(13, .regular))
                .foregroundStyle(Palette.secondaryLabel)
                .frame(width: Self.rateWidth, alignment: .trailing)
        }
        .padding(.horizontal, 12)
        .frame(height: showsRole ? 40 : 34)
        .background(selected ? Color.accentColor.opacity(0.18) : .clear)
        .accessibilityElement(children: .combine)
    }
}

/// Who climbed and who fell the most in this role since last patch, each a click away from its page.
private struct MoversStrip: View {
    let up: [LaneMetaEntry]
    let down: [LaneMetaEntry]
    let open: (LaneMetaEntry) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("Biggest movers this patch").font(.system(size: 10, weight: .medium)).foregroundStyle(Palette.secondaryLabel)
            if !up.isEmpty { row(up) }
            if !down.isEmpty { row(down) }
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func row(_ entries: [LaneMetaEntry]) -> some View {
        HStack(spacing: 12) {
            ForEach(entries, id: \.self) { entry in
                Button {
                    open(entry)
                } label: {
                    HStack(spacing: 4) {
                        Avatar(champion: entry.champion, size: 20)
                        MovementMark(movement: TierList.movement(entry))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(label(entry))
                .accessibilityLabel(label(entry))
            }
        }
    }

    private func label(_ entry: LaneMetaEntry) -> String {
        let name = DataDragon.shared.champion(entry.champion)?.name ?? "Champion"
        let places = TierList.movement(entry) ?? 0
        return "\(name): \(places > 0 ? "up" : "down") \(abs(places)) places, now \(entry.rank.map { "number \($0)" } ?? "unranked")"
    }
}

/// How far a champion moved up or down the tier list since last patch: ▲ 3, ▼ 2, "new" for one that wasn't listed, and
/// nothing for one that stayed put.
private struct MovementMark: View {
    let movement: Int?

    var body: some View {
        if let movement {
            if movement != 0 {
                glyphText("\(abs(movement))", glyph: movement > 0 ? "arrowtriangle.up.fill" : "arrowtriangle.down.fill",
                          size: 10, weight: .medium)
                    .foregroundStyle(movement > 0 ? Palette.positive : Palette.negative)
                    .help(movement > 0 ? "Up \(movement) since last patch" : "Down \(-movement) since last patch")
                    .accessibilityLabel(movement > 0 ? "Up \(movement) since last patch" : "Down \(-movement) since last patch")
            }
        } else {
            Text("new")
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(Palette.secondaryLabel)
                .help("Not on last patch's list for this role")
        }
    }
}

// MARK: - Champion page

private struct ChampionPage: View {
    @Environment(MetaStore.self) private var store
    @Environment(Navigation.self) private var navigation
    let ref: ChampionRef

    var body: some View {
        // Ranked on the Rift in the chosen role, or ARAM, which has no roles.
        let aram = navigation.championsMode == .aram
        let mode: GameMode = aram ? .aram : ChampionsView.mode
        let position: MetaPosition? = aram ? nil : ref.position
        let load = store.champion(ref.champion, position, mode)
        DetailPage {
            ChampionHeaderSection(ref: ref, entry: store.laneMetaEntry(ref.champion, ref.position),
                                  roles: TierList.roles(of: ref.champion, in: store.laneMeta), aram: aram, aramMeta: aram ? load?.value : nil)
            // Each mode has sections of its own: "Added to League" and "In the shop" are about the build that was
            // on the page when its button was clicked, and an answer that arrives late goes to that one.
            RunesSection(champion: ref.champion, load: load, mode: mode, inDraft: false)
                .id(mode)
            SpellsAndSkillsSection(load: load)
            CommonBuildSection(load: load, mode: mode, shopTarget: ShopTarget(champion: ref.champion, position: position))
                .id(mode)
            if !aram {
                MatchupsSection(kind: .hardest, ref: ref, load: load)
                MatchupsSection(kind: .best, ref: ref, load: load)
                BestPartnersSection(ref: ref, load: load)
            }
        }
        // A different champion starts at the top of its page.
        .id(ref)
        // The key carries the build tier, so the page asks again when Builds from changes or your rank arrives.
        .task(id: MetaStore.championKey(ref.champion, position, mode)) {
            // Clicking down the list asks OP.GG only about the champion you stop on.
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled else { return }
            await store.ensureChampion(ref.champion, position, mode)
        }
    }
}

/// Who it is, the roles it's played in, and its row of the tier list in full.
private struct ChampionHeaderSection: View {
    @Environment(Navigation.self) private var navigation
    let ref: ChampionRef
    let entry: LaneMetaEntry?
    /// Every role OP.GG lists the champion in, most played first.
    let roles: [LaneMetaEntry]
    /// The page is showing ARAM: the numbers come from the champion's ARAM page (`aramMeta`, once it has loaded).
    var aram = false
    var aramMeta: ChampionMeta?

    var body: some View {
        @Bindable var navigation = navigation
        let info = DataDragon.shared.champion(ref.champion)
        // (The champion's ARAM games, not only the ones on its most common rune page.)
        let games: Int? = aram ? (aramMeta?.totalGames ?? aramMeta?.sampleGames) : entry?.play
        InsetSection("Champion", trailing: games.map { "\(Format.grouped($0)) games this patch" },
                     footer: aram ? "ARAM numbers, runes and builds are OP.GG's for all ranks."
                                  : "Tier, win, pick and ban rates are OP.GG's for Emerald and above. Runes and builds follow Builds from in Settings.",
                     accessory: {
            Picker("Game", selection: $navigation.championsMode) {
                Text("Ranked").tag(GameMode.summonersRift)
                Text("ARAM").tag(GameMode.aram)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(.small)
            .fixedSize()
            .help("Runes and builds for ranked Summoner's Rift or for ARAM")
        }) {
            InsetRow(minHeight: 56) {
                Avatar(champion: ref.champion, size: 40)
                VStack(alignment: .leading, spacing: 1) {
                    Text(info?.name ?? "Champion").font(.system(size: 17, weight: .semibold)).lineLimit(1)
                    Text(subtitle(info)).font(.system(size: 11)).foregroundStyle(Palette.secondaryLabel).lineLimit(1)
                }
                Spacer(minLength: 8)
                if !aram, roles.count > 1 { rolePicker }
            }
            RowDivider(inset: 0)
            if aram {
                // ARAM has no bans, and OP.GG gives its rates to a whole percent.
                InfoStrip(cells: [
                    .init(value: AnyView(tierValue(aramMeta?.tier, rank: nil)), label: "Tier"),
                    .init(value: AnyView(RatedPercent(value: aramMeta?.winRate, games: aramMeta?.totalGames ?? aramMeta?.sampleGames ?? 0, size: 17)), label: "Win rate"),
                    .init(value: AnyView(Text(Format.percent(aramMeta?.pickRate)).font(.numeral(17))), label: "Pick rate"),
                    .init(value: AnyView(Text(Format.decimal(aramMeta?.averageKDA)).font(.numeral(17))), label: "KDA"),
                ])
            } else {
                InfoStrip(cells: [
                    .init(value: AnyView(tierValue(entry?.tier, rank: entry?.rank)), label: "Tier"),
                    .init(value: AnyView(winRate), label: "Win rate"),
                    .init(value: AnyView(Text(Format.percent(entry?.pickRate)).font(.numeral(17))), label: "Pick rate"),
                    .init(value: AnyView(Text(Format.percent(entry?.banRate)).font(.numeral(17))), label: "Ban rate"),
                    .init(value: AnyView(Text(Format.decimal(entry?.kda)).font(.numeral(17))), label: "KDA"),
                ])
            }
        }
    }

    private func subtitle(_ info: ChampionInfo?) -> String {
        var parts = [aram ? "ARAM" : ref.position.label]
        if let tags = info?.tags, !tags.isEmpty { parts.append(tags.joined(separator: ", ")) }
        if !aram, let rate = entry?.roleRate { parts.append("\(Format.percent(rate)) of its games") }
        return parts.joined(separator: " · ")
    }

    /// The other roles it's played in, one click away.
    private var rolePicker: some View {
        Picker("Role", selection: Binding(
            get: { ref.position },
            set: { navigation.selectedChampion = ChampionRef(champion: ref.champion, position: $0) }
        )) {
            ForEach(roles, id: \.position) { Text($0.position.label).tag($0.position) }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .controlSize(.small)
        .fixedSize()
        .help("Roles OP.GG lists this champion in, most played first")
    }

    private func tierValue(_ tier: Int?, rank: Int?) -> some View {
        HStack(spacing: 4) {
            if let tier, tier <= 2 { Image(systemName: "star.fill").font(.system(size: 9)) }
            Text(tier.map(String.init) ?? "—").font(.numeral(17))
            if let rank {
                Text("#\(rank)").font(.numeral(11, .regular)).foregroundStyle(Palette.secondaryLabel)
            }
        }
    }

    private var winRate: some View {
        let rating = Rating(winrate: entry?.winRate, games: entry?.play ?? 0)
        return glyphText(Format.percent1(entry?.winRate), glyph: rating.glyph, size: 17).foregroundStyle(rating.color)
    }
}

/// The opponents this champion loses to most, each a click away from its own page.
/// The lane opponents the champion does worst against, or best against: its own win rate in each matchup.
private struct MatchupsSection: View {
    enum Kind {
        case hardest, best
    }

    @Environment(Navigation.self) private var navigation
    @Environment(MetaStore.self) private var store
    let kind: Kind
    let ref: ChampionRef
    let load: MetaLoad<ChampionMeta>?

    private static let shown = 6

    var body: some View {
        let name = DataDragon.shared.champion(ref.champion)?.name ?? "This champion"
        InsetSection(kind == .hardest ? "Hardest matchups" : "Best against", trailing: "\(name)'s win rate") {
            switch load {
            case .loaded(let meta)?:
                let counters = kind == .hardest ? meta.hardestMatchups : meta.strongAgainst
                if counters.isEmpty {
                    InsetRow { Text("Not enough matchup data yet.").font(.system(size: 13)).foregroundStyle(Palette.secondaryLabel) }
                }
                ForEach(Array(counters.prefix(Self.shown).enumerated()), id: \.element) { index, counter in
                    if index > 0 { RowDivider(inset: 46) }
                    row(counter)
                }
            case .failed(let message)?:
                InsetRow { Text(message).font(.system(size: 13)).foregroundStyle(Palette.secondaryLabel) }
            default:
                LoadingRow()
            }
        }
    }

    private func row(_ counter: OPCounter) -> some View {
        // The opponent's own page, when OP.GG lists it in this role.
        let listed = counter.championId.flatMap { store.laneMetaEntry($0, ref.position) } != nil
        return InsetRow(minHeight: 40) {
            Avatar(champion: counter.championId, size: 28)
            Text(counter.championName ?? DataDragon.shared.champion(counter.championId)?.name ?? "").font(.system(size: 13))
            Spacer()
            VStack(alignment: .trailing, spacing: 1) {
                RatedPercent(value: counter.myWinRate, games: counter.play ?? 0)
                if let play = counter.play {
                    Text("\(Format.grouped(play)) games").font(.system(size: 10)).foregroundStyle(Palette.secondaryLabel)
                }
            }
            if listed {
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(Palette.tertiaryLabel)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            guard listed, let champion = counter.championId else { return }
            navigation.selectedChampion = ChampionRef(champion: champion, position: ref.position)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Who the champion wins most with, role by role: OP.GG's best partners for it in each of the other four roles.
private struct BestPartnersSection: View {
    @Environment(Navigation.self) private var navigation
    @Environment(MetaStore.self) private var store
    let ref: ChampionRef
    let load: MetaLoad<ChampionMeta>?

    var body: some View {
        InsetSection("Best partners", trailing: "Win rate together",
                     footer: "The teammates this champion wins most with in each role, from OP.GG. A small difference over a few thousand games is a nudge, not a rule.") {
            switch load {
            case .loaded(let meta)?:
                let roles = meta.synergies?.byRole ?? []
                if roles.isEmpty {
                    InsetRow { Text("Not enough games together yet.").font(.system(size: 13)).foregroundStyle(Palette.secondaryLabel) }
                }
                ForEach(Array(roles.enumerated()), id: \.element.id) { index, entry in
                    if index > 0 { RowDivider(inset: 14) }
                    InsetRow(minHeight: 46) {
                        Text(entry.role.label)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Palette.secondaryLabel)
                            .frame(width: 58, alignment: .leading)
                        ForEach(entry.partners.prefix(3), id: \.self) { partner in
                            chip(partner, role: entry.role)
                        }
                        Spacer(minLength: 0)
                    }
                }
            case .failed(let message)?:
                InsetRow { Text(message).font(.system(size: 13)).foregroundStyle(Palette.secondaryLabel) }
            default:
                LoadingRow()
            }
        }
    }

    /// A partner: portrait, name and the win rate of the two together. A click opens the partner's page in that role.
    private func chip(_ partner: OPSynergy, role: MetaPosition) -> some View {
        let name = partner.synergyChampionName ?? DataDragon.shared.champion(partner.synergyChampionId)?.name ?? ""
        let listed = partner.synergyChampionId.flatMap { store.laneMetaEntry($0, role) } != nil
        return HStack(spacing: 6) {
            Avatar(champion: partner.synergyChampionId, size: 26)
            VStack(alignment: .leading, spacing: 0) {
                Text(name).font(.system(size: 12)).lineLimit(1)
                HStack(spacing: 4) {
                    RatedPercent(value: partner.winRate, games: partner.play ?? 0, size: 11)
                    if let play = partner.play {
                        Text(Format.compact(play)).font(.system(size: 10)).monospacedDigit().foregroundStyle(Palette.secondaryLabel)
                    }
                }
            }
        }
        .frame(minWidth: 118, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture {
            guard listed, let champion = partner.synergyChampionId else { return }
            navigation.showChampion(champion, position: role)
        }
        .help(listed ? "\(name) \(role.label.lowercased()): open its page" : name)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(role.label): \(name), \(Format.percent(partner.winRate)) together\(partner.play.map { " over \(Format.grouped($0)) games" } ?? "")")
        .accessibilityAddTraits(listed ? .isButton : [])
    }
}
