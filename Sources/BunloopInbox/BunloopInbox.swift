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
    let contactId: String?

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

    fileprivate var payload: [String: String] {
        switch self {
        case .contactID(let id): return ["contactId": id]
        case .email(let email): return ["email": email]
        }
    }

    public func encode(to encoder: any Encoder) throws {
        try payload.encode(to: encoder)
    }
}
private struct InboxIdentityProof: Decodable { let assertion: String }

public actor BunloopInboxClient {
    private let endpoint: URL
    private let appID: String
    private var recipient: InboxRecipient?
    private let identityEndpoint: URL?
    private let getInboxToken: (@Sendable () async throws -> String)?
    private var accessToken: String?
    private var inboxToken: String?
    private var getToken: (@Sendable () async throws -> String)?
    private var activeContactId: String?
    private let network: URLSession
    private var grant: Grant?
    private var connecting: Task<Grant, Error>?
    private var resetting: Task<Void, Error>?
    private var closed = false
    private let inAppLease = UUID().uuidString.lowercased()
    private var watches: [UUID: Task<Void, Never>] = [:]

    public init(appID: String, identityEndpoint: URL? = nil,
        getInboxToken: (@Sendable () async throws -> String)? = nil) throws {
        guard appID.range(of: #"^napp_[a-f0-9]{32}$"#, options: .regularExpression) != nil else {
            throw InboxRequestError(status: 0, code: "INVALID_CONFIGURATION", message: "Use a public notification App ID.")
        }
        endpoint = URL(string: "https://app.bunloop.com/api/v1/notifications/mobile/\(appID)/")!
        self.appID = appID
        if let identityEndpoint {
            guard let identity = URLComponents(url: identityEndpoint, resolvingAgainstBaseURL: false),
              identity.scheme == "https", identity.host != nil,
              identity.user == nil, identity.password == nil, identity.fragment == nil else {
                throw InboxRequestError(status: 0, code: "INVALID_CONFIGURATION", message: "Use an HTTPS identity endpoint on your own backend.")
            }
        }
        self.identityEndpoint = identityEndpoint
        self.getInboxToken = getInboxToken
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

    private func connect(renew: Bool = false) async throws -> Grant {
        try requireOpen()
        if let connecting { return try await connecting.value }
        if !renew, let grant, grant.fresh { return grant }
        let task = Task<Grant, Error> {
            defer { connecting = nil }
            let payload: [String: Any]
            let usingToken = accessToken == nil
            if let recipient, let accessToken, let identityEndpoint {
                let challenge: Challenge = try await call("bootstrap", method: "POST")
                try requireOpen()
                let body: [String: Any] = ["appId": appID, "challenge": challenge.challenge, "user": recipient.payload]
                let proof: InboxIdentityProof = try await call("identify", method: "POST", body: body, token: accessToken, url: identityEndpoint)
                payload = ["challenge": challenge.challenge, "assertion": proof.assertion]
            } else {
                if inboxToken == nil, let getToken {
                    let freshToken = try await getToken()
                    try requireOpen()
                    inboxToken = freshToken
                }
                guard let inboxToken, inboxToken.range(of: #"^[a-f0-9]{64}$"#, options: .regularExpression) != nil else {
                    inboxToken = nil
                    throw InboxRequestError(status: 0, code: "IDENTITY_REQUIRED", message: "Provide a fresh Bunloop Inbox token from your app.")
                }
                if let recipient {
                    payload = ["token": inboxToken, "user": recipient.payload]
                } else {
                    payload = ["token": inboxToken]
                }
            }
            try requireOpen()
            let next: Grant
            do {
                next = try await call("session", method: "POST", body: payload, token: grant?.token)
            } catch let error as InboxRequestError where error.status == 401 || error.code == "RECIPIENT_MISMATCH" {
                inboxToken = nil
                throw error
            }
            if usingToken {
                inboxToken = nil
                guard let contactId = next.contactId, activeContactId == nil || activeContactId == contactId else {
                    throw InboxRequestError(status: 0, code: "IDENTITY_CHANGED", message: "Create an Inbox client for the next sign-in.")
                }
                activeContactId = contactId
            }
            grant = next
            try requireOpen()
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
            let replacement = try await connect(renew: grant?.token == session.token)
            let result: T = try await call(operation, method: method, query: query, body: body, token: replacement.token)
            try requireOpen()
            return result
        }
    }

    /// Sign in with a token from your app. Supply getToken for automatic renewal.
    public func identify(token: String? = nil, getToken: (@Sendable () async throws -> String)? = nil) async throws {
        _ = try? await connecting?.value
        try requireOpen()
        guard recipient == nil else {
            throw InboxRequestError(status: 0, code: "IDENTITY_CHANGED", message: "Create an Inbox client to change identity methods.")
        }
        inboxToken = token
        self.getToken = getToken
        _ = try await connect(renew: true)
    }

    /// Identify the recipient using your app’s configured Inbox token provider.
    public func identify(_ user: InboxRecipient, accessToken: String? = nil) async throws {
        try requireOpen()
        if let recipient, user != recipient {
            throw InboxRequestError(status: 0, code: "IDENTITY_CHANGED", message: "Create an Inbox client for the next sign-in.")
        }
        if let accessToken {
            guard identityEndpoint != nil, inboxToken == nil, getToken == nil, activeContactId == nil else {
                throw InboxRequestError(status: 0, code: "INVALID_CONFIGURATION", message: "Configure an identity endpoint to use your app’s access token.")
            }
            guard !accessToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  accessToken.rangeOfCharacter(from: .newlines) == nil else {
                throw InboxRequestError(status: 0, code: "IDENTITY_REQUIRED", message: "Provide your app’s signed-in access token.")
            }
            self.accessToken = accessToken
        } else {
            guard let getInboxToken else {
                throw InboxRequestError(status: 0, code: "IDENTITY_REQUIRED", message: "Set getInboxToken to connect your app’s signed-in session.")
            }
            guard self.accessToken == nil,
                  recipient != nil || (inboxToken == nil && getToken == nil && activeContactId == nil) else {
                throw InboxRequestError(status: 0, code: "IDENTITY_CHANGED", message: "Create an Inbox client to change identity methods.")
            }
            getToken = getInboxToken
        }
        recipient = user
        _ = try await connect()
    }

    /// Cancel the consuming task when the app leaves the foreground.
    public func watch() throws -> AsyncStream<InboxSummary> {
        try watch(includeWakeups: false)
    }

    func watch(includeWakeups: Bool) throws -> AsyncStream<InboxSummary> {
        try requireOpen()
        let id = UUID()
        let (stream, continuation) = AsyncStream<InboxSummary>.makeStream(bufferingPolicy: .bufferingNewest(1))
        watches[id] = Task { await runWatch(continuation, includeWakeups: includeWakeups) }
        continuation.onTermination = { @Sendable _ in
            Task { await self.cancelWatch(id) }
        }
        return stream
    }

    private func cancelWatch(_ id: UUID) {
        watches.removeValue(forKey: id)?.cancel()
    }

    private func runWatch(_ output: AsyncStream<InboxSummary>.Continuation, includeWakeups: Bool) async {
        defer { output.finish() }
        var revision = -1
        var retrySeconds = 1
        func refresh() async throws {
            repeat {
                try Task.checkCancellation()
                let value = try await summary()
                if includeWakeups || value.revision > revision {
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

    func claimInApp() async throws -> InAppMessage? {
        struct Response: Decodable { let message: InAppMessage? }
        let response: Response = try await authenticated("inApp", method: "POST", body: ["leaseId": inAppLease])
        return response.message
    }

    func recordInApp(_ id: String, event: String) async throws {
        let _: Empty = try await authenticated("inAppEvents", method: "POST",
            body: ["leaseId": inAppLease, "id": id, "event": event])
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
        inboxToken = nil
        getToken = nil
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
