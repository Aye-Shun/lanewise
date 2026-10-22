import SwiftUI

/// Recent games by top players on your champion (OP.GG's ladder for it in one region), with a button that copies a
/// game's runes and items to the client. Closed until you open it: nothing is requested before that. The button is the
/// only thing here that writes to League, and only when you click it.
struct ProBuildsSection: View {
    @Environment(GameMonitor.self) private var monitor
    @Environment(MetaStore.self) private var store
    @Environment(AppSettings.self) private var settings

    @State private var open = false

    var body: some View {
        let mode = monitor.gameMode
        if settings.showProBuilds, mode.isRift {
            let champion = monitor.myChampionId
            let region = settings.proBuildsRegion
            let name = DataDragon.shared.champion(champion)?.name
            let load = ProBuildsStore.shared.builds(champion, region: region)

            // The common rune page is what lock-in imports (unless that's off), so a pro page copied before it is replaced.
            let common = store.champion(champion, monitor.myPosition, mode)?.value?.runes
            let swapped = ProBuildRunes.replacedAtLockIn(monitor: monitor, settings: settings)
            let copiesRunes = load?.value?.contains { $0.runePage(common: common) != nil } == true

            InsetSection("Top players' builds", trailing: region,
                         footer: open && load?.value?.isEmpty == false ? footer(swapNote: swapped && copiesRunes) : nil) {
                Button { open.toggle() } label: {
                    InsetRow(minHeight: 40) {
                        Image(systemName: "trophy").font(.system(size: 13)).foregroundStyle(Palette.secondaryLabel).frame(width: 20)
                        Text(name.map { "Recent games by top \($0) players" } ?? "Recent games by top players")
                            .font(.system(size: 13))
                        Spacer()
                        Image(systemName: open ? "chevron.up" : "chevron.down")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Palette.tertiaryLabel)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint(open ? "Hides the builds" : "Loads and shows the builds")

                if open {
                    RowDivider(inset: 0)
                    rows(champion, name, region, load, common: common, swapped: swapped)
                }
            }
            .onAppear { if SnapshotHooks.proBuildsOpen { open = true } }
            // Only an open section asks OP.GG for anything, and not for every champion hovered past: the request
            // waits out a short pause (a cancelled task never starts it; the preview has no requests to save).
            .task(id: "\(open)|\(champion ?? 0)|\(region)|\(mode.rawValue)|\(monitor.status == .demo)") {
                guard open else { return }
                if monitor.status != .demo {
                    try? await Task.sleep(for: .milliseconds(600))
                    guard !Task.isCancelled else { return }
                }
                await ProBuildsStore.shared.ensure(champion, region: region)
            }
        }
    }

    private func footer(swapNote: Bool) -> String {
        let text = "The most-played accounts on this champion in the region, with each one's latest ranked game and what they finished it with. OP.GG lists a game's keystone and rune trees but not its other runes, so the runes are copied when both trees match the common page; otherwise only the items are."
        return swapNote ? text + " " + ProBuildRunes.swapNote : text
    }

    @ViewBuilder private func rows(_ champion: Int?, _ name: String?, _ region: String, _ load: MetaLoad<[ProBuild]>?,
                                   common: OPRunePage?, swapped: Bool) -> some View {
        if champion == nil {
            InsetRow {
                Image(systemName: "hand.point.up.left").font(.system(size: 13)).foregroundStyle(Palette.secondaryLabel)
                Text("Hover or lock in a champion to see what top players build.").font(.system(size: 13)).foregroundStyle(Palette.secondaryLabel)
            }
        } else {
            switch load {
            case .loaded(let builds)?:
                if builds.isEmpty {
                    InsetRow {
                        Text("No recent ranked games on \(name ?? "this champion") from the top \(region) players.")
                            .font(.system(size: 13)).foregroundStyle(Palette.secondaryLabel)
                    }
                }
                ForEach(Array(builds.enumerated()), id: \.element.id) { index, build in
                    if index > 0 { RowDivider() }
                    ProBuildRow(build: build, common: common, swapped: swapped)
                }
            case .failed(let message)?:
                InsetRow { Text(message).font(.system(size: 13)).foregroundStyle(Palette.secondaryLabel) }
            default:
                LoadingRow(text: "Loading top players' games…")
            }
        }
    }
}

private struct ProBuildRow: View {
    @Environment(GameMonitor.self) private var monitor
    let build: ProBuild
    /// The champion's common rune page, which the runes are copied onto.
    let common: OPRunePage?
    /// Lock-in will replace a copied rune page with the common one.
    let swapped: Bool

    private enum ApplyState: Equatable {
        case idle, applying, applied(String), failed(String)
    }

    @State private var state = ApplyState.idle

