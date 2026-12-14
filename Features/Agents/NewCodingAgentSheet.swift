import SwiftUI

/// Start or resume a coding agent from the phone (T3 Code-inspired):
/// New vs Resume, Mac vs Pi (Personal), interactive folder browser + recent folders,
/// harness + model + permissions + optional git worktree, launching directly into a managed PTY.
struct NewCodingAgentSheet: View {
    let api: JoeBroAPI
    var initialRepo: String = ""
    var initialPrompt: String = ""
    /// T3 context handoff: same workspace and host as this agent, another harness, a new agent.
    var handoverFrom: JBAgentRecord? = nil
    /// The new agent's id, so the caller can open it straight away.
    var onStarted: (String?) -> Void
    @Environment(\.dismiss) private var dismiss

    private enum Mode: String, CaseIterable { case fresh = "New", resume = "Resume" }

    private struct CapabilitiesReply: Decodable {
        let ok: Bool?
        let local_host: String?
        let harnesses: [HarnessInfo]?
        let models: [String: [JBCodingModel]]?
        let hosts: [NSHost]?
        let folders: [CapFolder]?
        let permission_modes: [String: [JBPermissionMode]]?
        let claude_profile_hosts: [String]?
    }
    private struct HarnessInfo: Decodable, Identifiable, Hashable {
        let id: String
        let name: String
        let installed: Bool
    }
    private struct CapFolder: Decodable, Identifiable, Hashable {
        var id: String { (host ?? "") + "|" + path }
        let path: String
        let host: String?
        let branch: String?
    }
    private struct SessionsEnv: Decodable { let sessions: [Session] }
    private struct Session: Decodable, Identifiable, Hashable {
        let id: String
        let repo: String?, host: String?, agent: String?, summary: String?, branch: String?, at: String?, resume_id: String?
        let claude_profile: String?
    }
    private struct BrowseReply: Decodable {
        let path: String?
        let entries: [JBWorkdirEntry]?
    }
    private struct StartReply: Decodable {
        let ok: Bool?
        let detail: String?
        let agent_id: String?
    }

    #if PERSONAL
    @AppStorage("joebroClaudeProfile") private var claudeProfile = "joe"
    @State private var claudeProfileHosts: Set<String> = []
    #endif
    @State private var mode: Mode = .fresh
    @State private var localHost = ""
    @State private var hosts: [NSHost] = []
    @State private var harnesses: [HarnessInfo] = [
        .init(id: "claude", name: "Claude Code", installed: true),
        .init(id: "codex", name: "Codex", installed: true),
        .init(id: "opencode", name: "OpenCode", installed: true),
        .init(id: "agy", name: "Antigravity", installed: true),
    ]
    @State private var serverModels: [String: [JBCodingModel]] = [:]
    @State private var capFolders: [CapFolder] = []
    @State private var sessions: [Session] = []

    @State private var host = ""
    @State private var repo = ""
    @State private var customRepo = ""
    @State private var showBrowser = false
    @State private var browsePath = ""
    @State private var browseEntries: [JBWorkdirEntry] = []
    @State private var browseLoading = false
    @State private var browseError: String?

    @State private var agent = "claude"
    @State private var model = ""
    @State private var permission = ""
    @State private var serverPermissions: [String: [JBPermissionMode]] = [:]
    @State private var worktree = false
    @State private var prompt = ""
    @State private var resumeQuery = ""

    @State private var busy = false
    @State private var loading = true
    @State private var error: String?

    private static let piNextcloudRoot = "/mnt/nextcloud/data/joe/files"

    private var effectiveHosts: [NSHost] {
        var list = hosts
        #if PERSONAL
        if !list.contains(where: { $0.id.lowercased().contains("mac") || $0.label.lowercased().contains("mac") }) {
            list.insert(NSHost(id: "macbook", name: "Mac", local: true, up: true), at: 0)
        }
        if !list.contains(where: { $0.id.lowercased() == "pi" || $0.id.lowercased() == "server" || $0.label.lowercased().contains("pi") }) {
            list.append(NSHost(id: "pi", name: "Pi", local: false, up: true))
        }
        #endif
        return list
    }

