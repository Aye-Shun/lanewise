import SwiftUI

struct PlayerLookupView: View {
    @Environment(PlayerLookupStore.self) private var lookup
    @Environment(GameMonitor.self) private var monitor
    @Environment(AppSettings.self) private var settings
    /// Why Paste Lobby found nobody to look up.
    @State private var pasteNote: String?

    var body: some View {
        @Bindable var lookup = lookup
        // More than one Riot ID in the field (the champ select chat, pasted): look the whole lobby up.
        let pasted = LobbyPaste.riotIDs(from: lookup.query)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(Palette.secondaryLabel)
                TextField("Riot ID, like Name#TAG, or paste the champ select chat", text: $lookup.query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 14))
                    .onSubmit { submit(pasted) }
                if usesOPGG { regionPicker }
                Button(pasted.count > 1 ? "Look Up \(pasted.count) Players" : "Look Up") { submit(pasted) }
                    .disabled(lookup.query.trimmingCharacters(in: .whitespaces).isEmpty)
                Button("Paste Lobby") { pasteLobby() }
                    .help("Looks up every Riot ID in what you copied from the champ select chat")
            }
            .padding(10)
            .background(Palette.group, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .padding(.horizontal, 20)
            .padding(.top, 16)

            if let pasteNote {
                Label(pasteNote, systemImage: "doc.on.clipboard")
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.caution)
                    .padding(.horizontal, 22)
                    .padding(.top, 8)
            }

            shortcuts("Favourites", lookup.favorites, symbol: "star.fill", limit: PlayerLookupStore.maxFavorites)
            shortcuts("Recent", lookup.recent.filter { !lookup.isFavorite($0) }, symbol: nil, limit: 6)

            if !lookup.lobby.isEmpty {
                LobbySection()
                    .padding(.horizontal, 20)
                    .padding(.top, 12)
            }

            content.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// Looks up whoever is in the text on the clipboard: the whole chat as it was copied, which a paste into the
    /// one-line field above may cut down to its first line.
    private func pasteLobby() {
        let found = LobbyPaste.clipboard(NSPasteboard.general.string(forType: .string))
        pasteNote = found.note
        switch found {
        case .empty, .noRiotIDs:
            break
        case .player(let riotID):
            Task { await lookup.search(riotID) }
        case .lobby(let riotIDs):
            lookup.query = riotIDs.joined(separator: ", ")
            Task { await lookup.searchLobby(riotIDs) }
        }
    }

    private func submit(_ pasted: [String]) {
        pasteNote = nil
        Task {
            if pasted.count > 1 {
                await lookup.searchLobby(pasted)
            } else {
                // One Riot ID inside other text (a single line of the chat) is that player, not the whole line.
                await lookup.search(pasted.first)
            }
        }
    }

    /// A row of players one click away: every pinned one, then the latest ones that aren't pinned. A row longer than
    /// the window scrolls sideways.
    @ViewBuilder private func shortcuts(_ title: String, _ riotIDs: [String], symbol: String?, limit: Int) -> some View {
        if !riotIDs.isEmpty {
            HStack(spacing: 12) {
                HStack(spacing: 3) {
                    if let symbol { Image(systemName: symbol).font(.system(size: 9)) }
                    Text(title).font(.system(size: 11))
                }
                .foregroundStyle(Palette.secondaryLabel)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(riotIDs.prefix(limit), id: \.self) { riotID in
                            Button(riotID) { Task { await lookup.search(riotID) } }
                                .buttonStyle(.link)
                                .font(.system(size: 12))
                                .lineLimit(1)
                                .fixedSize()
                        }
                    }
                }
            }
            .padding(.horizontal, 22)
            .padding(.top, 8)
        }
    }

    /// League isn't running (or a snapshot forces it), so the player is looked up on OP.GG, which needs the region.
    private var usesOPGG: Bool { lookup.usesOPGG(monitor.status) }

    /// Shows the region in effect; choosing one is the same setting as Settings > General > Player Lookup.
    private var regionPicker: some View {
        Picker("Region", selection: Binding(get: { settings.effectiveLookupRegion }, set: { settings.lookupRegion = $0 })) {
            ForEach(OPGGRegion.allCases) { Text($0.rawValue).tag($0.rawValue) }
        }
        .labelsHidden()
        .pickerStyle(.menu)
        .controlSize(.small)
        .fixedSize()
        .help("The player's region. League isn't running, so OP.GG is asked.")
    }

    private var opggRegion: String? {
        if case .opgg(let region) = lookup.source { return region }
        return nil
    }

    @ViewBuilder private var content: some View {
        switch lookup.state {
        case .idle:
            if lookup.lobby.isEmpty {
                ContentUnavailableView("Look Up a Player", systemImage: "magnifyingglass",
                                       description: Text(usesOPGG
                                           ? "League isn't running, so Lanewise asks OP.GG. Pick the player's region, then enter their Riot ID, or paste the champ select chat to look everyone up."
                                           : "Enter a Riot ID to see their rank, recent games and champion pool, or paste the champ select chat to look everyone up."))
            } else {
                Text("Select a player above to see their games.")
                    .font(.system(size: 13))
                    .foregroundStyle(Palette.secondaryLabel)
            }
        case .searching(let riotID):
            VStack(spacing: 10) {
                ProgressView()
                Text(opggRegion.map { "Looking up \(riotID) on OP.GG (\($0))…" } ?? "Looking up \(riotID)…")
                    .foregroundStyle(Palette.secondaryLabel)
            }
        case .notFound(let riotID):
            ContentUnavailableView("No Player Found", systemImage: "person.crop.circle.badge.questionmark",
                                   description: Text(opggRegion.map { "Couldn't find \(riotID) in \($0). Check the name, tag and region." }
                                       ?? "Couldn't find \(riotID). Check the name and tag."))
        case .failed(let message):
            ContentUnavailableView("Can't Look Up", systemImage: "exclamationmark.triangle", description: Text(message))
        case .found(let profile):
            if let store = lookup.history {
                MatchHistoryView(topContent: AnyView(LookupHeader(profile: profile, region: opggRegion, proName: lookup.proName)),
                                 showsPostGame: false)
                    .environment(store)
            }
        }
    }
}

