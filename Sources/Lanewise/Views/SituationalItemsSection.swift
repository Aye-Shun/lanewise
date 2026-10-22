import SwiftUI

/// Late items that answer what the enemy team stacks (healing, shields, tanks, one damage type), on Draft
/// and Game Plan. Facts about the enemy team plus options from your champion's own builds, never "must buy".
struct SituationalItemsSection: View {
    enum Context {
        case draft, gamePlan
    }

    let context: Context

    @Environment(GameMonitor.self) private var monitor
    @Environment(MetaStore.self) private var store
    @Environment(AppSettings.self) private var settings

    var body: some View {
        let mode = monitor.gameMode
        let champion = monitor.myChampionId
        let enemies = monitor.enemyChampions

        // Once the game is live the Game Plan shows facts only, like the matchup tip: this reads as buying advice.
        let hidden = context == .gamePlan && monitor.live != nil

        if settings.showSituationalItems, mode.metaMode != nil, !hidden, let champion {
            Group { content(champion: champion, enemies: enemies, mode: mode) }
                .task(id: "\(champion)|\(enemies.map(String.init).joined(separator: ","))|\(mode.rawValue)|\(BuildTier.filter(in: mode) ?? "")|\(monitor.localLockedIn)") {
                    // Damage types come from OP.GG where loaded (the class tags stand in until then); these are cached.
                    guard await monitor.settledOnPick() else { return }
                    await store.ensureChampion(champion, monitor.myPosition, mode)
                    for key in enemies { await store.ensureChampion(key, nil, mode, sample: .other) }
                }
        }
    }

    @ViewBuilder private func content(champion: Int, enemies: [Int], mode: GameMode) -> some View {
        let draft = context == .draft
        let name = DataDragon.shared.champion(champion)?.name ?? "your champion"

        switch store.champion(champion, monitor.myPosition, mode) {
        case .loaded(let meta)?:
            let threats = threats(meta: meta, enemies: enemies, mode: mode)
            if enemies.count < SituationalItems.minForMix {
                // Game Plan has nothing to say yet; Draft says what it waits for.
                if draft { section(name: name, footer: false) { note("Compared with the enemy picks once three or more are in.", symbol: "hourglass") } }
            } else if threats.isEmpty {
                if draft { section(name: name, footer: false) { note("Nothing stands out: no stacked healing, shields or frontline, and no single damage type.", symbol: "checkmark.circle") } }
            } else {
                section(name: name) {
                    ForEach(Array(threats.enumerated()), id: \.element.id) { index, threat in
                        if index > 0 { RowDivider() }
                        ThreatRows(threat: threat)
                    }
                }
            }
        case .failed?:
            EmptyView()  // the build sections say why
        default:
            if draft { section(name: name) { LoadingRow() } }
        }
    }

    private func threats(meta: ChampionMeta, enemies: [Int], mode: GameMode) -> [SituationalThreat] {
        var types: [Int: DamageType] = [:]
        for key in enemies { if let type = store.champion(key, nil, mode, sample: .other)?.value?.damageType { types[key] = type } }
        return SituationalItems.threats(enemies: enemies, meta: meta, damageTypes: types)
    }

    /// The footer explains the options, so the notes that have none leave it out.
    private func section<Rows: View>(name: String, footer: Bool = true, @ViewBuilder rows: () -> Rows) -> InsetSection<Rows, EmptyView> {
        InsetSection("Situational items",
                     footer: footer ? "From the late items \(name) players build, listed for what the enemy team stacks. Win rates are for games with the item." : nil,
                     content: rows)
    }

    private func note(_ text: String, symbol: String) -> some View {
        InsetRow {
            Image(systemName: symbol).font(.system(size: 13)).foregroundStyle(Palette.secondaryLabel)
            Text(text).font(.system(size: 13)).foregroundStyle(Palette.secondaryLabel)
        }
    }
}

/// One threat: what the enemy team stacks and who, then the options with their records.
private struct ThreatRows: View {
    let threat: SituationalThreat

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            InsetRow(minHeight: 40) {
                Image(systemName: symbol).font(.system(size: 13)).foregroundStyle(Palette.secondaryLabel).frame(width: 20)
                VStack(alignment: .leading, spacing: 1) {
                    Text(threat.title).font(.system(size: 13, weight: .semibold))
                    if !threat.detail.isEmpty {
                        Text(threat.detail).font(.system(size: 11)).foregroundStyle(Palette.secondaryLabel).lineLimit(1)
                    }
                }
            }
            if threat.options.isEmpty {
                InsetRow(minHeight: 28) {
                    Text("None of the usual late items fit.").font(.system(size: 11)).foregroundStyle(Palette.secondaryLabel)
                }
            } else {
                HStack(alignment: .top, spacing: 10) {
                    ForEach(threat.options) { OptionCell(option: $0) }
                    // Keeps one or two options at the width of four.
                    ForEach(0..<max(SituationalItems.optionsPerThreat - threat.options.count, 0), id: \.self) { _ in
                        Color.clear.frame(maxWidth: .infinity, maxHeight: 0)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 10)
            }
        }
    }

    private var symbol: String {
        switch threat.kind {
        case .healing: "heart"
        case .shields: "shield"
        case .physical: "bolt"
        case .magic: "sparkles"
        case .frontline: "person.3"
        }
    }
}

private struct OptionCell: View {
    let option: SituationalThreat.Option

    var body: some View {
        HStack(spacing: 8) {
            ItemIcon(id: option.item, size: 30)
            VStack(alignment: .leading, spacing: 1) {
                Text(DataDragon.shared.item(option.item)?.name ?? "Item \(option.item)")
                    .font(.system(size: 12))
                    .lineLimit(1)
                if let games = option.games, games >= SituationalItems.minGames {
                    HStack(spacing: 4) {
                        RatedPercent(value: option.winRate, games: games, size: 11)
                        Text("\(Format.compact(games)) games").font(.system(size: 10)).foregroundStyle(Palette.secondaryLabel).lineLimit(1)
                    }
                } else {
                    // A handful of games says nothing about a win rate.
                    Text("Few games").font(.system(size: 10)).foregroundStyle(Palette.secondaryLabel)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}
