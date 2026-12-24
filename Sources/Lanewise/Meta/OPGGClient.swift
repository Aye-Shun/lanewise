import CryptoKit
import Foundation

/// Client for OP.GG's public MCP endpoint (JSON-RPC over HTTP), the source of popular builds,
/// runes, counters and champion stats. Responses are cached in memory and on disk
/// for a few hours since the aggregates only change between patches.
actor OPGGClient {
    static let shared = OPGGClient()

    enum OPGGError: LocalizedError {
        case server(String)
        case badResponse
        /// A lookup target OP.GG doesn't know (JSON-RPC -32600, "Summoner not found").
        case notFound(String)
        /// Any other -32600: the arguments were rejected (e.g. OP.GG currently refuses every URF position).
        case invalidArguments(String)
        /// An HTTP error instead of an answer (a gateway or an outage page), with its status.
        case unavailable(Int)
        /// HTTP 429: OP.GG wants fewer requests, and isn't asked again before this date.
        case rateLimited(until: Date)

        var errorDescription: String? {
            switch self {
            case .server(let message): "OP.GG: \(message)"
            case .badResponse: "OP.GG returned an unexpected response"
            // The messages OP.GG sends for these two are raw ("Summoner not found", or a validation blob like
            // {"position":["The selected position is invalid."]}), so people see a sentence instead.
            case .notFound: "OP.GG couldn't find that"
            case .invalidArguments: "OP.GG has no data for this right now"
            case .unavailable(let status): "OP.GG isn't answering right now (error \(status))"
            case .rateLimited: "OP.GG is limiting requests right now"
            }
        }
    }

    private let endpoint: URL
    private let ttl: TimeInterval = 6 * 3600
    /// Responses by cache key, each with the longest age it may be served at. Expired entries are dropped
    /// whenever another one is added, so the dictionary can't grow without bound.
    private var memory: [String: (date: Date, maxAge: TimeInterval, data: Data)] = [:]
    private var inFlight: [String: Task<Answer, Error>] = [:]
    private var requestID = 0
    /// OP.GG answered "too many requests": nothing is asked before this date.
    private var pausedUntil: Date?

    /// A tool's payload, and whether OP.GG just sent it (`fresh`) or it is one kept from before an outage.
    private struct Answer: Sendable {
        let data: Data
        let fresh: Bool
    }

    /// OP.GG's endpoint; the `opgg-test` scene points a second client at an address nothing answers on.
    init(endpoint: URL = URL(string: "https://mcp-api.op.gg/mcp")!) {
        self.endpoint = endpoint
    }

    /// Calls a tool and returns its payload as JSON data. OP.GG answers some tools in a compact
    /// "class notation" instead of JSON; that's converted so callers can always use Codable.
    ///
    /// `accepts` says whether a payload has what the caller reads (`OPGGPayload`). One that doesn't is an error and
    /// isn't kept: it would otherwise be served from disk for six hours, in place of a good answer from before.
    ///
    /// `edition` keeps answers of different game patches apart: one from the last patch isn't served in the next.
    func call(tool: String, arguments: [String: OPArg], fields: [String] = [], cache: OPGGCachePolicy = .standard, edition: String = "",
              accepts: @escaping @Sendable (Data) -> Bool = { _ in true }) async throws -> Data {
        let key = Self.cacheKey(tool: edition.isEmpty ? tool : "\(tool)@\(edition)", arguments: arguments, fields: fields)
        let maxAge: TimeInterval
        let usesDisk: Bool
        switch cache {
        case .standard: (maxAge, usesDisk) = (ttl, true)
        case .upTo(let seconds): (maxAge, usesDisk) = (min(seconds, ttl), true)
        case .memory(let seconds): (maxAge, usesDisk) = (seconds, false)
        }
        if let hit = memory[key], Date().timeIntervalSince(hit.date) < maxAge { return hit.data }
        if usesDisk, let disk = DiskCache.read(key: key, maxAge: maxAge), accepts(disk) {
            remember(key, disk, maxAge: maxAge)
            return disk
        }
        if let running = inFlight[key] { return try await running.value.data }

        requestID += 1
        let id = requestID
        let endpoint = endpoint
        let task = Task { () throws -> Answer in
            do {
                if let until = self.pausedUntil, until > Date() { throw OPGGError.rateLimited(until: until) }
                let data = try await Self.performWithRetry(endpoint: endpoint, id: id, tool: tool, arguments: arguments, fields: fields)
                guard accepts(data) else { throw OPGGError.badResponse }
                return Answer(data: data, fresh: true)
            } catch {
                if case OPGGError.rateLimited(let until) = error { self.pausedUntil = until }
                // OP.GG couldn't be reached or didn't answer properly: the answer kept from last time (up to a week
                // old; builds change with patches, not hours) beats none. It isn't kept again as if it were new.
                if usesDisk, Self.isOutage(error), let kept = DiskCache.read(key: key, maxAge: DiskCache.keptFor), accepts(kept) {
                    return Answer(data: kept, fresh: false)
                }
                throw error
            }
        }
        inFlight[key] = task
        defer { inFlight[key] = nil }

        let answer = try await task.value
        if answer.fresh {
            remember(key, answer.data, maxAge: maxAge)
            if usesDisk { DiskCache.write(key: key, data: answer.data) }
        }
        return answer.data
    }

    /// The request got no proper answer (no connection, a timeout, a server error, one that can't be read), as opposed
    /// to one OP.GG understood and turned down (an unknown player, arguments it rejects), which is an answer of its own.
    private static func isOutage(_ error: Error) -> Bool {
        switch error {
        case OPGGError.notFound, OPGGError.invalidArguments: false
        case is CancellationError: false
        default: true
        }
    }

    /// Connection failures worth one more try a moment later (a timeout already waited 25 seconds).
    private static let retried: Set<URLError.Code> = [
        .networkConnectionLost, .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed, .notConnectedToInternet,
        .secureConnectionFailed,
    ]

    /// Gateway errors that are usually gone a moment later.
    private static let retriedStatuses: Set<Int> = [500, 502, 503, 504]

    private static func isWorthRetrying(_ error: Error) -> Bool {
        if let error = error as? URLError { return retried.contains(error.code) }
        if case OPGGError.unavailable(let status) = error { return retriedStatuses.contains(status) }
        return false
    }

    /// One more try when the request didn't get through: lock-in imports the loadout once per champion, so a dropped
    /// connection at that moment would otherwise cost the runes.
    private static func performWithRetry(endpoint: URL, id: Int, tool: String, arguments: [String: OPArg], fields: [String]) async throws -> Data {
        do {
            return try await perform(endpoint: endpoint, id: id, tool: tool, arguments: arguments, fields: fields)
        } catch where isWorthRetrying(error) {
            try await Task.sleep(for: .seconds(1))
            return try await perform(endpoint: endpoint, id: id, tool: tool, arguments: arguments, fields: fields)
        }
    }

    private func remember(_ key: String, _ data: Data, maxAge: TimeInterval) {
        let now = Date()
        memory = memory.filter { now.timeIntervalSince($0.value.date) < $0.value.maxAge }
        memory[key] = (now, maxAge, data)
    }

    private static func perform(endpoint: URL, id: Int, tool: String, arguments: [String: OPArg], fields: [String]) async throws -> Data {
        var args: [String: Any] = arguments.mapValues(\.json)
        if !fields.isEmpty { args["desired_output_fields"] = fields }
        let body: [String: Any] = [
            "jsonrpc": "2.0", "id": id, "method": "tools/call",
            "params": ["name": tool, "arguments": args],
        ]
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 25
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: request)
        let http = response as? HTTPURLResponse
        return try payload(from: data, status: http?.statusCode ?? 200, retryAfter: http?.value(forHTTPHeaderField: "Retry-After"))
    }

    /// The tool's payload out of an HTTP answer. A JSON-RPC error counts whatever the status it came with; without one,
    /// a status that isn't a success says OP.GG is unavailable, instead of complaining about the JSON in an error page.
    static func payload(from data: Data, status: Int, retryAfter: String? = nil, now: Date = Date()) throws -> Data {
        if status == 429 { throw OPGGError.rateLimited(until: now.addingTimeInterval(pause(retryAfter))) }
        let body = eventStreamAnswer(data) ?? data
        guard let envelope = try? JSONDecoder().decode(Envelope.self, from: body), envelope.isAnswer else {
            throw (200..<300).contains(status) ? OPGGError.badResponse : OPGGError.unavailable(status)
        }
        if let error = envelope.error {
            // -32600 is how OP.GG reports rejected arguments and unknown players.
            guard error.code == -32600 else { throw OPGGError.server(error.message) }
            throw error.message.localizedCaseInsensitiveContains("not found")
                ? OPGGError.notFound(error.message) : OPGGError.invalidArguments(error.message)
        }
        guard let text = envelope.result?.content?.first?.text else { throw OPGGError.badResponse }
        if envelope.result?.isError == true { throw OPGGError.server(String(text.prefix(200))) }
        return try payload(text: text)
    }

    /// Seconds to leave OP.GG alone after a 429: its Retry-After when that is a number of seconds, up to ten minutes,
    /// else one minute.
    static func pause(_ retryAfter: String?) -> TimeInterval {
        guard let seconds = retryAfter.flatMap({ Double($0.trimmingCharacters(in: .whitespaces)) }), seconds > 0 else { return 60 }
        return min(seconds, 600)
    }

    /// The JSON-RPC answer in a server-sent event stream, which is how a streamable HTTP server may send it; nil when
    /// `data` isn't one. Lines end in LF, CRLF or CR, an event's `data:` lines belong together, and notifications can
    /// come before the answer.
    static func eventStreamAnswer(_ data: Data) -> Data? {
        guard let text = String(data: data, encoding: .utf8),
              ["event:", "data:", "id:", "retry:", ":"].contains(where: { text.hasPrefix($0) }) else { return nil }
        var events: [Data] = []
        var lines: [String] = []
        // (Swift reads CRLF as one character, so splitting on "\n" alone never splits such a stream.)
        let all = text.split(omittingEmptySubsequences: false) { $0 == "\n" || $0 == "\r\n" || $0 == "\r" }
        for line in all + [""] {
            if line.hasPrefix("data:") {
                lines.append(String(line.dropFirst(5)))
            } else if line.isEmpty, !lines.isEmpty {
                events.append(Data(lines.joined(separator: "\n").utf8))
                lines = []
            }
        }
        let answer = events.last { (try? JSONDecoder().decode(Envelope.self, from: $0))?.isAnswer == true }
        return answer ?? events.last ?? Data()
    }

    /// A tool's text payload as JSON data: plain JSON is passed through, class notation is converted. Text that is
    /// neither (a sentence, an answer cut short) is a bad response.
    static func payload(text: String) throws -> Data {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("{") || trimmed.hasPrefix("[") {
            let data = Data(trimmed.utf8)
            guard (try? JSONSerialization.jsonObject(with: data)) != nil else { throw OPGGError.badResponse }
            return data
        }
        // A sentence, a bare number or an out-of-range one isn't a payload, and JSONSerialization raises an exception
        // for those (which ends the app) instead of throwing.
        guard let object = try? ClassNotationParser.parse(trimmed), JSONSerialization.isValidJSONObject(object) else {
            throw OPGGError.badResponse
        }
        return try JSONSerialization.data(withJSONObject: object)
    }

    static func cacheKey(tool: String, arguments: [String: OPArg], fields: [String]) -> String {
        let raw = tool + "|" + arguments.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value.cacheText)" }.joined(separator: "&")
            + "|" + fields.joined(separator: ",")
        return SHA256.hash(data: Data(raw.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private struct Envelope: Decodable {
        var result: Result?
        var error: RPCError?
        var isAnswer: Bool { result != nil || error != nil }
        struct Result: Decodable {
            var content: [Content]?
            var isError: Bool?
        }
        struct Content: Decodable {
            var text: String?
        }
        struct RPCError: Decodable {
            var code: Int?
            var message: String
        }
    }
}

/// A tool argument: OP.GG's schemas take strings, integers and booleans.
enum OPArg: Sendable, Hashable, ExpressibleByStringLiteral, ExpressibleByIntegerLiteral {
    case string(String), int(Int), bool(Bool)

    init(stringLiteral value: String) { self = .string(value) }
    init(integerLiteral value: Int) { self = .int(value) }

    var json: Any {
        switch self {
        case .string(let value): value
        case .int(let value): value
        case .bool(let value): value
        }
    }

    /// How the argument reads in a cache key (a string stays as it is, so earlier keys are unchanged).
    var cacheText: String {
        switch self {
        case .string(let value): value
        case .int(let value): String(value)
        case .bool(let value): value ? "true" : "false"
        }
    }
}

enum OPGGCachePolicy: Sendable {
    /// 6 hours in memory and on disk.
    case standard
    /// In memory and on disk, but an answer older than this many seconds is asked for again.
    case upTo(TimeInterval)
    /// In memory only, for this many seconds. Player lookups use it so nothing about them reaches the disk.
    case memory(TimeInterval)
}

/// Where Lanewise keeps what it downloads: its folder in the caches folder. The tests use a folder of their own.
enum CacheFolder {
    static var root: URL? = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
        .appendingPathComponent("Lanewise", isDirectory: true)
}

enum DiskCache {
    /// The oldest answer that still stands in for one OP.GG can't give.
    static let keptFor: TimeInterval = 7 * 86400

    private static var directory: URL? {
        guard let dir = CacheFolder.root?.appendingPathComponent("opgg", isDirectory: true) else { return nil }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func read(key: String, maxAge: TimeInterval) -> Data? {
        guard let url = directory?.appendingPathComponent(key + ".json"),
              let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let modified = attributes[.modificationDate] as? Date,
              Date().timeIntervalSince(modified) < maxAge else { return nil }
        return try? Data(contentsOf: url)
    }

    static func write(key: String, data: Data) {
        guard let url = directory?.appendingPathComponent(key + ".json") else { return }
        try? data.write(to: url, options: .atomic)
    }

    /// Diagnostics: makes a kept answer look `seconds` old.
    static func setAge(key: String, to seconds: TimeInterval) {
        guard let url = directory?.appendingPathComponent(key + ".json") else { return }
        try? FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-seconds)], ofItemAtPath: url.path)
    }

    /// Deletes entries not written for `age` seconds; reads ignore them after 6 hours unless OP.GG can't be reached.
    static func prune(olderThan age: TimeInterval) {
        guard let directory,
              let files = try? FileManager.default.contentsOfDirectory(
                at: directory, includingPropertiesForKeys: [.contentModificationDateKey]
              ) else { return }
        for file in files where file.pathExtension == "json" {
            if let modified = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
               Date().timeIntervalSince(modified) > age {
                try? FileManager.default.removeItem(at: file)
            }
        }
    }
}

