import XCTest
@testable import Lanewise

/// How OP.GG's answers are read, tried again and kept.
final class OPGGClientTests: LanewiseTestCase {
    private typealias Failure = OPGGClient.OPGGError
    private let endpoint = URL(string: "https://opgg.test/mcp")!

    private func call(_ client: OPGGClient, tool: String = "tool", accepts: @escaping @Sendable (Data) -> Bool = { _ in true }) async throws -> String {
        String(decoding: try await client.call(tool: tool, arguments: ["id": 1], accepts: accepts), as: UTF8.self)
    }

    private func failure(of work: () async throws -> String) async -> Error? {
        do { _ = try await work() } catch { return error }
        return nil
    }

    private func key(_ tool: String = "tool") -> String { OPGGClient.cacheKey(tool: tool, arguments: ["id": 1], fields: []) }

    // MARK: Reading an answer

    func testClassNotationBecomesJSON() throws {
        let data = try OPGGClient.payload(text: "class Data: champion,rates\nclass Rate: win,note\n\nData(\"Kai'Sa\",[Rate(0.51,null),Rate(1,\"a, (b) \\\"c\\\"\")])")
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(object["champion"] as? String, "Kai'Sa")
        let rates = try XCTUnwrap(object["rates"] as? [[String: Any]])
        XCTAssertEqual(rates[0]["win"] as? Double, 0.51)
        XCTAssertTrue(rates[0]["note"] is NSNull)
        XCTAssertEqual(rates[1]["note"] as? String, #"a, (b) "c""#)
    }

    func testTextThatIsNotAPayloadIsABadResponse() {
        for text in ["", "No data available", "null", #"{"data": [1, 2"#, "[1,", "class Data: x\n\nData(1", "class Data: x\n\nData(1e999)"] {
            XCTAssertThrowsError(try OPGGClient.payload(text: text), text) { error in
                guard case Failure.badResponse = error else { return XCTFail("\(text): \(error)") }
            }
        }
    }

    func testErrorsOPGGReports() {
        func error(_ code: Int, _ message: String, status: Int = 200) -> Error? {
            let body = #"{"jsonrpc": "2.0", "id": 1, "error": {"code": \#(code), "message": "\#(message)"}}"#
            do { _ = try OPGGClient.payload(from: Data(body.utf8), status: status) } catch { return error }
            return nil
        }
        guard case Failure.notFound? = error(-32600, "Summoner not found") else { return XCTFail("unknown player") }
        guard case Failure.invalidArguments? = error(-32600, "The selected position is invalid.") else { return XCTFail("rejected arguments") }
        // The reason counts whatever status it came with.
        guard case Failure.notFound? = error(-32600, "Summoner not found", status: 404) else { return XCTFail("unknown player, 404") }
        guard case Failure.server? = error(-32000, "busy") else { return XCTFail("server error") }
    }

    func testAnErrorPageSaysOPGGIsUnavailable() {
        XCTAssertThrowsError(try OPGGClient.payload(from: Data("<html>Bad gateway</html>".utf8), status: 502)) { error in
            guard case Failure.unavailable(502) = error else { return XCTFail("\(error)") }
            XCTAssertEqual(error.localizedDescription, "OP.GG isn't answering right now (error 502)")
        }
        XCTAssertThrowsError(try OPGGClient.payload(from: Data("<html>Maintenance</html>".utf8), status: 200)) { error in
            guard case Failure.badResponse = error else { return XCTFail("\(error)") }
        }
    }

    func testEventStreams() throws {
        let answer = try envelope(#"{"x":5}"#)
        let notice = #"{"jsonrpc":"2.0","method":"notifications/progress","params":{}}"#
        for newline in ["\n", "\r\n", "\r"] {
            let stream = ["event: message", "data: \(notice)", "", "event: message", "data: \(answer)", "", ""].joined(separator: newline)
            let data = try OPGGClient.payload(from: Data(stream.utf8), status: 200)
            XCTAssertEqual(String(decoding: data, as: UTF8.self), #"{"x":5}"#, newline.debugDescription)
        }
    }

    func testRetryAfter() {
        XCTAssertEqual(OPGGClient.pause("30"), 30)
        XCTAssertEqual(OPGGClient.pause("86400"), 600)
        for header in [nil, "", "-5", "Wed, 21 Oct 2026 07:28:00 GMT"] { XCTAssertEqual(OPGGClient.pause(header), 60) }
    }

    // MARK: Trying again

    func testAGatewayErrorIsTriedOnceMore() async throws {
        StubServer.answer(inOrder: [.text("<html>", status: 503), .text(try envelope("[1]"))])
        let answer = try await call(OPGGClient(endpoint: endpoint))
        XCTAssertEqual(answer, "[1]")
        XCTAssertEqual(StubServer.requests.count, 2)
    }

    func testADroppedConnectionIsTriedOnceMore() async throws {
        StubServer.answer(inOrder: [.failure(.networkConnectionLost)])
        let error = await failure { try await call(OPGGClient(endpoint: endpoint)) }
        XCTAssertEqual((error as? URLError)?.code, .networkConnectionLost)
        XCTAssertEqual(StubServer.requests.count, 2)
    }

    func testNothingIsAskedWhileRateLimited() async throws {
        StubServer.answer(inOrder: [.text("slow down", status: 429, headers: ["Retry-After": "120"])])
        let client = OPGGClient(endpoint: endpoint)
        for tool in ["one", "two"] {
            let error = await failure { try await call(client, tool: tool) }
            guard case Failure.rateLimited(let until)? = error else { return XCTFail("\(String(describing: error))") }
            XCTAssertEqual(until.timeIntervalSinceNow, 120, accuracy: 10)
        }
        XCTAssertEqual(StubServer.requests.count, 1)
    }

    // MARK: Keeping answers

    func testAnAnswerIsKeptOnDisk() async throws {
        StubServer.answer(inOrder: [.text(try envelope("[1]"))])
        _ = try await call(OPGGClient(endpoint: endpoint))
        let again = try await call(OPGGClient(endpoint: endpoint))
        XCTAssertEqual(again, "[1]")
        XCTAssertEqual(StubServer.requests.count, 1)
    }

    func testAnOldAnswerStandsInDuringAnOutage() async throws {
        DiskCache.write(key: key(), data: Data("[1]".utf8))
        DiskCache.setAge(key: key(), to: 24 * 3600)
        StubServer.answer(inOrder: [.text("<html>", status: 500)])
        let kept = try await call(OPGGClient(endpoint: endpoint))
        XCTAssertEqual(kept, "[1]")

        DiskCache.setAge(key: key(), to: DiskCache.keptFor + 60)
        let error = await failure { try await call(OPGGClient(endpoint: endpoint)) }
        XCTAssertNotNil(error, "an answer older than a week is not used")
    }

    /// A payload whose shape changed used to replace the last good answer, and was served for six hours.
    func testAnUnreadableAnswerDoesNotReplaceAGoodOne() async throws {
        DiskCache.write(key: key(), data: Data("[1]".utf8))
        DiskCache.setAge(key: key(), to: 24 * 3600)
        StubServer.answer(inOrder: [.text(try envelope(#"{"renamed":true}"#))])
        let isList: @Sendable (Data) -> Bool = { $0.first == UInt8(ascii: "[") }
        let kept = try await call(OPGGClient(endpoint: endpoint), accepts: isList)
        XCTAssertEqual(kept, "[1]")
        XCTAssertNil(DiskCache.read(key: key(), maxAge: 3600), "the unreadable answer was written over the good one")

        let error = await failure { try await call(OPGGClient(endpoint: endpoint), tool: "never answered", accepts: isList) }
        guard case Failure.badResponse? = error else { return XCTFail("\(String(describing: error))") }
    }

    func testAnUnreadableAnswerOnDiskIsAskedForAgain() async throws {
        DiskCache.write(key: key(), data: Data("{}".utf8))
        StubServer.answer(inOrder: [.text(try envelope("[2]"))])
        let answer = try await call(OPGGClient(endpoint: endpoint), accepts: { $0.first == UInt8(ascii: "[") })
        XCTAssertEqual(answer, "[2]")
    }

    func testAskingTwiceAtOnceIsOneRequest() async throws {
        var reply = StubServer.Reply.text(try envelope("[1]"))
        reply.delay = 0.2
        StubServer.answer(inOrder: [reply])
        let client = OPGGClient(endpoint: endpoint)
        async let first = call(client)
        async let second = call(client)
        let answers = try await [first, second]
        XCTAssertEqual(answers, ["[1]", "[1]"])
        XCTAssertEqual(StubServer.requests.count, 1)
    }
}
