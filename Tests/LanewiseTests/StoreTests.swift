import XCTest
@testable import Lanewise

@MainActor
final class StoreTests: LanewiseTestCase {
    /// Draft asks for lane meta from several places at once, and what they ask next depends on it.
    func testEveryCallerWaitsForLaneMeta() async throws {
        StubServer.answer { self.dataDragonReply($0, patch: "16.24.1") }
        await DataDragon.shared.load()
        var reply = StubServer.Reply.text(try envelope(String(decoding: fixture("lane-meta.txt"), as: UTF8.self)))
        reply.delay = 0.3
        StubServer.reset()
        StubServer.answer(inOrder: [reply])

        let store = MetaStore()
        @Sendable @MainActor func ask() async -> Int {
            await store.ensureLaneMeta()
            return store.laneMeta[.mid]?.count ?? 0
        }
        async let first = ask()
        async let second = ask()
        let seen = await [first, second]
        XCTAssertGreaterThan(seen[0], 0)
        XCTAssertEqual(seen[0], seen[1], "the second caller returned before the lane meta was there")
        XCTAssertEqual(StubServer.requests.count, 1)
    }

    private func profile(_ puuid: String, historyLoaded: Bool = true) -> PlayerProfile {
        var profile = PlayerProfile(puuid: puuid, summoner: nil, solo: nil, flex: nil, matches: [], mastery: nil)
        profile.historyLoaded = historyLoaded
        return profile
    }

    /// Ranks and recent games from the last game were shown until Lanewise was relaunched.
    func testPlayersAreLookedUpAgainForEachGame() {
        let monitor = GameMonitor(profiles: ["one": .loaded(profile("one"))])
        monitor.setPhase(.lobby)
        XCTAssertEqual(monitor.profiles.count, 1)
        monitor.setPhase(.champSelect)
        XCTAssertTrue(monitor.profiles.isEmpty)
    }

    func testUnfinishedProfilesGoWithTheConnection() {
        let kept = GameMonitor.finishedProfiles([
            "done": .loaded(profile("done")), "loading": .loading, "failed": .failed("HTTP 500"),
            "no history": .loaded(profile("no history", historyLoaded: false)),
        ])
        XCTAssertEqual(Array(kept.keys), ["done"])
    }
}
