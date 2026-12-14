import SwiftUI

// MARK: - Disk cache (instant first frame)

/// Last good agent list and per-agent transcripts, on disk, so the first frame paints
/// without waiting for the network. The network replaces them a moment later.
enum AgentCache {
    private static let queue = DispatchQueue(label: "app.joebro.agent-cache", qos: .utility)
    private static var dir: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("JoeBro/agents", isDirectory: true)
    }
    private static func file(_ name: String) -> URL {
        let safe = name.map { $0.isLetter || $0.isNumber || $0 == "-" ? $0 : "_" }
        return dir.appendingPathComponent(String(safe.suffix(120)) + ".json")
    }
    static func read(_ name: String) -> Data? {
        DemoMode.active ? nil : try? Data(contentsOf: file(name))
    }
    static func write(_ name: String, _ data: Data) {
        guard !DemoMode.active else { return }
        let url = file(name)
        queue.async {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: url, options: [.atomic, .completeFileProtectionUnlessOpen])
        }
    }

    struct ListEnvelope: Decodable { let agents: [JBAgentRecord]? }
    struct DetailEnvelope: Decodable { let agent: JBAgentRecord }

    /// Transcripts opened this run, so going back into a chat is instant too.
    @MainActor private static var details: [String: JBAgentRecord] = [:]
    @MainActor private static var recentIDs: [String] = []
    @MainActor static func cacheDetail(_ id: String, _ value: JBAgentRecord) {
        recentIDs.removeAll { $0 == id }
        recentIDs.append(id)
        details[id] = value
        if recentIDs.count > 8 { details.removeValue(forKey: recentIDs.removeFirst()) }
    }

    @MainActor static func detail(_ id: String) -> JBAgentRecord? {
        if let hit = details[id] { return hit }
        guard let data = read("detail-" + id),
              let env = try? JSONDecoder().decode(DetailEnvelope.self, from: data) else { return nil }
        cacheDetail(id, env.agent)
        return env.agent
    }
}

extension JoeBroAPI {
    /// One coding agent with its transcript; the response is kept for an instant reopen.
    @MainActor func codingDetail(id: String, full: Bool = false) async throws -> JBAgentRecord {
        // Snappy: the last 200 messages unless the user asked for the whole thread ("N earlier").
        let data = try await fetchData("api/agents/\(segment(id))", query: full ? [] : [URLQueryItem(name: "tail", value: "200")])
        let record = try JSONDecoder().decode(AgentCache.DetailEnvelope.self, from: data).agent
        AgentCache.cacheDetail(id, record)
        if record.id != id { AgentCache.cacheDetail(record.id, record) }
        AgentCache.write("detail-" + record.id, data)
        return record
    }
}

// MARK: - Live events

/// One connection to the backend's event bus, shared by the list and the open chat.
/// `agents.changed` bumps a per-agent tick (the open chat reloads at once) and a list tick.
@MainActor @Observable
final class AgentEvents {
    static let shared = AgentEvents()
    private(set) var listTick = 0
    private(set) var ticks: [String: Int] = [:]
    /// Reply text as the harness streams it, until the finished message lands in the transcript.
    var streaming: [String: String] = [:]
    /// Half-typed message per thread, kept when you leave the thread and come back.
    var drafts: [String: String] = [:]
    var fullHistory: Set<String> = []
    /// Bumps after a reconnect: every list and open thread reloads whatever it missed while the link was down.
    private(set) var epoch = 0
    private var task: Task<Void, Never>?
    private var watchdog: Task<Void, Never>?
    private var api: JoeBroAPI?
    private var lastSeen = Date()