/// The players of a pasted lobby: rank, recent results and most-played champions, each a click away from their page.
private struct LobbySection: View {
    @Environment(PlayerLookupStore.self) private var lookup

    var body: some View {
        let found = lookup.lobby.filter { if case .found = $0.status { return true } else { return false } }.count
        InsetSection("Lobby", trailing: "\(found) of \(lookup.lobby.count) found", accessory: {
            Button("Clear") { lookup.clearLobby() }
                .controlSize(.small)
        }) {
            ForEach(Array(lookup.lobby.enumerated()), id: \.element.id) { index, entry in
                if index > 0 { RowDivider(inset: 44) }
                LobbyRow(entry: entry, selected: lookup.foundProfile?.riotID?.caseInsensitiveCompare(entry.riotID) == .orderedSame)
                    .contentShape(Rectangle())
                    .onTapGesture { Task { await lookup.search(entry.riotID) } }
                    .accessibilityAddTraits(.isButton)
            }
        }
    }
}

private struct LobbyRow: View {
    let entry: PlayerLookupStore.LobbyEntry
    let selected: Bool

    var body: some View {
        HStack(spacing: 10) {
            switch entry.status {
            case .loading:
                ProgressView().controlSize(.small).frame(width: 26, height: 26)
                name
                Spacer()
            case .notFound:
                missing("person.crop.circle.badge.questionmark", "No player with this Riot ID")
            case .failed(let message):
                missing("exclamationmark.triangle", message)
            case .found(let profile):
                found(profile)
            }
        }
        .padding(.horizontal, 10)
        .frame(minHeight: 40)
        .background(selected ? Color.accentColor.opacity(0.18) : .clear)
        .accessibilityElement(children: .combine)
    }

    private var name: some View {
        Text(entry.riotID).font(.system(size: 13, weight: .medium)).lineLimit(1)
    }

    @ViewBuilder private func missing(_ symbol: String, _ text: String) -> some View {
        Image(systemName: symbol).font(.system(size: 15)).foregroundStyle(Palette.secondaryLabel).frame(width: 26, height: 26)
        name
        Spacer()
        Text(text).font(.system(size: 11)).foregroundStyle(Palette.secondaryLabel).lineLimit(1)
    }

    @ViewBuilder private func found(_ profile: PlayerProfile) -> some View {
        let insight = PlayerInsight(profile: profile, championId: nil, mapId: nil)
        Avatar(url: DataDragon.shared.profileIcon(profile.summoner?.profileIconId), size: 26)
        VStack(alignment: .leading, spacing: 1) {
            Text(profile.riotID ?? entry.riotID).font(.system(size: 13, weight: .medium)).lineLimit(1)
            if let level = profile.level {
                Text("Level \(level)").font(.system(size: 11)).foregroundStyle(Palette.secondaryLabel)
            }
        }
        .frame(minWidth: 150, maxWidth: .infinity, alignment: .leading)
        RankLabel(rank: profile.solo, queue: "Solo", loaded: profile.rankLoaded).frame(width: 190, alignment: .leading)
        // The client's lookup comes with recent games; OP.GG's profile alone doesn't.
        VStack(alignment: .leading, spacing: 1) {
            if insight.recent.games > 0 {
                RatedPercent(value: insight.recent.winrate, games: insight.recent.games)
                Text("last \(insight.recent.games) games").font(.system(size: 11)).foregroundStyle(Palette.secondaryLabel)
            } else {
                Text("—").foregroundStyle(Palette.tertiaryLabel)
            }
        }
        .frame(width: 96, alignment: .leading)
        HStack(spacing: 4) {
            ForEach(insight.championPool, id: \.champion) { pick in
                Avatar(champion: pick.champion, size: 22)
                    .help("\(DataDragon.shared.champion(pick.champion)?.name ?? "") · \(pick.games) games")
            }
        }
        .frame(width: 78, alignment: .leading)
        Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(Palette.tertiaryLabel)
    }
}

