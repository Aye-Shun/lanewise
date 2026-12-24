import XCTest
@testable import Lanewise

/// Riot's static files: loading them, starting without a connection, and moving to a new patch.
@MainActor
final class DataDragonTests: LanewiseTestCase {
    private func loaded(patch: String) async -> DataDragon {
        StubServer.answer { self.dataDragonReply($0, patch: patch) }
        let data = DataDragon()
        await data.load()
        return data
    }

    func testLoad() async {
        let data = await loaded(patch: "16.24.1")
        XCTAssertEqual(data.version, "16.24.1")
        XCTAssertEqual(data.champion(named: "Wukong")?.id, "MonkeyKing")
        XCTAssertEqual(data.champion(named: "lee sin")?.key, 64)
        XCTAssertEqual(data.items[3157]?.from.isEmpty, false)
        XCTAssertEqual(data.spellsByKey[4]?.name, "Flash")
        XCTAssertEqual(data.runes.count, 2)
        XCTAssertEqual(StaticDataCache.version, "16.24.1")
    }

    func testStartWithoutAConnection() async {
        _ = await loaded(patch: "16.24.1")
        StubServer.reset()
        let data = DataDragon()
        await data.load()
        XCTAssertEqual(data.version, "16.24.1")
        XCTAssertEqual(data.champions.count, 4)
    }

    /// The version list already names a patch whose files aren't all up: the last complete patch is used.
    func testANewPatchThatIsNotAllThereYet() async {
        _ = await loaded(patch: "16.24.1")
        StubServer.answer { self.dataDragonReply($0, patch: "16.25.1", missing: ["item.json"]) }
        let data = DataDragon()
        await data.load()
        XCTAssertEqual(data.version, "16.24.1")
        XCTAssertEqual(data.items.count, 3)
        XCTAssertEqual(StaticDataCache.version, "16.24.1")
    }

    func testANewPatchWhileRunning() async {
        let data = await loaded(patch: "16.24.1")

        StubServer.answer { self.dataDragonReply($0, patch: "16.25.1", missing: ["champion.json"]) }
        await data.checkForNewPatch()
        XCTAssertEqual(data.version, "16.24.1", "half a patch is not used")

        StubServer.answer { self.dataDragonReply($0, patch: "16.25.1") }
        await data.checkForNewPatch()
        XCTAssertEqual(data.version, "16.25.1")
        XCTAssertEqual(StaticDataCache.version, "16.25.1")
        XCTAssertNil(StaticDataCache.read("champion.json", patch: "16.24.1"))
    }

    func testThePatchIsNotAskedForUntilItIsDue() async throws {
        let data = await loaded(patch: "16.24.1")
        let before = StubServer.requests.count
        data.checkForNewPatchIfDue()
        data.checkForNewPatchIfDue(now: Date().addingTimeInterval(DataDragon.patchCheckInterval - 60))
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(StubServer.requests.count, before)
        data.checkForNewPatchIfDue(now: Date().addingTimeInterval(DataDragon.patchCheckInterval + 60))
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(StubServer.requests.count, before + 1)
    }

    /// One entry Riot changed the type of costs that entry, not every champion.
    func testAnEntryThatCannotBeRead() async throws {
        var file = try XCTUnwrap(JSONSerialization.jsonObject(with: fixture("ddragon-champion.json")) as? [String: Any])
        var champions = try XCTUnwrap(file["data"] as? [String: Any])
        champions["Ahri"] = ["id": 103]
        file["data"] = champions
        let changed = try JSONSerialization.data(withJSONObject: file)
        StubServer.answer { $0.lastPathComponent == "champion.json" ? StubServer.Reply(body: changed) : self.dataDragonReply($0, patch: "16.24.1") }
        let data = DataDragon()
        await data.load()
        XCTAssertEqual(Set(data.champions.values.map(\.name)), ["Lee Sin", "Wukong", "Yasuo"])
    }

    /// A file with nothing readable in it isn't kept, or it would never be asked for again.
    func testAFileWithNothingInItIsNotKept() async {
        StubServer.answer { $0.lastPathComponent == "item.json" ? .text(#"{"data": {}}"#) : self.dataDragonReply($0, patch: "16.24.1") }
        let data = DataDragon()
        await data.load()
        XCTAssertNil(StaticDataCache.read("item.json", patch: "16.24.1"))
        XCTAssertNil(StaticDataCache.version)
        XCTAssertEqual(data.champions.count, 4)
    }
}
