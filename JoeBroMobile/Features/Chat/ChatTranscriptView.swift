import SwiftUI

/// Global-space Y of the bottom of the transcript content.
private struct ContentBottomKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

/// Global-space Y of the bottom of the *visible* area (above the composer).
private struct ViewportBottomKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

/// Reference-typed scroll measurements so 120Hz preference updates never trigger SwiftUI body redraws.
private final class TranscriptScrollMetrics {
    var contentBottom: CGFloat = 0
    var viewportBottom: CGFloat = 0
    var lastStreamJump: CFAbsoluteTime = 0
}

/// The message transcript. It owns the composer inset so that the two
/// measurements used by the jump-to-bottom button are taken in the same
/// (global) space and therefore stay correct whatever the composer's height.
struct ChatTranscriptView<Composer: View>: View {
    let store: ChatStore
    var targetLine: Binding<UUID?> = .constant(nil)
    var onOpenDocument: (ChatDocumentRef) -> Void
    @ViewBuilder var composer: () -> Composer

    private static var bottomID: String { "chat-bottom" }

    @Environment(\.scenePhase) private var scenePhase
    @State private var metrics = TranscriptScrollMetrics()
    @State private var scrolledUp = false
    @State private var followingLatest = true
    @State private var layoutTask: Task<Void, Never>?

    private func updateScrollEdge(_ proxy: ScrollViewProxy) {
        let up = metrics.contentBottom > 0 && metrics.viewportBottom > 0
            && (metrics.contentBottom - metrics.viewportBottom) > 60
        if up != scrolledUp {
            scrolledUp = up
            if !up { followingLatest = true }
        }
        // Only auto-correct lazy markdown height growth while actively streaming or pinning.
        if followingLatest, store.busy,
           metrics.contentBottom > 0, metrics.viewportBottom > 0,
           metrics.contentBottom - metrics.viewportBottom > 28 {
            let now = CFAbsoluteTimeGetCurrent()
            if now - metrics.lastStreamJump >= 0.09 {
                metrics.lastStreamJump = now
                jump(proxy, animated: false)
            }
        }
    }

    var body: some View {
        ScrollViewReader { proxy in
            VStack(spacing: 0) {
                scroll(proxy)
                    .clipped()
                    .overlay(alignment: .bottom) { viewportProbe }
                    .overlay(alignment: .bottom) { jumpButton(proxy) }
                composer()
                    .fixedSize(horizontal: false, vertical: true)
                    .zIndex(1)
            }
                .onChange(of: targetLine.wrappedValue) { _, target in
                    guard let target else { return }
                    targetLine.wrappedValue = nil
                    guard store.lines.contains(where: { $0.id == target }) else { return }
                    followingLatest = false
                    layoutTask?.cancel()
                    proxy.scrollTo(target, anchor: .top)
                }
                .onChange(of: store.lines.count) { _, _ in
                    // A submitted message should be visible immediately. The
                    // lazy stack may lay its new rows out after this callback,
                    // so repeat the jump once layout has settled.
                    // A history refresh must preserve someone reading older turns.
                    guard followingLatest || store.lines.last?.streaming == true else { return }
                    followingLatest = true
                    jump(proxy, animated: true)
                    jumpAfterLayout(proxy)
                }
                .onChange(of: store.lines.last?.id) { _, _ in
                    // History reload replaces cached rows with fresh UUIDs, often
                    // with the same count, so the count trigger never fires.
                    guard followingLatest else { return }
                    jump(proxy, animated: false)
                    jumpAfterLayout(proxy)
                }
                .onChange(of: store.lines.last?.text.count ?? 0) { _, _ in
                    guard followingLatest else { return }
                    let now = CFAbsoluteTimeGetCurrent()
                    guard now - metrics.lastStreamJump >= 0.09 else { return }
                    metrics.lastStreamJump = now
                    jump(proxy, animated: false)
                }
                .onChange(of: scenePhase) { _, phase in
                    guard phase == .active, followingLatest else { return }
                    jumpAfterLayout(proxy)
                }
                .task(id: store.selectedSessionID) {
                    metrics.contentBottom = 0
                    metrics.viewportBottom = 0
                    scrolledUp = false
                    followingLatest = true
                    // Opening a chat must land on the newest message, not the top.
                    jump(proxy, animated: false)
                    jumpAfterLayout(proxy)
                }
        }
        .onDisappear { layoutTask?.cancel() }
    }