private struct LookupHeader: View {
    @Environment(PlayerLookupStore.self) private var lookup
    let profile: PlayerProfile
    /// Set when the answer came from OP.GG.
    var region: String?
    var proName: String?

    var body: some View {
        InsetSection("Player", trailing: region.map { "From OP.GG · \($0)" },
                     footer: region == nil ? nil : "League isn't running, so this came from OP.GG. It can differ a little from what the League client shows.") {
            InsetRow(minHeight: 60) {
                Avatar(url: DataDragon.shared.profileIcon(profile.summoner?.profileIconId), size: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text(profile.riotID ?? "Player").font(.system(size: 17, weight: .semibold))
                    if let subtitle {
                        Text(subtitle).font(.system(size: 11)).foregroundStyle(Palette.secondaryLabel)
                    }
                }
                if let riotID = profile.riotID {
                    let pinned = lookup.isFavorite(riotID)
                    Button {
                        lookup.toggleFavorite(riotID)
                    } label: {
                        Image(systemName: pinned ? "star.fill" : "star")
                            .font(.system(size: 14))
                            .foregroundStyle(pinned ? Palette.caution : Palette.secondaryLabel)
                    }
                    .buttonStyle(.plain)
                    .help(pinned ? "Remove from Favourites" : "Add to Favourites")
                    .accessibilityLabel(pinned ? "Remove from Favourites" : "Add to Favourites")
                }
                Spacer()
                VStack(alignment: .leading, spacing: 6) {
                    RankLabel(rank: profile.solo, queue: "Solo", loaded: profile.rankLoaded)
                    RankLabel(rank: profile.flex, queue: "Flex", loaded: profile.rankLoaded)
                }
            }
        }
    }

    private var subtitle: String? {
        let parts = [profile.level.map { "Level \($0)" }, proName.map { "Pro: \($0)" }].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

/// How the last game went, at the top of your own Match History.
struct PostGameCard: View {
    let summary: PostGameSummary

    var body: some View {
        let game = summary.game
        InsetSection("Last game", trailing: Format.relative(game.createdAt), accessory: {
            Button {
                PostGameTracker.shared.summary = nil
            } label: {
                Image(systemName: "xmark")
            }
            .buttonStyle(.borderless)
            .help("Dismiss")
        }) {
            InsetRow(minHeight: 48) {
                Avatar(champion: game.me.championId, size: 32)
                VStack(alignment: .leading, spacing: 1) {
                    ResultLabel(game: game)
                    Text("\(DataDragon.shared.champion(game.me.championId)?.name ?? "") · \(game.queueName) · \(Format.clock(Double(game.durationSeconds)))")
                        .font(.system(size: 11))
                        .foregroundStyle(Palette.secondaryLabel)
                }
                Spacer()
                if let promotion = summary.promotion {
                    Label(promotion, systemImage: "rosette").font(.system(size: 13, weight: .semibold))
                }
            }
            RowDivider(inset: 0)
            InfoStrip(cells: [
                .init(value: AnyView(lpChange), label: "LP"),
                .init(value: compared(game.me.kda, summary.averageKDA, format: "%.1f"), label: "KDA vs your average"),
                .init(value: compared(game.csPerMinute, summary.averageCSPerMinute, format: "%.1f"), label: "CS/min vs average"),
                .init(value: compared(summary.damagePerMinute, summary.averageDamagePerMinute, format: "%.0f"), label: "Damage/min vs average"),
            ])
            GameGradeStrip(game: game)
            PostGameTimeline(gameId: game.gameId)
            ChallengeProgressStrip(game: game)
        }
    }

    @ViewBuilder private var lpChange: some View {
        if let lp = summary.lpChange {
            glyphText("\(abs(lp))", glyph: lp >= 0 ? "arrowtriangle.up.fill" : "arrowtriangle.down.fill", size: 17)
                .foregroundStyle(lp >= 0 ? Palette.positive : Palette.negative)
        } else {
            Text("—").font(.numeral(17)).foregroundStyle(Palette.tertiaryLabel)
        }
    }

    private func compared(_ value: Double, _ average: Double?, format: String) -> AnyView {
        AnyView(VStack(spacing: 0) {
            Text(String(format: format, value)).font(.numeral(17))
            if let average {
                let diff = value - average
                glyphText(String(format: format, abs(diff)),
                          glyph: diff >= 0 ? "arrowtriangle.up.fill" : "arrowtriangle.down.fill", size: 10, weight: .medium)
                    .foregroundStyle(diff >= 0 ? Palette.positive : Palette.negative)
            }
        })
    }
}
