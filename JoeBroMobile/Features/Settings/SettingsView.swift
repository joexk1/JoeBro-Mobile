import SwiftUI
import PhotosUI
import LocalAuthentication

struct MobileSettingsView: View {
    @State private var push = MobilePushNotifications.shared
    @State private var models: [JBModelChoice] = []
    @State private var defaultModelID = ""
    @State private var loadingModels = true
    @State private var modelsNote: String?
    @State private var liveModel = "lfm3-audio-2b"
    @State private var liveEndpointURL = ""
    @State private var liveAPIKey = ""
    @State private var liveSettingsNote: String?
    @State private var savingLiveSettings = false
    let theme: JoeBroTheme
    var onRepaired: () -> Void = {}
    var onForgotten: () -> Void = {}
    @State private var confirmForget = false
    @State private var repairing = false
    @Environment(\.dismiss) private var dismiss
    @State private var selectedPhoto: PhotosPickerItem?
    @State private var connectionStatus = "Not checked"
    private struct SubstrateStatus: Decodable {
        struct Connector: Decodable, Identifiable {
            let id: String
            let name: String
            let connected: Bool
            let detail: String
        }
        let connectors: [Connector]
        let counts: [String: Int]
    }
    @State private var connectedFeatures: [SubstrateStatus.Connector] = []
    @State private var substrateCounts: [String: Int] = [:]
    @AppStorage("faceIDGate") private var faceIDGate = false
    @AppStorage("hideNotificationPreviews") private var hideNotificationPreviews = true
    @AppStorage("backgroundAnimation") private var backgroundAnimation = BackgroundAnimation.off.rawValue

