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

public actor BunloopInboxClient {
    public typealias IdentityProvider = @Sendable (_ challenge: String) async throws -> String
    private let endpoint: URL
    private let identityProvider: IdentityProvider
    private let network: URLSession
    private var grant: Grant?
    private var connecting: Task<Grant, Error>?
    private var resetting: Task<Void, Error>?
    private var closed = false

    public init(apiBase: URL, appID: String, identityProvider: @escaping IdentityProvider) throws {
        guard let url = URLComponents(url: apiBase, resolvingAgainstBaseURL: false),
              url.scheme == "https", url.host != nil, url.user == nil, url.password == nil,
              url.path.isEmpty, url.query == nil, url.fragment == nil,
              appID.range(of: #"^napp_[a-f0-9]{32}$"#, options: .regularExpression) != nil else {
            throw InboxRequestError(status: 0, code: "INVALID_CONFIGURATION", message: "Use an HTTPS API origin and public notification App ID.")
        }
        endpoint = apiBase.appendingPathComponent("api/v1/notifications/mobile/\(appID)/")
        self.identityProvider = identityProvider
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.urlCache = nil
        network = URLSession(configuration: config, delegate: InboxTransport(), delegateQueue: nil)
    }

    private func call<T: Decodable>(_ operation: String, method: String = "GET",
        query: [URLQueryItem] = [], body: [String: Any]? = nil, token: String? = nil
    ) async throws -> T {
        var components = URLComponents(url: endpoint.appendingPathComponent(operation), resolvingAgainstBaseURL: false)!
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
        if let connecting { return try await connecting.value }
        if let grant, grant.fresh { return grant }
        let task = Task<Grant, Error> {
            defer { connecting = nil }
            let challenge: Challenge = try await call("bootstrap", method: "POST")
            try requireOpen()
            let assertion = try await identityProvider(challenge.challenge)
            try requireOpen()
            let next: Grant = try await call("session", method: "POST",
                body: ["challenge": challenge.challenge, "assertion": assertion], token: grant?.token)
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
        let result: T = try await call(operation, method: method, query: query, body: body, token: session.token)
        try requireOpen()
        return result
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
