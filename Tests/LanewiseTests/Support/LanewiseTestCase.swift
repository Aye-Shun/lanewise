import XCTest
@testable import Lanewise

/// A test with no network and an empty cache folder of its own, so the caches of the installed app are never touched.
class LanewiseTestCase: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("LanewiseTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        CacheFolder.root = folder
        StubServer.reset()
        URLProtocol.registerClass(StubServer.self)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: folder)
    }

    func fixture(_ name: String, file: StaticString = #filePath, line: UInt = #line) throws -> Data {
        let url = Bundle.module.resourceURL?.appendingPathComponent("Fixtures/\(name)")
        return try Data(contentsOf: XCTUnwrap(url, file: file, line: line))
    }

    /// A saved tool payload as the client hands it on: JSON, or class notation turned into JSON.
    func payload(_ name: String) throws -> Data {
        try OPGGClient.payload(text: String(decoding: fixture(name), as: UTF8.self))
    }

    /// The JSON-RPC envelope OP.GG puts around a payload.
    func envelope(_ text: String) throws -> String {
        let object: [String: Any] = ["jsonrpc": "2.0", "id": 1, "result": ["content": [["type": "text", "text": text]]]]
        return String(decoding: try JSONSerialization.data(withJSONObject: object), as: UTF8.self)
    }

    /// Data Dragon as the CDN serves it, for `patch`; `missing` files answer 404.
    func dataDragonReply(_ url: URL, patch: String, missing: Set<String> = []) -> StubServer.Reply {
        if url.path == "/api/versions.json" { return .text(#"["\#(patch)", "16.1.1"]"#) }
        guard url.path.hasPrefix("/cdn/\(patch)/data/en_US/"), !missing.contains(url.lastPathComponent),
              let data = try? fixture("ddragon-\(url.lastPathComponent)") else { return .text("", status: 404) }
        return StubServer.Reply(body: data)
    }
}
