import Foundation

/// Where Dou's service listens and the token it asks for.
public struct Account: Codable, Hashable, Sendable {
    public var address: URL
    public var token: String

    public init(address: URL, token: String) {
        self.address = address
        self.token = token
    }
}

/// The service's app interface (docs/apps.md), one call per route.
public struct DouClient: Sendable {
    public let account: Account
    private let session: URLSession

    public init(_ account: Account) {
        self.account = account
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 90
        session = URLSession(configuration: configuration)
    }

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        return decoder
    }()

    private func request(_ method: String, _ path: String, query: [URLQueryItem] = [], body: [String: String]? = nil) -> URLRequest {
        var url = account.address.appending(path: path)
        if !query.isEmpty { url.append(queryItems: query) }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("Bearer " + account.token, forHTTPHeaderField: "Authorization")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try? JSONEncoder().encode(body)
        }
        return request
    }

    private func call<Value: Decodable>(_ request: URLRequest) async throws -> Value {
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            let reason = (try? JSONDecoder().decode([String: String].self, from: data))?["error"]
            throw DouError(message: status == 401 ? "Dou 不认这个口令。" : reason ?? "Dou 回了 \(status)。")
        }
        return try Self.decoder.decode(Value.self, from: data)
    }

    public func snapshot() async throws -> Snapshot { try await call(request("GET", "v1/snapshot")) }

    public func schedule() async throws -> Schedule { try await call(request("GET", "v1/schedule")) }

    public func note(_ path: String) async throws -> Note {
        try await call(request("GET", "v1/note", query: [URLQueryItem(name: "path", value: path)]))
    }

    /// Sends a message. A `/command` answers with its reply; anything else becomes a task, whose progress arrives as events.
    public func send(_ text: String) async throws -> (task: Int?, reply: String?) {
        struct Sent: Decodable { var task: Int?; var reply: String? }
        let sent: Sent = try await call(request("POST", "v1/messages", body: ["text": text]))
        return (sent.task, sent.reply)
    }

    public func stop(task: Int) async throws -> Bool { try await act("stop", task) }

    /// Reverts the task's commit with a new one.
    public func undo(task: Int) async throws { _ = try await act("undo", task) }

    public func job(_ key: String, _ action: JobAction) async throws {
        struct Done: Decodable { var ok: Bool }
        let _: Done = try await call(request("POST", "v1/jobs/\(key)/\(action.rawValue)"))
    }

    /// Moves the task in the conversation to the background; false when the background is full.
    public func background(task: Int) async throws -> Bool { try await act("background", task) }

    private func act(_ action: String, _ task: Int) async throws -> Bool {
        struct Done: Decodable { var ok: Bool }
        let done: Done = try await call(request("POST", "v1/tasks/\(task)/\(action)"))
        return done.ok
    }

    /// The conversation's changes as they happen, until the connection drops. Each event has one `data:` line, so an event is
    /// complete when its data arrives.
    public func events() -> AsyncThrowingStream<Event, Error> {
        let request = request("GET", "v1/events")
        let session = session
        return AsyncThrowingStream { continuation in
            let reader = Task {
                do {
                    let (bytes, response) = try await session.bytes(for: request)
                    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                    guard status == 200 else { throw DouError(message: status == 401 ? "Dou 不认这个口令。" : "Dou 回了 \(status)。") }
                    var type = ""
                    for try await line in bytes.lines {
                        if line.hasPrefix("event: ") {
                            type = String(line.dropFirst(7))
                        } else if line.hasPrefix("data: ") {
                            let data = Data(line.dropFirst(6).utf8)
                            switch type {
                            case "item": continuation.yield(.item(try Self.decoder.decode(Item.self, from: data)))
                            case "schedule": continuation.yield(.schedule(try Self.decoder.decode(Schedule.self, from: data)))
                            case "text":
                                struct Piece: Decodable { var task: Int; var text: String }
                                let piece = try Self.decoder.decode(Piece.self, from: data)
                                continuation.yield(.text(task: piece.task, text: piece.text))
                            default: break
                            }
                            type = ""
                        }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in reader.cancel() }
        }
    }
}