    func start(api: JoeBroAPI) {
        guard task == nil || self.api !== api else { return }
        task?.cancel()
        self.api = api
        lastSeen = Date()
        task = Task { [weak self] in
            var connections = 0
            while !Task.isCancelled {
                do {
                    var fresh = true
                    for try await event in api.eventStream() {
                        guard let self else { return }
                        self.lastSeen = Date()
                        if fresh {                       // a (re)connection: catch up on what we missed while down
                            fresh = false
                            connections += 1
                            if connections > 1 { self.catchUp() }
                        }
                        let type = event["type"] as? String ?? ""
                        let data = event["data"] as? [String: Any]
                        let id = (event["agent_id"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? data?["id"] as? String ?? ""
                        if type == "agent.delta", !id.isEmpty, let chunk = data?["text"] as? String {
                            self.streaming[id, default: ""] += chunk
                            continue
                        }
                        guard type == "agents.changed" else { continue }
                        if let ev = data?["event"] as? String, ["stop", "end", "prompt", "tool"].contains(ev) { self.streaming[id] = nil }   // a tool call ends the text segment (T3)
                        if !id.isEmpty { self.ticks[id, default: 0] += 1 }
                        self.listTick += 1
                    }
                } catch {}
                try? await Task.sleep(for: .seconds(2))
            }
        }
        // The server pings every 15 s. After sleep or a network change the socket can die without an error,
        // so 40 s of silence means reconnect (and catch up) instead of waiting on the slow fallback polls.
        watchdog?.cancel()
        watchdog = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(10))
                guard let self, self.task != nil else { return }
                if Date().timeIntervalSince(self.lastSeen) > 40 { self.restart() }
            }
        }
    }

    /// Back in the foreground (or a dead link): fresh connection, then reload what changed meanwhile.
    func restart() {
        guard let api else { return }
        task?.cancel(); task = nil
        self.api = nil
        start(api: api)
        catchUp()
    }

    /// Going to the background: drop the socket (iOS would kill it anyway); `restart` brings it back.
    func suspend() { task?.cancel(); task = nil; watchdog?.cancel(); watchdog = nil }

    private func catchUp() {
        streaming.removeAll()      // half-streamed text may have lost chunks: the transcript is the truth
        epoch += 1
    }

    func stop() { task?.cancel(); task = nil; watchdog?.cancel(); watchdog = nil; api = nil }
}

// MARK: - List store

@MainActor
@Observable final class AgentsStore {
    let api: JoeBroAPI
    /// Coding agents worth showing (the Mac sidebar's rule), pinned first.
    var runs: [JBAgentRecord] = []
    /// Every agent's subagents (parentID = the agent).
    var subagents: [JBAgentRecord] = []
    var search = ""
    var loaded = false
    var error: String?
    private var generation = 0
    private var poll: Task<Void, Never>?
    private var pending = false
    private var coalescer: Task<Void, Never>?

    init(api: JoeBroAPI) {
        self.api = api
        if let data = AgentCache.read("list") { apply(data, save: false) }
    }

    enum Scope: String, CaseIterable {
        case all = "All", working = "Working", waiting = "Needs you", unread = "Unread"
        var symbol: String {
            switch self {
            case .all: "square.grid.2x2"
            case .working: "waveform"
            case .waiting: "hand.raised.fill"
            case .unread: "circle.fill"
            }
        }
        func matches(_ run: JBAgentRecord) -> Bool {
            let needsInput = run.status == "waiting" || run.status == "needs_approval"
            switch self {
            case .all: return true
            case .working: return run.isLive && !needsInput
            case .waiting: return needsInput && run.hostUp != false
            case .unread: return run.unread == true
            }
        }
    }
    var scope = Scope.all
    var offline = false
    var visible: [JBAgentRecord] {
        let q = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return runs.filter { r in
            guard scope.matches(r) else { return false }
            if q.isEmpty { return true }
            return [r.taskTitle ?? "", r.title ?? "", r.project, r.cwd ?? "", r.harness, r.progress ?? ""].contains { $0.localizedCaseInsensitiveContains(q) }
        }
    }
    var pinned: [JBAgentRecord] { visible.filter { $0.pinned == true } }
    var others: [JBAgentRecord] { visible.filter { $0.pinned != true } }
    var projects: [(name: String, runs: [JBAgentRecord])] {
        var order: [String] = [], groups: [String: [JBAgentRecord]] = [:]
        for r in others {
            if groups[r.project] == nil { order.append(r.project) }
            groups[r.project, default: []].append(r)
        }
        // Pinned folders first (in the order you pinned them), the rest by recency.
        let pins = (UserDefaults.standard.string(forKey: "agentsPinnedProjects") ?? "")
            .split(separator: "\n").map(String.init).filter { groups[$0] != nil }
        return (pins + order.filter { !pins.contains($0) }).map { ($0, groups[$0] ?? []) }
    }
    var liveCount: Int { runs.filter(\.isLive).count }

