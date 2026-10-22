import SwiftUI
import UserNotifications

/// Suggests a break between games after a run of losses: one notification per losing streak, never during a game,
/// plus a soft line in the menu bar menu (`SessionSummaryMenuSection`). It reads today's games from `SessionStore`
/// and says nothing about how to play.
@MainActor
enum TiltReminder {
    /// The losses in a row at the top of a day's games.
    struct Streak: Equatable {
        let losses: Int
        /// The oldest loss of the run, which identifies the streak: it stays put while the run grows and changes after a win.
        let firstGameId: Int
    }

    /// The id of the streak the last reminder was for (kept so a relaunch doesn't repeat it).
    private static let remindedKey = "tiltRemindedStreak"

    /// Called by `SessionStore` after a real game is recorded. It is called again for a game whose LP arrives later,
    /// which finds the streak already reminded and does nothing.
    static func gameRecorded() {
        let store = SessionStore.shared
        let settings = AppSettings.shared
        guard !store.isDemo else { return }
        var reminded = UserDefaults.standard.object(forKey: remindedKey) as? Int
        guard let streak = evaluate(games: store.today, enabled: settings.tiltReminder, threshold: settings.tiltLossStreak,
                                    inGame: GameMonitor.shared.phase.isInGame, reminded: &reminded) else { return }
        UserDefaults.standard.set(reminded, forKey: remindedKey)
        deliver(streak)
    }

    /// The losing streak in `games` (today's, newest first), if there is one.
    static func lossStreak(in games: [SessionStore.Game]) -> Streak? {
        let run = games.prefix { !$0.win }
        guard let oldest = run.last else { return nil }
        return Streak(losses: run.count, firstGameId: oldest.id)
    }

    /// The streak to suggest a break for: long enough, the reminder on, and not in a game.
    static func suggestion(games: [SessionStore.Game], enabled: Bool, threshold: Int, inGame: Bool) -> Streak? {
        guard enabled, !inGame, let streak = lossStreak(in: games), streak.losses >= threshold else { return nil }
        return streak
    }

    /// The streak to remind about now, if it hasn't been reminded already; remembers it in `reminded`.
    /// A streak met during a game is left for the next record (or the next streak), so it can't land mid-game.
    static func evaluate(games: [SessionStore.Game], enabled: Bool, threshold: Int, inGame: Bool, reminded: inout Int?) -> Streak? {
        guard let streak = suggestion(games: games, enabled: enabled, threshold: threshold, inGame: inGame),
              reminded != streak.firstGameId else { return nil }
        reminded = streak.firstGameId
        return streak
    }

    static func title(losses: Int) -> String { "\(losses) losses in a row" }
    static let advice = "A short break might help."
    static func message(losses: Int) -> String { "\(title(losses: losses)). \(advice)" }

    private static func deliver(_ streak: Streak) {
        guard Notifier.isAvailable else { return }
        let title = title(losses: streak.losses)
        // Asking first: nobody has turned a notification setting on for this, so the first reminder may be the first ask.
        // (Once answered, this just reports the answer.)
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { granted, _ in
            guard granted else { return }
            // (The first answer can take a while; a game may have started by then.)
            Task { @MainActor in
                guard !GameMonitor.shared.phase.isInGame else { return }
                Notifier.post(title: title, body: advice)
            }
        }
    }
}

/// The reminder as the `tilt` snapshot scene shows it: the notification, and the menu bar menu with its soft line.
struct TiltReminderPreview: View {
    var body: some View {
        let losses = TiltReminder.lossStreak(in: SessionStore.shared.today)?.losses ?? AppSettings.shared.tiltLossStreak
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Notification, between games").font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.label)
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "binoculars.fill")
                        .font(.system(size: 17))
                        .foregroundStyle(.white)
                        .frame(width: 36, height: 36)
                        .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(TiltReminder.title(losses: losses)).font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.label)
                        Text(TiltReminder.advice).font(.system(size: 13)).foregroundStyle(Palette.label)
                    }
                    Spacer(minLength: 8)
                    Text("now").font(.system(size: 11)).foregroundStyle(Palette.secondaryLabel)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Palette.group, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Menu bar").font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.label)
                // The menu's own items, as the `menubar` scene shows them (a real menu draws them natively).
                VStack(alignment: .leading, spacing: 6) { SessionSummaryMenuSection(trailingDivider: false) }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Palette.group, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            Text("Once per losing streak, only between games, and again after a win or a new day.")
                .font(.system(size: 11)).foregroundStyle(Palette.secondaryLabel)
        }
    }
}