    var body: some View {
        NavigationStack {
            Form {
                connectionSection
                connectedFeaturesSection
                appearanceSection
                notificationsSection
                agentsSection
                personalSection
                privacySection
            }
            .scrollContentBackground(.hidden)
            .foregroundStyle(JB.ink)
            .tint(JB.accent)
            .toggleStyle(JBSwitchStyle())
            .background(WallpaperBackground(theme: theme))
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } } }
            #if DEBUG
            // `-JoeBroSettingsMemory` opens Shared Memory straight away (README screenshots).
            .navigationDestination(isPresented: $debugMemory) {
                if let url = ServerConfig.url { SharedMemoryView(ws: WorkspaceAPI(baseURL: url, token: ServerConfig.token)) }
            }
            .task { if DemoMode.option("-JoeBroSettingsMemory") != nil { try? await Task.sleep(for: .milliseconds(900)); debugMemory = true } }
            #endif
        }
    }
    #if DEBUG
    @State private var debugMemory = false
    #endif

    private func group<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        Section {
            content().jbRow()
        } header: {
            JBSectionHeader(title)
        }
    }

    // MARK: Connection

    private var connectionSection: some View {
        group("Connection") {
            LabeledContent("Name") { Text(DemoMode.active ? (DemoMode.hidesBanner ? "My Mac" : "Demo") : ServerConfig.name.isEmpty ? "Unnamed" : ServerConfig.name).font(.jb(13)) }
            LabeledContent("URL") { Text(DemoMode.active ? (DemoMode.hidesBanner ? "joebro.local" : "Sample data") : ServerConfig.urlString).font(.jb(13)).lineLimit(1) }
            LabeledContent("Status") {
                HStack(spacing: 6) {
                    JBStatusDot(color: statusColor, live: connectionStatus == "Connected", size: 6)
                    Text(connectionStatus).font(.jb(13))
                }
            }
            Button("Test connection") { Task { await testConnection() } }
            Button("Pair again") { repairing = true }
            Button(DemoMode.active ? "Leave the demo" : "Forget this backend", role: .destructive) { confirmForget = true }
        }
        .task { await testConnection(); await loadSubstrateStatus() }
        .fullScreenCover(isPresented: $repairing) {
            OnboardingView(theme: theme, allowCancel: true,
                           onPaired: { repairing = false; onRepaired() },
                           onCancel: { repairing = false })
        }
        .confirmationDialog("Forget this backend?", isPresented: $confirmForget, titleVisibility: .visible) {
            Button("Forget", role: .destructive) { Task { await forget() } }
        } message: {
            Text("This removes the saved URL and token and turns off push for this phone.")
        }
    }

    private var statusColor: Color {
        switch connectionStatus {
        case "Connected": JB.live
        case "Checking…", "Not checked": JB.ink3
        default: JB.danger
        }
    }

    private func forget() async {
        if push.enabled { await push.disable() }
        ServerConfig.forget()
        onForgotten()
    }

    private func testConnection() async {
        guard let api = ServerConfig.api() else { connectionStatus = "Not paired"; return }
        connectionStatus = "Checking…"
        do { connectionStatus = try await api.ping() ? "Connected" : "Unavailable" }
        catch { connectionStatus = "Unreachable" }
    }

    // MARK: Connected Backend Features & Substrate

    private var connectedFeaturesSection: some View {
        group("Connected Features") {
            if connectedFeatures.isEmpty {
                Text("Connect to backend to see active integrations.").font(.jb(12.5)).foregroundStyle(JB.ink3)
            } else {
                ForEach(connectedFeatures, id: \.id) { item in
                    HStack(spacing: 10) {
                        Circle()
                            .fill(item.connected ? JB.live : JB.ink3.opacity(0.35))
                            .frame(width: 8, height: 8)
                        Text(item.name).font(.jb(14))
                        Spacer()
                        Text(item.detail).font(.jb(12)).foregroundStyle(JB.ink3).lineLimit(1)
                    }
                }
            }
            if !substrateCounts.isEmpty {
                LabeledContent("MCPs") { Text("\(substrateCounts["mcps_enabled"] ?? 0) active").font(.jbMono(12)).foregroundStyle(JB.ink2) }
                LabeledContent("Plugins") { Text("\(substrateCounts["plugins_enabled"] ?? 0) active").font(.jbMono(12)).foregroundStyle(JB.ink2) }
                LabeledContent("Skills") { Text("\(substrateCounts["skills"] ?? 0)").font(.jbMono(12)).foregroundStyle(JB.ink2) }
                if let url = ServerConfig.url {
                    NavigationLink {
                        SharedMemoryView(ws: WorkspaceAPI(baseURL: url, token: ServerConfig.token))
                    } label: {
                        LabeledContent("Shared Memory") {
                            Text("\(substrateCounts["memories"] ?? 0) facts").font(.jbMono(12)).foregroundStyle(JB.ink2)
                        }
                    }
                }
            }
        }
    }

    private func loadSubstrateStatus() async {
        guard let api = ServerConfig.api(),
              let status = try? await api.fetch(SubstrateStatus.self, "api/substrate/status") else { return }
        connectedFeatures = status.connectors
        substrateCounts = status.counts

    }

    // MARK: Appearance

    private var appearance: JBAppearance { .shared }

    private var backdropChoice: JBBackdropKind {
        if theme.wallpaperName == "photo" { return .photo }
        return appearance.backdrop == .scene && backgroundAnimation != BackgroundAnimation.off.rawValue ? .scene : .palette
    }

    private var appearanceSection: some View {
        Group {
            group("Background") {
                paletteSwatches
                PhotosPicker(selection: $selectedPhoto, matching: .images) {
                    HStack {
                        Text(theme.wallpaperName == "photo" ? "Change photo" : "Use a photo")
                        Spacer()
                        if theme.wallpaperName == "photo" { Image(systemName: "checkmark").foregroundStyle(JB.accent) }
                    }
                }
                .onChange(of: selectedPhoto) { _, item in
                    Task {
                        if let data = try? await item?.loadTransferable(type: Data.self) {
                            theme.setWallpaper(data: data)
                            appearance.backdrop = .photo
                        }
                    }
                }
                if theme.wallpaperName == "photo" {
                    Button("Remove photo", role: .destructive) {
                        appearance.backdrop = .palette
                        theme.select(appearance.palette.rawValue)
                    }
                }
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Panel opacity")
                        Spacer()
                        Text("\(Int(appearance.solidity * 100))%").font(.jb(13)).foregroundStyle(JB.ink2)
                    }
                    Slider(value: Binding(get: { appearance.solidity }, set: { appearance.solidity = $0 }), in: 0.35...1)
                }
            }
            group("Banner") {
                Picker("Animation", selection: $backgroundAnimation) {
                    Text("Off").tag(BackgroundAnimation.off.rawValue)
                    ForEach(BackgroundAnimation.allCases.filter { $0 != .off }) { Text($0.label).tag($0.rawValue) }
                }
                .pickerStyle(.menu)
            }
            group("JoeBro") {
                ColorPicker("Colour", selection: Binding(get: { theme.joeBroTint },
                                                         set: { theme.setJoeBroColor($0) }),
                            supportsOpacity: false)
                if theme.joeBroCustom {
                    Button("Match the accent") { theme.resetJoeBroColor() }
                        .font(.jb(14)).foregroundStyle(JB.accent)
                }
            }
        }
        .sensoryFeedback(.selection, trigger: appearance.palette)
    }

    private func setBackdrop(_ kind: JBBackdropKind) {
        switch kind {
        case .palette:
            appearance.backdrop = .palette
            if theme.wallpaperName == "photo" { theme.select(appearance.palette.rawValue) }
        case .photo:
            appearance.backdrop = .photo
            if theme.wallpaper != nil { theme.select("photo") }
            else { theme.wallpaperName = "photo" }
        case .scene:
            appearance.backdrop = .scene
            if theme.wallpaperName == "photo" { theme.select(appearance.palette.rawValue) }
            if backgroundAnimation == BackgroundAnimation.off.rawValue {
                backgroundAnimation = BackgroundAnimation.allCases.first { $0 != .off }?.rawValue ?? "off"
            }
        }
    }

    private var paletteSwatches: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 12) {
                ForEach(JBPalette.allCases) { p in
                    let on = appearance.palette == p
                    Button {
                        appearance.palette = p
                        if p != .auto {
                            appearance.backdrop = .palette
                            if theme.wallpaperName == "photo" { theme.select(p.rawValue) }
                        }
                    } label: {
                        JBPaletteSwatch(palette: p, size: 30)
                        .overlay(Circle().strokeBorder(JB.lineStrong, lineWidth: 1))
                        .padding(3)
                        .overlay(Circle().strokeBorder(on ? JB.ink : .clear, lineWidth: 1.5))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(p.label)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .padding(.vertical, 2)
        }
    }

    // MARK: Notifications

    private var notificationsSection: some View {
        group("Notifications") {
            LabeledContent("Push") { Text(push.status).font(.jb(12)).foregroundStyle(JB.ink2).multilineTextAlignment(.trailing) }
            if push.enabled {
                Button("Refresh registration") { Task { await push.refresh() } }
                Button("Disable push", role: .destructive) { Task { await push.disable() } }
            } else {
                Button("Enable push") { Task { await push.enable() } }
            }
            Toggle("Hide previews", isOn: $hideNotificationPreviews)
                .onChange(of: hideNotificationPreviews) { _, _ in Task { await push.syncRegistration() } }
            Button("iPhone notification settings") {
                if let url = URL(string: UIApplication.openNotificationSettingsURLString) { UIApplication.shared.open(url) }
            }
        }
        .sensoryFeedback(.selection, trigger: hideNotificationPreviews)
    }

    // MARK: Personal agent

    private var agentsSection: some View {
        group("Personal agent") {
            modelRow
            Picker("Live model", selection: Binding(
                get: { liveModel },
                set: { value in liveModel = value; Task { await saveLiveSettings() } }
            )) {
                Text("LFM3 Audio 2B").tag("lfm3-audio-2b")
            }
            .pickerStyle(.menu)
            TextField("Live endpoint URL (optional)", text: $liveEndpointURL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
            SecureField("Live API key (optional)", text: $liveAPIKey)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            HStack {
                Button(savingLiveSettings ? "Saving…" : "Save live endpoint") {
                    Task { await saveLiveSettings() }
                }
                .disabled(savingLiveSettings)
                if let note = liveSettingsNote {
                    Spacer()
                    Text(note).font(.jb(11)).foregroundStyle(JB.ink3)
                }
            }
            ProactiveRows(api: client())
            NavigationLink {
                HarnessSignInView(api: client())
            } label: {
                HStack(spacing: 8) { Image(systemName: "person.badge.key"); Text("Coding agent sign-in") }
            }
            NavigationLink {
                JoeBroSoulView(api: client())
            } label: {
                HStack(spacing: 8) { JBIcon(.agent, size: 15); Text("Soul") }
            }
            if let note = modelsNote {
                Text(note).font(.jb(11)).foregroundStyle(JB.ink3)
            }
        }
        .task { await loadModels() }
    }

    @ViewBuilder private var modelRow: some View {
        if models.isEmpty {
            LabeledContent("Personal agent model") {
                if loadingModels { JBSpinner() } else { Text("Unavailable").foregroundStyle(JB.ink3) }
            }
        } else {
            HStack(spacing: 10) {
                if let current = models.first(where: { $0.id == defaultModelID }) {
                    ProviderLogoView(model: current.modelID, size: 18)
                        .foregroundStyle(JB.ink)
                }
                Picker("Personal agent model", selection: $defaultModelID) {
                    Text("Not set").tag("")
                    ForEach(models) { choice in
                        Text(choice.display).tag(choice.id)
                    }
                }
                .onChange(of: defaultModelID) { _, id in Task { await saveDefaultModel(id) } }
            }
        }
    }

    // MARK: Personal

    private var personalSection: some View {
        group("Personal") {
            LocationToggleRow()
            #if PERSONAL
            AppleRemindersRows()
            #endif
            HealthRows(api: client())
        }
    }

    // MARK: Privacy

    private var privacySection: some View {
        group("Privacy") {
            Toggle("Require Face ID", isOn: $faceIDGate)
        }
        .sensoryFeedback(.selection, trigger: faceIDGate)
    }

    private func client() -> JoeBroAPI? {
        ServerConfig.api()
    }

    private func loadModels() async {
        guard models.isEmpty, let api = client() else { loadingModels = false; return }
        loadingModels = true
        defer { loadingModels = false }
        models = (try? await api.models()) ?? []
        guard let prefs = try? await api.preferences() else { return }
        // The default is only meaningful when both halves are present.
        if let model = prefs["default_model"], let endpoint = prefs["default_endpoint_id"],
           !model.isEmpty, !endpoint.isEmpty {
            defaultModelID = model + "@" + endpoint
        }
        if let lm = prefs["live_model"], !lm.isEmpty { liveModel = lm }
        liveEndpointURL = prefs["live_endpoint_url"] ?? ""
        liveAPIKey = prefs["live_api_key"] ?? ""
    }

    private func saveLiveSettings() async {
        guard let api = client() else { return }
        savingLiveSettings = true
        defer { savingLiveSettings = false }
        do {
            try await api.setPreference("live_model", value: liveModel)
            try await api.setPreference("live_endpoint_url", value: liveEndpointURL.trimmingCharacters(in: .whitespacesAndNewlines))
            try await api.setPreference("live_api_key", value: liveAPIKey.trimmingCharacters(in: .whitespacesAndNewlines))
            liveSettingsNote = "Saved"
        } catch {
            liveSettingsNote = "Failed: \(error.localizedDescription)"
        }
    }

    private func saveDefaultModel(_ id: String) async {
        guard let api = client() else { return }
        let choice = models.first { $0.id == id }
        do {
            try await api.setPreference("default_model", value: choice?.modelID)
            try await api.setPreference("default_endpoint_id", value: choice?.endpointID)
            modelsNote = nil
        } catch {
            modelsNote = "Could not save: \(error.localizedDescription)"
        }
    }

}

private struct JoeBroSoulView: View {
    let api: JoeBroAPI?
    @State private var soul = ""
    @State private var savedSoul = ""
    @State private var loading = true
    @State private var saving = false
    @State private var error: String?
    @State private var saved = false

    var body: some View {
        Form {
            Section {
                if loading {
                    JBSpinner().frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    ZStack(alignment: .topLeading) {
                        if soul.isEmpty {
                            Text("How should JoeBro sound and behave with you?")
                                .foregroundStyle(JB.ink3)
                                .padding(.top, 8)
                                .padding(.leading, 5)
                        }
                        TextEditor(text: $soul)
                            .frame(minHeight: 220)
                            .scrollContentBackground(.hidden)
                    }
                    Text("\(soul.count) / 4,000")
                        .font(.jb(11))
                        .foregroundStyle(soul.count > 4000 ? JB.danger : JB.ink3)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
            .jbRow()

            if let error {
                Section { Text(error).foregroundStyle(JB.danger) }.jbRow()
            }
        }
        .scrollContentBackground(.hidden)
        .foregroundStyle(JB.ink)
        .tint(JB.accent)
        .navigationTitle("Soul")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(saved ? "Saved" : "Save") { Task { await save() } }
                    .disabled(loading || saving || soul == savedSoul || soul.count > 4000)
            }
        }
        .sensoryFeedback(.success, trigger: saved) { _, new in new }
        .onChange(of: soul) { _, _ in saved = false }
        .task { await load() }
    }

    private func load() async {
        defer { loading = false }
        guard let api else { error = "Set a valid backend URL first."; return }
        do {
            soul = try await api.joeBroProfile().soul
            savedSoul = soul
        } catch { self.error = error.localizedDescription }
    }

    private func save() async {
        guard let api else { return }
        saving = true
        defer { saving = false }
        do {
            try await api.saveJoeBroSoul(soul)
            savedSoul = soul
            saved = true
            error = nil
        } catch { self.error = error.localizedDescription }
    }
}


// MARK: - Coding agent sign-in (same backend flows as the Mac's Settings › Coding Agents)

struct JBHarnessAuth: Decodable, Identifiable {
    let id: String
    let name: String
    let installed: Bool?
    let signedIn: Bool?
    let method: String?
    let canSignIn: Bool?
    let message: String?
    let place: String?
    let flow: JBAuthFlow?
    enum CodingKeys: String, CodingKey {
        case id, name, installed, method, message, flow
        case signedIn = "signed_in", canSignIn = "can_sign_in", place = "where"
    }
}
struct JBAuthFlow: Decodable {
    let phase: String
    let url: String?
    let codeURL: String?
    let userCode: String?
    let acceptsCode: Bool?
    let message: String?
    var active: Bool { ["starting", "waiting", "verifying"].contains(phase) }
    enum CodingKeys: String, CodingKey {
        case phase, url, message
        case codeURL = "code_url", userCode = "user_code", acceptsCode = "accepts_code"
    }
}
private struct JBAuthList: Decodable { let harnesses: [JBHarnessAuth] }
private struct JBAuthFlowEnv: Decodable { let flow: JBAuthFlow?; let detail: String? }

/// Sign the agents' harnesses in from the phone: the backend runs each CLI's own login where the agents
/// run and hands back a link; Claude/Antigravity then take the code the page shows, Codex a device code.
struct HarnessSignInView: View {
    let api: JoeBroAPI?
    @State private var rows: [JBHarnessAuth] = []
    @State private var loading = true
    @State private var codes: [String: String] = [:]
    @State private var errors: [String: String] = [:]
    @Environment(\.openURL) private var openURL

    var body: some View {
        List {
            Section {
                if loading && rows.isEmpty { HStack { JBSpinner(); Text("Checking…").foregroundStyle(JB.ink3) } }
                ForEach(rows) { row($0) }
            } header: {
                Text(rows.first?.place.map { "Coding agents \($0)" } ?? "Coding agents")
            } footer: {
                Text("Each tool runs its own login. JoeBro never sees or stores your credentials.")
            }
        }
        .navigationTitle("Sign-in")
        .refreshable { await load(refresh: true) }
        .task {
            await load(refresh: false)
            while !Task.isCancelled {       // follow a running sign-in until it settles
                try? await Task.sleep(for: .seconds(2))
                if rows.contains(where: { $0.flow?.active == true }) { await load(refresh: false) }
            }
        }
    }

    @ViewBuilder private func row(_ h: JBHarnessAuth) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                ProviderLogoView(model: String(h.id.split(separator: "~").first ?? ""), size: 18)
                VStack(alignment: .leading, spacing: 2) {
                    Text(h.name).font(.jb(15, .medium))
                    Text(status(h)).font(.jb(12)).foregroundStyle(h.signedIn == false ? JB.warn : JB.ink3)
                }
                Spacer()
                if h.canSignIn == true, h.installed == true, h.flow?.active != true {
                    Button(h.signedIn == true ? "Re-sign in" : "Sign in") { Task { await start(h.id) } }
                        .buttonStyle(.borderless).font(.jb(13, .medium))
                }
            }
            if let f = h.flow, f.active {
                if let m = f.message, !m.isEmpty { Text(m).font(.jb(12)).foregroundStyle(JB.ink2) }
                if let code = f.userCode, !code.isEmpty {
                    Text(code).font(.jbMono(20, .semibold)).textSelection(.enabled)
                }
                if let link = [f.codeURL, f.url].compactMap({ $0 }).first(where: { !$0.isEmpty }), let u = URL(string: link) {
                    Button("Open sign-in page") { openURL(u) }.buttonStyle(.borderless)
                }
                if f.acceptsCode == true {
                    HStack {
                        TextField("Paste code", text: Binding(get: { codes[h.id] ?? "" }, set: { codes[h.id] = $0 }))
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                        Button("Send") { Task { await sendCode(h.id) } }
                            .disabled((codes[h.id] ?? "").isEmpty)
                    }
                }
                Button("Cancel", role: .destructive) { Task { await post(h.id, "cancel") } }.buttonStyle(.borderless).font(.jb(12))
            } else if let f = h.flow, ["failed", "succeeded"].contains(f.phase), let m = f.message {
                Text(m).font(.jb(12)).foregroundStyle(f.phase == "failed" ? JB.danger : JB.done)
            }
            if let e = errors[h.id] { Text(e).font(.jb(12)).foregroundStyle(JB.danger) }
        }
        .padding(.vertical, 4)
    }

    private func status(_ h: JBHarnessAuth) -> String {
        if h.installed == false { return h.message ?? "Not installed" }
        switch h.signedIn {
        case true?: return "Signed in" + ((h.method ?? "").isEmpty ? "" : " · \(h.method!)")
        case false?: return "Not signed in"
        default: return (h.message ?? "").isEmpty ? "Unknown" : h.message!
        }
    }

    private func load(refresh: Bool) async {
        defer { loading = false }
        guard let api, let list = try? await api.fetch(JBAuthList.self, "api/harness-auth",
                                                       query: refresh ? [URLQueryItem(name: "refresh", value: "1")] : []) else { return }
        rows = list.harnesses
    }

    private func start(_ id: String) async {
        errors[id] = nil
        // From a phone the localhost-callback link can't land: Claude prints a code page, Codex a device code.
        let mode = id.hasPrefix("codex") ? "device" : "code"
        await post(id, "login", body: ["mode": mode])
    }

    private func sendCode(_ id: String) async {
        let code = (codes[id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        codes[id] = nil
        await post(id, "code", body: ["code": code])
    }

    private func post(_ id: String, _ action: String, body: [String: Any] = [:]) async {
        guard let api else { return }
        do {
            let r = try await api.send(JBAuthFlowEnv.self, "api/harness-auth/\(id)/\(action)", json: body)
            if let d = r.detail, r.flow == nil { errors[id] = d }
        } catch { errors[id] = error.localizedDescription }
        await load(refresh: action != "login")
    }
}
