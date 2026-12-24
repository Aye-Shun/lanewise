import XCTest
@testable import Lanewise

/// The League client's and the game's own APIs, from sample payloads. Nothing here connects to either.
final class LocalAPITests: LanewiseTestCase {
    private func lockfile(_ contents: String) throws -> LCUCredentials? {
        let install = FileManager.default.temporaryDirectory.appendingPathComponent("LanewiseTests-\(UUID().uuidString)")
        let folder = install.appendingPathComponent("Contents/LoL")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: install) }
        try Data(contents.utf8).write(to: folder.appendingPathComponent("lockfile"))
        return LCUCredentialsLocator.fromLockfile(installPath: install.path)
    }

    func testLockfile() throws {
        XCTAssertEqual(try lockfile("LeagueClient:4242:51234:sample-password:https\n"), LCUCredentials(port: 51234, password: "sample-password"))
        for broken in ["", "LeagueClient:4242", "LeagueClient:4242:port:sample-password:https"] { XCTAssertNil(try lockfile(broken), broken) }
        XCTAssertNil(LCUCredentialsLocator.fromLockfile(installPath: "/nonexistent"))
    }

    func testMatchHistoryKeepsTheGamesItCanRead() throws {
        let json = #"""
        {"games": {"games": [
          {"gameId": 1, "queueId": 420, "participants": [{"participantId": 3, "championId": 103, "stats": {"win": true, "item0": 3118}}],
           "participantIdentities": [{"participantId": 3, "player": {"puuid": "sample"}}]},
          {"gameId": "two"}, {"gameId": 3}
        ]}}
        """#
        let games = try JSONDecoder().decode(LCUMatchHistory.self, from: Data(json.utf8)).games?.games ?? []
        XCTAssertEqual(games.map { $0.value?.gameId }, [1, nil, 3])
        let mine = games[0].value?.participant(puuid: "sample")
        XCTAssertEqual(mine?.championId, 103)
        XCTAssertEqual(mine?.stats?.items, [3118, 0, 0, 0, 0, 0, 0])
        XCTAssertNil(games[2].value?.participant(puuid: "sample"))
    }

    func testLiveGameSkipsEventsItCannotRead() throws {
        let live = try JSONDecoder().decode(LiveGameData.self, from: Data(Fixtures.allGameData.utf8))
        XCTAssertEqual(live.events?.events?.count, 6)
        XCTAssertEqual(live.events?.events?.compactMap(\.value).count, 5)
        XCTAssertEqual(live.activePlayer?.level, 12)
    }
}
