import Foundation

/// The part of Discord's local IPC that Rich Presence needs: a Unix socket in the temp folder
/// (`discord-ipc-0` to `-9`) that carries frames of a little-endian opcode, a little-endian length and JSON.
/// Everything runs on one background queue. The socket opens with the first activity and stays open until
/// Discord goes away; a read source (no timer, no polling) answers pings and notices when Discord quits.
/// This file needs nothing from the rest of the app, so a script can compile it on its own to test the framing.
final class DiscordIPC: @unchecked Sendable {
    enum Opcode: UInt32 {
        case handshake = 0, frame, close, ping, pong
    }

    /// Longest frame we accept; anything bigger means the stream is out of step.
    private static let maxPayload = 1 << 20

    private let clientID: String
    private let directories: [String]
    private let queue = DispatchQueue(label: "lanewise.discord-ipc", qos: .utility)
    // Only touched on `queue`.
    private var descriptor: Int32 = -1
    private var source: DispatchSourceRead?
    private var inbox = Data()

    init(clientID: String, directories: [String] = DiscordIPC.defaultDirectories) {
        self.clientID = clientID
        self.directories = directories
    }

    /// Where Discord puts its socket: the temp folder, as the environment and the system report it.
    static var defaultDirectories: [String] {
        var found: [String] = []
        for candidate in [ProcessInfo.processInfo.environment["TMPDIR"], NSTemporaryDirectory(), "/tmp"] {
            guard var directory = candidate, !directory.isEmpty else { continue }
            while directory.count > 1, directory.hasSuffix("/") { directory.removeLast() }
            if !found.contains(directory) { found.append(directory) }
        }
        return found
    }

    // MARK: - Frames

    static func frame(_ opcode: Opcode, _ payload: Data) -> Data {
        var data = Data()
        withUnsafeBytes(of: opcode.rawValue.littleEndian) { data.append(contentsOf: $0) }
        withUnsafeBytes(of: UInt32(payload.count).littleEndian) { data.append(contentsOf: $0) }
        data.append(payload)
        return data
    }