    private var isPiHost: Bool {
        let h = host.lowercased()
        return h == "pi" || h == "raspi" || h == "server"
    }

    private var isMacHost: Bool {
        let h = host.lowercased()
        return h.isEmpty || h == localHost.lowercased() || h.contains("mac") || h == "local"
    }

    private var folders: [CapFolder] {
        var seen = Set<String>()
        var out: [CapFolder] = []
        for f in capFolders {
            if !host.isEmpty && !(f.host ?? "").isEmpty && (f.host ?? "").lowercased() != host.lowercased() { continue }
            if seen.insert(f.path).inserted { out.append(f) }
        }
        for s in sessions {
            if !host.isEmpty && !(s.host ?? "").isEmpty && (s.host ?? "").lowercased() != host.lowercased() { continue }
            guard let r = s.repo, !r.isEmpty, !r.hasPrefix("/tmp/"), !r.contains("/scratchpad") else { continue }
            if seen.insert(r).inserted { out.append(.init(path: r, host: s.host, branch: s.branch)) }
        }
        return out
    }

    private var folder: String {
        repo == "__other" ? customRepo.trimmingCharacters(in: .whitespacesAndNewlines) : repo
    }

    private var modelOptions: [JBCodingModel] {
        CodingAgentModelPresets.options(for: agent, current: model, server: serverModels[agent])
    }