/// The checks the `tilt` scene prints: when the reminder fires and when it doesn't.
@MainActor
enum TiltDiagnostics {
    static func run() {
        func check(_ name: String, _ ok: Bool, _ detail: String) { print("\(ok ? "ok  " : "FAIL") \(name): \(detail)") }
        let store = SessionStore(fileURL: nil, announcesGames: false)
        let start = SessionStore.dayStart()
        func game(_ id: Int, win: Bool, lp: Int? = nil, yesterday: Bool = false) -> SessionStore.Game {
            let ended = start.addingTimeInterval(yesterday ? -3600 * Double(id) : 60 * Double(id))
            return SessionStore.Game(id: id, endedAt: ended, championId: 103, queueId: 420, win: win, remake: false, lpDelta: lp,
                                     kills: 3, deaths: 6, assists: 5, cs: 160, durationSec: 1700, visionScore: 15, damage: 14000)
        }
        var reminded: Int?
        func remind(inGame: Bool = false, enabled: Bool = true, threshold: Int = 3) -> TiltReminder.Streak? {
            TiltReminder.evaluate(games: store.today, enabled: enabled, threshold: threshold, inGame: inGame, reminded: &reminded)
        }

        store.record(game(1, win: false))
        store.record(game(2, win: false))
        check("below the threshold", remind() == nil, "2 losses in a row, threshold 3: nothing")
        store.record(game(3, win: false))
        check("fires at the threshold", remind(enabled: false) == nil && reminded == nil, "switched off: nothing, and the streak isn't used up")
        let first = remind()
        check("fires once", first == .init(losses: 3, firstGameId: 1), "3 losses in a row: \"\(TiltReminder.message(losses: first?.losses ?? 0))\"")
        check("same game again", remind() == nil, "recording game 3 again with its LP (as PostGameTracker's later record does) reminds nobody twice")
        store.record(game(3, win: false, lp: -17))
        check("LP filled in later", remind() == nil && store.games.first { $0.id == 3 }?.lpDelta == -17, "the later record of the same game: nothing")
        store.record(game(4, win: false))
        check("same streak", remind() == nil && TiltReminder.lossStreak(in: store.today)?.losses == 4, "a 4th loss in the same streak: nothing")
        check("banner stays", TiltReminder.suggestion(games: store.today, enabled: true, threshold: 3, inGame: false)?.losses == 4
                && TiltReminder.suggestion(games: store.today, enabled: true, threshold: 3, inGame: true) == nil,
              "the menu line shows the streak between games and is gone during one")
        store.record(game(5, win: true))
        check("a win resets", remind() == nil && TiltReminder.lossStreak(in: store.today) == nil, "after a win there is no streak")
        store.record(game(6, win: false))
        store.record(game(7, win: false))
        store.record(game(8, win: false))
        check("next streak", remind() == .init(losses: 3, firstGameId: 6), "3 more losses remind again")

        store.record(game(9, win: true))
        store.record(game(10, win: false))
        store.record(game(11, win: false))
        store.record(game(12, win: false))
        check("never during a game", remind(inGame: true) == nil && reminded == 6, "met during a game: nothing, and the streak stays unused")
        check("after the game", remind()?.firstGameId == 10, "the next record after the game reminds")

        let calm = SessionStore(fileURL: nil, announcesGames: false)
        calm.record(game(21, win: false, yesterday: true))
        calm.record(game(22, win: false, yesterday: true))
        calm.record(game(23, win: false))
        var none: Int?
        let quiet = [3, 2].map { TiltReminder.evaluate(games: calm.today, enabled: true, threshold: $0, inGame: false, reminded: &none) == nil }
        check("a new day", quiet == [true, true] && calm.games.count == 3 && calm.today.count == 1,
              "2 losses before 5 AM and 1 after count as 1 loss today (\(calm.games.count) games kept, \(calm.today.count) today)")

        let preview = SessionStore.shared
        check("preview day", preview.isDemo && TiltReminder.lossStreak(in: preview.today)?.losses == 3 && preview.todaySummary.streak == -3,
              "the sample day ends in \(TiltReminder.lossStreak(in: preview.today)?.losses ?? 0) losses; recording is ignored in a preview, so no real reminder can come from it")
    }
}
