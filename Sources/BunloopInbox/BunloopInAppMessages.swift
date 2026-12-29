import SwiftUI

struct InAppMessage: Decodable, Sendable {
    struct Style: Decodable, Sendable {
        let position: String
        let width, inset, radius, backdropOpacity: CGFloat
        let dismissible: Bool
        let backgroundColor, textColor, accentColor, buttonTextColor: String

        var alignment: Alignment {
            let horizontal: HorizontalAlignment = position.hasSuffix("left") ? .leading : position.hasSuffix("right") ? .trailing : .center
            let vertical: VerticalAlignment = position.hasPrefix("top") ? .top : position.hasPrefix("bottom") ? .bottom : .center
            return Alignment(horizontal: horizontal, vertical: vertical)
        }
    }
    struct Block: Decodable, Sendable {
        let text, kind: String
        let url: URL?
    }
    struct Action: Decodable, Sendable {
        let label: String
        let url: URL
    }
    let id, title, placement: String
    let expiresAt: Double
    let displayTimeoutSeconds: Double?
    let appearance: Style
    let blocks: [Block]
    let action, secondaryAction: Action?

    var remaining: Double { expiresAt / 1000 - Date().timeIntervalSince1970 }
}

private extension Color {
    init(inAppHex hex: String) {
        let number = UInt32(hex.dropFirst(), radix: 16) ?? 0
        self.init(red: Double(number >> 16) / 255, green: Double(number >> 8 & 255) / 255, blue: Double(number & 255) / 255)
    }
}

struct InAppCard: View {
    let message: InAppMessage
    let dismiss: () -> Void
    let navigate: (URL) -> Void

    private var style: InAppMessage.Style { message.appearance }
    private var modal: Bool { message.placement == "modal" }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                Text(message.title).font(modal ? .title3.weight(.semibold) : .headline)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                if style.dismissible {
                    Button(action: dismiss) {
                        Image(systemName: "xmark").font(.system(size: 14, weight: .medium))
                            .frame(width: 26, height: 26)
                    }.accessibilityLabel("Dismiss message")
                }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(message.blocks.indices, id: \.self) { index in
                        let block = message.blocks[index]
                        if let url = block.url {
                            Button { navigate(url) } label: {
                                Text(block.text).underline()
                            }
                        } else {
                            Text(block.text).font(block.kind == "heading" ? .headline : .body)
                                .italic(block.kind == "quote")
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.fixedSize(horizontal: false, vertical: true)
            if message.action != nil || message.secondaryAction != nil {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { actions }
                    VStack(alignment: .trailing, spacing: 8) { actions }
                }.frame(maxWidth: .infinity, alignment: modal ? .trailing : .leading)
                .padding(.top, 6)
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color(inAppHex: style.textColor))
        .padding(20)
        .frame(maxWidth: style.width)
        .background(Color(inAppHex: style.backgroundColor), in: RoundedRectangle(cornerRadius: style.radius))
        .shadow(color: .black.opacity(0.15), radius: 14, y: 5)
    }

    @ViewBuilder private var actions: some View {
        if let action = message.secondaryAction { button(action, secondary: true) }
        if let action = message.action { button(action, secondary: false) }
    }

    private func button(_ action: InAppMessage.Action, secondary: Bool) -> some View {
        Button { navigate(action.url) } label: {
            Text(action.label).font(.subheadline.weight(.semibold))
                .foregroundStyle(Color(inAppHex: secondary ? "#0b0c0e" : style.buttonTextColor))
                .padding(.horizontal, 14).padding(.vertical, 11)
                .background(Color(inAppHex: secondary ? "#f0f1f3" : style.accentColor), in: RoundedRectangle(cornerRadius: 8))
        }
    }
}

public struct BunloopInAppMessages: View {
    @Environment(\.scenePhase) private var phase
    @Environment(\.openURL) private var openURL
    @State private var message: InAppMessage?
    private let inbox: BunloopInboxClient
    private let enabled: Bool
    private let onNavigate: ((URL) -> Void)?

    public init(inbox: BunloopInboxClient, enabled: Bool = true, onNavigate: ((URL) -> Void)? = nil) {
        self.inbox = inbox
        self.enabled = enabled
        self.onNavigate = onNavigate
    }

    private var active: Bool { enabled && phase == .active }

    public var body: some View {
        ZStack {
            if active, let message {
                let modal = message.placement == "modal"
                if modal {
                    Color.black.opacity(message.appearance.backdropOpacity / 100)
                        .ignoresSafeArea().contentShape(Rectangle()).onTapGesture {}
                }
                InAppCard(message: message, dismiss: { finish("dismissed") }, navigate: { url in
                    guard url.scheme == "https" else { return }
                    finish("action")
                    if let onNavigate { onNavigate(url) } else { openURL(url) }
                })
                .padding(message.appearance.inset)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: message.appearance.alignment)
                .accessibilityAddTraits(modal ? .isModal : [])
                .task(id: message.id) {
                    let seconds = min(message.remaining, message.displayTimeoutSeconds ?? .infinity)
                    guard seconds > 0 else { self.message = nil; return }
                    do {
                        try await Task.sleep(for: .seconds(seconds))
                        if self.message?.id == message.id { finish("dismissed") }
                    } catch {}
                }
                .task(id: message.id) {
                    for attempt in 0..<3 {
                        if Task.isCancelled { return }
                        do { try await inbox.recordInApp(message.id, event: "displayed"); return }
                        catch { try? await Task.sleep(for: .seconds(attempt + 1)) }
                    }
                }
            }
        }
        .task(id: active ? ObjectIdentifier(inbox) : nil) {
            message = nil
            guard active, let stream = try? await inbox.watch(includeWakeups: true) else { return }
            await pull()
            for await _ in stream { await pull() }
            if !Task.isCancelled { message = nil }
        }
    }

    private func pull() async {
        guard active, message == nil, !Task.isCancelled,
              let next = try? await inbox.claimInApp(), next.remaining > 0,
              !Task.isCancelled, message == nil else { return }
        message = next
    }

    private func finish(_ event: String) {
        guard let id = message?.id else { return }
        message = nil
        Task { try? await inbox.recordInApp(id, event: event); await pull() }
    }
}

public extension View {
    func bunloopInAppMessages(inbox: BunloopInboxClient, enabled: Bool = true, onNavigate: ((URL) -> Void)? = nil) -> some View {
        overlay { BunloopInAppMessages(inbox: inbox, enabled: enabled, onNavigate: onNavigate) }
    }
}