/// Parses OP.GG's compact responses, which declare field names once and then use positional
/// constructors:
///
///     class Data: damage_type,boots
///     class Boots: ids,pick_rate
///
///     Root(Data("AP",Boots([3020],0.58)))
///
/// into JSON-compatible dictionaries/arrays keyed by the declared field names.
struct ClassNotationParser {
    enum ParseError: Error { case unexpected(String) }

    private var schemas: [String: [String]] = [:]
    private let bytes: [UInt8]
    private var index = 0

    static func parse(_ text: String) throws -> Any {
        var schemas: [String: [String]] = [:]
        var body: [Substring] = []
        for line in text.split(separator: "\n", omittingEmptySubsequences: true) {
            if line.hasPrefix("class "), let colon = line.firstIndex(of: ":") {
                let name = line[line.index(line.startIndex, offsetBy: 6)..<colon].trimmingCharacters(in: .whitespaces)
                let fields = line[line.index(after: colon)...].split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
                schemas[name] = fields
            } else {
                body.append(line)
            }
        }
        var parser = ClassNotationParser(schemas: schemas, bytes: Array(body.joined(separator: "\n").utf8))
        let value = try parser.parseValue()
        return value
    }

    private init(schemas: [String: [String]], bytes: [UInt8]) {
        self.schemas = schemas
        self.bytes = bytes
    }

