import Foundation

public struct InboxRequestError: Error {
    public let status: Int
    public let code: String
    public let message: String
}

public struct InboxItem: Decodable, Sendable {
    public struct Action: Decodable, Sendable {
        public let label: String
        public let destination: String
    }
    public let id: UUID
    public let category: String
    public let title: String
    public let description: String
    public let body: String?
    public let action: Action?
    public let createdAt: String
    public let readAt: String?
    public let seenAt: String?
    public let archivedAt: String?
}

public struct InboxPage: Decodable, Sendable {
    public let items: [InboxItem]
    public let nextCursor: String?
    public let revision: Int
    public let unreadCount: Int
}

public struct InboxSummary: Decodable, Sendable {
    public let revision: Int
    public let unreadCount: Int
    public let pending: Bool?
}

public struct InboxDesign: Decodable, Sendable {
    public struct Appearance: Decodable, Sendable {
        public let mode: String
        public let accent: String
        public let density: String
        public let radius: Int
    }
    public struct Tab: Decodable, Sendable {
        public let category: String
        public let label: String
    }
    public let title: String
    public let appearance: Appearance
    public let features: [String: Bool]
    public let tabs: [Tab]
}

public struct InboxPreferences: Decodable, Sendable {
    public struct Preference: Decodable, Sendable {
        public let category: String
        public let enabled: Bool
    }
    public let items: [Preference]
}

public enum InboxFilter: String, Sendable { case all, unread, archived }
public enum InboxCommand: Sendable {
    case markAllRead, seen(UUID), read(UUID, Bool), archive(UUID, Bool), delete(UUID)

    fileprivate func payload(_ operationID: UUID) -> [String: Any] {
        var data: [String: Any] = ["operationId": operationID.uuidString]
        switch self {
        case .markAllRead: data["type"] = "markAllRead"
        case .seen(let id): data["type"] = "seen"; data["itemId"] = id.uuidString.lowercased()
        case .read(let id, let value): data["type"] = "read"; data["itemId"] = id.uuidString.lowercased(); data["value"] = value
        case .archive(let id, let value): data["type"] = "archive"; data["itemId"] = id.uuidString.lowercased(); data["value"] = value
        case .delete(let id): data["type"] = "delete"; data["itemId"] = id.uuidString.lowercased()
        }
        return data
    }
}

private struct Challenge: Decodable { let challenge: String }
private struct Grant: Decodable, Sendable {
    let token: String
    let expiresAt: String

    var fresh: Bool {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return (formatter.date(from: expiresAt)?.timeIntervalSinceNow ?? 0) > 30
    }
}
private struct LiveTicket: Decodable, Sendable {
    let url: URL
    let origin: String
    let expiresAt: Double
    let transport: String?
}
private struct LiveFrame: Decodable {
    let type: String
    let leaseExpiresAt: Double?
}
private struct ItemResponse: Decodable { let item: InboxItem }
private struct APIError: Decodable { let error: String; let message: String }
private struct Empty: Decodable {}

private final class InboxTransport: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

public enum InboxRecipient: Equatable, Encodable, Sendable {
    case contactID(String)
    case email(String)

    private enum Field: String, CodingKey { case contactId, email }
    public func encode(to encoder: any Encoder) throws {
        var value = encoder.container(keyedBy: Field.self)
        switch self {
        case .contactID(let id): try value.encode(id, forKey: .contactId)
        case .email(let email): try value.encode(email, forKey: .email)
        }
    }
}

private struct InboxIdentityRequest: Encodable, Sendable {
    let appId: String
    let challenge: String
    let user: InboxRecipient
}
private struct InboxIdentityProof: Decodable { let assertion: String }

