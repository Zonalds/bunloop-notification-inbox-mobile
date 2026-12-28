import SwiftUI

public enum BunloopInboxColorMode { case light, dark, system }

/// A native Inbox screen that refreshes when its authenticated connection recovers.
public struct BunloopInboxView: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var design: InboxDesign?
    @State private var category: String?
    @State private var page: InboxPage?
    @State private var items: [InboxItem] = []
    @State private var selected: InboxItem?
    @State private var failed = false
    @State private var unavailable = false
    @State private var retry = 0
    private let inbox: BunloopInboxClient
    private let mode: BunloopInboxColorMode?
    private let onRoute: ((String) -> Bool)?

    public init(inbox: BunloopInboxClient, mode: BunloopInboxColorMode? = nil, onRoute: ((String) -> Bool)? = nil) {
        self.inbox = inbox
        self.mode = mode
        self.onRoute = onRoute
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            let title = design?.title ?? "Notifications"
            Text(page.map { $0.unreadCount == 0 || design?.features["unreadBadge"] == false ? title : "\(title) · \($0.unreadCount) unread" } ?? title)
                .font(.title2.bold())
                .padding()
            if let tabs = design?.tabs, !tabs.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: 16) {
                        tab("All", category: nil)
                        ForEach(tabs, id: \.category) { tab($0.label, category: $0.category) }
                    }.padding(.horizontal)
                }
            }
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
                        .padding(.vertical, design?.appearance.density == "compact" ? 2 : 6)
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(RoundedRectangle(cornerRadius: CGFloat(design?.appearance.radius ?? 0)).fill(item.readAt == nil ? Color.red.opacity(0.07) : Color.clear))
                    .accessibilityHint(item.readAt == nil ? "Unread" : "")
                }
                if let cursor = page?.nextCursor {
                    Button("Load more") { Task { await load(cursor: cursor) } }
                }
            }
            .refreshable { await load() }
        }
        .preferredColorScheme(colorScheme)
        .task(id: scenePhase) {
            if scenePhase == .active { design = try? await inbox.design() }
        }
        .task(id: scenePhase == .active ? "\(retry):\(category ?? "")" : "inactive") {
            guard scenePhase == .active else { return }
            items = []
            page = nil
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

    private func tab(_ title: String, category value: String?) -> some View {
        Button(title) { category = value }
            .buttonStyle(.plain)
            .padding(.vertical, 8)
            .overlay(alignment: .bottom) {
                if category == value { Rectangle().fill(accent).frame(height: 2) }
            }
            .accessibilityAddTraits(category == value ? .isSelected : [])
    }

    private var colorScheme: ColorScheme? {
        switch mode {
        case .dark: return .dark
        case .light: return .light
        case .system: return nil
        case nil:
            if design?.appearance.mode == "dark" { return .dark }
            if design?.appearance.mode == "light" { return .light }
            return nil
        }
    }

    private var accent: Color {
        guard let hex = design?.appearance.accent.dropFirst(),
              let rgb = UInt32(hex, radix: 16) else { return .accentColor }
        return Color(red: Double((rgb >> 16) & 255) / 255,
                     green: Double((rgb >> 8) & 255) / 255,
                     blue: Double(rgb & 255) / 255)
    }

    @MainActor private func load(cursor: String? = nil) async {
        if page == nil { failed = false }
        do {
            let filter = category
            let result = try await inbox.list(category: filter, cursor: cursor)
            if Task.isCancelled || filter != category { return }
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