    private var current: UInt8? { index < bytes.count ? bytes[index] : nil }

    private mutating func skipWhitespace() {
        while let c = current, c == 0x20 || c == 0x0A || c == 0x0D || c == 0x09 { index += 1 }
    }

    private mutating func parseValue() throws -> Any {
        skipWhitespace()
        guard let c = current else { throw ParseError.unexpected("end of input") }
        switch c {
        case UInt8(ascii: "\""): return try parseString()
        case UInt8(ascii: "["): return try parseList()
        case UInt8(ascii: "-"), UInt8(ascii: "0")...UInt8(ascii: "9"): return parseNumber()
        default: return try parseIdentifier()
        }
    }

    private mutating func parseString() throws -> Any {
        let start = index
        index += 1
        while let c = current, c != UInt8(ascii: "\"") {
            index += c == UInt8(ascii: "\\") ? 2 : 1
        }
        index += 1
        let raw = Data(bytes[start..<min(index, bytes.count)])
        if let decoded = try? JSONSerialization.jsonObject(with: raw, options: .fragmentsAllowed) as? String {
            return decoded
        }
        return String(decoding: raw.dropFirst().dropLast(), as: UTF8.self)
    }

    private mutating func parseList() throws -> Any {
        index += 1
        var values: [Any] = []
        skipWhitespace()
        if current == UInt8(ascii: "]") {
            index += 1
            return values
        }
        while true {
            values.append(try parseValue())
            skipWhitespace()
            guard let c = current else { throw ParseError.unexpected("unterminated list") }
            index += 1
            if c == UInt8(ascii: "]") { return values }
            if c != UInt8(ascii: ",") { throw ParseError.unexpected("in list") }
        }
    }

