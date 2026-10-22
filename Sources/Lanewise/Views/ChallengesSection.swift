import SwiftUI

/// The active improvement challenge (or the list to pick one from) and the ones finished.
struct ChallengesSection: View {
    @Environment(MatchHistoryStore.self) private var history
    private let store = ChallengeStore.shared

    var body: some View {
        let progress = store.progress()
        VStack(alignment: .leading, spacing: 20) {
            if let progress {
                ActiveChallenge(progress: progress)
            } else {
                ChallengePicker()
            }
            if !store.history.isEmpty {
                InsetSection("Past challenges", trailing: "\(store.completedCount) completed") {
                    ForEach(Array(store.history.prefix(6).enumerated()), id: \.element.id) { index, entry in
                        if index > 0 { RowDivider(inset: 46) }
                        FinishedRow(entry: entry)
                    }
                }
            }
        }
        .task(id: "\(store.active?.kind.rawValue ?? "")|\(SessionStore.shared.games.count)") { await readDetails() }
    }

    /// Kill participation needs each game's team kills, which only a game's details have. Read the ones since the
    /// challenge started (the games it can count, plus a couple of spare), one after another.
    private func readDetails() async {
        guard let active = store.active, active.kind.needsDetails, !SessionStore.shared.isDemo else { return }
        let since = SessionStore.shared.games.filter { $0.endedAt > active.startedAt }.sorted { $0.endedAt < $1.endedAt }
        for game in since.prefix(ChallengeKind.window + 2) {
            if Task.isCancelled { return }
            await history.loadDetail(game.id)
        }
    }
}

// MARK: - Pick a challenge

private struct ChallengePicker: View {
    private let store = ChallengeStore.shared

    var body: some View {
        let recent = Array(store.games.suffix(10))
        let suggested = Self.suggested(recent)
        InsetSection("Improvement challenge", trailing: "One at a time",
                     footer: "A challenge is judged on your next \(ChallengeKind.window) games and is done when you hit it in 3 of them (2 wins for Win 2 of 5). Remakes never count, and the farming and vision goals only count Summoner's Rift.") {
            ForEach(Array(ChallengeKind.allCases.enumerated()), id: \.element) { index, kind in
                if index > 0 { RowDivider(inset: 46) }
                InsetRow(minHeight: 48) {
                    ChallengeTile(kind: kind, size: 28)
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 6) {
                            Text(kind.title).font(.system(size: 13, weight: .medium))
                            if kind == suggested {
                                Label("Suggested", systemImage: "sparkles")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(Color.accentColor)
                                    .labelStyle(.titleAndIcon)
                                    .help("You hit this in a few of your recent games: within reach, but not a given")
                            }
                        }
                        Text(Self.caption(kind, recent)).font(.system(size: 11)).foregroundStyle(Palette.secondaryLabel)
                    }
                    Spacer()
                    Button("Start") { store.start(kind) }
                        .controlSize(.small)
                }
            }
        }
    }

    private static func caption(_ kind: ChallengeKind, _ recent: [ChallengeGame]) -> String {
        let (hits, judged) = rate(kind, recent)
        return judged >= 3 ? "\(kind.rule). You hit it in \(hits) of your last \(judged)." : kind.rule
    }

    private static func rate(_ kind: ChallengeKind, _ games: [ChallengeGame]) -> (hits: Int, judged: Int) {
        var hits = 0
        var judged = 0
        for game in games {
            switch kind.verdict(game) {
            case .hit: hits += 1; judged += 1
            case .miss: judged += 1
            case .skip, .waiting: break
            }
        }
        return (hits, judged)
    }

    /// The goal you hit about two games in five lately: within reach, but not already a habit.
    private static func suggested(_ recent: [ChallengeGame]) -> ChallengeKind? {
        var best: (kind: ChallengeKind, distance: Double)?
        for kind in ChallengeKind.allCases where !kind.needsDetails {
            let (hits, judged) = rate(kind, recent)
            guard judged >= 5 else { continue }
            let distance = abs(Double(hits) / Double(judged) - 0.4)
            if best == nil || distance < best!.distance { best = (kind, distance) }
        }
        return best?.kind
    }
}

