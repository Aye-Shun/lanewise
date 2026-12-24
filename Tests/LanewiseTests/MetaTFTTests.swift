import XCTest
@testable import Lanewise

/// MetaTFT's two files as they were on 24 December 2026, cut down to four comps and to one comp's own units.
@MainActor
final class MetaTFTTests: LanewiseTestCase {
    private func deck(_ keys: [String], carry: String? = nil) throws -> TFTDeck {
        let units = keys.map { ["key": $0, "tier": 2, "isCore": $0 == carry, "items": $0 == carry ? ["a", "b", "c"] : []] as [String: Any] }
        let data = try JSONSerialization.data(withJSONObject: ["data": [["id": keys.joined(), "name": ["en_US": "Comp"], "units": units]]])
        return try XCTUnwrap(TFTStore.parseDecks(data).decks.first)
    }

    private let mordekaiser = ["DA_Mordekaiser19", "DA_Yorick19", "DA_Mel19", "DA_Garen19", "DA_Nidalee19", "DA_Rell19",
                               "DA_Viego19", "DA_Karthus19", "DA_Olaf19"]

    private func serve(comps: StubServer.Reply? = nil, comp: StubServer.Reply? = nil) throws {
        let comps = try comps ?? StubServer.Reply(body: fixture("metatft-comps.json"))
        let comp = try comp ?? StubServer.Reply(body: fixture("metatft-comp.json"))
        StubServer.answer { url in
            switch url.lastPathComponent {
            case "patch": .text(#"{"patch": "19.2", "b_patch_version": "b"}"#)
            case "comps_data": comps
            default: comp
            }
        }
    }

    // MARK: Finding the comp

    func testMatchesTheSameUnits() throws {
        let comps = try XCTUnwrap(MetaTFT.parseComps(fixture("metatft-comps.json")))
        XCTAssertEqual(comps.map(\.id), ["431000", "431001", "431003", "431005"])
        XCTAssertEqual(MetaTFT.match(try deck(mordekaiser), in: comps)?.id, "431001")
    }

    func testOneSwappedUnitStillMatchesAndMoreDoNot() throws {
        let comps = try XCTUnwrap(MetaTFT.parseComps(fixture("metatft-comps.json")))
        XCTAssertEqual(MetaTFT.match(try deck(mordekaiser.dropLast() + ["DA_Kayle19"]), in: comps)?.id, "431001")
        XCTAssertNil(MetaTFT.match(try deck(mordekaiser.dropLast(2) + ["DA_Kayle19", "DA_Gnar19"]), in: comps))
    }

    /// Two comps with the same units: the one named after the carry, else the one played most.
    func testSameUnitsAreToldApartByTheCarry() throws {
        let comps = try XCTUnwrap(MetaTFT.parseComps(fixture("metatft-comps.json")))
        let units = try XCTUnwrap(comps.first { $0.id == "431003" }).units.sorted()
        XCTAssertEqual(MetaTFT.match(try deck(units, carry: "DA_Kennen19"), in: comps)?.id, "431003")
        XCTAssertEqual(MetaTFT.match(try deck(units, carry: "DA_Jax19"), in: comps)?.id, "431005")
        XCTAssertEqual(MetaTFT.match(try deck(units, carry: "DA_Lillia19"), in: comps)?.id, "431005")
    }

    // MARK: The board

    /// The board MetaTFT's own page drew for this comp from the same numbers.
    func testArrangesTheBoardAsMetaTFTDoes() throws {
        let layout = try XCTUnwrap(MetaTFT.parseLayout(fixture("metatft-comp.json")))
        XCTAssertEqual(layout.arrange(mordekaiser).mapValues(\.cell), [
            "DA_Nidalee19": 1, "DA_Karthus19": 2, "DA_Mel19": 7, "DA_Mordekaiser19": 14, "DA_Viego19": 23,
            "DA_Rell19": 24, "DA_Yorick19": 25, "DA_Garen19": 26, "DA_Olaf19": 27,
        ])
        let final = try deck(mordekaiser).adding(layout).final
        XCTAssertEqual(final.unit(x: 1, y: 1)?.key, "DA_Nidalee19", "the left of the back row")
        XCTAssertEqual(final.unit(x: 5, y: 4)?.key, "DA_Garen19", "the front row")
        XCTAssertTrue(final.units.allSatisfy { $0.x != nil && $0.y != nil })
    }

    func testEveryUnitGetsAHexWhenFavouritesClash() {
        typealias Spot = TFTLayout.Spot
        let layout = TFTLayout(spots: [
            "a": [Spot(cell: 1, count: 900), Spot(cell: 2, count: 100)],
            "b": [Spot(cell: 1, count: 500)],
            "rare": [Spot(cell: 9, count: 12)],
        ], earlier: [])
        XCTAssertEqual(layout.arrange(["a", "b", "rare", "unknown"]).mapValues(\.cell), ["a": 2, "b": 1])
        XCTAssertEqual(layout.arrange([]), [:])
    }

    func testEarlierBoardsAreTheMostPlayed() throws {
        let layout = try XCTUnwrap(MetaTFT.parseLayout(fixture("metatft-comp.json")))
        XCTAssertEqual(layout.earlier.map(\.level), [4, 5, 6, 7])
        XCTAssertEqual(layout.earlier.first?.units.map(\.key), ["DA_Annie19", "DA_Gnar19", "DA_Karthus19", "DA_Olaf19"])
        XCTAssertNotNil(layout.earlier.first?.roundWinRate)
        let boards = try deck(mordekaiser, carry: "DA_Mordekaiser19").adding(layout).earlier
        XCTAssertTrue(boards.allSatisfy { !$0.hasPositions }, "MetaTFT doesn't say where they stand at these levels")
        XCTAssertEqual(boards.last?.units.filter(\.isCore).map(\.key), ["DA_Mordekaiser19"])
    }

    func testBoardsNobodyShouldCopyAreLeftOut() {
        let text = #"{"results": {"early_options": {"4": [{"unit_list": "DA_A&DA_TrainingDummy", "count": 9000, "win": 0.5}, {"unit_list": "DA_A&DA_B", "count": 500, "win": 0.4}, {"count": 1}], "5": [{"unit_list": "DA_A", "count": 3}]}}}"#
        let layout = MetaTFT.parseLayout(Data(text.utf8))
        XCTAssertEqual(layout?.earlier.map { $0.units.map(\.key) }, [["DA_A", "DA_B"]])
    }

    /// OP.GG's own hexes and boards win if they come back.
    func testOPGGsOwnBoardsAreKept() throws {
        let layout = try XCTUnwrap(MetaTFT.parseLayout(fixture("metatft-comp.json")))
        let viego = try XCTUnwrap(TFTStore.parseDecks(Data(Fixtures.tftDecks.utf8)).decks.last)
        XCTAssertEqual(viego.adding(layout), viego)
    }

    func testAnswersThatCannotBeRead() {
        for text in ["", "<html>", "{}", #"{"results": {}}"#, #"{"results": {"data": {"cluster_id": 1, "cluster_details": {}}}}"#] {
            XCTAssertNil(MetaTFT.parseComps(Data(text.utf8)), text)
            XCTAssertNil(MetaTFT.parseLayout(Data(text.utf8)), text)
        }
    }

    // MARK: Asking

    func testAsksOnceAndKeepsTheAnswer() async throws {
        try serve()
        let client = MetaTFTClient()
        let comps = try await client.comps()
        let comp = try XCTUnwrap(MetaTFT.match(try deck(mordekaiser), in: comps))
        _ = try await client.layout(comp)
        _ = try await client.comps()
        _ = try await client.layout(comp)
        _ = try await MetaTFTClient().layout(comp)
        XCTAssertEqual(StubServer.requests.map(\.absoluteString), [
            "https://api-hc.metatft.com/tft-stat-api/patch",
            "https://api-hc.metatft.com/tft-comps-api/comps_data?queue=1100",
            "https://api-hc.metatft.com/tft-comps-api/comp_details?comp=431001&cluster_id=431",
        ])
    }

    func testAnOldCopyStandsInAndMetaTFTIsLeftAlone() async throws {
        try serve()
        _ = try await MetaTFTClient().comps()
        DiskCache.setAge(key: "metatft-19.2b-comps", to: 2 * 86400)
        DiskCache.setAge(key: "metatft-patch", to: 2 * 86400)
        for reply in [StubServer.Reply.text("busy", status: 429, headers: ["Retry-After": "300"]), .text("<html>"), .failure(.timedOut)] {
            StubServer.reset()
            StubServer.answer { _ in reply }
            let client = MetaTFTClient()
            for _ in 1...3 {
                let kept = try await client.comps()
                XCTAssertEqual(kept.count, 4)
            }
            XCTAssertEqual(StubServer.requests.count, 1)
        }
    }

    func testFailsWithoutACopy() async {
        do {
            _ = try await MetaTFTClient().comps()
            XCTFail("there is nothing to answer with")
        } catch {
            XCTAssertEqual(error.localizedDescription, "MetaTFT isn't answering right now")
        }
    }

    // MARK: A new patch

    func testReadsThePatch() {
        XCTAssertEqual(MetaTFT.parsePatch(Data(#"{"patch":"19.2","b_patch_version":"b","count":1}"#.utf8)), "19.2b")
        XCTAssertEqual(MetaTFT.parsePatch(Data(#"{"patch":"19.3","b_patch_version":""}"#.utf8)), "19.3")
        XCTAssertEqual(MetaTFT.parsePatch(Data(#"{"patch":"19.3","b_patch_version":null}"#.utf8)), "19.3")
        for text in ["", "{}", #"{"patch":""}"#, #"{"patch":"../../x"}"#] { XCTAssertNil(MetaTFT.parsePatch(Data(text.utf8)), text) }
    }

    /// The web on a patch day. OP.GG answers every tool with one payload that has comps and items in it.
    private final class PatchDay: @unchecked Sendable {
        var live = "19.2"
        var opgg = "19.2"
    }

    private func startPatchDay() throws -> PatchDay {
        let day = PatchDay()
        let decks = try XCTUnwrap(JSONSerialization.jsonObject(with: fixture("tft-decks.json")) as? [String: Any])
        let items = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(Fixtures.tftItems.utf8)) as? [String: Any])
        let rows = try XCTUnwrap(decks["data"] as? [Any]) + XCTUnwrap(items["data"] as? [Any])
        let comps = try fixture("metatft-comps.json")
        let comp = try fixture("metatft-comp.json")
        let statics = ["tft-champion.json": Fixtures.tftChampions, "tft-item.json": Fixtures.tftItemsStatic, "tft-trait.json": Fixtures.tftTraits]
        StubServer.answer { url in
            if url.host == "mcp-api.op.gg" {
                let payload = try? JSONSerialization.data(withJSONObject: ["data": rows, "metadata": ["patch": day.opgg]])
                return .text((try? self.envelope(String(decoding: payload ?? Data(), as: UTF8.self))) ?? "")
            }
            switch url.lastPathComponent {
            case "patch": return .text(#"{"patch": "\#(day.live)"}"#)
            case "comps_data": return StubServer.Reply(body: comps)
            case "comp_details": return StubServer.Reply(body: comp)
            default:
                if let file = statics[url.lastPathComponent] { return .text(file) }
                return self.dataDragonReply(url, patch: "16.24.1")
            }
        }
        return day
    }

    private func asked(_ name: String) -> Int { StubServer.requests.filter { $0.absoluteString.contains(name) }.count }

    func testANewPatchReplacesEverything() async throws {
        let day = try startPatchDay()
        let store = TFTStore(opgg: OPGGClient(), metaTFT: MetaTFTClient(patchAge: 0), patchCheck: 0)
        await store.ensure()
        XCTAssertTrue(store.isComplete)
        XCTAssertEqual(store.patch, "19.2")
        let deck = try XCTUnwrap(store.decks?.value?.first)
        await store.ensureLayout(deck)
        XCTAssertNotNil(store.layouts[deck.id]?.value.flatMap { $0 })

        // Nothing new: only the patch is asked for.
        let before = asked("op.gg")
        await store.ensure()
        await store.ensureLayout(deck)
        XCTAssertEqual(asked("op.gg"), before)
        XCTAssertEqual(asked("comps_data"), 1)
        XCTAssertEqual(asked("comp_details"), 1)

        // The patch is out and OP.GG doesn't have it yet: its comps stay up, and MetaTFT's boards are the new ones.
        day.live = "19.3"
        await store.ensure()
        XCTAssertEqual(store.patch, "19.2")
        XCTAssertFalse(try XCTUnwrap(store.decks?.value).isEmpty)
        XCTAssertTrue(store.layouts.isEmpty, "the boards of the patch before are gone")
        await store.ensureLayout(deck)
        XCTAssertEqual(asked("comps_data"), 2)
        XCTAssertEqual(asked("comp_details"), 2)

        // OP.GG has it.
        day.opgg = "19.3"
        await store.ensure()
        XCTAssertEqual(store.patch, "19.3")
        let settled = asked("op.gg")
        await store.ensure()
        XCTAssertEqual(asked("op.gg"), settled)
    }

    /// Comps kept on disk from the patch before aren't shown when the app opens on the new one.
    func testOpeningAfterAPatchSkipsWhatWasKept() async throws {
        let day = try startPatchDay()
        await TFTStore(opgg: OPGGClient(), metaTFT: MetaTFTClient(), patchCheck: 0).ensure()
        day.live = "19.3"
        day.opgg = "19.3"
        let store = TFTStore(opgg: OPGGClient(), metaTFT: MetaTFTClient(patchAge: 0), patchCheck: 0)
        await store.ensure()
        XCTAssertEqual(store.patch, "19.3")
    }

    func testALateOPGGIsNotAskedAllTheTime() async throws {
        let day = try startPatchDay()
        let store = TFTStore(opgg: OPGGClient(), metaTFT: MetaTFTClient(patchAge: 0), patchCheck: 600)
        await store.ensure()
        day.live = "19.3"
        await store.ensure()
        let once = asked("op.gg")
        for _ in 1...3 { await store.ensure() }
        XCTAssertEqual(asked("op.gg"), once)
    }

    /// Without MetaTFT the comps load as before.
    func testCompsLoadWithoutMetaTFT() async throws {
        _ = try startPatchDay()
        let store = TFTStore(opgg: OPGGClient(endpoint: URL(string: "https://mcp-api.op.gg/mcp")!), metaTFT: MetaTFTClient(), patchCheck: 600)
        let day = StubServer.current
        StubServer.answer { $0.host == "api-hc.metatft.com" ? .failure(.timedOut) : day($0) }
        await store.ensure()
        XCTAssertTrue(store.isComplete)
        let deck = try XCTUnwrap(store.decks?.value?.first)
        await store.ensureLayout(deck)
        guard case .failed? = store.layouts[deck.id] else { return XCTFail("the page says MetaTFT isn't answering") }
    }
}