public actor BunloopInboxClient {
    private let endpoint: URL
    private let appID: String
    private var recipient: InboxRecipient?
    private let identityEndpoint: URL
    private var accessToken: String?
    private let network: URLSession
    private var grant: Grant?
    private var connecting: Task<Grant, Error>?
    private var resetting: Task<Void, Error>?
    private var closed = false
    private var watches: [UUID: Task<Void, Never>] = [:]

    public init(appID: String, identityEndpoint: URL) throws {
        guard appID.range(of: #"^napp_[a-f0-9]{32}$"#, options: .regularExpression) != nil else {
            throw InboxRequestError(status: 0, code: "INVALID_CONFIGURATION", message: "Use a public notification App ID.")
        }
        endpoint = URL(string: "https://app.bunloop.com/api/v1/notifications/mobile/\(appID)/")!
        self.appID = appID
        guard let identity = URLComponents(url: identityEndpoint, resolvingAgainstBaseURL: false),
              identity.scheme == "https", identity.host != nil,
              identity.user == nil, identity.password == nil, identity.fragment == nil else {
            throw InboxRequestError(status: 0, code: "INVALID_CONFIGURATION", message: "Use an HTTPS identity endpoint on your own backend.")
        }
        self.identityEndpoint = identityEndpoint
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.urlCache = nil
        network = URLSession(configuration: config, delegate: InboxTransport(), delegateQueue: nil)
    }

    private func call<T: Decodable>(_ operation: String, method: String = "GET",
        query: [URLQueryItem] = [], body: [String: Any]? = nil, token: String? = nil, url: URL? = nil
    ) async throws -> T {
        var components = URLComponents(url: url ?? endpoint.appendingPathComponent(operation), resolvingAgainstBaseURL: false)!
        if !query.isEmpty { components.queryItems = query }
        var request = URLRequest(url: components.url!)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let body {
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, rawResponse) = try await network.data(for: request)
        let status = (rawResponse as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            let info = try? JSONDecoder().decode(APIError.self, from: data)
            throw InboxRequestError(status: status, code: info?.error ?? "REQUEST_FAILED",
                message: info?.message ?? "Bunloop Inbox request failed.")
        }
        return try JSONDecoder().decode(T.self, from: status == 204 ? Data("{}".utf8) : data)
    }

    private func requireOpen() throws {
        guard !closed else {
            throw InboxRequestError(status: 0, code: "SESSION_CLOSED", message: "Create an Inbox client for the next sign-in.")
        }
    }

    private func connect() async throws -> Grant {
        try requireOpen()
        guard let recipient, let accessToken else {
            throw InboxRequestError(status: 0, code: "IDENTITY_REQUIRED", message: "Identify the signed-in user first.")
        }
        if let connecting { return try await connecting.value }
        if let grant, grant.fresh { return grant }
        let task = Task<Grant, Error> {
            defer { connecting = nil }
            let challenge: Challenge = try await call("bootstrap", method: "POST")
            try requireOpen()
            let identity = InboxIdentityRequest(appId: appID, challenge: challenge.challenge, user: recipient)
            let payload = try JSONSerialization.jsonObject(with: JSONEncoder().encode(identity)) as? [String: Any]
            let proof: InboxIdentityProof = try await call("identify", method: "POST", body: payload, token: accessToken, url: identityEndpoint)
            try requireOpen()
            let next: Grant = try await call("session", method: "POST",
                body: ["challenge": challenge.challenge, "assertion": proof.assertion], token: grant?.token)
            grant = next
            return next
        }
        connecting = task
        return try await task.value
    }

    private func authenticated<T: Decodable>(_ operation: String, method: String = "GET",
        query: [URLQueryItem] = [], body: [String: Any]? = nil
    ) async throws -> T {
        let session = try await connect()
        try requireOpen()
        do {
            let result: T = try await call(operation, method: method, query: query, body: body, token: session.token)
            try requireOpen()
            return result
        } catch let error as InboxRequestError where error.status == 401 {
            try requireOpen()
            if grant?.token == session.token { grant = nil }
            let replacement = try await connect()
            let result: T = try await call(operation, method: method, query: query, body: body, token: replacement.token)
            try requireOpen()
            return result
        }
    }

    /// Bind the active host login to a recipient before showing the Inbox.
    public func identify(_ user: InboxRecipient, accessToken: String) async throws {
        try requireOpen()
        guard !accessToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              accessToken.rangeOfCharacter(from: .newlines) == nil else {
            throw InboxRequestError(status: 0, code: "IDENTITY_REQUIRED", message: "Provide your app’s signed-in access token.")
        }
        if let recipient, user != recipient {
            throw InboxRequestError(status: 0, code: "IDENTITY_CHANGED", message: "Create an Inbox client for the next sign-in.")
        }
        recipient = user
        self.accessToken = accessToken
        _ = try await connect()
    }

    /// Cancel the consuming task when the app leaves the foreground.
    public func watch() throws -> AsyncStream<InboxSummary> {
        try requireOpen()
        let id = UUID()
        let (stream, continuation) = AsyncStream<InboxSummary>.makeStream(bufferingPolicy: .bufferingNewest(1))
        watches[id] = Task { await runWatch(continuation) }
        continuation.onTermination = { @Sendable _ in
            Task { await self.cancelWatch(id) }
        }
        return stream
    }

    private func cancelWatch(_ id: UUID) {
        watches.removeValue(forKey: id)?.cancel()
    }

    private func runWatch(_ output: AsyncStream<InboxSummary>.Continuation) async {
        defer { output.finish() }
        var revision = -1
        var retrySeconds = 1
        func refresh() async throws {
            repeat {
                try Task.checkCancellation()
                let value = try await summary()
                if value.revision > revision {
                    revision = value.revision
                    output.yield(value)
                }
                if value.pending != true { return }
                try await Task.sleep(for: .milliseconds(150))
            } while !closed
        }

        while !closed && !Task.isCancelled {
            do {
                let ticket: LiveTicket = try await authenticated("realtime")
                var request = URLRequest(url: ticket.url)
                request.setValue(ticket.origin, forHTTPHeaderField: "Origin")
                let socket = network.webSocketTask(with: request)
                socket.resume()
                defer { socket.cancel(with: .goingAway, reason: nil) }
                try await withTaskCancellationHandler {
                    if ticket.transport == "apiGateway" {
                        try await socket.send(.string(#"{"type":"hello"}"#))
                    }
                    let deadline = Task {
                        try await Task.sleep(for: .seconds(10))
                        socket.cancel(with: .goingAway, reason: nil)
                    }
                    defer { deadline.cancel() }
                    var renewal: Task<Void, Error>?
                    var heartbeat: Task<Void, Error>?
                    defer { renewal?.cancel(); heartbeat?.cancel() }
                    while !Task.isCancelled {
                        let message = try await socket.receive()
                        guard case .string(let text) = message,
                              let frame = try? JSONDecoder().decode(LiveFrame.self, from: Data(text.utf8)) else { continue }
                        if frame.type == "ready" && renewal == nil {
                            deadline.cancel()
                            retrySeconds = 1
                            let expires = frame.leaseExpiresAt ?? ticket.expiresAt
                            renewal = Task {
                                let seconds = max(1, expires / 1000 - Date().timeIntervalSince1970 - 20)
                                try await Task.sleep(for: .seconds(seconds))
                                socket.cancel(with: .goingAway, reason: nil)
                            }
                            heartbeat = Task {
                                while !Task.isCancelled {
                                    try await Task.sleep(for: .seconds(25))
                                    do {
                                        let watchdog = Task {
                                            try await Task.sleep(for: .seconds(10))
                                            socket.cancel(with: .goingAway, reason: nil)
                                        }
                                        socket.sendPing { error in
                                            watchdog.cancel()
                                            if error != nil { socket.cancel(with: .goingAway, reason: nil) }
                                        }
                                        if ticket.transport == "apiGateway" {
                                            let ping = #"{"type":"ping","id":"\#(UUID().uuidString.lowercased())"}"#
                                            try await socket.send(.string(ping))
                                        }
                                        // Recover a lost wake-up even while the connection stays open.
                                        try await refresh()
                                    } catch {
                                        socket.cancel(with: .goingAway, reason: nil)
                                        throw error
                                    }
                                }
                            }
                            try await refresh()
                        } else if frame.type == "changed" && renewal != nil {
                            try await refresh()
                        }
                    }
                } onCancel: {
                    socket.cancel(with: .goingAway, reason: nil)
                }
            } catch {
                if Task.isCancelled || closed { break }
                try? await refresh()
                try? await Task.sleep(for: .seconds(retrySeconds))
                retrySeconds = min(15, retrySeconds * 2)
            }
        }
    }

    public func design() async throws -> InboxDesign {
        try await authenticated("design")
    }

    public func list(filter: InboxFilter = .all, category: String? = nil, cursor: String? = nil, limit: Int? = nil) async throws -> InboxPage {
        var query = [URLQueryItem(name: "filter", value: filter.rawValue)]
        if let category { query.append(URLQueryItem(name: "category", value: category)) }
        if let cursor { query.append(URLQueryItem(name: "cursor", value: cursor)) }
        if let limit { query.append(URLQueryItem(name: "limit", value: String(limit))) }
        return try await authenticated("inbox", query: query)
    }

    public func get(_ id: UUID) async throws -> InboxItem {
        let response: ItemResponse = try await authenticated("item",
            query: [URLQueryItem(name: "itemId", value: id.uuidString.lowercased())])
        return response.item
    }

    public func summary() async throws -> InboxSummary { try await authenticated("summary") }

    public func update(_ command: InboxCommand, operationID: UUID) async throws -> InboxSummary {
        try await authenticated("actions", method: "POST", body: command.payload(operationID))
    }

    public func preferences() async throws -> InboxPreferences { try await authenticated("preferences") }

    public func setPreference(category: String, enabled: Bool) async throws -> InboxPreferences {
        try await authenticated("preferences", method: "POST", body: ["category": category, "enabled": enabled])
    }

    public func reset() async throws {
        if let resetting { return try await resetting.value }
        closed = true
        accessToken = nil
        recipient = nil
        for watch in watches.values { watch.cancel() }
        watches.removeAll()
        let task = Task<Void, Error> {
            defer { resetting = nil }
            _ = try? await connecting?.value
            if let grant {
                let _: Empty = try await call("inboxReset", method: "POST", token: grant.token)
                self.grant = nil
            }
            network.finishTasksAndInvalidate()
        }
        resetting = task
        try await task.value
    }
}
