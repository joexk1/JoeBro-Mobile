import SwiftUI
import PhotosUI

/// The composer, laid out like the Mac's ComposerView: a row of icon-only
/// toggles and the model picker, the two segmented switches, then the input
/// line. Split out of ChatsView to keep both bodies type-checkable.
struct ChatComposerView: View {
    let store: ChatStore
    @Binding var selectedPhoto: PhotosPickerItem?
    @Binding var showFilePicker: Bool
    var voice: VoiceCapture
    var mainAgent = false
    var onPersonalCommand: ((String) -> Void)?
    var onOpenWorkdir: (() -> Void)? = nil
    var onOpenLive: (() -> Void)? = nil
    @FocusState private var inputFocused: Bool
    @State private var showPhotoPicker = false
    @State private var slash = SlashCommandSource()
    @State private var sent = 0

    private var slashQuery: String? {
        let d = store.draft
        guard d.hasPrefix("/"), !d.contains("\n"), d.filter({ $0 == " " }).count <= 1 else { return nil }
        if d.contains(" "), SlashCommand.options(for: String(d.dropFirst().prefix(while: { $0 != " " })).lowercased()).isEmpty { return nil }
        return String(d.dropFirst())
    }
    private var suggestions: [SlashCommand] {
        guard let q = slashQuery else { return [] }
        if mainAgent {
            guard store.pendingAttachments.isEmpty else { return [] }
            return [("/find", "Search this conversation"), ("/settings", "Open settings"),
                    ("/compact", "Compact conversation…"), ("/clear", "Clear conversation…")]
                .filter { $0.0.hasPrefix("/" + q.lowercased()) }
                .map { SlashCommand(kind: .menu, name: $0.0, label: $0.1) }
        }
        return slash.commands(main: mainAgent, query: q)
    }

    private var canSend: Bool {
        !store.busy && !store.uploadingAttachment
            && (!store.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !store.pendingAttachments.isEmpty)
    }

