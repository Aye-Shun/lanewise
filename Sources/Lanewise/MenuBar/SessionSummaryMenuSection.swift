import AppKit
import Observation
import SwiftUI

/// Today's wins, losses, LP and streak at the top of the menu bar menu, then the last five results and, after a run of
/// losses, a soft suggestion to take a break. The menu is a native one (`MenuBarExtra` in its default style), so this
/// uses only what such a menu draws: Text, Label with an image, Divider. Reads `SessionStore` only; nothing shows with the
/// setting off or before today's first game.
struct SessionSummaryMenuSection: View {
    @Environment(AppSettings.self) private var settings
    @Environment(GameMonitor.self) private var monitor
    /// The menu's separator below the section (the `tilt` preview draws the items in a box without it).
    var trailingDivider = true

    var body: some View {
        let store = SessionStore.shared
        let today = store.today
        if settings.sessionInMenuBar, !today.isEmpty {
            let recent = Array(today.prefix(5))
            Text(Self.title(store.todaySummary))
            Label {
                Text(Self.recentTitle(recent))
            } icon: {
                Image(nsImage: SessionStrip.shared.image(for: recent))
            }
            // A menu item's Label draws no icon in the default style without this.
            .labelStyle(.titleAndIcon)
            // A preview isn't a game, so it still shows the line.
            if let streak = TiltReminder.suggestion(games: today, enabled: settings.tiltReminder, threshold: settings.tiltLossStreak,
                                                    inGame: monitor.status != .demo && monitor.phase.isInGame) {
                Label(TiltReminder.message(losses: streak.losses), systemImage: "cup.and.saucer")
                    .labelStyle(.titleAndIcon)
            }
            if trailingDivider { Divider() }
        }
    }

    /// "Today: 2W 3L · −18 LP · 3 losses in a row".
    static func title(_ summary: SessionStore.Summary) -> String {
        var parts = ["Today: \(summary.wins)W \(summary.losses)L"]
        if let lp = summary.lp { parts.append(lp == 0 ? "0 LP" : "\(lp > 0 ? "+" : "−")\(abs(lp)) LP") }
        if abs(summary.streak) >= 2 { parts.append("\(abs(summary.streak)) \(summary.streak > 0 ? "wins" : "losses") in a row") }
        return parts.joined(separator: " · ")
    }

    /// "Last 5: L L L W W", newest first.
    static func recentTitle(_ games: [SessionStore.Game]) -> String {
        let results = games.map { $0.win ? "W" : "L" }.joined(separator: " ")
        return games.count == 1 ? "Last game: \(results)" : "Last \(games.count): \(results)"
    }
}

/// The champion icons of the last games as one image for a menu item, since a menu can't lay out views. Each icon sits in a
/// green ring for a win and a dashed, dimmed red one for a loss, so it reads without color too. An icon that isn't loaded
/// yet is a grey disc, and the menu redraws when it arrives. A download that fails isn't tried again this session, so an
/// offline menu doesn't loop.
@MainActor @Observable
final class SessionStrip {
    static let shared = SessionStrip()
    /// Counts icons that have arrived (not failed ones), so a menu that drew placeholders draws again.
    private(set) var arrived = 0
    @ObservationIgnored private var loading: Set<URL> = []

    private static let side: CGFloat = 16
    private static let gap: CGFloat = 4

    func image(for games: [SessionStore.Game]) -> NSImage {
        _ = arrived
        let icons: [NSImage?] = games.map { game in
            guard let url = DataDragon.shared.championIcon(game.championId) else { return nil }
            if let hit = ImageCache.shared.cached(url) { return hit }
            fetch(url)
            return nil
        }
        let wins = games.map(\.win)
        let side = Self.side
        let step = side + Self.gap
        let image = NSImage(size: NSSize(width: step * CGFloat(max(games.count, 1)) - Self.gap, height: side), flipped: false) { _ in
            for (index, icon) in icons.enumerated() {
                let box = NSRect(x: CGFloat(index) * step, y: 0, width: side, height: side)
                NSGraphicsContext.saveGraphicsState()
                NSBezierPath(ovalIn: box).addClip()
                if let icon {
                    // Data Dragon art has a baked-in rim, so it's drawn a little oversize.
                    icon.draw(in: box.insetBy(dx: -side * 0.06, dy: -side * 0.06), from: .zero, operation: .sourceOver, fraction: wins[index] ? 1 : 0.55)
                } else {
                    NSColor.quaternaryLabelColor.setFill()
                    box.fill()
                }
                NSGraphicsContext.restoreGraphicsState()
                let ring = NSBezierPath(ovalIn: box.insetBy(dx: 0.75, dy: 0.75))
                ring.lineWidth = 1.5
                if !wins[index] { ring.setLineDash([2.4, 1.6], count: 2, phase: 0) }
                (wins[index] ? NSColor.systemGreen : NSColor.systemRed).setStroke()
                ring.stroke()
            }
            return true
        }
        image.accessibilityDescription = zip(games, wins).map { game, win in
            "\(DataDragon.shared.champion(game.championId)?.name ?? "Game"), \(win ? "win" : "loss")"
        }.joined(separator: "; ")
        return image
    }

    private func fetch(_ url: URL) {
        guard loading.insert(url).inserted else { return }
        Task {
            // A failed URL stays in `loading` and `arrived` stays put, so the menu doesn't re-evaluate into another fetch.
            guard await ImageCache.shared.image(for: url) != nil else { return }
            loading.remove(url)
            arrived += 1
        }
    }
}