    private mutating func parseNumber() -> Any {
        let start = index
        while let c = current, (c >= UInt8(ascii: "0") && c <= UInt8(ascii: "9"))
                || c == UInt8(ascii: "-") || c == UInt8(ascii: "+") || c == UInt8(ascii: ".")
                || c == UInt8(ascii: "e") || c == UInt8(ascii: "E") {
            index += 1
        }
        let text = String(decoding: bytes[start..<index], as: UTF8.self)
        if let int = Int(text) { return int }
        return Double(text) ?? 0
    }

    private mutating func parseIdentifier() throws -> Any {
        let start = index
        while let c = current, (c >= UInt8(ascii: "a") && c <= UInt8(ascii: "z"))
                || (c >= UInt8(ascii: "A") && c <= UInt8(ascii: "Z"))
                || (c >= UInt8(ascii: "0") && c <= UInt8(ascii: "9")) || c == UInt8(ascii: "_") {
            index += 1
        }
        let name = String(decoding: bytes[start..<index], as: UTF8.self)
        guard !name.isEmpty else { throw ParseError.unexpected("character at \(index)") }
        skipWhitespace()

        guard current == UInt8(ascii: "(") else {
            switch name {
            case "None", "null", "nil": return NSNull()
            case "True", "true": return true
            case "False", "false": return false
            default: return name
            }
        }

        index += 1
        var args: [Any] = []
        skipWhitespace()
        if current == UInt8(ascii: ")") {
            index += 1
        } else {
            while true {
                args.append(try parseValue())
                skipWhitespace()
                guard let c = current else { throw ParseError.unexpected("unterminated \(name)") }
                index += 1
                if c == UInt8(ascii: ")") { break }
                if c != UInt8(ascii: ",") { throw ParseError.unexpected("in \(name)") }
            }
        }

        let fields = schemas[name] ?? []
        var object: [String: Any] = [:]
        for (i, value) in args.enumerated() where i < fields.count {
            object[fields[i]] = value
        }
        return object
    }
}
