import Foundation

/// How to reach Dou's service and the token it asks for: typed in by hand (an address), or from a pairing link (the home
/// address and the relay).
public struct Account: Codable, Hashable, Sendable {
    /// Dou on the home network, tried first; nil when a pairing link names only the relay.
    public var address: URL?
    public var token: String
    public var relay: Relay?
    /// Which of Dou's devices this one is, once Dou has given it a token of its own; nil while it holds the link's.
    public var device: String?

    public struct Relay: Codable, Hashable, Sendable {
        public var url: URL
        /// Dou's ID at the relay.
        public var id: String
        /// The X25519 public key the channel is encrypted to.
        public var key: Data
    }

    public init(address: URL?, token: String, relay: Relay? = nil, device: String? = nil) {
        self.address = address
        self.token = token
        self.relay = relay
        self.device = device
    }

    /// The account a pairing link carries: `dou://pair?relay=…&id=…&key=…&lan=…&token=…` (docs/relay.md).
    public init?(link: String) {
        guard let components = URLComponents(string: link.trimmingCharacters(in: .whitespacesAndNewlines)),
              components.scheme == "dou", components.host == "pair" else { return nil }
        let value = { name in components.queryItems?.first { $0.name == name }?.value }
        let key = value("key").flatMap { Data(base64Encoded: Self.base64($0)) }
        guard let token = value("token"), !token.isEmpty, let url = value("relay").flatMap(URL.init(string:)),
              ["ws", "wss"].contains(url.scheme), let id = value("id"), id.count == 32, let key, key.count == 32 else { return nil }
        self.init(address: value("lan").flatMap(URL.init(string:)), token: token, relay: Relay(url: url, id: id, key: key))
    }

    private static func base64(_ url: String) -> String {
        let text = url.replacing("-", with: "+").replacing("_", with: "/")
        return text + String(repeating: "=", count: (4 - text.count % 4) % 4)
    }
}

/// One way of carrying the app interface's requests: straight to the home address, or through the relay.
protocol Transport: Sendable {
    /// A request, answered with its status and JSON body. `path` starts with `/` and may carry a query.
    func call(_ method: String, _ path: String, body: (any Encodable & Sendable)?) async throws -> (status: Int, body: Data)
    /// The event stream as event names and their JSON data. Ending it ends the connection.
    func events() async -> AsyncThrowingStream<(String, Data), Error>
}

/// The service's app interface (docs/apps.md), one call per route, whichever way it travels.
public struct DouClient: Sendable {
    public let account: Account
    /// Whether the calls go through the relay rather than straight to the home address.
    public let relayed: Bool
    private let transport: any Transport

    /// Reaches Dou: straight to the home address when it answers within 2 s or there is no relay, otherwise through the
    /// relay. Returns the client with the conversation's event stream, opened before any call so nothing in between is lost;
    /// ending the stream ends the connection.
    /// Reaches Dou with this account and reads its snapshot, so a typo or a stale link is caught before it replaces anything.
    public static func verify(_ account: Account) async throws {
        let (client, events) = try await connect(account)
        _ = try await client.snapshot()
        // Ending the event stream ends the connection, so it lives until the snapshot is in.
        withExtendedLifetime(events) {}
    }

    public static func connect(_ account: Account) async throws -> (DouClient, AsyncThrowingStream<Event, Error>) {
        let transport = try await transport(for: account)
        let client = DouClient(account: account, relayed: transport is RelayChannel, transport: transport)
        return (client, await client.events())
    }

