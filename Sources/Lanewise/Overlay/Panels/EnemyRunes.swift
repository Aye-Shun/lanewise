import SwiftUI

/// Whether a player's keystone differs from the one on the page most players of that champion take.
enum RuneUsualness {
    /// Fewer games than this behind OP.GG's page and "usual" doesn't mean much.
    static let minGames = 100

    /// True when the keystone isn't the one on OP.GG's most popular page for the champion. The secondary tree is not
    /// compared: that page is only 30-50% of games, so a different tree is a common choice and flagged most players.
    /// Missing data (no page, a thin sample, runes the game didn't report) reads as usual.
    static func isUnusual(_ runes: LiveRunes, meta: ChampionMeta?) -> Bool {
        isUnusual(runes, usual: meta?.runes)
    }

    static func isUnusual(_ runes: LiveRunes, usual: OPRunePage?) -> Bool {
        guard let usual, (usual.play ?? 0) >= minGames else { return false }
        guard let keystone = runes.keystone?.id, let expected = usual.keystone else { return false }
        return keystone != expected
    }
}

/// An enemy's keystone and secondary tree, public once the game is live (Tab scoreboard). When the keystone isn't the
/// usual one for that champion it gets a ring and a ! mark, and the tooltip says which keystone OP.GG's page has.
struct EnemyRuneBadge: View {
    @Environment(GameMonitor.self) private var monitor
    @Environment(MetaStore.self) private var store
    @Environment(\.overlayScale) private var scale
    let player: LivePlayer
    let position: MetaPosition?

    var body: some View {
        if let runes = player.runes, let keystone = runes.keystone?.id {
            let meta = store.champion(DataDragon.shared.championKey(live: player), position, monitor.gameMode, sample: .other)?.value
            let unusual = RuneUsualness.isUnusual(runes, meta: meta)
            HStack(spacing: 2 * scale) {
                RemoteImage(url: DataDragon.shared.runeIcon(keystone), shape: .circle)
                    .frame(width: 14 * scale, height: 14 * scale)
                    .background(Circle().fill(Color.black.opacity(0.4)))
                    .overlay { if unusual { Circle().strokeBorder(Palette.caution, lineWidth: 1.5) } }
                    .overlay(alignment: .topLeading) {
                        if unusual {
                            Image(systemName: "exclamationmark")
                                .font(.system(size: 6 * scale, weight: .black))
                                .foregroundStyle(Color.black)
                                .frame(width: 8 * scale, height: 8 * scale)
                                .background(Circle().fill(Palette.caution))
                                .offset(x: -3 * scale, y: -3 * scale)
                        }
                    }
                if let tree = runes.secondaryRuneTree?.id {
                    RemoteImage(url: DataDragon.shared.runeIcon(tree), shape: .circle)
                        .frame(width: 10 * scale, height: 10 * scale)
                }
            }
            .fixedSize()
            .help(description(runes, meta: meta, unusual: unusual))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(description(runes, meta: meta, unusual: unusual))
        }
    }

    /// Names only, e.g. "Phase Rush, Resolve. Not the keystone on OP.GG's most popular Garen page (Conqueror)."
    private func description(_ runes: LiveRunes, meta: ChampionMeta?, unusual: Bool) -> String {
        func name(_ rune: LiveRune?) -> String? {
            rune?.displayName ?? rune?.id.map { DataDragon.shared.runeName($0) }
        }
        var text = [name(runes.keystone), name(runes.secondaryRuneTree)].compactMap { $0 }.joined(separator: ", ")
        if unusual, let expected = meta?.runes?.keystone {
            text += ". Not the keystone on OP.GG's most popular \(player.championName) page (\(DataDragon.shared.runeName(expected)))."
        }
        return text
    }
}
