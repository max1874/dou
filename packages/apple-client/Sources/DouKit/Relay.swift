import CryptoKit
import Foundation

/// Dou through the relay (docs/relay.md): one WebSocket to Dou's ID, end-to-end encrypted to Dou's key, carrying the app
/// interface's requests as JSON with ids. The relay forwards the frames and cannot read them.
actor RelayChannel: Transport {
    private let socket: URLSessionWebSocketTask
    private let token: String
    private let sending: SymmetricKey, receiving: SymmetricKey
    private var sent: UInt64 = 0, received: UInt64 = 0
    private var lastID = 0
    private var answers: [Int: CheckedContinuation<(status: Int, body: Data), Error>] = [:]
    private var streams: [Int: AsyncThrowingStream<(String, Data), Error>.Continuation] = [:]
    private var heard = ContinuousClock.now
    private var failure: Error?

    private static let session = URLSession(configuration: .ephemeral)
    private static let silence = Duration.seconds(70)

    private init(socket: URLSessionWebSocketTask, token: String, keys: Data) {
        self.socket = socket
        self.token = token
        sending = SymmetricKey(data: keys.prefix(32))
        receiving = SymmetricKey(data: keys.suffix(32))
    }

    /// Connects and makes the handshake: a fresh key of ours, Dou's fresh key back, and keys from both exchanges, so only
    /// the holder of Dou's static key can read the channel and a replayed session derives other keys.
    static func open(_ relay: Account.Relay, token: String) async throws -> RelayChannel {
        let socket = session.webSocketTask(with: relay.url.appending(path: "phone/\(relay.id)"))
        // The relay's limit (docs/relay.md); the default 1 MiB is less than a long conversation's snapshot.
        socket.maximumMessageSize = 16 << 20
        socket.resume()
        do {
            let mine = Curve25519.KeyAgreement.PrivateKey()
            try await socket.send(.data(mine.publicKey.rawRepresentation))
            var theirs = Data()
            while theirs.isEmpty { theirs = try await socket.receive().data }
            let secret = try [relay.key, theirs].map {
                try mine.sharedSecretFromKeyAgreement(with: Curve25519.KeyAgreement.PublicKey(rawRepresentation: $0)).withUnsafeBytes { Data($0) }
            }
            let keys = HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: Data(secret.joined())), salt: Data("dou-relay-1".utf8),
                                              info: Data(), outputByteCount: 64).withUnsafeBytes { Data($0) }
            let channel = RelayChannel(socket: socket, token: token, keys: keys)
            Task { await channel.read() }
            Task { await channel.watch() }
            return channel
        } catch {
            socket.cancel()
            throw reason(error, socket)
        }
    }

    func call(_ method: String, _ path: String, body: (any Encodable & Sendable)?) async throws -> (status: Int, body: Data) {
        if let failure { throw failure }
        lastID += 1
        let request = Request(id: lastID, method: method, path: path, token: token, body: body)
        // Registering and sending in one step keeps the frames in the order of their nonces.
        return try await withCheckedThrowingContinuation { answer in
            answers[request.id] = answer
            send(request)
        }
    }

    func events() -> AsyncThrowingStream<(String, Data), Error> {
        let (stream, continuation) = AsyncThrowingStream<(String, Data), Error>.makeStream()
        continuation.onTermination = { _ in Task { await self.close() } }
        if let failure {
            continuation.finish(throwing: failure)
        } else {
            lastID += 1
            streams[lastID] = continuation
            send(Request(id: lastID, method: "GET", path: "/v1/events", token: token, body: nil))
        }
        return stream
    }

    private struct Request: Encodable {
        var id: Int, method: String, path: String, token: String, body: (any Encodable & Sendable)?

        enum CodingKeys: CodingKey { case id, method, path, token, body }

        func encode(to encoder: any Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(id, forKey: .id)
            try c.encode(method, forKey: .method)
            try c.encode(path, forKey: .path)
            try c.encode(token, forKey: .token)
            if let body { try c.encode(body, forKey: .body) }
        }
    }

    private func send(_ request: Request) {
        do {
            let box = try ChaChaPoly.seal(try JSONEncoder().encode(request), using: sending, nonce: Self.nonce(sent))
            sent += 1
            socket.send(.data(box.ciphertext + box.tag)) { error in
                if let error { Task { await self.fail(error) } }
            }
        } catch {
            fail(error)
        }
    }

    private func read() async {
        do {
            while failure == nil {
                let frame = try await socket.receive().data
                heard = .now
                if frame.isEmpty { continue }
                let opened: Data
                do {
                    let box = try ChaChaPoly.SealedBox(nonce: Self.nonce(received), ciphertext: frame.dropLast(16), tag: frame.suffix(16))
                    opened = try ChaChaPoly.open(box, using: receiving)
                    received += 1
                } catch {
                    throw DouError(message: "收到的数据打不开。")
                }
                try receive(opened)
            }
        } catch {
            fail(Self.reason(error, socket))
        }
    }

    /// The relay closes a phone's socket with 4004 when Dou is not connected to it.
    private static func reason(_ error: Error, _ socket: URLSessionWebSocketTask) -> Error {
        socket.closeCode.rawValue == 4004 ? DouError(message: "Dou 现在不在线。") : error
    }

    /// A response answers its request; an event, or a refusal, goes to the stream that asked.
    private func receive(_ message: Data) throws {
        guard let message = try JSONSerialization.jsonObject(with: message) as? [String: Any], let id = message["id"] as? Int else { return }
        let json = { (value: Any?) in try JSONSerialization.data(withJSONObject: value ?? NSNull(), options: .fragmentsAllowed) }
        if let event = message["event"] as? String {
            streams[id]?.yield((event, try json(message["data"])))
        } else if let status = message["status"] as? Int {
            if let answer = answers.removeValue(forKey: id) {
                answer.resume(returning: (status, try json(message["body"])))
            } else if status != 200, streams[id] != nil {
                // The event stream is what keeps the channel open, so its refusal (a 401: unpaired) ends every request on it
                // with that reason, rather than the cancellation its ending would give them.
                fail(DouError(status: status, body: try json(message["body"])))
            }
        }
    }

    /// The relay sends an empty frame every 25 s, so a quiet socket is a dead one.
    private func watch() async {
        while failure == nil {
            try? await Task.sleep(for: .seconds(10))
            if heard.duration(to: .now) > Self.silence { fail(DouError(message: "连接没有动静了。")) }
        }
    }

    private func close() { fail(CancellationError()) }

    private func fail(_ error: Error) {
        guard failure == nil else { return }
        failure = error
        socket.cancel(with: .goingAway, reason: nil)
        for answer in answers.values { answer.resume(throwing: error) }
        for stream in streams.values { stream.finish(throwing: error) }
        answers = [:]
        streams = [:]
    }

    private static func nonce(_ counter: UInt64) throws -> ChaChaPoly.Nonce {
        try ChaChaPoly.Nonce(data: Data(count: 4) + withUnsafeBytes(of: counter.bigEndian) { Data($0) })
    }
}

private extension URLSessionWebSocketTask.Message {
    var data: Data {
        switch self {
        case .data(let data): data
        case .string(let text): Data(text.utf8)
        @unknown default: Data()
        }
    }
}