// MARK: - The challenge in progress

private struct ActiveChallenge: View {
    private let store = ChallengeStore.shared
    let progress: ChallengeProgress

    var body: some View {
        let kind = progress.kind
        InsetSection("Improvement challenge", trailing: "Next \(ChallengeKind.window) games") {
            InsetRow(minHeight: 56) {
                ChallengeTile(kind: kind, size: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text(kind.title).font(.system(size: 15, weight: .semibold))
                    Text(kind.rule).font(.system(size: 11)).foregroundStyle(Palette.secondaryLabel)
                }
                Spacer()
                if progress.state == .running {
                    Button("Stop") { store.stop() }
                        .controlSize(.small)
                        .help("Drop this challenge")
                }
            }
            RowDivider(inset: 0)
            HStack(alignment: .top, spacing: 0) {
                ForEach(0..<ChallengeKind.window, id: \.self) { index in
                    let result = progress.results.indices.contains(index) ? progress.results[index] : nil
                    VStack(spacing: 4) {
                        ChallengeSlot(result: result, isNext: result == nil && index == progress.results.count && progress.state == .running)
                        Text(result?.value ?? " ")
                            .font(.system(size: 11)).monospacedDigit()
                            .foregroundStyle(Palette.secondaryLabel)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .padding(.vertical, 12)
            RowDivider(inset: 0)
            InsetRow(minHeight: 44) {
                status
                Spacer()
                if progress.state != .running {
                    Button("Choose Next") { store.finish() }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                }
            }
        }
    }

    @ViewBuilder private var status: some View {
        let kind = progress.kind
        VStack(alignment: .leading, spacing: 2) {
            switch progress.state {
            case .running:
                if progress.results.isEmpty {
                    Label("Starts with your next game", systemImage: "hourglass")
                        .font(.system(size: 13))
                } else {
                    Text("\(progress.hits) of \(kind.needed) hits · \(progress.gamesLeft) \(progress.gamesLeft == 1 ? "game" : "games") left")
                        .font(.system(size: 13, weight: .medium))
                }
            case .completed:
                Label("Completed with \(progress.hits) hits in \(progress.results.count) games", systemImage: "checkmark.seal.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Palette.positive)
            case .missed:
                Label("Missed: \(progress.hits) of \(kind.needed) hits in \(progress.results.count) games", systemImage: "xmark.circle")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Palette.caution)
            }
            Text(progress.state == .running ? kind.goal : "Pick another to keep going.")
                .font(.system(size: 11))
                .foregroundStyle(Palette.secondaryLabel)
            if progress.waiting > 0 {
                Text("\(progress.waiting) \(progress.waiting == 1 ? "game is" : "games are") waiting for details")
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.secondaryLabel)
            }
        }
    }
}

private struct FinishedRow: View {
    let entry: ChallengeStore.Finished

    var body: some View {
        InsetRow(minHeight: 44) {
            ChallengeTile(kind: entry.kind, size: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text(entry.kind.title).font(.system(size: 13, weight: .medium))
                Text("\(entry.hits) of \(entry.kind.needed) hits in \(entry.played) games · \(Format.relative(entry.finishedAt))")
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.secondaryLabel)
            }
            Spacer()
            if entry.completed {
                Label("Completed", systemImage: "checkmark.seal.fill").foregroundStyle(Palette.positive)
            } else {
                Label("Missed", systemImage: "xmark.circle").foregroundStyle(Palette.secondaryLabel)
            }
        }
        .font(.system(size: 12, weight: .medium))
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Pieces

/// The goal's icon on an accent tile, like the overlay panels' tiles.
struct ChallengeTile: View {
    let kind: ChallengeKind
    var size: CGFloat = 28

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.25, style: .continuous)
            .fill(Color.accentColor)
            .frame(width: size, height: size)
            .overlay {
                Image(systemName: kind.symbol)
                    .font(.system(size: size * 0.5, weight: .semibold))
                    .foregroundStyle(.white)
            }
    }
}

/// One of the challenge's games: the champion with a ✓ or ✗ on it, or an empty ring for a game still to play.
struct ChallengeSlot: View {
    let result: ChallengeProgress.Result?
    var isNext = false
    var size: CGFloat = 36