    private static func shown(_ agents: [JBAgentRecord]) -> [JBAgentRecord] {
        agents.filter { a in
            a.kind == .coding && a.parentID == nil
                && (a.sidebarKept == true || a.pinned == true || a.open == true || a.isLive || a.status == "waiting")
        }.sorted { l, r in
            if (l.pinned == true) != (r.pinned == true) { return l.pinned == true }
            if l.pinned == true, (l.pinOrder ?? 0) != (r.pinOrder ?? 0) { return (l.pinOrder ?? 0) < (r.pinOrder ?? 0) }
            return (l.lastWork ?? "", l.createdAt ?? "", l.id) > (r.lastWork ?? "", r.createdAt ?? "", r.id)
        }
    }

    private func apply(_ data: Data, save: Bool) {
        guard let env = try? JSONDecoder().decode(AgentCache.ListEnvelope.self, from: data) else { return }
        let all = env.agents ?? []
        let shown = Self.shown(all)
        let subs = all.filter { $0.parentID != nil && ($0.kind == .subagent || $0.kind == .coding) }
        if shown != runs { runs = shown }
        if subs != subagents { subagents = subs }
        loaded = true
        if save { AgentCache.write("list", data) }
    }

    func refresh() async {
        generation += 1
        let mine = generation
        do {
            let data = try await api.fetchData("api/agents", query: [URLQueryItem(name: "include", value: "coding")])
            guard mine == generation else { return }
            if offline { offline = false }
            apply(data, save: true)
            error = nil
        } catch {
            guard mine == generation, !Task.isCancelled else { return }
            offline = true
            if !ChatStore.isTransient(error), !loaded { self.error = error.localizedDescription }
        }
    }

    /// A burst of events becomes one refresh (same as the Mac sidebar).
    func scheduleRefresh() {
        pending = true
        guard coalescer == nil else { return }
        coalescer = Task {
            while pending {
                pending = false
                await refresh()
                try? await Task.sleep(for: .milliseconds(150))
            }
            coalescer = nil
        }
    }

    /// Fallback poll for when the event stream is down; the stream does the real work.
    func startPolling() {
        poll?.cancel()
        poll = Task {
            while !Task.isCancelled {
                await refresh()
                try? await Task.sleep(for: .seconds(liveCount > 0 ? 5 : 20))
            }
        }
    }
    func stopPolling() { poll?.cancel(); poll = nil }

    func togglePin(_ r: JBAgentRecord) async {
        guard r.pinned == true || runs.filter({ $0.pinned == true }).count < 10 else { return }
        _ = try? await api.codingPin(id: r.id, pinned: r.pinned != true)
        await refresh()
    }

    /// X on the Mac: hide from the list. The session is kept and stays resumable.
    func hide(_ r: JBAgentRecord) async {
        runs.removeAll { $0.id == r.id }
        try? await api.codingDelete(id: r.id)
        await refresh()
    }

    func markRead(_ id: String) {
        if let i = runs.firstIndex(where: { $0.id == id }), runs[i].unread == true {
            runs[i].unread = false
        }
        Task { _ = try? await api.codingChange(id: id, action: "read") }
    }
}

// MARK: - Agents tab

struct AgentsTabView: View {
    let api: JoeBroAPI
    let chatStore: ChatStore
    let mainJoeBro: ChatStore
    @State private var store: AgentsStore
    @Binding private var path: [String]
    @Environment(\.scenePhase) private var scenePhase
    @State private var showNewAgent = DemoMode.option("-JoeBroNewAgent") != nil   // debug launch option (screenshots); nil in release
    @State private var events = AgentEvents.shared
    var onOpenSettings: () -> Void = {}
    var onOpenJoeBro: () -> Void = {}

    init(api: JoeBroAPI, chatStore: ChatStore, mainJoeBro: ChatStore, path: Binding<[String]>,
         onOpenSettings: @escaping () -> Void = {}, onOpenJoeBro: @escaping () -> Void = {}) {
        self.api = api
        self.chatStore = chatStore
        self.mainJoeBro = mainJoeBro
        _path = path
        self.onOpenSettings = onOpenSettings
        self.onOpenJoeBro = onOpenJoeBro
        _store = State(initialValue: AgentsStore(api: api))
    }