    private static func transport(for account: Account) async throws -> any Transport {
        let home = account.address.map { Direct(address: $0, token: account.token) }
        guard let relay = account.relay else {
            if let home { return home }
            throw DouError(message: "没有 Dou 的地址。")
        }
        guard let home else { return try await RelayChannel.open(relay, token: account.token) }
        // The relay is opened while home is asked, so away from home the 2 s it takes to give up on home are not added to the
        // relay's own few seconds; at home the relay channel just opened is closed again.
        let away = Task { try await RelayChannel.open(relay, token: account.token) }
        if await home.answers(within: 2) {
            Task { await (try? away.value)?.close() }
            return home
        }
        return try await away.value
    }

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        return decoder
    }()

    private func call<Value: Decodable>(_ method: String, _ path: String, query: [URLQueryItem] = [], body: (any Encodable & Sendable)? = nil) async throws -> Value {
        var components = URLComponents()
        components.path = path
        if !query.isEmpty { components.queryItems = query }
        let (status, data) = try await transport.call(method, components.string ?? path, body: body)
        guard status == 200 else { throw DouError(status: status, body: data) }
        return try Self.decoder.decode(Value.self, from: data)
    }

    public func snapshot() async throws -> Snapshot { try await call("GET", "/v1/snapshot") }

    public func history(
        before: Date? = nil,
        query: String? = nil,
        day: String? = nil,
        topic: String? = nil,
        limit: Int = 40
    ) async throws -> HistoryPage {
        var params: [URLQueryItem] = [URLQueryItem(name: "limit", value: String(limit))]
        if let before { params.append(URLQueryItem(name: "before", value: String(Int64(before.timeIntervalSince1970 * 1000)))) }
        if let query, !query.isEmpty { params.append(URLQueryItem(name: "q", value: query)) }
        if let day, !day.isEmpty { params.append(URLQueryItem(name: "day", value: day)) }
        if let topic { params.append(URLQueryItem(name: "topic", value: topic)) }
        return try await call("GET", "/v1/history", query: params)
    }

    public func schedule() async throws -> Schedule { try await call("GET", "/v1/schedule") }

    /// What each of a job's latest runs said, newest first.
    func runs(of job: String) async throws -> [JobRun] {
        struct Reply: Decodable { var runs: [JobRun] }
        let reply: Reply = try await call("GET", "/v1/jobs/\(job)/runs")
        return reply.runs
    }

    /// The notes that hold every word of `query`, the likeliest first.
    func notes(matching query: String) async throws -> [FoundNote] {
        struct Reply: Decodable { var notes: [FoundNote] }
        let reply: Reply = try await call("GET", "/v1/notes", query: [URLQueryItem(name: "q", value: query)])
        return reply.notes
    }

    /// A citation's `source` lets the service find the note it quoted after a rename.
    public func note(_ path: String, source: String? = nil) async throws -> Note {
        var query = [URLQueryItem(name: "path", value: path)]
        if let source { query.append(URLQueryItem(name: "source", value: source)) }
        return try await call("GET", "/v1/note", query: query)
    }

    /// One image attached to a message, decoded from its `data:` URL: a JPEG, or a GIF as it was sent.
    public func image(_ name: String) async throws -> Data {
        struct ImageReply: Decodable { var url: String }
        let reply: ImageReply = try await call("GET", "/v1/image", query: [URLQueryItem(name: "name", value: name)])
        guard let comma = reply.url.firstIndex(of: ","),
              let data = Data(base64Encoded: String(reply.url[reply.url.index(after: comma)...]))
        else {
            throw DouError(message: "这张图打不开。")
        }
        return data
    }

    /// Sends a message with what was pasted or dropped beside it. A `/command` answers with its reply; anything else becomes a
    /// task, whose progress arrives as events.
    public func send(_ text: String, attachments: [Attachment] = [], topic: String? = nil, quote: Replying? = nil) async throws -> (task: Int?, reply: String?) {
        struct File: Encodable { var name: String; var data: Data }
        struct Message: Encodable, Sendable { var text: String; var images: [Data]; var files: [File]; var topic: String?; var quote: Replying? }
        struct Sent: Decodable { var task: Int?; var reply: String? }
        // Over the relay a larger one would cost the connection instead of an answer.
        guard attachments.reduce(0, { $0 + $1.data.count }) <= Attachment.most else {
            throw DouError(message: "这条消息太大了，图片、文件或文字少一些再发")
        }
        let body = Message(text: text, images: attachments.filter(\.isImage).map(\.data),
                           files: attachments.filter { !$0.isImage }.map { File(name: $0.name, data: $0.data) },
                           topic: topic?.isEmpty == false ? topic : nil, quote: quote)
        let sent: Sent = try await call("POST", "/v1/messages", body: body)
        return (sent.task, sent.reply)
    }

    /// Says what this device is. The first time Dou answers with a token for it alone, which the account returned holds.
    func introduce(_ device: ThisDevice) async throws {
        struct Reply: Decodable { var id: String }
        let _: Reply = try await call("POST", "/v1/devices", body: device)
    }

    /// The account this device goes on with; nil from a Dou of before devices had tokens of their own.
    func enroll(_ device: ThisDevice, token: String) async throws -> Account? {
        struct Reply: Decodable { var id: String }
        var device = device
        device.token = token
        do {
            let reply: Reply = try await call("POST", "/v1/devices", body: device)
            return Account(address: account.address, token: token, relay: account.relay, device: reply.id)
        } catch let error as DouError where error.status == 404 {
            return nil
        }
    }

    /// Whether Max has this device in hand.
    func hold(_ held: Bool) async throws {
        struct Done: Decodable { var ok: Bool }
        let _: Done = try await call("POST", "/v1/devices/hold", body: ["held": held])
    }

    func remove(device: String) async throws {
        struct Done: Decodable { var ok: Bool }
        let _: Done = try await call("DELETE", "/v1/devices/\(device)")
    }

    /// The link another device pairs with; nil when Dou has no relay.
    func pairingLink() async throws -> String? {
        struct Reply: Decodable { var link: String? }
        let reply: Reply = try await call("GET", "/v1/devices/link")
        return reply.link
    }

    public func registerPush(token: String, env: String) async throws {
        struct Payload: Encodable, Sendable { var token: String; var env: String }
        struct Done: Decodable { var ok: Bool }
        let _: Done = try await call("POST", "/v1/push/register", body: Payload(token: token, env: env))
    }

    public func transcribe(audio: Data) async throws -> String {
        struct Payload: Encodable, Sendable { var data: Data }
        struct Reply: Decodable { var text: String }
        let reply: Reply = try await call("POST", "/v1/transcribe", body: Payload(data: audio))
        return reply.text
    }

    public func createTopic(name: String, icon: String, instructions: String) async throws -> Topic {
        struct Reply: Decodable { var topic: Topic }
        let reply: Reply = try await call("POST", "/v1/topics", body: ["name": name, "icon": icon, "instructions": instructions])
        return reply.topic
    }

    public func updateTopic(id: String, name: String, icon: String, instructions: String) async throws -> Topic {
        struct Reply: Decodable { var topic: Topic }
        let reply: Reply = try await call("PATCH", "/v1/topics/\(id)", body: ["name": name, "icon": icon, "instructions": instructions])
        return reply.topic
    }

    public func deleteTopic(id: String) async throws {
        struct Done: Decodable { var ok: Bool }
        let _: Done = try await call("DELETE", "/v1/topics/\(id)")
    }

    public func plugins() async throws -> [PluginInfo] {
        struct Reply: Decodable { var plugins: [PluginInfo] }
        let reply: Reply = try await call("GET", "/v1/plugins")
        return reply.plugins
    }

    public func mailAccounts() async throws -> [MailAccountInfo] {
        try await mailStatus().accounts
    }

    func mailStatus() async throws -> MailAccounts {
        try await call("GET", "/v1/plugins/mail/accounts")
    }

    /// Import only the two desktop client fields, and only into the Core on this Mac.
    public func importGmailClient(_ data: Data) async throws {
        guard !relayed, let host = account.address?.host,
              ["127.0.0.1", "localhost", "::1", "[::1]"].contains(host) else {
            throw DouError(message: "请在主 Mac 上导入 Google 客户端文件。")
        }
        struct File: Codable {
            struct Client: Codable {
                let client_id: String
                let client_secret: String
            }
            let installed: Client
        }
        guard let file = try? JSONDecoder().decode(File.self, from: data),
              !file.installed.client_id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !file.installed.client_secret.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw DouError(message: "请选择从 Google 下载的「桌面应用」客户端 JSON 文件。")
        }
        struct Done: Decodable { let ok: Bool }
        let _: Done = try await call("POST", "/v1/plugins/mail/oauth/client", body: file)
    }

    /// Google's consent page for connecting a Gmail account; open it in a browser on the primary Mac.
    public func connectGmail() async throws -> URL {
        struct Reply: Decodable { var authUrl: URL }
        let reply: Reply = try await call("POST", "/v1/plugins/mail/oauth/start")
        return reply.authUrl
    }

    /// Max has seen everything Dou said up to then.
    func read(_ seen: Unread) async throws {
        struct Done: Decodable { var ok: Bool }
        let _: Done = try await call("POST", "/v1/read", body: ["at": seen.at])
    }

    public func stop(task: Int) async throws -> Bool { try await act("stop", task) }

    /// False when the task no longer waits for an answer.
    public func answer(task: Int, _ text: String) async throws -> Bool {
        struct Answer: Encodable, Sendable { var text: String }
        struct Done: Decodable { var ok: Bool }
        let done: Done = try await call("POST", "/v1/tasks/\(task)/answer", body: Answer(text: text))
        return done.ok
    }

    public func retry(task: Int) async throws -> Int {
        struct Retried: Decodable { var task: Int }
        let result: Retried = try await call("POST", "/v1/tasks/\(task)/retry")
        return result.task
    }

    /// Reverts the task's commit with a new one.
    public func undo(task: Int) async throws { _ = try await act("undo", task) }

    public func job(_ key: String, _ action: JobAction) async throws {
        struct Done: Decodable { var ok: Bool }
        let _: Done = try await call("POST", "/v1/jobs/\(key)/\(action.rawValue)")
    }

    /// Ticks off the time of a job the list shows, or takes that back. The time goes back in the service's own milliseconds.
    func tick(_ key: String, due: Date, done: Bool) async throws {
        struct Done: Decodable { var ok: Bool }
        let _: Done = try await call("POST", "/v1/jobs/\(key)/\(done ? "tick" : "untick")", body: ["due": (due.timeIntervalSince1970 * 1000).rounded()])
    }

    func recent() async throws -> Recent { try await call("GET", "/v1/recent") }

    private func act(_ action: String, _ task: Int) async throws -> Bool {
        struct Done: Decodable { var ok: Bool }
        let done: Done = try await call("POST", "/v1/tasks/\(task)/\(action)")
        return done.ok
    }

    /// The conversation's changes as they happen, until the connection drops.
    private func events() async -> AsyncThrowingStream<Event, Error> {
        let raw = await transport.events()
        return AsyncThrowingStream { continuation in
            let reader = Task {
                do {
                    for try await (type, data) in raw {
                        switch type {
                        case "item": continuation.yield(.item(try Self.decoder.decode(Item.self, from: data)))
                        case "history-item": continuation.yield(.historyItem(try Self.decoder.decode(Item.self, from: data)))
                        case "remove":
                            struct Removed: Decodable { var id: String }
                            continuation.yield(.remove(id: try Self.decoder.decode(Removed.self, from: data).id))
                        case "schedule": continuation.yield(.schedule(try Self.decoder.decode(Schedule.self, from: data)))
                        case "topics":
                            struct Payload: Decodable { var topics: [Topic] }
                            continuation.yield(.topics(try Self.decoder.decode(Payload.self, from: data).topics))
                        case "devices":
                            struct Payload: Decodable { var devices: [Device] }
                            continuation.yield(.devices(try Self.decoder.decode(Payload.self, from: data).devices))
                        case "unread": continuation.yield(.unread(try Self.decoder.decode(Unread.self, from: data)))
                        case "text":
                            struct Piece: Decodable { var task: Int; var text: String }
                            let piece = try Self.decoder.decode(Piece.self, from: data)
                            continuation.yield(.text(task: piece.task, text: piece.text))
                        default: break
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

extension DouError {
    init(status: Int, body: Data) {
        let reason = (try? JSONDecoder().decode([String: String].self, from: body))?["error"]
        // Shown to Max as is: the service words its refusals in Chinese; a bare status code would mean nothing to him.
        self.init(
            message: status == 401 ? "这台设备的配对失效了，要用新的链接重新配对。"
                : status >= 500 ? "Dou 那边出错了，过会儿再试。" : reason ?? "Dou 没能做到这件事。",
            unpaired: status == 401,
            status: status
        )
    }
}

/// Plain HTTP to Dou's address on the home network, with the token as a bearer header.
private struct Direct: Transport {
    let address: URL
    let token: String
    private let session: URLSession

    init(address: URL, token: String) {
        self.address = address
        self.token = token
        session = Self.session(timeout: 90)
    }

    private static func session(timeout: TimeInterval) -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = timeout
        return URLSession(configuration: configuration)
    }

    private func request(_ method: String, _ path: String, body: (any Encodable & Sendable)? = nil) -> URLRequest {
        var request = URLRequest(url: URL(string: path, relativeTo: address)!)
        request.httpMethod = method
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try? JSONEncoder().encode(body)
        }
        return request
    }

    /// Whether this Dou accepts the token here within `seconds`. Anything else, even a 401 from whatever now has the old home
    /// address, sends the client through the relay, where only this Dou's own refusal counts as unpaired.
    func answers(within seconds: TimeInterval) async -> Bool {
        let probe = Self.session(timeout: seconds)
        defer { probe.finishTasksAndInvalidate() }
        let response = try? await probe.data(for: request("GET", "/v1/schedule")).1
        return (response as? HTTPURLResponse)?.statusCode == 200
    }

    func call(_ method: String, _ path: String, body: (any Encodable & Sendable)?) async throws -> (status: Int, body: Data) {
        let (data, response) = try await session.data(for: request(method, path, body: body))
        return ((response as? HTTPURLResponse)?.statusCode ?? 0, data)
    }

    /// Server-Sent Events, each with one `data:` line, so an event is complete when its data arrives.
    func events() -> AsyncThrowingStream<(String, Data), Error> {
        let request = request("GET", "/v1/events")
        let session = session
        return AsyncThrowingStream { continuation in
            let reader = Task {
                do {
                    let (bytes, response) = try await session.bytes(for: request)
                    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                    guard status == 200 else { throw DouError(status: status, body: Data()) }
                    var type = ""
                    for try await line in bytes.lines {
                        if line.hasPrefix("event: ") {
                            type = String(line.dropFirst(7))
                        } else if line.hasPrefix("data: ") {
                            continuation.yield((type, Data(line.dropFirst(6).utf8)))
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
