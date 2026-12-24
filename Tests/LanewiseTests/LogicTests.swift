import XCTest
@testable import Lanewise

final class LogicTests: XCTestCase {
    func testVersions() {
        XCTAssertTrue(AppVersion.isNewer("v1.10.0", than: "1.9.9"))
        XCTAssertTrue(AppVersion.isNewer("1.6.2", than: "1.6.1"))
        XCTAssertFalse(AppVersion.isNewer("1.6", than: "1.6.0"))
        XCTAssertFalse(AppVersion.isNewer("1.6.0", than: "1.6.1"))
        XCTAssertFalse(AppVersion.isNewer("latest", than: "1.0"))
    }

    func testGameModes() {
        XCTAssertEqual(GameMode(mapId: 11, queueId: 420), .summonersRift)
        XCTAssertEqual(GameMode(mapId: 11, queueId: 440), .flex)
        XCTAssertEqual(GameMode(mapId: 12, queueId: 450), .aram)
        XCTAssertEqual(GameMode(mapId: 12, queueId: 2400), .aramMayhem)
        XCTAssertEqual(GameMode(mapId: 11, queueId: 900), .urf)
        XCTAssertEqual(GameMode(mapId: 22, queueId: 1100), .tft)
        XCTAssertEqual(GameMode(mapId: 99, queueId: 9999), .unsupported)
    }

    @MainActor
    func testRankOfTheBuilds() {
        func filter(_ tier: String) -> String? {
            BuildTier.filter(for: .mine, rank: RankInfo(tier: tier, division: "I", leaguePoints: 0, wins: 1, losses: 1), lastKnownTier: nil)
        }
        XCTAssertEqual(["GOLD", "DIAMOND", "CHALLENGER"].map(filter), ["gold", "diamond_plus", "master_plus"])
        XCTAssertEqual(BuildTier.filter(for: .mine, rank: nil, lastKnownTier: "SILVER"), "silver")
        XCTAssertEqual(BuildTier.filter(for: .mine, rank: nil, lastKnownTier: nil), "all")
        XCTAssertNil(BuildTier.filter(for: .emeraldPlus, rank: nil, lastKnownTier: "SILVER"))
        XCTAssertEqual(BuildTier.broaderFilters(than: "diamond_plus"), ["emerald_plus", "all"])
        XCTAssertEqual(BuildTier.label("master_plus"), "Master+")
    }

    func testRiotIDsFromALobby() {
        let chat = "First Sample#NA1 joined the lobby\nSecond#EUW joined the lobby\nfirst sample#na1 joined the lobby"
        XCTAssertEqual(LobbyPaste.riotIDs(from: chat), ["First Sample#NA1", "Second#EUW"])
        XCTAssertTrue(LobbyPaste.riotIDs(from: "no ids here").isEmpty)
        XCTAssertEqual(LobbyPaste.riotIDs(from: (1...14).map { "Player \($0)#NA1" }.joined(separator: "\n")).count, LobbyPaste.limit)
    }
}
