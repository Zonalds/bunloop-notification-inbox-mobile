import SwiftUI

/// A native Inbox screen that refreshes when its authenticated connection recovers.
public struct BunloopInboxView: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var page: InboxPage?
    @State private var items: [InboxItem] = []
    @State private var selected: InboxItem?
    @State private var failed = false
    @State private var unavailable = false
    @State private var retry = 0
    private let inbox: BunloopInboxClient
    private let onRoute: ((String) -> Bool)?

    public init(inbox: BunloopInboxClient, onRoute: ((String) -> Bool)? = nil) {
        self.inbox = inbox
        self.onRoute = onRoute
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(page.map { $0.unreadCount == 0 ? "Notifications" : "Notifications · \($0.unreadCount) unread" } ?? "Notifications")
                .font(.title2.bold())
                .padding()
            List {
                if failed && page == nil {
                    Button("Couldn’t load notifications. Retry") { retry += 1 }
                } else if page == nil {
                    ForEach(0..<4) { _ in
                        VStack(alignment: .leading, spacing: 8) {
                            RoundedRectangle(cornerRadius: 3).frame(width: 160, height: 10)
                            RoundedRectangle(cornerRadius: 3).frame(width: 100, height: 8)
                        }
                        .foregroundStyle(.secondary.opacity(0.25))
                        .accessibilityHidden(true)
                    }
                } else if items.isEmpty {
                    Text("No notifications yet").foregroundStyle(.secondary)
                }
                ForEach(items, id: \.id) { item in
                    Button { open(item) } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.title).fontWeight(item.readAt == nil ? .semibold : .regular)
                            if !item.description.isEmpty {
                                Text(item.description).font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(item.readAt == nil ? Color.red.opacity(0.07) : Color.clear)
                    .accessibilityHint(item.readAt == nil ? "Unread" : "")
                }
                if let cursor = page?.nextCursor {
                    Button("Load more") { Task { await load(cursor: cursor) } }
                }
            }
            .refreshable { await load() }
        }
        .task(id: scenePhase == .active ? retry : -1) {
            guard scenePhase == .active else { return }
            await load()
            if let stream = try? await inbox.watch() {
                for await summary in stream where summary.revision != page?.revision {
                    await load()
                }
            }
        }
        .sheet(item: $selected) { item in
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(item.title).font(.title2.bold())
                    Text(item.body ?? item.description)
                    if let action = item.action, onRoute != nil {
                        Button(action.label) { navigate(action.destination) }
                    }
                    Button("Close") { selected = nil }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
            }
        }
        .alert("This destination is unavailable.", isPresented: $unavailable) {
            Button("OK", role: .cancel) {}
        }
    }

    @MainActor private func load(cursor: String? = nil) async {
        if page == nil { failed = false }
        do {
            let result = try await inbox.list(cursor: cursor)
            if Task.isCancelled { return }
            if cursor == nil { items = result.items }
            else {
                let ids = Set(items.map(\.id))
                items += result.items.filter { !ids.contains($0.id) }
            }
            page = result
        } catch {
            if !Task.isCancelled { failed = true }
        }
    }

    @MainActor private func open(_ item: InboxItem) {
        if let body = item.body, !body.isEmpty { selected = item }
        else if let action = item.action {
            if onRoute == nil { selected = item } else { navigate(action.destination) }
        }
        if item.readAt == nil {
            Task {
                _ = try? await inbox.update(.read(item.id, true), operationID: UUID())
                await load()
            }
        }
    }

    @MainActor private func navigate(_ destination: String) {
        if onRoute?(destination) == true { selected = nil }
        else { selected = nil; unavailable = true }
    }
}

extension InboxItem: Identifiable {}