    var body: some View {
        NavigationStack(path: $path) {
            VStack(spacing: 0) {
                if !store.runs.isEmpty || store.scope != .all { scopeBar }
                if store.offline {
                    Button { Task { await store.refresh() } } label: {
                        Label("Offline · Retry", systemImage: "wifi.slash").font(.jb(13, .medium)).foregroundStyle(JB.warn)
                    }.padding(.vertical, 6)
                }
                list
            }
                .jbTopBar("Agents", search: Bindable(store).search, searchPrompt: "Search agents",
                          onAdd: { showNewAgent = true }, addLabel: "New coding agent", onSettings: onOpenSettings)
                .jbWallpaper()
                .sheet(isPresented: $showNewAgent) {
                    NewCodingAgentSheet(api: api) { id in
                        Task { await store.refresh() }
                        if let id { path = [id] }
                    }
                }
                .navigationDestination(for: String.self) { id in
                    AgentDetailView(api: api, agentID: id, chatStore: chatStore, store: store)
                }
                .task {
                    events.start(api: api)
                    store.startPolling()
                    #if DEBUG || PERSONAL
                    // `-JoeBroOpenAgent <id|first>` opens a coding agent's thread at launch (screenshots, checks).
                    if let id = DemoMode.option("-JoeBroOpenAgent"), path.isEmpty {
                        for _ in 0..<40 where store.runs.isEmpty { try? await Task.sleep(for: .milliseconds(150)) }
                        if let target = id == "first" ? store.runs.first?.id : id { path.append(target) }
                    }
                    #endif
                }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active && path.isEmpty { store.startPolling() }
                    else { store.stopPolling() }
                }
                .onChange(of: events.listTick) { _, _ in store.scheduleRefresh() }
                .onChange(of: events.epoch) { _, _ in store.scheduleRefresh() }
                .onDisappear { store.stopPolling() }
        }
    }

    private var filtering: Bool { store.scope != .all || !store.search.isEmpty }
    private var scopeBar: some View {
        HStack(spacing: 3) {
            ForEach(AgentsStore.Scope.allCases, id: \.self) { scope in
                let selected = store.scope == scope
                let count = store.runs.lazy.filter(scope.matches).count
                let tint = scope == .waiting && count > 0 ? JB.warn : JB.accent
                Button {
                    store.scope = scope
                } label: {
                    HStack(spacing: 4) {
                        Text(scope.rawValue).lineLimit(1).minimumScaleFactor(0.8)
                            .foregroundStyle(count > 0 && scope == .waiting ? tint : selected ? JB.ink : JB.ink3)
                        Text("\(count)").monospacedDigit()
                    }
                    .font(.jb(12, .medium))
                    .foregroundStyle(selected ? JB.ink : JB.ink3)
                    .frame(maxWidth: .infinity, minHeight: 40)
                    .background(selected ? JB.ink.opacity(0.085) : .clear, in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(scope.rawValue), \(count)")
                .accessibilityAddTraits(selected ? .isSelected : [])
                .help(scope.rawValue)
            }
        }
        .padding(.horizontal, 12).padding(.bottom, 5)
    }

    private var list: some View {
        List {
            if !store.loaded && store.runs.isEmpty {
                HStack { Spacer(); JBSpinner(size: 14); Spacer() }
                    .frame(minHeight: 160).listRowBackground(Color.clear).listRowSeparator(.hidden)
            } else if store.visible.isEmpty {
                emptyState.listRowBackground(Color.clear).listRowSeparator(.hidden)
            } else {
                if !store.pinned.isEmpty {
                    Section { ForEach(store.pinned) { row($0) } } header: { sectionHeader("Pinned") }
                }
                // Grouped by project (most recently active first), like the Mac sidebar.
                ForEach(store.projects, id: \.name) { group in
                    Section {
                        if filtering || !collapsed.contains(group.name) { ForEach(group.runs) { row($0) } }
                    } header: { projectHeader(group.name, count: group.runs.count) }
                }
            }
        }
        .listStyle(.insetGrouped)
        .listSectionSpacing(.compact)
        .contentMargins(.top, 6, for: .scrollContent)
        .contentMargins(.bottom, 32, for: .scrollContent)
        .scrollDismissesKeyboard(.immediately)
        .clipped()
        .environment(\.defaultMinListRowHeight, 0)
        .scrollContentBackground(.hidden)
        .refreshable { await store.refresh() }
        .alert("Agents", isPresented: alertBinding(Bindable(store).error)) {
            Button("OK") { store.error = nil }
        } message: { Text(store.error ?? "") }
    }

    @AppStorage("agentsCollapsedProjects") private var collapsedRaw = ""
    @AppStorage("agentsPinnedProjects") private var pinnedRaw = ""
    private var pinned: [String] { pinnedRaw.split(separator: "\n").map(String.init) }
    private func togglePin(_ name: String) {
        var p = pinned
        if let i = p.firstIndex(of: name) { p.remove(at: i) } else { p.append(name) }
        withAnimation(JB.snap) { pinnedRaw = p.joined(separator: "\n") }
    }
    private var collapsed: Set<String> { Set(collapsedRaw.split(separator: "\n").map(String.init)) }
    /// Tap a project to fold its agents away (remembered); folded, it shows how many.
    private func projectHeader(_ name: String, count: Int) -> some View {
        let folded = !filtering && collapsed.contains(name)
        return Button {
            guard !filtering else { return }
            var c = collapsed
            if folded { c.remove(name) } else { c.insert(name) }
            withAnimation(JB.snap) { collapsedRaw = c.sorted().joined(separator: "\n") }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold))
                    .rotationEffect(.degrees(folded ? 0 : 90)).opacity(filtering ? 0 : 1)
                Text(name).font(.jb(12.5, .medium))
                if pinned.contains(name) { Image(systemName: "pin.fill").font(.system(size: 9)) }
                Spacer()
                if folded { Text("\(count)").font(.jbMono(11)) }
            }
            .foregroundStyle(JB.ink3)
            .frame(minHeight: 34)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button(pinned.contains(name) ? "Unpin folder" : "Pin folder to top",
                   systemImage: pinned.contains(name) ? "pin.slash" : "pin") { togglePin(name) }
        }
        .textCase(nil)
        .padding(.leading, -4)
    }

    private func sectionHeader(_ text: String) -> some View {
        Text(text).jbEyebrow().padding(.leading, -4)
    }

    private func row(_ r: JBAgentRecord) -> some View {
        let unavailable = store.offline || r.hostUp == false
        let waiting = !unavailable && r.status == "waiting"
        return VStack(alignment: .leading, spacing: 10) {
            Button { store.markRead(r.id); path.append(r.id) } label: {
                HStack(spacing: 12) {
                    ProviderLogoView(model: r.harness.isEmpty ? "claude" : r.harness, size: 18)
                        .frame(width: 34, height: 34)
                        .background(JB.raised, in: RoundedRectangle(cornerRadius: JB.rControl + 1, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(shortTitle(r))
                            .font(.jbProse(15, (r.unread == true || waiting) ? .semibold : .regular))
                            .foregroundStyle(JB.ink).lineLimit(1)
                        if let detail = r.detailLine {
                            Text(detail)
                                .font(.jb(12.5)).foregroundStyle(waiting ? JB.warn : r.isLimited ? JB.danger.opacity(0.85) : JB.ink3)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 6)
                    if unavailable {
                        Label("Offline", systemImage: "wifi.slash")
                            .font(.jb(11, .medium)).foregroundStyle(JB.ink2)
                    } else { indicator(r, waiting: waiting) }
                }
                .padding(.vertical, 4)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if waiting, r.prompt?.options.isEmpty != false {
                AgentApprovalButtons(api: api, agentID: r.id) { await store.refresh() }
                    .padding(.leading, 46)
            }
        }
        .saturation(unavailable ? 0 : 1)
        .opacity(unavailable ? 0.55 : 1)
        .listRowBackground(JB.panelFill)
        .listRowInsets(EdgeInsets(top: 8, leading: 14, bottom: 8, trailing: 14))
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            Button { Task { await store.hide(r) } } label: { Label("Hide", systemImage: "xmark") }
                .tint(JB.ink3)
        }
        .swipeActions(edge: .leading) {
            Button { Task { await store.togglePin(r) } } label: {
                Label(r.pinned == true ? "Unpin" : "Pin", systemImage: r.pinned == true ? "pin.slash" : "pin")
            }
            .tint(JB.accent)
        }
        .contextMenu {
            Button(r.pinned == true ? "Unpin" : "Pin to top", systemImage: r.pinned == true ? "pin.slash" : "pin") {
                Task { await store.togglePin(r) }
            }
            Button("Hide from list", systemImage: "xmark") { Task { await store.hide(r) } }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(shortTitle(r)), \(r.harness), \(unavailable ? "Offline" : r.activity)")
    }

    @ViewBuilder private func indicator(_ r: JBAgentRecord, waiting: Bool) -> some View {
        HStack(spacing: 5) {
            if r.pinned == true {
                Image(systemName: "pin.fill").font(.system(size: 9)).foregroundStyle(JB.ink3.opacity(0.7))
            }
            if waiting {
                Text("Needs you").font(.jb(11.5, .medium)).foregroundStyle(JB.warn)
            } else if r.isLive {
                AgentThinkingLine(width: 22, height: 10)
            } else if r.isLimited && (r.unread == true || r.detailLine != nil) {
                Image(systemName: "exclamationmark.circle.fill")          // stopped by a limit or error
                    .font(.system(size: 14)).foregroundStyle(JB.danger.opacity(r.unread == true ? 1 : 0.5))
                    .accessibilityLabel("Stopped")
            } else if r.unread == true {
                Image(systemName: "checkmark.circle.fill")                // finished, not read yet
                    .font(.system(size: 14)).foregroundStyle(JB.done)
                    .accessibilityLabel("New reply")
            } else {
                Text(r.lastWorkAgo).font(.jbMono(11)).foregroundStyle(JB.ink3)   // quiet: when it last worked
            }
        }
    }

    private func shortTitle(_ r: JBAgentRecord) -> String {
        if let tt = r.taskTitle, !tt.isEmpty { return tt }
        let t = (r.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if let sep = t.range(of: " · ", options: .backwards) {
            let folder = String(t[sep.upperBound...]).trimmingCharacters(in: .whitespaces)
            if !folder.isEmpty { return folder }
        }
        return t.isEmpty ? "Agent" : t
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            JBEmptyState(art: filtering ? .search : .sleep,
                         text: filtering ? "No matches" : "No agents yet")
            if filtering {
                Button("Clear filters") { store.search = ""; store.scope = .all }.buttonStyle(.jbSecondary)
            } else {
                Button("Start a coding agent") { showNewAgent = true }.buttonStyle(.jbSecondary)
            }
        }
        .frame(maxWidth: .infinity).padding(.vertical, 40)
    }
}

// MARK: - One agent

/// A coding agent opens as its chat. Other agent kinds (old research runs, chat agents)
/// show their result as a report.
struct AgentDetailView: View {
    let api: JoeBroAPI
    let agentID: String
    let chatStore: ChatStore
    var store: AgentsStore? = nil
    private let seed: JBAgentRecord?
    @State private var full: JBAgentRecord?
    @State private var resolvedID: String?
    @State private var loading = true
    @State private var loadingNow = false
    @State private var reloadPending = false
    @State private var error: String?
    @State private var stopping = false
    @State private var showHandoff = false
    @State private var showNew = false
    @State private var handedTo: String?
    @State private var events = AgentEvents.shared

    init(api: JoeBroAPI, agentID: String, chatStore: ChatStore, store: AgentsStore? = nil) {
        self.api = api
        self.agentID = agentID
        self.chatStore = chatStore
        self.store = store
        seed = nil
        // Instant: the last transcript we saw, else the list's copy; the network refreshes it.
        _full = State(initialValue: AgentCache.detail(agentID) ?? store?.runs.first { $0.id == agentID })
    }

    /// Older entry point (push inbox, chats): a record in hand.
    init(api: JoeBroAPI, agent: JBAgentRecord, chatStore: ChatStore) {
        self.api = api
        agentID = agent.id
        self.chatStore = chatStore
        seed = agent
        _full = State(initialValue: AgentCache.detail(agent.id) ?? agent)
    }

    @Environment(\.scenePhase) private var scenePhase
    private var activeID: String { resolvedID ?? full?.id ?? agentID }
    private var current: JBAgentRecord? { full ?? seed }

    var body: some View {
        Group {
            if let current, current.kind == .coding {
                chat(current)
            } else if let current {
                AgentReportView(api: api, agent: current, chatStore: chatStore)
            } else if loading {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(spacing: 10) {
                    Text("Session unavailable").font(.jb(15, .semibold)).foregroundStyle(JB.ink)
                    Button("Retry") { Task { await load() } }.buttonStyle(.jbSecondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .jbWallpaper()
        .task(id: "\(agentID)|\(scenePhase)") {
            guard scenePhase == .active else { return }
            if current?.kind == .coding || seed == nil { _ = try? await api.codingChange(id: agentID, action: "read") }
            while !Task.isCancelled {
                await load()
                let live = current?.isLive == true
                try? await Task.sleep(for: .seconds(live ? 4 : 15))   // the event stream does the fast path
            }
        }
        .onChange(of: events.ticks[activeID]) { _, _ in Task { await load() } }
        .onChange(of: events.epoch) { _, _ in Task { await load() } }
        .alert("Agent", isPresented: alertBinding($error)) {
            Button("OK") { error = nil }
        } message: { Text(error ?? "") }
        .navigationDestination(item: $handedTo) { id in
            AgentDetailView(api: api, agentID: id, chatStore: chatStore, store: store)
        }
    }

    private func chat(_ r: JBAgentRecord) -> some View {
        AgentChatThread(api: api, agent: r, subagents: store?.subagents.filter { $0.parentID == r.id } ?? [],
                        onHandover: { showHandoff = true }, onNewAgent: { showNew = true }) { await load() }
            .toolbar {
                ToolbarItem(placement: .principal) { titleView(r) }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if let modes = r.permissionModes, !modes.isEmpty || !(r.permission ?? "").isEmpty {
                        AgentPermissionMenu(api: api, agent: r) { await load() }
                    }
                    if r.isLive {
                        Button { Task { await stop(r) } } label: {
                            if stopping { ProgressView().controlSize(.small) } else { Image(systemName: "stop.circle") }
                        }
                        .disabled(stopping)
                        .accessibilityLabel("Stop the current turn")
                    }
                    moreMenu(r)
                }
            }
            .sheet(isPresented: $showNew) {
                NewCodingAgentSheet(api: api) { id in
                    Task { await store?.refresh() }
                    if let id { handedTo = id }
                }
            }
            .sheet(isPresented: $showHandoff) {
                NewCodingAgentSheet(api: api, handoverFrom: r) { id in
                    Task { await store?.refresh() }
                    if let id { handedTo = id }
                }
            }
    }

    private func titleView(_ r: JBAgentRecord) -> some View {
        VStack(spacing: 1) {
            HStack(spacing: 6) {
                ProviderLogoView(model: r.harness.isEmpty ? "claude" : r.harness, size: 13)
                Text(shortTitle(r)).font(.jb(15, .semibold)).foregroundStyle(JB.ink).lineLimit(1)
            }
            statusLine(r)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func statusLine(_ r: JBAgentRecord) -> some View {
        HStack(spacing: 4) {
            if r.hostUp == false {
                Label("Offline", systemImage: "wifi.slash").foregroundStyle(JB.ink3)
            } else if r.status == "waiting" {
                JBStatusDot(color: JB.warn, live: true, size: 5)
                Text("Needs you").foregroundStyle(JB.warn)
            } else if r.isLive {
                Text("Working").foregroundStyle(JB.live)
            } else if r.isLimited {
                Image(systemName: "exclamationmark.circle.fill").foregroundStyle(JB.danger)
                Text(r.activity == "Usage limit reached" ? "Usage limit reached" : "Stopped").foregroundStyle(JB.danger)
            } else {
                Text(r.status == "ended" ? "Ended" : "Done").foregroundStyle(JB.ink3)
            }
            if let host = r.host, !host.isEmpty {
                Text("· " + host.uppercased()).font(.jbMono(10, .medium)).foregroundStyle(JB.ink3)
            }
        }
        .font(.jb(11, .medium))
    }

    private func moreMenu(_ r: JBAgentRecord) -> some View {
        Menu {
            Button("Hand over…", systemImage: "arrow.triangle.swap") { showHandoff = true }
            Button(r.pinned == true ? "Unpin" : "Pin to top", systemImage: r.pinned == true ? "pin.slash" : "pin") {
                Task {
                    _ = try? await api.codingPin(id: r.id, pinned: r.pinned != true)
                    await load(); await store?.refresh()
                }
            }
            if r.status != "ended" {
                Button("End session", systemImage: "xmark.circle", role: .destructive) {
                    Task {
                        do { _ = try await api.codingEnd(id: activeID); await load() }
                        catch { self.error = error.localizedDescription }
                    }
                }
            }
        } label: { Image(systemName: "ellipsis.circle") }
        .accessibilityLabel("More")
    }

    private func shortTitle(_ r: JBAgentRecord) -> String {
        if let tt = r.taskTitle, !tt.isEmpty { return tt }
        let t = (r.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if let sep = t.range(of: " · ", options: .backwards) {
            let folder = String(t[sep.upperBound...]).trimmingCharacters(in: .whitespaces)
            if !folder.isEmpty { return folder }
        }
        return t.isEmpty ? "Agent" : t
    }

    /// Interrupt the current turn (the session stays; send again to carry on).
    private func stop(_ r: JBAgentRecord) async {
        stopping = true
        defer { stopping = false }
        do {
            try await api.cancelAgent(id: r.id)
            await load()
        } catch { self.error = error.localizedDescription }
    }

    /// One load at a time; a request during a load runs once more right after (no stale overwrite).
    private func load() async {
        if current != nil, current?.kind != .coding, seed != nil {
            if let d = try? await api.agentDetail(id: activeID) { full = d }
            loading = false
            return
        }
        if loadingNow { reloadPending = true; return }
        loadingNow = true
        defer { loadingNow = false }
        repeat {
            reloadPending = false
            let target = activeID
            if let d = try? await api.codingDetail(id: target, full: events.fullHistory.contains(target)), target == activeID {
                if full != d { full = d }
                if d.id != target { resolvedID = d.id }
            }
            loading = false
        } while reloadPending && !Task.isCancelled
    }
}

/// The harness's own permission modes in the chat's top bar, switchable live for agents JoeBro runs.
/// A terminal session shows its live mode; only its terminal can switch it.
struct AgentPermissionMenu: View {
    let api: JoeBroAPI
    let agent: JBAgentRecord
    var onChanged: () async -> Void
    @State private var picked: String?

    private var modes: [JBPermissionMode] { agent.permissionModes ?? [] }
    private var currentID: String { picked ?? agent.permission ?? "" }
    private var full: Bool { ["bypassPermissions", "full-access", "allow", "yolo"].contains(currentID) }

    var body: some View {
        Menu {
            ForEach(modes) { m in
                Button {
                    guard agent.structured == true else { return }
                    picked = m.id
                    Task {
                        _ = try? await api.codingChange(id: agent.id, action: "permission", body: ["mode": m.id])
                        await onChanged()
                        picked = nil
                    }
                } label: {
                    if currentID == m.id { Label(m.label, systemImage: "checkmark") } else { Text(m.label) }
                }
                .disabled(agent.structured != true && currentID != m.id)
            }
            if agent.structured != true {
                Divider()
                Text(agent.harness == "claude" ? "Switch with Shift+Tab in its terminal" : "Switch it in its terminal")
            }
        } label: {
            Image(systemName: full ? "lock.open" : "lock.shield")
                .foregroundStyle(full ? JB.warn : JB.ink)
        }
        .accessibilityLabel("Permission mode, \(modes.first { $0.id == currentID }?.label ?? currentID)")
        .sensoryFeedback(.selection, trigger: picked)
    }
}

/// A non-coding agent's result (research reports, old chat agents).
private struct AgentReportView: View {
    let api: JoeBroAPI
    let agent: JBAgentRecord
    let chatStore: ChatStore

    private var report: String? {
        guard let result = agent.result, !result.isEmpty else { return nil }
        guard agent.kind == .research, agent.sources?.isEmpty == false,
              let range = result.range(of: "\n## Sources\n") else { return result }
        return String(result[..<range.lowerBound])
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(agent.displayTitle).font(.jb(17, .semibold)).foregroundStyle(JB.ink)
                if let error = agent.error, !error.isEmpty {
                    Text(error).font(.jb(12)).foregroundStyle(JB.danger)
                        .frame(maxWidth: .infinity, alignment: .leading).jbCard()
                }
                if let report {
                    MarkdownText(text: report).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading).jbCard(padding: 16)
                } else if agent.isLive {
                    HStack(spacing: 6) { JBSpinner(); JBStreamCursor() }
                } else {
                    Text("No result").font(.jb(11)).foregroundStyle(JB.ink3)
                }
                if let sources = agent.sources, !sources.isEmpty { ResearchSourcesView(sources: sources) }
            }
            .padding(16)
        }
        .scrollIndicators(.hidden)
    }
}