    private var hasBoundFolder: Bool {
        !(store.selectedSession?.workdir?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
    }

    var body: some View {
        VStack(spacing: 10) {
            if !mainAgent {
                switches
                toolRow
            }
            inputRow
            status
        }
        .padding(12)
        .jbSurface(.panel, radius: JB.rPanel)
        .overlay(alignment: .top) {
            if !suggestions.isEmpty {
                SlashSuggestions(items: Array(suggestions.prefix(8)), onPick: accept)
                    .alignmentGuide(.top) { $0[.bottom] + 8 }
            }
        }
        .animation(JB.snap, value: suggestions.map(\.id))
        .sensoryFeedback(.impact(weight: .light), trigger: sent)
        .task { if !mainAgent { await slash.loadSkills(api: store.api) } }
        .padding(.horizontal, 10)
        .padding(.bottom, 5)
        .photosPicker(isPresented: $showPhotoPicker, selection: $selectedPhoto, matching: .images)
    }

    // MARK: - Switches

    // Thinking/Fast is the same control as Chat/Agent — same style, same
    // metrics, side by side — which is what the Mac does with two SlideSwitches.
    private var switches: some View {
        HStack(spacing: 10) {
            JBSlideSwitch(left: "Think", right: "Fast",
                          isLeft: Binding(get: { store.thinkingOn }, set: { store.setThinking($0) }))
                .accessibilityLabel("Reasoning mode")
            JBSlideSwitch(left: "Agent", right: "Chat",
                          isLeft: Binding(get: { store.agentMode }, set: { store.setAgentMode($0) }))
                .accessibilityLabel("Conversation mode")
            Spacer(minLength: 0)
        }
    }

    // MARK: - Toggles + model picker

    private var toolRow: some View {
        HStack(spacing: 8) {
            iconToggle(symbol: "magnifyingglass", isOn: store.useWeb,
                       label: "Web search") { store.useWeb.toggle() }
                .disabled(!store.agentMode)
                .opacity(store.agentMode ? 1 : 0.35)
            iconToggle(symbol: "chevron.left.forwardslash.chevron.right", isOn: store.allowBash,
                       label: "Allow terminal commands") { store.allowBash.toggle() }
                .disabled(!store.agentMode)
                .opacity(store.agentMode ? 1 : 0.35)
            permissionMenu
            Spacer(minLength: 4)
            ChatModelPicker(store: store)
        }
    }

    private func iconToggle(symbol: String, isOn: Bool, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.jb(15, .medium))
                .foregroundStyle(isOn ? JB.accent : JB.ink2)
                .frame(width: 36, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityValue(isOn ? "On" : "Off")
        .accessibilityAddTraits(isOn ? [.isButton, .isSelected] : .isButton)
    }

    private var permissionMenu: some View {
        Menu {
            permissionChoice("sandbox", hasBoundFolder ? "Bound folder" : "No folder bound", "folder.badge.gearshape")
            permissionChoice("readonly", "Read-only", "eye")
            permissionChoice("full", "Full access", "exclamationmark.shield")
            if !hasBoundFolder, let onOpenWorkdir {
                Divider()
                Button("Bind a folder", systemImage: "folder.badge.plus", action: onOpenWorkdir)
            }
        } label: {
            Image(systemName: store.permissionMode == "sandbox" ? "lock" :
                    store.permissionMode == "readonly" ? "eye" : "lock.open")
                .font(.jbSubheadline.weight(.semibold))
                .foregroundStyle(store.permissionMode == "full" ? JB.danger :
                                 store.permissionMode == "readonly" ? JB.warn : JB.ink2)
                .frame(width: 36, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Agent file access")
        .accessibilityValue(store.permissionMode == "sandbox" ? (hasBoundFolder ? "Bound folder" : "No folder bound") :
                            store.permissionMode == "readonly" ? "Read-only" : "Full access")
    }

    private func permissionChoice(_ mode: String, _ label: String, _ symbol: String) -> some View {
        Button {
            store.setPermissionMode(mode)
        } label: {
            Label(label, systemImage: store.permissionMode == mode ? "checkmark" : symbol)
        }
    }

    // MARK: - Input

    private var inputRow: some View {
        let compactIcons = mainAgent && onOpenLive != nil && !inputFocused
        return HStack(alignment: .bottom, spacing: compactIcons ? 4 : 8) {
            if inputFocused {
                Menu {
                    Button("Attach file", systemImage: "paperclip") { showFilePicker = true }
                    Button("Attach photo", systemImage: "photo") { showPhotoPicker = true }
                    Button("Dictate", systemImage: "mic") { toggleVoice() }
                    if mainAgent, let onOpenLive {
                        Button("Live voice", systemImage: "bolt.fill") {
                            inputFocused = false
                            onOpenLive()
                        }
                    }
                } label: { composerIcon("plus") }
                    .accessibilityLabel("Add attachment or voice")
            } else {
                // One "+" for attachments (as while typing) leaves the field room for its placeholder.
                Menu {
                    Button("Attach file", systemImage: "paperclip") { showFilePicker = true }
                    Button("Attach photo", systemImage: "photo") { showPhotoPicker = true }
                } label: { composerIcon("plus", width: compactIcons ? 36 : 44) }
                    .accessibilityLabel("Add attachment")

                if mainAgent, let onOpenLive {
                    Button {
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                        onOpenLive()
                    } label: {
                        Image(systemName: "bolt.fill")
                            .font(.jb(16, .semibold))
                            .foregroundStyle(JB.accent)
                            .frame(width: 36, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Live voice mode")
                }

                Button(action: toggleVoice) {
                    Image(systemName: voice.isRecording ? "stop.circle" : "mic")
                        .font(.jbHeadline)
                        .foregroundStyle(voice.isRecording ? JB.danger : JB.ink2)
                        .frame(width: compactIcons ? 36 : 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(voice.isRecording ? "Stop dictation" : "Dictate")
            }

            TextField("Message JoeBro", text: Bindable(store).draft, axis: .vertical)
                .lineLimit(1...5)
                .focused($inputFocused)
                .font(.jbMono(15))
                .foregroundStyle(JB.ink)
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
                .background(JB.raised, in: RoundedRectangle(cornerRadius: JB.rCard + 6, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: JB.rCard + 6, style: .continuous)
                    .strokeBorder(inputFocused ? JB.accent.opacity(0.7) : JB.line, lineWidth: 1))
                .animation(JB.fade, value: inputFocused)

            Button(action: submit) {
                Image(systemName: store.busy ? (store.stopping || store.stopRequested ? "ellipsis" : "stop.fill") : "arrow.up")
                    .font(.jb(16, .semibold))
                    .foregroundStyle(JB.onAccent)
                    .frame(width: 44, height: 44)
                    .background(store.busy || canSend ? JB.accent : JB.ink3.opacity(0.5), in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .disabled(store.busy ? store.stopping || store.stopRequested : !canSend)
            .accessibilityLabel(store.busy ? (store.stopRequested ? "Stop requested" : "Stop response") : "Send message")
        }
    }

    private func composerIcon(_ symbol: String, width: CGFloat = 44) -> some View {
        Image(systemName: symbol)
            .font(.jbHeadline)
            .foregroundStyle(JB.ink2)
            .frame(width: width, height: 44)
            .contentShape(Rectangle())
    }

    private func accept(_ cmd: SlashCommand) {
        if mainAgent, let onPersonalCommand {
            store.draft = ""
            inputFocused = false
            onPersonalCommand(cmd.name)
            return
        }
        switch cmd.kind {
        case .skill: store.draft = cmd.name + " "; return
        case .menu: store.draft = cmd.name + " "; return
        case .option:
            let look = JBAppearance.shared
            switch cmd.parent {
            case "banner": UserDefaults.standard.set(cmd.value, forKey: "backgroundAnimation")
            case "palette": if let p = JBPalette(rawValue: cmd.value) { look.palette = p }
            case "panels": look.solidity = max(0.35, (Double(cmd.value) ?? 100) / 100)
            default: break
            }
        case .compact: Task { await store.compactJoeBro() }
        case .clear: Task { await store.clearJoeBro() }
        case .agent: store.setAgentMode(true)
        case .chat: store.setAgentMode(false)
        case .think: store.setThinking(true)
        case .fast: store.setThinking(false)
        case .web: store.useWeb.toggle()
        }
        store.draft = ""
        sent += 1
    }

    private func submit() {
        if store.busy { Task { await store.stopCurrentTurn() }; return }
        if let cmd = suggestions.first(where: { $0.name == store.draft.trimmingCharacters(in: .whitespaces).lowercased() }),
           cmd.kind != .skill { accept(cmd); return }
        sent += 1
        store.send()
    }

    private func toggleVoice() {
        if voice.isRecording {
            voice.stop()
            store.draft = [store.draft, voice.transcript].filter { !$0.isEmpty }.joined(separator: " ")
        } else {
            Task { await voice.start() }
        }
    }

    // MARK: - Status strip

    @ViewBuilder
    private var status: some View {
        if store.uploadingAttachment {
            HStack(spacing: 7) {
                JBSpinner(size: 11)
                Text("Uploading").font(.jb(11)).foregroundStyle(JB.ink3)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        ForEach(store.pendingAttachments) { attachment in
            HStack(spacing: 6) {
                Label(attachment.name, systemImage: "paperclip")
                    .font(.jb(11)).foregroundStyle(JB.ink2).lineLimit(1)
                Spacer(minLength: 4)
                Button {
                    store.pendingAttachments.removeAll { $0.id == attachment.id }
                } label: {
                    Image(systemName: "xmark")
                        .font(.jb(11, .medium))
                        .foregroundStyle(JB.ink3)
                        .frame(width: 44, height: 30)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Remove attachment \(attachment.name)")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        if voice.isRecording {
            HStack(spacing: 6) {
                JBStatusDot(color: JB.danger, live: true)
                Text("Listening")
            }
            .font(.jb(11)).foregroundStyle(JB.ink2)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// Endpoint-grouped model menu, same ordering rule as the Mac's
/// `ModelMenuItems`: local machines first, then by endpoint name.
struct ChatModelPicker: View {
    let store: ChatStore

    private var grouped: [(endpoint: String, models: [JBModelChoice])] {
        var order: [String] = []
        var buckets: [String: [JBModelChoice]] = [:]
        for model in store.models {
            if buckets[model.endpointName] == nil { order.append(model.endpointName) }
            buckets[model.endpointName, default: []].append(model)
        }
        order.sort { a, b in
            let localA = buckets[a]?.first?.category == "local"
            let localB = buckets[b]?.first?.category == "local"
            if localA != localB { return localA }
            return a.localizedCaseInsensitiveCompare(b) == .orderedAscending
        }
        return order.map { ($0, buckets[$0] ?? []) }
    }

    var body: some View {
        Menu {
            ForEach(grouped, id: \.endpoint) { group in
                Section(group.endpoint) {
                    ForEach(group.models) { model in
                        Button { store.pickModel(model) } label: {
                            Label {
                                Text(model.display)
                            } icon: {
                                ProviderLogoView(model: model.modelID, size: 15)
                            }
                        }
                    }
                }
            }
            if store.models.isEmpty {
                Text("No models reachable")
            }
            Divider()
            Button("Refresh models", systemImage: "arrow.clockwise") {
                Task { await store.refreshModels() }
            }
        } label: {
            HStack(spacing: 5) {
                ProviderLogoView(model: store.selectedModel?.modelID ?? "", size: 15)
                Text(store.selectedModel?.display ?? (store.models.isEmpty ? "No model" : "Select model"))
                    .lineLimit(1)
                Image(systemName: "chevron.up.chevron.down").font(.jb(8, .medium))
            }
            .font(.jb(11, .medium))
            .foregroundStyle(JB.ink2)
            .padding(.horizontal, 11)
            .frame(height: 36)
            .background(JB.raised, in: RoundedRectangle(cornerRadius: JB.rControl, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: JB.rControl, style: .continuous).strokeBorder(JB.line))
            .contentShape(Rectangle())
        }
        .accessibilityLabel("Chat model")
        .accessibilityValue(store.selectedModel?.display ?? "None selected")
    }
}


/// The Mac composer's two-way switch: accent thumb on the chosen side.
struct JBSlideSwitch: View {
    let left: String
    let right: String
    @Binding var isLeft: Bool
    @Namespace private var ns

    var body: some View {
        HStack(spacing: 0) {
            segment(left, active: isLeft) { isLeft = true }
            segment(right, active: !isLeft) { isLeft = false }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: JB.rControl, style: .continuous).fill(JB.hover.opacity(0.6)))
        .fixedSize()
        .sensoryFeedback(.selection, trigger: isLeft)
    }

    private func segment(_ label: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button { withAnimation(JB.snap) { action() } } label: {
            Text(label)
                .font(.jb(13, active ? .semibold : .medium))
                .foregroundStyle(active ? JB.onAccent : JB.ink3)
                .padding(.horizontal, 12).frame(height: 30)
                .background {
                    if active {
                        RoundedRectangle(cornerRadius: JB.rControl - 2, style: .continuous)
                            .fill(JB.accent)
                            .matchedGeometryEffect(id: "thumb", in: ns)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