    private var resumable: [Session] {
        let q = resumeQuery.trimmingCharacters(in: .whitespaces).lowercased()
        return sessions.filter { s in
            guard !(s.resume_id ?? "").isEmpty else { return false }
            if !host.isEmpty && !(s.host ?? "").isEmpty && (s.host ?? "").lowercased() != host.lowercased() { return false }
            if !q.isEmpty {
                return (s.repo ?? "").lowercased().contains(q)
                    || (s.summary ?? "").lowercased().contains(q)
                    || (s.agent ?? "").lowercased().contains(q)
            }
            return true
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                if let src = handoverFrom {
                    Section("Hand over from") {
                        HStack(spacing: 8) {
                            ProviderLogoView(model: src.harness, size: 14)
                            Text(src.displayTitle).font(.jb(14, .semibold)).lineLimit(1)
                        }
                        if let stopped = (src.messages ?? []).last(where: { $0.role == "notice" })?.content {
                            Text(stopped).font(.jb(12)).foregroundStyle(JB.warn)
                        }
                        Text("Its conversation goes across as context. The new agent opens in the same workspace.")
                            .font(.jb(12)).foregroundStyle(JB.ink2)
                    }
                } else {
                Section {
                    Picker("Mode", selection: $mode) {
                        ForEach(Mode.allCases, id: \.self) { m in Text(m.rawValue).tag(m) }
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                }

                if effectiveHosts.count > 1 {
                    Section("Where") {
                        Picker("Device", selection: $host) {
                            ForEach(effectiveHosts) { h in
                                Text(h.up == false ? h.label + " (offline)" : h.label).tag(h.id)
                            }
                        }
                        .pickerStyle(.segmented)
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets(top: 2, leading: 0, bottom: 2, trailing: 0))
                    }
                }

                }
                if mode == .fresh || handoverFrom != nil {
                    freshSections
                } else {
                    resumeSections
                }

                if let error {
                    Section {
                        Text(error).font(.jb(13)).foregroundStyle(JB.danger)
                    }
                }
            }
            .navigationTitle(handoverFrom == nil ? "Coding Agent" : "Hand over")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                if busy { ToolbarItem(placement: .confirmationAction) { JBSpinner() } }
            }
            .task { await load() }
            .onChange(of: host) { _, _ in
                showBrowser = false
                browseEntries = []
                repo = folders.first?.path ?? (isPiHost ? Self.piNextcloudRoot : "__other")
            }
            .onChange(of: agent) { _, _ in model = "" }
        }
    }

    // MARK: - New Session Sections

    @ViewBuilder
    private var freshSections: some View {
        Section("Agent & Model") {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(harnesses) { h in
                        let sel = agent == h.id
                        Button { agent = h.id } label: {
                            HStack(spacing: 6) {
                                ProviderLogoView(model: h.id, size: 13)
                                Text(h.name).font(.jb(13, sel ? .semibold : .medium))
                                if isMacHost {
                                    Circle()
                                        .fill(h.installed ? JB.live : JB.ink3.opacity(0.4))
                                        .frame(width: 6, height: 6)
                                }
                            }
                            .padding(.horizontal, 12).padding(.vertical, 8)
                            .foregroundStyle(sel ? JB.accent : JB.ink2)
                            .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(sel ? JB.accent.opacity(0.14) : JB.hover))
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(sel ? JB.accent.opacity(0.5) : Color.clear, lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 2)
            }
            .listRowInsets(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12))

            #if PERSONAL
            if agent == "claude" && claudeProfileHosts.contains(host.lowercased()) { claudeProfilePicker }
            #endif
            Picker("Model", selection: $model) {
                Text("Default").tag("")
                ForEach(modelOptions) { m in Text(m.label).tag(m.id) }
            }
            if let modes = serverPermissions[agent], !modes.isEmpty {
                Picker("Permissions", selection: $permission) {
                    Text("Default").tag("")
                    ForEach(modes) { mode in Text(mode.label).tag(mode.id) }
                }
                .onChange(of: agent) { _, _ in permission = "" }
            }
        }

        if handoverFrom == nil {
        Section {
            if showBrowser {
                folderBrowserRows
            } else {
                ForEach(folders.prefix(6)) { f in
                    folderRow(f.path, branch: f.branch ?? "")
                }
                folderRow("__other", branch: "")
                if repo == "__other" {
                    TextField(isPiHost ? "/mnt/nextcloud/data/joe/files/..." : "/path/to/project", text: $customRepo)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
            }
        } header: {
            HStack {
                Text("Folder")
                Spacer()
                Button(showBrowser ? "Recent" : (isPiHost ? "Browse Pi" : "Browse")) {
                    showBrowser.toggle()
                    if showBrowser {
                        let start = !folder.isEmpty ? folder : (isPiHost ? Self.piNextcloudRoot : "")
                        Task { await loadBrowser(start) }
                    }
                }
                .font(.jb(12, .semibold))
                .textCase(nil)
            }
        }
        }

        if !folder.isEmpty || handoverFrom != nil {
            Section("Prompt") {
                TextField(handoverFrom == nil ? "What should it work on? (optional)" : "Anything to add? (optional)",
                          text: $prompt, axis: .vertical)
                    .lineLimit(2...5)
                Button { Task { if handoverFrom != nil { await handover() } else { await start(resume: nil) } } } label: {
                    HStack {
                        Spacer()
                        Label(handoverFrom == nil ? "Start coding agent" : "Hand over",
                              systemImage: handoverFrom == nil ? "play.fill" : "arrow.triangle.swap")
                            .font(.jb(16, .semibold))
                        Spacer()
                    }
                }
                .disabled(busy || (handoverFrom == nil && folder.isEmpty))
            }
        }
    }

    @ViewBuilder
    private var folderBrowserRows: some View {
        HStack(spacing: 8) {
            Button {
                let parent = (browsePath as NSString).deletingLastPathComponent
                Task { await loadBrowser(parent.isEmpty ? "/" : parent) }
            } label: {
                Image(systemName: "chevron.up")
            }
            .disabled(browsePath.isEmpty || browsePath == "/")
            Text(browsePath.isEmpty ? "~" : browsePath)
                .font(.jbMono(11.5)).foregroundStyle(JB.ink2).lineLimit(1).truncationMode(.head)
            Spacer()
            if browseLoading { JBSpinner() }
            Button("Use") {
                if !browsePath.isEmpty { repo = browsePath }
                showBrowser = false
            }
            .font(.jb(13, .semibold))
            .disabled(browsePath.isEmpty)
        }
        if let browseError {
            Text(browseError).font(.jb(12)).foregroundStyle(JB.danger)
        } else {
            ForEach(browseEntries.filter(\.isDir)) { e in
                let full = browsePath.isEmpty ? e.name : (browsePath as NSString).appendingPathComponent(e.name)
                HStack {
                    Button { Task { await loadBrowser(full) } } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "folder.fill").foregroundStyle(JB.accent)
                            Text(e.name).foregroundStyle(JB.ink)
                            Spacer()
                            Image(systemName: "chevron.right").font(.jb(11)).foregroundStyle(JB.ink3)
                        }
                    }
                    .buttonStyle(.plain)
                    Button("Select") {
                        repo = full
                        showBrowser = false
                    }
                    .font(.jb(12, .medium)).foregroundStyle(JB.accent)
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: - Resume Sections

    @ViewBuilder
    private var resumeSections: some View {
        Section {
            TextField("Filter sessions…", text: $resumeQuery)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
            TextField("Optional follow-up message…", text: $prompt, axis: .vertical).lineLimit(1...3)
        }
        #if PERSONAL
        if claudeProfileHosts.contains(host.lowercased()) {
            Section { claudeProfilePicker }
        }
        #endif
        Section("Recent sessions") {
            if resumable.isEmpty {
                Text(loading ? "Loading sessions…" : "No recent sessions to resume on this device.")
                    .font(.jb(14)).foregroundStyle(JB.ink3)
            } else {
                ForEach(resumable.prefix(20)) { s in
                    Button { Task { await start(resume: s) } } label: {
                        HStack(spacing: 10) {
                            ProviderLogoView(model: (s.agent ?? "").isEmpty ? "claude" : s.agent!, size: 15)
                            VStack(alignment: .leading, spacing: 3) {
                                Text((s.summary ?? "").isEmpty ? ((s.repo ?? "") as NSString).lastPathComponent : s.summary!)
                                    .font(.jb(15, .medium)).foregroundStyle(JB.ink).lineLimit(2)
                                Text([((s.repo ?? "") as NSString).lastPathComponent, s.branch ?? "", rel(s.at),
                                      Flavor.isPersonal ? s.claude_profile?.capitalized ?? "" : ""]
                                    .filter { !$0.isEmpty }.joined(separator: " · "))
                                    .font(.jb(12.5)).foregroundStyle(JB.ink3).lineLimit(1)
                            }
                            Spacer()
                            Image(systemName: "arrow.uturn.forward").font(.jb(12)).foregroundStyle(JB.accent)
                        }
                    }
                    .disabled(busy)
                }
            }
        }
    }

    private func folderRow(_ f: String, branch: String) -> some View {
        Button { repo = f } label: {
            HStack(spacing: 12) {
                Image(systemName: f == "__other" ? "plus" : (repo == f ? "folder.fill" : "folder"))
                    .foregroundStyle(repo == f ? JB.accent : JB.ink3).frame(width: 22)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(f == "__other" ? "Type a path…" : (f as NSString).lastPathComponent)
                            .font(.jb(15, .medium)).foregroundStyle(JB.ink)
                        if !branch.isEmpty {
                            Text(branch).font(.jbMono(10.5)).foregroundStyle(JB.ink3)
                        }
                    }
                    if f != "__other" {
                        Text(f).font(.jb(12)).foregroundStyle(JB.ink3).lineLimit(1).truncationMode(.head)
                    }
                }
                Spacer()
                if repo == f { Image(systemName: "checkmark").foregroundStyle(JB.accent) }
            }
        }
    }

    private func rel(_ iso: String?) -> String {
        guard let iso, let d = jbParseISO(iso) else { return "" }
        return d.formatted(.relative(presentation: .named))
    }

    private func loadBrowser(_ path: String) async {
        browseLoading = true; browseError = nil
        defer { browseLoading = false }
        var q = [URLQueryItem(name: "path", value: path)]
        #if PERSONAL
        if isMacHost { q.append(URLQueryItem(name: "device", value: "macbook")) }
        #endif
        do {
            let r = try await api.fetch(BrowseReply.self, "api/fs/browse", query: q)
            browsePath = r.path ?? path
            browseEntries = (r.entries ?? []).sorted { $0.name.lowercased() < $1.name.lowercased() }
        } catch {
            browseError = error.localizedDescription
        }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        if !initialRepo.isEmpty && repo.isEmpty { repo = initialRepo }
        if !initialPrompt.isEmpty && prompt.isEmpty { prompt = initialPrompt }
        if let src = handoverFrom { host = src.host ?? host; repo = src.cwd ?? repo }
        async let capsReq: CapabilitiesReply? = try? api.fetch(CapabilitiesReply.self, "api/coding-agents/capabilities")
        async let memReq: SessionsEnv? = try? api.fetch(SessionsEnv.self, "/api/shared-memory/sessions",
                                                        query: [URLQueryItem(name: "limit", value: "50")])
        let (caps, mem) = await (capsReq, memReq)
        if let caps {
            localHost = caps.local_host ?? ""
            #if PERSONAL
            claudeProfileHosts = Set(caps.claude_profile_hosts ?? [])
            #endif
            serverPermissions = caps.permission_modes ?? [:]
            if let hs = caps.harnesses, !hs.isEmpty {
                harnesses = hs
                if let first = hs.first(where: \.installed), hs.first(where: { $0.id == agent })?.installed == false {
                    agent = first.id
                }
            }
            if let mods = caps.models { serverModels = mods }
            if let hs = caps.hosts { hosts = hs }
            if let fs = caps.folders { capFolders = fs }
        }
        var list = mem?.sessions ?? []
        list.sort { ($0.at ?? "") > ($1.at ?? "") }
        sessions = list

        if host.isEmpty {
            let eff = effectiveHosts
            host = sessions.first(where: { s in eff.contains { $0.id.lowercased() == (s.host ?? "").lowercased() } })?.host
                ?? eff.first(where: { $0.label.lowercased().contains("mac") || $0.id.lowercased() == localHost.lowercased() })?.id
                ?? eff.first?.id ?? localHost
        }
        if repo.isEmpty {
            repo = folders.first?.path ?? (isPiHost ? Self.piNextcloudRoot : "__other")
        }
    }

    #if PERSONAL
    private var claudeProfilePicker: some View {
        Picker("Claude account", selection: $claudeProfile) {
            Text("Joe").tag("joe")
            Text("Bear").tag("bear")
        }
        .pickerStyle(.segmented)
    }
    #endif

    private func handover() async {
        guard let src = handoverFrom else { return }
        busy = true; error = nil
        defer { busy = false }
        var body: [String: Any] = ["from": src.id, "agent": agent]
        if !permission.isEmpty { body["permission"] = permission }
        if !model.isEmpty { body["model"] = model }
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { body["prompt"] = trimmed }
        #if PERSONAL
        if agent == "claude" && claudeProfileHosts.contains((src.host ?? "").lowercased()) { body["claude_profile"] = claudeProfile }
        #endif
        do {
            let r = try await api.send(StartReply.self, "/api/coding-agents/handover", json: body)
            if r.ok == false { error = r.detail ?? "Couldn't hand over"; return }
            onStarted(r.agent_id); dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func start(resume: Session?) async {
        busy = true; error = nil
        defer { busy = false }
        let useRepo = resume?.repo ?? folder
        let useHost = (resume?.host?.isEmpty == false ? resume!.host! : host)
        let useAgent = (resume?.agent?.isEmpty == false ? resume!.agent! : agent)
        var body: [String: Any] = [
            "repo": useRepo,
            "host": useHost,
            "agent": useAgent,
        ]
        #if PERSONAL
        if useAgent == "claude" && claudeProfileHosts.contains(useHost.lowercased()) {
            let saved = resume?.claude_profile ?? ""
            body["claude_profile"] = saved.isEmpty ? claudeProfile : saved
        }
        #endif
        if !permission.isEmpty && resume == nil { body["permission"] = permission }
        if !model.isEmpty && resume == nil { body["model"] = model }
        if worktree && resume == nil && isMacHost { body["worktree"] = true }
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { body["prompt"] = trimmed }
        body["resume"] = resume?.id ?? false
        do {
            let r = try await api.send(StartReply.self, "/api/coding-agents/start", json: body)
            if r.ok == false { error = r.detail ?? "Couldn't start"; return }
            onStarted(r.agent_id); dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