    private func scroll(_ proxy: ScrollViewProxy) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
                if store.lines.isEmpty { ChatEmptyState(isMainJoeBro: store.isMainJoeBro) }
                ForEach(store.lines) { line in
                    ChatMessageRow(line: line, fresh: line.id == store.lines.last?.id,
                                   onOpenDocument: onOpenDocument,
                                   onRetry: { retry(line) }).id(line.id)
                }
                bottomAnchor
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 20)
        }
        .defaultScrollAnchor(.bottom)
        .scrollDismissesKeyboard(.interactively)
        .simultaneousGesture(DragGesture(minimumDistance: 8).onChanged { drag in
            // Dragging down reads older messages. A new streaming token must
            // not pull the transcript back while the user is doing that.
            if drag.translation.height > 8 { followingLatest = false }
        })
        .onPreferenceChange(ContentBottomKey.self) { bottom in
            metrics.contentBottom = bottom
            updateScrollEdge(proxy)
        }
        .onPreferenceChange(ViewportBottomKey.self) { bottom in
            metrics.viewportBottom = bottom
            updateScrollEdge(proxy)
        }
    }

    private func retry(_ line: ChatLine) {
        guard !store.busy else { return }
        var text = line.text
        if line.role != "user", let index = store.lines.firstIndex(where: { $0.id == line.id }),
           let user = store.lines[..<index].last(where: { $0.role == "user" }) { text = user.text }
        guard !text.isEmpty else { return }
        store.draft = text
        store.send()
    }

    private var bottomAnchor: some View {
        Color.clear
            .frame(height: 1)
            .id(Self.bottomID)
            .background(GeometryReader { geo in
                Color.clear.preference(key: ContentBottomKey.self, value: geo.frame(in: .global).maxY)
            })
    }

    private var viewportProbe: some View {
        GeometryReader { geo in
            Color.clear.preference(key: ViewportBottomKey.self, value: geo.frame(in: .global).maxY)
        }
        .frame(height: 1)
        .allowsHitTesting(false)
    }

    @ViewBuilder
    private func jumpButton(_ proxy: ScrollViewProxy) -> some View {
        if scrolledUp {
            Button {
                metrics.contentBottom = metrics.viewportBottom
                scrolledUp = false
                followingLatest = true
                jump(proxy, animated: true)
            } label: {
                Image(systemName: "arrow.down")
                    .font(.jb(15, .medium))
                    .foregroundStyle(JB.ink)
                    .frame(width: 40, height: 40)
                    .jbFloating(radius: 20)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Jump to latest message")
            .padding(.bottom, 18)
            .transition(.scale(scale: 0.8).combined(with: .opacity))
        }
    }

    private func jump(_ proxy: ScrollViewProxy, animated: Bool) {
        let sessionID = store.selectedSessionID
        let scrollToBottom = { proxy.scrollTo(Self.bottomID, anchor: .bottom) }
        DispatchQueue.main.async {
            guard followingLatest, store.selectedSessionID == sessionID else { return }
            if animated { withAnimation(.easeOut(duration: 0.25)) { scrollToBottom() } }
            else { scrollToBottom() }
        }
    }

    private func jumpAfterLayout(_ proxy: ScrollViewProxy) {
        let sessionID = store.selectedSessionID
        layoutTask?.cancel()
        layoutTask = Task { @MainActor in
            // Lazy rows (markdown) keep growing for a while; re-pin a few times.
            for ms in [80, 180, 350] {
                try? await Task.sleep(for: .milliseconds(ms))
                guard !Task.isCancelled, followingLatest, store.selectedSessionID == sessionID else { return }
                jump(proxy, animated: false)
            }
        }
    }
}

struct ChatEmptyState: View {
    var isMainJoeBro = false
    var body: some View {
        VStack(spacing: 14) {
            if !isMainJoeBro {
                Image("JoeBroLogo").resizable().scaledToFit().frame(width: 64, height: 64)
                Text("What can I help with?").font(.jb(20, .semibold)).tracking(-0.3).foregroundStyle(JB.ink)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 320)
    }
}
