import XCTest
@testable import Lanewise

/// OP.GG's payloads as they were on 24 December 2026, cut down to a few entries each (`Fixtures`).
@MainActor
final class OPGGPayloadTests: LanewiseTestCase {
    // MARK: Teamfight Tactics comps

    /// Traits became an object, the numbers moved from `deck` to `label`, and positions and early boards are gone.
    func testCompsInTheCurrentShape() throws {
        let data = try payload("tft-decks.json")
        XCTAssertTrue(OPGGPayload.hasDecks(data))
        let (decks, games, patch) = try TFTStore.parseDecks(data)
        XCTAssertNil(games)
        XCTAssertEqual(patch, "19.2b")
        XCTAssertEqual(decks.map(\.name), ["Choreographer Mordekaiser", "Illbeats Draven/Kai'Sa"])

        let deck = try XCTUnwrap(decks.first)
        XCTAssertEqual(deck.tier, "OP")
        XCTAssertEqual(deck.avgPlacement, 3.91)
        XCTAssertEqual(deck.top4Rate, 0.6085)
        XCTAssertEqual(deck.games, 52330)
        XCTAssertTrue(deck.earlier.isEmpty)
        XCTAssertFalse(deck.final.hasPositions)
        XCTAssertEqual(deck.final.units.count, 9)
        XCTAssertEqual(deck.final.unitsByImportance.first?.key, "DA_Mordekaiser19")
        XCTAssertEqual(deck.final.unitsByImportance.first?.items.count, 3)

        // Most units first, all active; the tier isn't given, so none is claimed.
        XCTAssertEqual(deck.final.traits.first, TFTTraitCount(key: "DA_Pentakill19", style: nil, units: 5))
        XCTAssertEqual(deck.final.traits.count, 8)
        XCTAssertTrue(deck.final.traits.allSatisfy(\.isActive))
        XCTAssertEqual(TFTStyle.traitTier(nil), "Active")
    }

    func testCompsInTheShapeBefore() throws {
        let data = Data(Fixtures.tftDecks.utf8)
        XCTAssertTrue(OPGGPayload.hasDecks(data))
        let (decks, games, _) = try TFTStore.parseDecks(data)
        XCTAssertEqual(decks.map(\.id), ["deck-op", "deck-s"])
        XCTAssertEqual(games, 761_944)
        XCTAssertEqual(decks.last?.earlier.map(\.level), [5])
        XCTAssertEqual(decks.last?.final.traits.last?.isActive, false)
    }

    func testCompsThatCannotBeReadAreNotAnEmptyList() {
        XCTAssertFalse(OPGGPayload.hasDecks(Data(#"{"data": [{"deckId": "a", "board": []}]}"#.utf8)))
        XCTAssertFalse(OPGGPayload.hasDecks(Data(#"{"decks": []}"#.utf8)))
        XCTAssertTrue(OPGGPayload.hasDecks(Data(#"{"data": []}"#.utf8)), "a new set has no comps yet")
    }

    // MARK: League

    func testChampionAnalysis() throws {
        let data = try payload("champion-analysis.txt")
        XCTAssertTrue(OPGGPayload.hasAnalysis(data))
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let meta = ChampionMeta(try XCTUnwrap(decoder.decode(OPResponse.self, from: data).data))
        XCTAssertEqual(meta.runes?.isComplete, true)
        XCTAssertEqual(meta.core?.items.count, 3)
        XCTAssertFalse(meta.fourth.isEmpty)
        XCTAssertFalse(meta.strongAgainst.isEmpty)
        XCTAssertFalse(OPGGPayload.hasAnalysis(Data(#"{"result": {}}"#.utf8)))
    }

    func testLaneMeta() async throws {
        StubServer.answer { self.dataDragonReply($0, patch: "16.24.1") }
        await DataDragon.shared.load()
        let data = try payload("lane-meta.txt")
        XCTAssertTrue(OPGGPayload.hasLaneMeta(data))
        let lanes = try XCTUnwrap(MetaStore.parseLaneMeta(data))
        XCTAssertEqual(lanes[.mid]?.contains { $0.champion == 103 }, true)
        XCTAssertFalse(OPGGPayload.hasLaneMeta(Data(#"{"data": {"positions": {"mid": [{"name": "Ahri"}]}}}"#.utf8)))
    }

    func testMatchupGuide() throws {
        let data = try payload("matchup-guide.json")
        XCTAssertTrue(OPGGPayload.hasMatchup(data))
        let matchup = try XCTUnwrap(MetaStore.parseMatchup(data, my: 103, opponent: 157, position: .mid))
        XCTAssertEqual(matchup.playStyle, "even")
        XCTAssertEqual(matchup.counters.count, 3)
        XCTAssertNotNil(matchup.runes)
        XCTAssertNotNil(matchup.opponentTip)
    }

    func testAramAugments() throws {
        let data = try payload("aram-augments.txt")
        XCTAssertTrue(OPGGPayload.hasAugments(data))
        // The last one is taken by nobody, which makes its score meaningless.
        XCTAssertEqual(try MetaStore.parseAugments(data).map(\.name), ["Brass Blast", "Urf's Champion", "Juiced"])
    }

    // MARK: Player Lookup

    func testRecentGames() throws {
        let (games, references) = try OPGGLookup.parseMatches(payload("player-matches.txt"), gameName: "sample player", tagLine: "test", region: "NA")
        XCTAssertEqual(games.map(\.queueId), [440, 420, 420])
        XCTAssertEqual(games.map(\.me.win), [false, true, false])
        XCTAssertEqual(games.map(\.endedInRemake), [false, false, true])
        XCTAssertEqual(games[1].me.cs, 184)
        XCTAssertEqual(games[1].me.position, "MIDDLE")
        XCTAssertEqual(games[1].me.items, [2421, 3171, 2503, 1082, 3100, 0, 0])
        XCTAssertEqual(references[games[1].gameId]?.id, "sample-game-1")
    }

    /// OP.GG answers with a bare `[]` here, which used to read as "unexpected response".
    func testAPlayerWithNoRecentGames() throws {
        XCTAssertTrue(try OPGGLookup.parseMatches(Data("[]".utf8), gameName: "a", tagLine: "b", region: "KR").games.isEmpty)
        XCTAssertThrowsError(try OPGGLookup.parseMatches(Data("{}".utf8), gameName: "a", tagLine: "b", region: "KR"))
    }

    func testMessagesForFailedLookups() {
        typealias Failure = OPGGClient.OPGGError
        XCTAssertEqual(OPGGLookup.message(for: URLError(.notConnectedToInternet)), "Can't reach OP.GG. Check your internet connection and try again.")
        XCTAssertEqual(OPGGLookup.message(for: URLError(.timedOut)), "OP.GG took too long to answer. Try again in a moment.")
        XCTAssertEqual(OPGGLookup.message(for: Failure.unavailable(503)), "OP.GG isn't answering right now (error 503). Try again in a moment.")
        XCTAssertEqual(OPGGLookup.message(for: Failure.rateLimited(until: Date())), "OP.GG is limiting requests right now. Try again in a minute.")
    }
}