    var body: some View {
        if let result {
            Avatar(champion: result.champion, size: size)
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: result.hit ? "checkmark.circle.fill" : "xmark.circle.fill")
                        .font(.system(size: max(size * 0.45, 11), weight: .bold))
                        .foregroundStyle(result.hit ? Palette.positive : Palette.negative)
                        .background(Circle().fill(Palette.group).padding(1))
                        .offset(x: size * 0.1, y: size * 0.1)
                }
                .accessibilityLabel("\(result.hit ? "Hit" : "Miss"): \(result.value)")
        } else {
            Circle()
                .strokeBorder(isNext ? Color.accentColor : Palette.tertiaryLabel, style: StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
                .frame(width: size, height: size)
                .accessibilityLabel(isNext ? "Next game" : "Game to come")
        }
    }
}

// MARK: - Post-game card

/// How the last game moved the active challenge, at the bottom of the post-game card. The game is judged
/// from the numbers the card has; `SessionStore` only supplies how the challenge's games stand.
struct ChallengeProgressStrip: View {
    @Environment(MatchHistoryStore.self) private var history
    let game: HistoryGame
    private let store = ChallengeStore.shared

    var body: some View {
        if let active = store.active, let progress = store.progress(),
           progress.state == .running || progress.results.contains(where: { $0.id == game.gameId }) {
            let line = ChallengeGame(game, teamKills: teamKills)
            // A game the session recorded and the challenge didn't count came before it; one the session doesn't have
            // (a preview) is judged on its own numbers.
            let before = SessionStore.shared.games.contains { $0.id == game.gameId } && line.endedAt <= active.startedAt
            let verdict: ChallengeVerdict = before ? .skip : active.kind.verdict(line)
            RowDivider(inset: 0)
            InsetRow(minHeight: 48) {
                ChallengeTile(kind: active.kind, size: 28)
                VStack(alignment: .leading, spacing: 1) {
                    Text("\(heading(progress.state)) · \(active.kind.title)").font(.system(size: 12, weight: .semibold))
                    thisGame(verdict, before: before, kind: active.kind).font(.system(size: 11))
                }
                Spacer()
                HStack(spacing: 4) {
                    ForEach(0..<ChallengeKind.window, id: \.self) { index in
                        ChallengeSlot(result: progress.results.indices.contains(index) ? progress.results[index] : nil, size: 20)
                    }
                }
                Text("\(progress.hits) of \(active.kind.needed)")
                    .font(.numeral(12, .medium))
                    .foregroundStyle(Palette.secondaryLabel)
                    .frame(minWidth: 36, alignment: .trailing)
            }
            .task(id: game.gameId) {
                if active.kind.needsDetails, !SessionStore.shared.isDemo { await history.loadDetail(game.gameId) }
            }
        }
    }

    private func heading(_ state: ChallengeProgress.State) -> String {
        switch state {
        case .running: "Challenge"
        case .completed: "Challenge completed"
        case .missed: "Challenge missed"
        }
    }

    private var teamKills: Int? {
        guard case .loaded(let detail)? = history.details[game.gameId] else { return nil }
        return ChallengeGame.teamKills(in: detail, of: game.me.puuid)
    }

    @ViewBuilder private func thisGame(_ verdict: ChallengeVerdict, before: Bool, kind: ChallengeKind) -> some View {
        switch verdict {
        case .hit(let value):
            Label("This game: \(value), a hit", systemImage: "checkmark").foregroundStyle(Palette.positive)
        case .miss(let value):
            Label("This game: \(value), a miss", systemImage: "xmark").foregroundStyle(Palette.secondaryLabel)
        case .skip:
            Text(before ? "This game was before the challenge started"
                 : kind.riftOnly ? "This game doesn't count: Summoner's Rift only" : "This game doesn't count")
                .foregroundStyle(Palette.secondaryLabel)
        case .waiting:
            Text("Reading this game's details…").foregroundStyle(Palette.secondaryLabel)
        }
    }
}