    var body: some View {
        let page = build.runePage(common: common)
        VStack(alignment: .leading, spacing: 0) {
            InsetRow(minHeight: 36) {
                result
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Text(build.proName ?? build.player).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                        if build.proName != nil {
                            Text(build.player).font(.system(size: 11)).foregroundStyle(Palette.secondaryLabel).lineLimit(1)
                        }
                    }
                    Text([build.tier, "#\(build.tag)"].compactMap { $0 }.joined(separator: " · "))
                        .font(.system(size: 11))
                        .foregroundStyle(Palette.secondaryLabel)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                KDAText(kills: build.kills, deaths: build.deaths, assists: build.assists)
                Text("\(build.cs) CS").font(.system(size: 11)).monospacedDigit().foregroundStyle(Palette.secondaryLabel)
                Text("\(build.seconds / 60) min").font(.system(size: 11)).monospacedDigit().foregroundStyle(Palette.secondaryLabel)
                if let date = build.date {
                    Text(Format.relative(date)).font(.system(size: 11)).foregroundStyle(Palette.secondaryLabel).lineLimit(1)
                }
            }
            InsetRow(minHeight: 40) {
                runes
                Rectangle().fill(Palette.separator).frame(width: 1, height: 20)
                HStack(spacing: 4) {
                    ForEach(Array(build.items.enumerated()), id: \.offset) { ItemIcon(id: $0.element, size: 26) }
                }
                Spacer(minLength: 8)
                action(page)
            }
            .padding(.bottom, 2)
        }
        .onChange(of: build.id) { _, _ in state = .idle }
        .onChange(of: swapped) { was, now in
            // Lock-in replaced the copied runes with the common page: offer the button again.
            if was, !now, page != nil, case .applied = state { state = .idle }
        }
    }

    /// Win or loss, in words and a glyph as well as color.
    private var result: some View {
        Label(build.win ? "Win" : "Loss", systemImage: build.win ? "checkmark.circle.fill" : "xmark.circle.fill")
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(build.win ? Palette.positive : Palette.negative)
            .frame(width: 54, alignment: .leading)
    }

    private var runes: some View {
        HStack(spacing: 6) {
            if let keystone = build.keystone {
                RuneIcon(id: keystone, size: 24)
                Text(DataDragon.shared.runeName(keystone)).font(.system(size: 12)).lineLimit(1)
            }
            ForEach([build.primaryTree, build.secondaryTree].compactMap { $0 }, id: \.self) { RuneIcon(id: $0, size: 14) }
        }
    }

    @ViewBuilder private func action(_ page: OPRunePage?) -> some View {
        switch state {
        case .applying:
            ProgressView().controlSize(.small)
        case .applied(let what):
            VStack(alignment: .trailing, spacing: 1) {
                Label("Added \(what) to League", systemImage: "checkmark.circle.fill")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Palette.positive)
                if swapped, page != nil {
                    Text("The runes are replaced when you lock in.").font(.system(size: 10)).foregroundStyle(Palette.secondaryLabel)
                }
            }
        case .failed(let message):
            Text(message).font(.system(size: 11)).foregroundStyle(Palette.negative).lineLimit(2).frame(maxWidth: 220, alignment: .trailing)
        case .idle:
            EmptyView()
        }
        if state != .applying {
            Button(page == nil ? "Use these items" : "Use these runes and items") { apply(page) }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(monitor.status != .connected || monitor.lcu == nil)
                .help(help(page))
        }
    }

    /// "Ahri pro", or just the name when the client's 25-character page name limit would cut the " pro" short.
    private static func runePageName(_ name: String) -> String {
        (RunePageWriter.namePrefix + name + " pro").count <= 25 ? name + " pro" : name
    }

    private func help(_ page: OPRunePage?) -> String {
        guard monitor.status == .connected else { return "Connect to League to copy this build" }
        let name = DataDragon.shared.champion(build.champion)?.name ?? "this champion"
        if page == nil {
            return "Adds an item set named “Lanewise pro: \(name)” to League. This game's rune trees differ from the common page, and OP.GG doesn't list its other runes, so no rune page is added."
        }
        let added = "Adds an item set named “Lanewise pro: \(name)” and a rune page named “\(RunePageWriter.namePrefix + Self.runePageName(name))”, replacing the ones Lanewise added before. Your own pages and sets are never changed."
        return swapped ? added + " " + ProBuildRunes.swapNote : added
    }

    private func apply(_ page: OPRunePage?) {
        guard let client = monitor.lcu, let summonerId = monitor.me?.summonerId,
              let info = DataDragon.shared.champion(build.champion) else { return }
        state = .applying
        let set = ItemSetWriter.itemSet(uid: ProBuildsStore.itemSetUID, title: "Lanewise pro: \(info.name)", champion: info,
                                        mode: monitor.gameMode, blocks: build.itemBlocks)
        Task {
            do {
                if let page { try await RunePageWriter(client: client).apply(page, championName: Self.runePageName(info.name)) }
                try await ItemSetWriter(client: client).apply(set, summonerId: summonerId)
                state = .applied(page == nil ? "items" : "runes and items")
            } catch {
                state = .failed(error.localizedDescription)
            }
        }
    }
}

/// When a copied rune page is lost to the lock-in import.
private enum ProBuildRunes {
    static let swapNote = "Lanewise swaps in the common rune page when you lock in; copy the runes after locking in to keep these."

    /// Champ select, not locked in, with rune import on: lock-in replaces Lanewise's rune page with the common one.
    @MainActor static func replacedAtLockIn(monitor: GameMonitor, settings: AppSettings) -> Bool {
        settings.autoImportRunes && monitor.phase == .champSelect && !monitor.localLockedIn
    }
}