    static func handshakeFrame(clientID: String) -> Data {
        let json = (try? JSONSerialization.data(withJSONObject: ["v": 1, "client_id": clientID], options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data()
        return frame(.handshake, json)
    }

    /// The `SET_ACTIVITY` command. `activity` is the activity object as JSON; nil clears the presence.
    static func setActivityPayload(pid: Int32, activity: Data?, nonce: String) -> Data {
        var body = Data(#"{"cmd":"SET_ACTIVITY","args":{"pid":\#(pid),"activity":"#.utf8)
        body.append(activity ?? Data("null".utf8))
        body.append(Data(#"},"nonce":"\#(nonce)"}"#.utf8))
        return body
    }

    /// Takes the complete frames off the front of `buffer` and leaves any partial one. nil when the
    /// header is nonsense (an unknown opcode or an oversized length), after which the stream can't be trusted.
    static func takeFrames(from buffer: inout Data) -> [(opcode: Opcode, payload: Data)]? {
        var frames: [(opcode: Opcode, payload: Data)] = []
        var offset = 0
        let bytes = [UInt8](buffer)
        func word(_ at: Int) -> UInt32 {
            UInt32(bytes[at]) | UInt32(bytes[at + 1]) << 8 | UInt32(bytes[at + 2]) << 16 | UInt32(bytes[at + 3]) << 24
        }
        while bytes.count - offset >= 8 {
            guard let opcode = Opcode(rawValue: word(offset)) else { return nil }
            let length = Int(word(offset + 4))
            guard length <= maxPayload else { return nil }
            guard bytes.count - offset - 8 >= length else { break }
            frames.append((opcode, Data(bytes[(offset + 8)..<(offset + 8 + length)])))
            offset += 8 + length
        }
        buffer = Data(bytes[offset...])
        return frames
    }

    // MARK: - Using it

    /// Sets the presence (`activity` is the activity object as JSON), or clears it with nil. Connects first if needed;
    /// when Discord isn't there it does nothing and the next call tries again.
    func setActivity(_ activity: Data?) {
        queue.async { self.send(activity) }
    }

    /// Lets go of the socket (a clear should be sent first; Discord also clears a presence when its socket closes).
    func disconnect() {
        queue.async { self.drop() }
    }

    // MARK: - On the queue

    private func send(_ activity: Data?) {
        if descriptor < 0 {
            // Nothing to clear when Discord was never reached.
            guard activity != nil, connect() else { return }
        }
        let payload = Self.setActivityPayload(pid: ProcessInfo.processInfo.processIdentifier, activity: activity, nonce: UUID().uuidString)
        let frame = Self.frame(.frame, payload)
        if write(frame, to: descriptor) { return }
        // The socket was stale (Discord restarted): one fresh connection, and then give up until the next change.
        drop()
        guard activity != nil, connect() else { return }
        if !write(frame, to: descriptor) { drop() }
    }

    private func connect() -> Bool {
        for directory in directories {
            for index in 0..<10 {
                guard let socket = Self.open(path: "\(directory)/discord-ipc-\(index)") else { continue }
                if let rest = handshake(on: socket) {
                    descriptor = socket
                    inbox = rest
                    let reader = DispatchSource.makeReadSource(fileDescriptor: socket, queue: queue)
                    reader.setEventHandler { [weak self] in self?.readable() }
                    reader.setCancelHandler { Darwin.close(socket) }
                    source = reader
                    reader.resume()
                    // Frames bundled with READY (a ping) are answered now; no read event fires for bytes already taken.
                    process()
                    return descriptor >= 0
                }
                Darwin.close(socket)
            }
        }
        return false
    }

    /// Introduces ourselves and waits for Discord's READY. Returns whatever arrived after it.
    private func handshake(on socket: Int32) -> Data? {
        guard write(Self.handshakeFrame(clientID: clientID), to: socket) else { return nil }
        var buffer = Data()
        let deadline = Date().addingTimeInterval(4)
        var chunk = [UInt8](repeating: 0, count: 4096)
        while Date() < deadline {
            let count = Darwin.read(socket, &chunk, chunk.count)  // gives up after the receive timeout
            if count <= 0 { return nil }
            buffer.append(contentsOf: chunk[..<count])
            guard let frames = Self.takeFrames(from: &buffer) else { return nil }
            for (index, frame) in frames.enumerated() {
                switch frame.opcode {
                case .close: return nil
                case .ping: _ = write(Self.frame(.pong, frame.payload), to: socket)
                case .frame:
                    let event = (try? JSONSerialization.jsonObject(with: frame.payload) as? [String: Any])?["evt"] as? String
                    if event == "READY" {
                        // Frames that came in with READY are put back in front of what's left.
                        var rest = Data()
                        for later in frames[(index + 1)...] { rest.append(Self.frame(later.opcode, later.payload)) }
                        return rest + buffer
                    }
                    if event == "ERROR" { return nil }
                case .handshake, .pong: break
                }
            }
        }
        return nil
    }

    /// The socket has something to read: a ping, a close, or the end of the stream.
    private func readable() {
        var chunk = [UInt8](repeating: 0, count: 4096)
        let count = Darwin.read(descriptor, &chunk, chunk.count)
        if count > 0 {
            inbox.append(contentsOf: chunk[..<count])
        } else if count == 0 || (errno != EINTR && errno != EAGAIN) {
            drop()
            return
        }
        process()
    }

    /// Answers the pings and notices the close among the complete frames in `inbox`.
    private func process() {
        guard let frames = Self.takeFrames(from: &inbox) else {
            drop()
            return
        }
        for frame in frames {
            switch frame.opcode {
            case .ping: _ = write(Self.frame(.pong, frame.payload), to: descriptor)
            case .close:
                drop()
                return
            case .handshake, .frame, .pong: break
            }
        }
    }

    private func drop() {
        guard descriptor >= 0 else { return }
        source?.cancel()  // its cancel handler closes the descriptor
        source = nil
        descriptor = -1
        inbox = Data()
    }

    private func write(_ data: Data, to socket: Int32) -> Bool {
        var sent = 0
        let bytes = [UInt8](data)
        while sent < bytes.count {
            let count = bytes[sent...].withUnsafeBytes { Darwin.write(socket, $0.baseAddress, $0.count) }
            if count > 0 {
                sent += count
            } else if count < 0 && errno == EINTR {
                continue
            } else {
                return false
            }
        }
        return true
    }

    private static func open(path: String) -> Int32? {
        var address = sockaddr_un()
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { return nil }
        let socket = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard socket >= 0 else { return nil }
        // A write to a socket Discord has closed must fail, not kill the app with SIGPIPE.
        var on: Int32 = 1
        setsockopt(socket, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        var timeout = timeval(tv_sec: 2, tv_usec: 0)
        setsockopt(socket, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(socket, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        address.sun_family = sa_family_t(AF_UNIX)
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        withUnsafeMutableBytes(of: &address.sun_path) { raw in
            raw.copyBytes(from: bytes)
            raw[bytes.count] = 0
        }
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(socket, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard connected == 0 else {
            Darwin.close(socket)
            return nil
        }
        return socket
    }
}
