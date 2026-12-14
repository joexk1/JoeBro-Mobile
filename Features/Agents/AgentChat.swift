import PhotosUI
import SwiftUI
import ImageIO

// Coding agents as chats on the phone: transcript, approvals, composer.

extension JoeBroAPI {
    private struct SendResult: Decodable { let delivered: String? }
    struct ChangeResult: Decodable { let ok: Bool?; let detail: String?; let steered: Int? }
    private struct DecideResult: Decodable { let applied: Bool?; let detail: String? }
    private struct ScreenResult: Decodable { let screen: String?; let lines: [String]? }

    /// Type an instruction into a coding agent. Returns "terminal" (typed now) or "queued".
    func codingSend(id: String, text: String, mode: String = "auto", images: [[String: String]] = [],
                    messageID: String = "") async throws -> String {
        var body: [String: Any] = ["text": text, "sender": "phone", "mode": mode, "message_id": messageID]
        if !images.isEmpty { body["images"] = images }
        let r = try await send(SendResult.self, "api/coding-agents/\(segment(id))/send", json: body)
        return r.delivered ?? "queued"
    }

    func codingChange(id: String, action: String, body: [String: String] = [:]) async throws -> ChangeResult {
        try await send(ChangeResult.self, "api/coding-agents/\(segment(id))/\(action)", json: body)
    }

    /// Switch the active model on any coding agent. Uses the dedicated backend route when available,
    /// falling back to `/model <model>` in the agent's terminal on older backends.
    func codingSetModel(id: String, model: String, harness: String = "") async throws -> String {
        do {
            let r = try await send(SendResult.self, "api/coding-agents/\(segment(id))/model", json: ["model": model])
            return r.delivered ?? "terminal"
        } catch where error.isNotFound {
            let mode = harness == "opencode" ? "queue" : "terminal"
            return try await codingSend(id: id, text: "/model " + model, mode: mode)
        }
    }

    /// Approve or deny the agent's pending permission prompt. Returns a short outcome.
    func codingDecide(id: String, approve: Bool) async throws -> String {
        let r = try await send(DecideResult.self, "api/coding-agents/\(segment(id))/decide",
                               json: ["decision": approve ? "approve" : "deny"])
        return r.applied == true ? (approve ? "approved" : "denied") : (r.detail ?? "pending")
    }

    private struct AnswerResult: Decodable { let prompt: JBAgentPrompt? }

    /// Pick an option of the agent's on-screen question/menu (or type free text). Returns the next one, if any.
    func codingAnswer(id: String, key: String?, text: String?) async throws -> JBAgentPrompt? {
        var body: [String: String] = [:]
        if let key { body["key"] = key }
        if let text { body["text"] = text }
        return try await send(AnswerResult.self, "api/coding-agents/\(segment(id))/answer", json: body).prompt
    }

    func codingScreen(id: String, lines: Int = 60) async throws -> String {
        let r = try await fetch(ScreenResult.self, "api/coding-agents/\(segment(id))/screen",
                                query: [URLQueryItem(name: "lines", value: "\(lines)")])
        return r.screen ?? r.lines?.joined(separator: "\n") ?? ""
    }

    func codingKeys(id: String, keys: String) async throws {
        _ = try await send(OK.self, "api/coding-agents/\(segment(id))/keys", json: ["keys": keys])
    }

    private struct EndResult: Decodable { let detail: String? }
    func codingEnd(id: String) async throws -> String {
        try await send(EndResult.self, "api/coding-agents/\(segment(id))/end", json: [:]).detail ?? "Session ended"
    }
}

/// The question a coding agent is asking, as tappable options, plus a text field when it
/// takes a typed answer. Multi-question forms step through in place.
struct AgentPromptCard: View {
    let api: JoeBroAPI
    let agentID: String
    let prompt: JBAgentPrompt
    var onDone: () async -> Void = {}
    @State private var shown: JBAgentPrompt?
    @State private var typed = ""
    @State private var busy = false
    @State private var note: String?
    @State private var tick = 0
    @FocusState private var typing: Bool

    private var p: JBAgentPrompt { shown ?? prompt }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !p.header.isEmpty { Text(p.header).jbEyebrow() }
            if !p.question.isEmpty { Text(p.question).font(.jb(14, .medium)).foregroundStyle(JB.ink) }
            ForEach(p.options.filter { !$0.freeform }, id: \.self) { o in
                Button { Task { await answer(key: o.key.isEmpty ? o.label : o.key, text: nil) } } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(o.label).font(.jb(14)).foregroundStyle(JB.ink)
                        if !o.description.isEmpty && o.description != o.label {
                            Text(o.description).font(.jb(12)).foregroundStyle(JB.ink3)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12).padding(.vertical, 10)
                    .background(JB.hover, in: RoundedRectangle(cornerRadius: JB.rControl, style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            if p.options.contains(where: \.freeform) {
                HStack(spacing: 8) {
                    TextField("Type your own answer", text: $typed)
                        .font(.jb(14)).focused($typing).submitLabel(.send)
                        .onSubmit { send() }
                        .padding(.horizontal, 12).padding(.vertical, 9)
                        .jbField(focused: typing)
                    Button { send() } label: { Image(systemName: "arrow.up") }
                        .buttonStyle(JBIconButtonStyle(size: 36, active: !typed.isEmpty))
                        .disabled(typed.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            if busy || note != nil {
                HStack(spacing: 6) {
                    if busy { JBSpinner() }
                    if let note { Text(note).font(.jb(11)).foregroundStyle(JB.ink3) }
                }
            }
        }
        .disabled(busy)
        .sensoryFeedback(.selection, trigger: tick)
        .onChange(of: prompt) { _, _ in shown = nil }
    }

    private func send() {
        let t = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        Task { await answer(key: nil, text: t) }
    }

    private func answer(key: String?, text: String?) async {
        busy = true; note = nil
        defer { busy = false }
        do {
            let next = try await api.codingAnswer(id: agentID, key: key, text: text)
            typed = ""; tick += 1
            if let next { shown = next } else { note = "Answered"; await onDone() }
        } catch { note = error.localizedDescription }
    }
}

/// Approve / deny buttons for a waiting coding agent. Used in the Agents list, the thread and the notifications list.
struct AgentApprovalButtons: View {
    let api: JoeBroAPI
    let agentID: String
    var onDone: () async -> Void = {}
    @State private var busy = false
    @State private var note: String?
    @State private var tick = 0

    var body: some View {
        HStack(spacing: 8) {
            Button("Approve") { Task { await decide(true) } }.buttonStyle(.jbPrimary)
            Button("Deny") { Task { await decide(false) } }.buttonStyle(.jbDanger)
            if busy { JBSpinner() }
            if let note { Text(note).font(.jb(11)).foregroundStyle(JB.ink3).lineLimit(1) }
            Spacer(minLength: 0)
        }
        .disabled(busy)
        .sensoryFeedback(.success, trigger: tick)
    }

    private func decide(_ approve: Bool) async {
        busy = true
        defer { busy = false }
        do {
            note = try await api.codingDecide(id: agentID, approve: approve)
            tick += 1
            await onDone()
        } catch { note = error.localizedDescription }
    }
}

/// The chat view of one coding agent: your prompts as bubbles on the right, replies as plain text,
/// tool calls folded into one line, then a composer that talks to the agent.
struct AgentChatThread: View {
    let api: JoeBroAPI
    let agent: JBAgentRecord
    var subagents: [JBAgentRecord] = []
    var onHandover: () -> Void = {}
    var onNewAgent: () -> Void = {}
    var onChanged: () async -> Void = {}
    /// Typing writes here without redrawing the thread (see ComposerDraft).
    @State private var box = ComposerDraft()
    private var draft: String {
        get { box.text }
        nonmutating set { box.set(newValue) }
    }
    private struct Echo: Identifiable {
        var id = UUID().uuidString
        let text: String
        let images: [Data]
        var via = "sending"
    }
    struct Photo: Identifiable {
        let id = UUID()
        let jpeg: Data
        var payload: [String: String] { ["mime": "image/jpeg", "data": jpeg.base64EncodedString()] }

        init(_ data: Data) throws {
            let options = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                           kCGImageSourceCreateThumbnailWithTransform: true,
                           kCGImageSourceThumbnailMaxPixelSize: 1600] as [CFString: Any]
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
                  let jpeg = UIImage(cgImage: image).jpegData(compressionQuality: 0.85) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            self.jpeg = jpeg
        }
    }
    /// Images sent from this phone, by message id, so they stay inline after delivery
    /// (the transcript only carries the harness host's file paths).
    @MainActor static var sentImages: [String: [Data]] = [:]

    @State private var echoes: [Echo] = []
    @State private var atEnd = true
    @State private var window = 40          // rows rendered from the end; "earlier" reveals more (opens fast, no wall)
    @State private var sendChain: Task<Void, Never>?
    @State private var modelChoices = false
    @State private var effortChoices = false
    @State private var permissionChoices = false
    @State private var showPlanUsage = false
    @State private var steering = false
    @State private var events = AgentEvents.shared
    private var canSteer: Bool {
        // JoeBro-run harnesses steer natively; a terminal Claude gets its own "ctrl+enter to send now".
        (agent.structured == true ? ["claude", "codex", "agy"].contains(agent.harness) : agent.harness == "claude")
            && (!(agent.queued ?? []).isEmpty || echoes.contains { $0.via == "queued" })
    }
    private func received(_ echo: Echo) -> Bool {
        messages.contains { message in
            message.messageID == echo.id || (agent.structured != true && message.role == "user" && sameMessage(message.content, echo.text))
        }
    }
    @State private var error: String?
    @State private var sentTick = 0
    @State private var voice = VoiceCapture()
    @State private var draftBeforeVoice = ""
    @State private var switchingModel = false
    @State private var pickedModel: String?
    @State private var customModelOpen = false
    @State private var customModelText = ""
    @State private var photoItem: PhotosPickerItem?
    @State private var uploadingPhoto = false
    @State private var attachedFiles: [Photo] = []
    @State private var enlarged: Data?
    @FocusState private var focused: Bool

    private var messages: [JBAgentMessage] { agent.messages ?? [] }
    private var waiting: Bool { agent.status == "waiting" }

    private struct ThreadItem: Identifiable {
        let id: String
        let payload: Payload
        enum Payload { case message(JBAgentMessage), tools([JBAgentMessage]) }
    }
    /// Consecutive tool lines fold into one row (same as the Mac) with stable IDs.
    private var items: [ThreadItem] {
        var out: [ThreadItem] = []
        var tools: [JBAgentMessage] = []
        var toolID = ""
        var occurrences: [String: Int] = [:]
        func flushTools() {
            guard !tools.isEmpty else { return }
            out.append(ThreadItem(id: toolID, payload: .tools(tools)))
            tools = []
        }
        for m in messages {
            let isTool = !["user", "assistant", "approval", "notice", "event"].contains(m.role)
            if isTool && !tools.isEmpty { tools.append(m); continue }
            let key = m.messageID.flatMap { $0.isEmpty ? nil : $0 } ?? "\(m.role)-\(m.content.hashValue)"
            let occurrence = occurrences[key, default: 0]
            occurrences[key] = occurrence + 1
            let id = "\(key)-\(occurrence)"
            if isTool {
                toolID = id
                tools.append(m)
            } else {
                flushTools()
                out.append(ThreadItem(id: id, payload: .message(m)))
            }
        }
        flushTools()
        return out
    }
    private var working: Bool { agent.isLive && !waiting }
    /// T3: a stopped thread keeps its composer; the backend resumes the provider session on send.
    private var canSend: Bool { agent.kind == .coding }

    var body: some View {
        VStack(spacing: 0) {
            if !subagents.isEmpty {
                AgentSubagentsStrip(api: api, subs: subagents)
                    .padding(.horizontal, 12).padding(.top, 4).padding(.bottom, 6)
            }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        let loaded = agent.messages?.count ?? 0
                        let all = items
                        let list = Array(all.suffix(window))
                        let hidden = all.count - list.count + max(0, (agent.messagesTotal ?? 0) - loaded)
                        if hidden > 0 {
                            Button {
                                if all.count > window { window += 60 }
                                else { events.fullHistory.insert(agent.id); Task { await onChanged() } }
                            } label: {
                                HStack(spacing: 10) {
                                    Rectangle().fill(JB.line).frame(height: 1)
                                    Text("↑ \(hidden) earlier").font(.jbMono(12)).foregroundStyle(JB.ink3).fixedSize()
                                    Rectangle().fill(JB.line).frame(height: 1)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                        ForEach(Array(list.enumerated()), id: \.element.id) { i, item in
                            switch item.payload {
                            case .message(let m): bubble(m, last: i == list.count - 1)
                            case .tools(let lines): AgentToolGroup(calls: lines, running: working && i == list.count - 1)
                            }
                        }
                        // Sent messages belong before the work they start; queued ones wait above the composer.
                        ForEach(echoes.filter { $0.via != "queued" && !received($0) }) { echo in
                            userCard(echo.text, tag: echo.via, images: echo.images)
                        }
                        if let live = events.streaming[agent.id], !live.isEmpty, working {
                            MarkdownText(text: live).frame(maxWidth: .infinity, alignment: .leading)
                        }
                        if waiting && !messages.contains(where: { $0.role == "approval" }) { approvalCard("needs your approval") }
                        if working { AgentThinkingLine(width: 40, height: 14).padding(.vertical, 2) }   // always last
                        Color.clear.frame(height: 1).id("end")
                    }
                    .padding(.horizontal, 16).padding(.vertical, 12)
                }
                .clipped()
                .defaultScrollAnchor(.bottom)
                .scrollIndicators(.hidden)
                .scrollDismissesKeyboard(.interactively)
                .jbJumpToBottom(atEnd: $atEnd) { withAnimation(JB.smooth) { proxy.scrollTo("end", anchor: .bottom) } }
                .onChange(of: messages) { _, _ in
                    echoes = echoes.filter { !received($0) }
                    events.streaming[agent.id] = nil
                    if atEnd { withAnimation(JB.smooth) { proxy.scrollTo("end", anchor: .bottom) } }
                }
                .onChange(of: echoes.count) { old, new in
                    if new > old { atEnd = true; withAnimation(JB.snap) { proxy.scrollTo("end", anchor: .bottom) } }
                }
                .onChange(of: agent.queued?.count ?? 0) { _, _ in
                    if atEnd { withAnimation(JB.snap) { proxy.scrollTo("end", anchor: .bottom) } }
                }
                .onChange(of: agent.model) { _, _ in pickedModel = nil }
                .onAppear { if draft.isEmpty { draft = events.drafts[agent.id] ?? "" } }
                .onDisappear { events.drafts[agent.id] = draft.isEmpty ? nil : draft }
            }
            VStack(spacing: 6) {
                // The backend's queue is the truth (survives leaving this screen); local echoes cover the
                // moment before the next refresh.
                let held = (agent.queued ?? []).map { q in
                    Echo(id: q.id.isEmpty ? q.text : q.id,
                         text: ([q.text] + Array(repeating: "🖼 image", count: q.images)).filter { !$0.isEmpty }.joined(separator: "\n"),
                         images: Self.sentImages[q.id] ?? [], via: "queued")
                }
                let queued = held + echoes.filter { e in e.via == "queued" && !received(e) && !held.contains { $0.id == e.id || sameMessage($0.text, e.text) } }   // terminal-held copies carry no id
                if !queued.isEmpty {
                    VStack(alignment: .trailing, spacing: 6) {
                        ForEach(queued) { echo in userCard(echo.text, tag: echo.via, images: echo.images) }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 6)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .transition(.opacity)
                }
                if canSend {
                    if agent.hostUp == false {
                        Label("Host offline · Messages can’t be sent", systemImage: "wifi.slash")
                            .font(.jb(12, .medium)).foregroundStyle(JB.ink2).padding(.vertical, 8)
                    }
                    composer.disabled(agent.hostUp == false)
                }
            }
            .animation(JB.snap, value: echoes.map(\.via) + (agent.queued ?? []).map(\.id))
        }
        .sensoryFeedback(.impact(weight: .light), trigger: sentTick)
        .sheet(item: Binding(get: { enlarged.map { EnlargedImage(data: $0) } }, set: { enlarged = $0?.data })) { item in
            if let image = UIImage(data: item.data) {
                Image(uiImage: image).resizable().scaledToFit().padding()
                    .presentationDragIndicator(.visible)
            }
        }
    }

    @ViewBuilder private func bubble(_ m: JBAgentMessage, last: Bool) -> some View {
        switch m.role {
        case "user": userCard(handoverStripped(m.content), tag: nil, images: m.messageID.flatMap { Self.sentImages[$0] } ?? [],
                              remoteImages: m.images ?? [])
        case "assistant":
            MarkdownText(text: m.content).textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        case "approval": approvalCard(m.content, active: last && waiting)
        case "notice":   // usage limit / API error, in the harness's own words: the agent stopped and why
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill").font(.jb(11)).foregroundStyle(JB.warn)
                    Text(m.content).font(.jb(13, .medium)).foregroundStyle(JB.ink).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if last && !agent.isLive {
                    Button("Hand over…", action: onHandover).buttonStyle(.jbSecondary)
                        .accessibilityHint("Continue this work with another harness")
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: JB.rControl, style: .continuous).fill(JB.warn.opacity(0.12)))
            .overlay(RoundedRectangle(cornerRadius: JB.rControl, style: .continuous).strokeBorder(JB.warn.opacity(0.35), lineWidth: 1))
        case "event":    // harness happenings (background task done, /command, compacted): a quiet centred line
            HStack(spacing: 8) {
                Rectangle().fill(JB.line).frame(height: 1)
                Text(m.content).font(.jb(11.5)).foregroundStyle(JB.ink3).lineLimit(2).multilineTextAlignment(.center)
                Rectangle().fill(JB.line).frame(height: 1)
            }
            .frame(maxWidth: .infinity)
        default:
            HStack(spacing: 6) {
                JBStatusDot(color: JB.ink3, size: 5)
                Text(m.content).font(.jb(11)).foregroundStyle(JB.ink2).lineLimit(2)
            }
        }
    }

    /// Your message: a bubble on the right (same as the Mac), images inline above it, "Queued" under it until taken.
    private func userCard(_ raw: String, tag: String?, images: [Data] = [], remoteImages: [String] = []) -> some View {
        let (text, refs) = splitImageRefs(raw)
        let otherRefs = images.isEmpty ? Array(Set(refs + remoteImages)).sorted() : []
        let visible = (images.isEmpty && otherRefs.isEmpty ? text : text.replacingOccurrences(of: "🖼 image", with: ""))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        // Terminal-style: your prompt is a full-width line with a › glyph and a rule, not a chat bubble.
        return HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("›").font(.jbMono(15, .semibold)).foregroundStyle(JB.ink3)
            VStack(alignment: .leading, spacing: 6) {
                if !images.isEmpty {
                    HStack(spacing: 6) {
                        ForEach(Array(images.enumerated()), id: \.offset) { _, data in
                            if let ui = UIImage(data: data) {
                                Button { enlarged = data } label: {
                                    Image(uiImage: ui).resizable().scaledToFill()
                                        .frame(width: images.count == 1 ? 180 : 96, height: images.count == 1 ? 130 : 96).clipped()
                                        .clipShape(RoundedRectangle(cornerRadius: JB.rCard, style: .continuous))
                                        .overlay(RoundedRectangle(cornerRadius: JB.rCard, style: .continuous).strokeBorder(JB.line, lineWidth: 1))
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Attached image")
                            }
                        }
                    }
                }
                if !otherRefs.isEmpty {
                    HStack(spacing: 6) {
                        ForEach(otherRefs, id: \.self) { p in
                            Label((p as NSString).lastPathComponent, systemImage: "photo")
                                .font(.jb(11)).foregroundStyle(JB.ink2).lineLimit(1)
                                .padding(.horizontal, 8).padding(.vertical, 4)
                                .background(JB.raised, in: Capsule())
                        }
                    }
                }
                if !visible.isEmpty {
                    Text(visible)
                        .font(.jbBody).foregroundStyle(JB.ink).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if let tag {
                    Text(tag == "queued" && canSteer ? "queued · tap ↑ to send now" : tag.lowercased())
                        .font(.jbMono(11)).foregroundStyle(JB.ink3)
                }
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background(Rectangle().fill(JB.raised))
        .overlay(alignment: .leading) { Rectangle().fill(JB.ink3).frame(width: 2) }
    }

    private func approvalCard(_ text: String, active: Bool = true) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) { JBStatusDot(color: JB.warn, live: active, size: 6); Text("Needs you").jbEyebrow() }
            if active, let prompt = agent.prompt, !prompt.options.isEmpty {
                AgentPromptCard(api: api, agentID: agent.id, prompt: prompt, onDone: onChanged)
            } else {
                Text(text.replacingOccurrences(of: "Question: ", with: "")).font(.jb(13)).foregroundStyle(JB.ink)
                if active { AgentApprovalButtons(api: api, agentID: agent.id, onDone: onChanged) }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        // Waiting on you: always solid, so the options read over any wallpaper.
        .background(RoundedRectangle(cornerRadius: JB.rCard, style: .continuous).fill(active ? JB.surface : JB.raised))
        .overlay(RoundedRectangle(cornerRadius: JB.rCard, style: .continuous).strokeBorder(active ? JB.warn.opacity(0.5) : JB.line, lineWidth: 1))
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !attachedFiles.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(attachedFiles) { photo in
                            if let image = UIImage(data: photo.jpeg) {
                                Image(uiImage: image).resizable().scaledToFill()
                                    .frame(width: 56, height: 56).clipped()
                                    .clipShape(RoundedRectangle(cornerRadius: JB.rControl + 1, style: .continuous))
                                    .overlay(alignment: .topTrailing) {
                                        Button { attachedFiles.removeAll { $0.id == photo.id } } label: {
                                            Image(systemName: "xmark.circle.fill").font(.system(size: 18))
                                                .symbolRenderingMode(.palette).foregroundStyle(.white, .black.opacity(0.6))
                                                .frame(width: 30, height: 30).contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain).offset(x: 8, y: -8)
                                        .accessibilityLabel("Remove image")
                                    }
                            }
                        }
                    }
                    .padding(.top, 8).padding(.trailing, 8)
                }
            }
            if let query = box.slash, attachedFiles.isEmpty {
                commandSuggestions(query)
            }
            HStack(alignment: .bottom, spacing: 6) {
                PhotosPicker(selection: $photoItem, matching: .images) {
                    Group {
                        if uploadingPhoto { JBSpinner() } else { Image(systemName: "photo.badge.plus").foregroundStyle(JB.ink2) }
                    }
                    .frame(width: 36, height: 40).contentShape(Rectangle())
                }
                .accessibilityLabel("Attach a photo")
                TextField(agent.status == "ended" ? "Message to resume" : "Message agent", text: Binding(get: { box.text }, set: { box.typed($0) }), axis: .vertical)
                    .onChange(of: box.revision) {}   // redraw when code sets the text (send, dictation); keeps focus
                    .font(.jbMono(15)).lineLimit(1...6)
                    .focused($focused)
                    .padding(.horizontal, 12).padding(.vertical, 10)
                    .jbField(focused: focused)
                if box.isEmpty && attachedFiles.isEmpty && !canSteer {
                    Button {
                        if voice.isRecording { voice.stop() }
                        else { draftBeforeVoice = draft; Task { await voice.start() } }
                    } label: {
                        Image(systemName: voice.isRecording ? "mic.fill" : "mic")
                            .foregroundStyle(voice.isRecording ? JB.danger : JB.ink2)
                            .symbolEffect(.pulse, isActive: voice.isRecording)
                    }
                    .buttonStyle(JBIconButtonStyle(size: 40))
                    .accessibilityLabel(voice.isRecording ? "Stop dictation" : "Dictate")
                } else {
                    Button { voice.stop(); submit() } label: { Image(systemName: canSteer && box.isEmpty && attachedFiles.isEmpty ? "bolt.fill" : "arrow.up") }
                        .buttonStyle(JBIconButtonStyle(size: 40, active: true))
                        .disabled(steering)
                        .accessibilityLabel(canSteer && box.isEmpty && attachedFiles.isEmpty ? "Send queued message now" : "Send")
                }
            }
            .onChange(of: photoItem) {
                guard let item = photoItem else { return }
                uploadingPhoto = true
                Task {
                    defer { uploadingPhoto = false; photoItem = nil }
                    do {
                        if let data = try await item.loadTransferable(type: Data.self) {
                            attachedFiles.append(try Photo(data))
                        }
                    } catch {
                        self.error = error.localizedDescription
                    }
                }
            }
            HStack(spacing: 4) {
                if !agent.harness.isEmpty { modelMenu }
                if !effortLevels.isEmpty { effortMenu }
                Spacer(minLength: 0)
                if let used = agent.context?.used, used > 0 {
                    Text(contextLabel(used, agent.context?.window))
                        .font(.jbMono(10.5)).foregroundStyle(JB.ink3).lineLimit(1)
                        .accessibilityLabel("Context used \(used) tokens")
                }
                if !agent.harness.isEmpty { planUsageButton }
            }
            if let error = error ?? voice.error { Text(error).font(.jb(11)).foregroundStyle(JB.danger) }
        }
        .confirmationDialog("Model", isPresented: $modelChoices, titleVisibility: .visible) { modelActions }
        .confirmationDialog("Reasoning effort", isPresented: $effortChoices, titleVisibility: .visible) { effortActions }
        .confirmationDialog("Permissions", isPresented: $permissionChoices, titleVisibility: .visible) {
            ForEach(agent.permissionModes ?? []) { mode in
                Button((mode.id == agent.permission ? "✓ " : "") + mode.label) {
                    Task { await change("permission", ["mode": mode.id]) }
                }.disabled(agent.structured != true || mode.id == agent.permission)
            }
        } message: {
            if agent.structured != true { Text("Change permissions in this agent’s terminal.") }
        }
        .alert("Switch model", isPresented: $customModelOpen) {
            TextField("Model id (e.g. provider/model)", text: $customModelText)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
            Button("Switch") {
                let m = customModelText.trimmingCharacters(in: .whitespacesAndNewlines)
                if !m.isEmpty { Task { await switchModel(to: m) } }
            }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("Enter the model id to switch to.")
        }
        .onChange(of: voice.transcript) { _, t in
            guard voice.isRecording, !t.isEmpty else { return }
            draft = draftBeforeVoice.isEmpty ? t : draftBeforeVoice + " " + t
        }
        .onDisappear { voice.stop() }
        .padding(.horizontal, 12).padding(.top, 8).padding(.bottom, 6)
        .background(JB.surface.ignoresSafeArea(edges: .bottom))
        .overlay(alignment: .top) { Rectangle().fill(JB.line).frame(height: 1) }
    }

    private func contextLabel(_ used: Int, _ window: Int?) -> String {
        func t(_ n: Int) -> String {
            n >= 1_000_000 ? String(format: "%.1fM", Double(n) / 1e6).replacingOccurrences(of: ".0M", with: "M")
                : n >= 1000 ? "\(n / 1000)k" : "\(n)"
        }
        if let window, window > 0 { return "\(t(used))/\(t(window))" }
        return t(used)
    }

    private var activeModel: String { pickedModel ?? agent.model ?? "" }

    private var modelOptions: [JBCodingModel] {
        CodingAgentModelPresets.options(for: agent.harness, current: activeModel, server: agent.availableModels)
    }

    private func isCurrentModel(_ id: String) -> Bool {
        let cur = activeModel.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !cur.isEmpty else { return false }
        return cur == id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private func switchModel(to model: String) async {
        switchingModel = true
        defer { switchingModel = false }
        do {
            _ = try await api.codingSetModel(id: agent.id, model: model, harness: agent.harness)
            pickedModel = model
            error = nil
            await onChanged()
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// Model picker for every coding agent (Claude Code, Antigravity, Codex, OpenCode).
    @ViewBuilder private var modelActions: some View {
        ForEach(modelOptions) { m in
            Button { Task { await switchModel(to: m.id) } } label: {
                if isCurrentModel(m.id) { Label(m.label, systemImage: "checkmark") } else { Text(m.label) }
            }
        }
        Divider()
        Button("Custom model…") {
            customModelText = activeModel
            customModelOpen = true
        }
    }

    private var modelMenu: some View {
        Menu { modelActions } label: {
            HStack(spacing: 5) {
                ProviderLogoView(model: activeModel.isEmpty ? agent.harness : activeModel, size: 11)
                if switchingModel { JBSpinner() }
                Text(CodingAgentModelPresets.displayLabel(activeModel, in: modelOptions))
                    .font(.jb(12)).foregroundStyle(JB.ink2).lineLimit(1)
                Image(systemName: "chevron.down").font(.jb(8, .semibold)).foregroundStyle(JB.ink3)
            }
            .padding(.horizontal, 6).frame(height: 32).contentShape(Rectangle())
        }
        .disabled(switchingModel)
    }

    private var effortLevels: [String] {
        if let options = agent.effortOptions { return options }
        return switch agent.harness {
        case "claude": ["low", "medium", "high", "xhigh", "max"]
        case "codex": ["low", "medium", "high", "xhigh"]
        default: []
        }
    }

    private func effortLabel(_ name: String) -> String { name == "xhigh" ? "Extra High" : name.capitalized }

    private var shownEffort: String {
        if let e = agent.effort, !e.isEmpty { return e.lowercased() }
        if agent.harness == "agy", let v = agent.model?.split(separator: "-").last.map(String.init), effortLevels.contains(v) { return v }
        return "default"
    }

    @ViewBuilder private var effortActions: some View {
        ForEach(effortLevels, id: \.self) { level in
            Button {
                Task { await change("effort", ["level": level]) }
            } label: {
                if shownEffort == level { Label(effortLabel(level), systemImage: "checkmark") }
                else { Text(effortLabel(level)) }
            }
        }
    }

    private var effortMenu: some View {
        Menu { effortActions } label: {
            HStack(spacing: 4) {
                Image(systemName: "gauge.with.dots.needle.33percent").font(.jb(10.5)).foregroundStyle(JB.ink3)
                Text(effortLabel(shownEffort)).font(.jb(12)).foregroundStyle(JB.ink2).lineLimit(1)
                Image(systemName: "chevron.down").font(.jb(8, .semibold)).foregroundStyle(JB.ink3)
            }
            .padding(.horizontal, 6).frame(height: 32).contentShape(Rectangle())
        }
        .accessibilityLabel("Reasoning effort, \(effortLabel(shownEffort))")
    }

    /// Left half = 5-hour window, right half = weekly; each fills with what's left.
    /// From 80% used that half goes red (track and arc), same as the Mac.
    private var planUsageButton: some View {
        Button { showPlanUsage = true } label: {
            ZStack {
                ForEach(0..<2, id: \.self) { half in
                    let used = agent.limits?[half == 0 ? "five_hour" : "seven_day"]?.used
                    let gap = 0.04
                    let start = Double(half) * 0.5 + gap / 2, span = 0.5 - gap
                    let low = (used ?? 0) >= 0.8
                    Circle().trim(from: start, to: start + span)
                        .stroke(low ? JB.danger.opacity(0.35) : JB.line, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    if let used {
                        Circle().trim(from: start, to: start + span * (1 - min(max(used, 0), 1)))
                            .stroke(low ? JB.danger : JB.ink2, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    }
                }
            }
            .rotationEffect(.degrees(90))
            .frame(width: 17, height: 17)
            .frame(width: 36, height: 32).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Plan usage")
        .popover(isPresented: $showPlanUsage) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Plan usage").font(.jb(14, .semibold)).foregroundStyle(JB.ink)
                if (agent.limits ?? [:]).isEmpty {
                    Text("No plan limits reported by this account.").font(.jb(12)).foregroundStyle(JB.ink3)
                }
                if let used = agent.context?.used, used > 0 {
                    HStack {
                        Text("Context").font(.jb(13)).foregroundStyle(JB.ink2)
                        Spacer(minLength: 20)
                        Text(contextLabel(used, agent.context?.window)).font(.jbMono(12)).foregroundStyle(JB.ink)
                    }
                }
                ForEach([("five_hour", "5-hour"), ("seven_day", "Weekly"), ("monthly", "Monthly")], id: \.0) { key, label in
                    if let w = agent.limits?[key], let used = w.used {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(label).font(.jb(13)).foregroundStyle(JB.ink2)
                                Spacer(minLength: 20)
                                Text("\(max(0, 1 - used).formatted(.percent.precision(.fractionLength(0)))) left")
                                    .font(.jbMono(12)).foregroundStyle(used >= 0.8 ? JB.danger : JB.ink)
                            }
                            ProgressView(value: min(max(used, 0), 1)).tint(used >= 0.8 ? JB.danger : JB.accent)
                            if let resets = w.resets {
                                Text("Resets " + Date(timeIntervalSince1970: resets).formatted(.relative(presentation: .named)))
                                    .font(.jb(11)).foregroundStyle(JB.ink3)
                            }
                        }
                    }
                }
            }
            .padding(16).frame(width: 260)
            .presentationCompactAdaptation(.popover)
        }
    }

    private func change(_ action: String, _ body: [String: String] = [:]) async {
        do {
            let result = try await api.codingChange(id: agent.id, action: action, body: body)
            error = result.ok == false ? result.detail ?? "Couldn’t update agent" : nil
            if (result.steered ?? 0) > 0, let index = echoes.firstIndex(where: { $0.via == "queued" }) {
                echoes[index].via = "sent"
            }
            await onChanged()
        } catch { self.error = error.localizedDescription }
    }

    @ViewBuilder private func commandSuggestions(_ query: String) -> some View {
        let options = commands.filter { $0.name.hasPrefix(query) }
        if !options.isEmpty {
            ScrollView {
                SlashSuggestions(items: options) { item in
                    if !commandUI(item.name) { draft = item.name + " " }
                }
            }
            .frame(height: CGFloat(min(options.count, 4)) * 41)
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    private var commands: [SlashCommand] {
        var local = [("/model", "Switch model"), ("/usage", "Plan usage")]
        if !effortLevels.isEmpty { local.append(("/effort", "Reasoning effort")) }
        if agent.permissionModes?.isEmpty == false { local.append(("/permissions", "Permissions")) }
        local.append(("/handoff", "Hand over to another agent"))
        local.append(("/new", "New coding agent"))
        var items = local.map { SlashCommand(kind: .menu, name: $0.0, label: $0.1) }
        var seen = Set(items.map(\.name))
        var reported = agent.slashCommands ?? []
        if reported.isEmpty && agent.structured != true {
            switch agent.harness {
            case "codex": reported = ["/review", "/diff", "/compact"]
            case "claude": reported = ["/review", "/compact", "/memory", "/init"]
            case "agy": reported = ["/plan", "/diff", "/compact", "/learn"]
            case "opencode": reported = ["/compact"]
            default: break
            }
        }
        for raw in reported {
            let name = raw.hasPrefix("/") ? raw : "/" + raw
            if seen.insert(name).inserted {
                items.append(SlashCommand(kind: .skill, name: name, label: "Insert command"))
            }
        }
        return items
    }

    /// Slash commands with a real control here open it (or apply their argument) instead of going to the harness.
    private func commandUI(_ text: String) -> Bool {
        let parts = text.dropFirst().split(separator: " ", maxSplits: 1).map(String.init)
        guard let name = parts.first?.lowercased() else { return false }
        let arg = parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespaces) : ""
        if ["model", "models"].contains(name), arg.isEmpty {
            modelChoices = true
        } else if name == "effort", arg.isEmpty, !effortLevels.isEmpty {
            effortChoices = true
        } else if ["permissions", "permission", "approvals"].contains(name), arg.isEmpty, agent.permissionModes?.isEmpty == false {
            permissionChoices = true
        } else if name == "new", arg.isEmpty {
            onNewAgent()
        } else if ["handoff", "handover"].contains(name), arg.isEmpty {
            onHandover()
        } else if ["usage", "limits", "context", "status", "cost"].contains(name), arg.isEmpty {
            showPlanUsage = true
        } else if ["model", "models"].contains(name), !arg.isEmpty {
            Task { await switchModel(to: arg) }
        } else if name == "effort", effortLevels.contains(arg.lowercased()) {
            Task { await change("effort", ["level": arg.lowercased()]) }
        } else {
            return false
        }
        focused = false
        draft = ""
        return true
    }

    private func submit() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        let photos = attachedFiles
        guard !steering else { return }
        if text.isEmpty, photos.isEmpty {
            guard canSteer else { return }
            steering = true
            Task {
                defer { steering = false }
                await change("steer")
            }
            return
        }
        if photos.isEmpty, text.hasPrefix("/"), commandUI(text) { return }
        draft = ""
        attachedFiles = []
        Task { await send(text, photos: photos) }
    }

    private func send(_ text: String, photos: [Photo]) async {
        // Shown the instant it's sent; delivered strictly in order (a quick second message waits, never dropped).
        let shown = ([text] + photos.map { _ in "🖼 image" }).filter { !$0.isEmpty }.joined(separator: "\n")
        let echo = Echo(text: shown, images: photos.map(\.jpeg))
        if !photos.isEmpty { Self.sentImages[echo.id] = echo.images }
        echoes.append(echo)
        sentTick += 1
        let previous = sendChain
        let mine = Task { @MainActor in
            await previous?.value
            await deliver(echo, text: text, photos: photos)
        }
        sendChain = mine
        await mine.value
    }

    private func deliver(_ echo: Echo, text: String, photos: [Photo]) async {
        do {
            let how = try await api.codingSend(id: agent.id, text: text, images: photos.map(\.payload), messageID: echo.id)
            if let index = echoes.firstIndex(where: { $0.id == echo.id }) {
                echoes[index].via = how == "queued" ? "queued" : "sent"
            }
            error = nil
            await onChanged()
        } catch {
            echoes.removeAll { $0.id == echo.id }
            Self.sentImages[echo.id] = nil
            if draft.isEmpty { draft = text }
            attachedFiles = photos + attachedFiles
            self.error = error.localizedDescription
        }
    }
}

private struct EnlargedImage: Identifiable { let data: Data; var id: Int { data.hashValue } }

/// Subagents of the open agent, above the transcript: every running one shows (finished ones fold away),
/// and tapping a row shows its latest tool call at full detail.
struct AgentSubagentsStrip: View {
    let api: JoeBroAPI
    let subs: [JBAgentRecord]
    @State private var expanded = false
    @State private var cleared: Set<String> = []

    private var shown: [JBAgentRecord] { subs.filter { !cleared.contains($0.id) } }
    private var running: [JBAgentRecord] { shown.filter(\.isLive) }
    private var finished: [JBAgentRecord] { shown.filter { !$0.isLive } }

    var body: some View {
        if !shown.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                header
                if expanded {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 2) { ForEach(running + finished) { row($0) } }
                            .padding(.bottom, 6)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .frame(maxHeight: 240)
                    .transition(.opacity)
                }
            }
            .jbFloating(radius: JB.rPanel)
            .animation(JB.snap, value: expanded)
        }
    }

    /// One slim line: what's running, Clear finished, and the expand chevron.
    private var header: some View {
        HStack(spacing: 8) {
            if running.isEmpty {
                Image(systemName: "checkmark.circle.fill").font(.system(size: 11)).foregroundStyle(JB.done)
            } else {
                AgentThinkingLine(width: 16, height: 8)
            }
            Text("Subagents").font(.jb(12.5, .medium)).foregroundStyle(JB.ink)
            Text(running.isEmpty ? "\(finished.count) done" : "\(running.count) running")
                .font(.jb(12)).foregroundStyle(JB.ink3)
            Spacer(minLength: 4)
            if !finished.isEmpty {
                Button("Clear finished") { clearFinished() }
                    .buttonStyle(.plain).font(.jb(12, .medium)).foregroundStyle(JB.ink2)
                    .frame(minHeight: 32).contentShape(Rectangle())
            }
            Image(systemName: "chevron.down").font(.jb(9, .bold)).foregroundStyle(JB.ink3)
                .rotationEffect(.degrees(expanded ? 180 : 0))
        }
        .padding(.horizontal, 12).frame(minHeight: 38)
        .contentShape(Rectangle())
        .onTapGesture { expanded.toggle() }
        .accessibilityAddTraits(.isButton)
        .accessibilityHint(expanded ? "Collapses the subagent list" : "Shows each subagent")
    }

    private func clearFinished() {
        let ids = finished.map(\.id)
        withAnimation(JB.snap) { cleared.formUnion(ids) }
        Task { for id in ids { try? await api.codingDelete(id: id) } }
    }

    /// T3: a subagent is its own thread; tapping opens its whole conversation (read-only).
    private func row(_ s: JBAgentRecord) -> some View {
        NavigationLink(value: s.id) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    if s.isLive { AgentThinkingLine(width: 12, height: 6) }
                    else { Image(systemName: "checkmark").font(.jb(9, .bold)).foregroundStyle(JB.done) }
                    Text((s.title ?? "").isEmpty ? "subagent" : s.title!).font(.jb(12.5, .medium))
                        .foregroundStyle(s.isLive ? JB.ink : JB.ink2).lineLimit(1)
                    if let model = s.model, !model.isEmpty {
                        Text(model).font(.jbMono(10)).foregroundStyle(JB.ink3).lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    if s.isLive, let start = parseDate(s.startedAt) {
                        Text(start, style: .timer).font(.jbMono(10.5)).foregroundStyle(JB.ink3).monospacedDigit()
                    }
                    Image(systemName: "chevron.right").font(.jb(8, .bold)).foregroundStyle(JB.ink3)
                }
                if let tool = s.progress?.split(separator: "\n").first, !tool.isEmpty {
                    Text(String(tool)).font(.jb(11.5)).foregroundStyle(JB.ink3).lineLimit(1).truncationMode(.tail)
                        .padding(.leading, 18)
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens this subagent's conversation")
    }

    private func parseDate(_ s: String?) -> Date? {
        guard let s else { return nil }
        let f = ISO8601DateFormatter()
        if let d = f.date(from: s) { return d }
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.date(from: s)
    }
}

/// One tool call at full detail: command, file, pattern, url, then its output.
struct ToolCallDetail: View {
    let call: JBAgentMessage
    var body: some View {
        let t = call.tool ?? [:]
        let lines: [(String, String)] = [("", call.content), ("$", t["cmd"] ?? ""), ("file", t["path"] ?? ""),
                                         ("find", t["pattern"] ?? t["query"] ?? ""), ("url", t["url"] ?? ""), ("", t["desc"] ?? "")]
            .filter { !$0.1.isEmpty }
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, l in
                HStack(alignment: .top, spacing: 6) {
                    if !l.0.isEmpty { Text(l.0).font(.jbMono(10.5)).foregroundStyle(JB.ink3) }
                    Text(l.1).font(.jbMono(11)).foregroundStyle(JB.ink2).lineLimit(6).textSelection(.enabled)
                }
            }
            if let old = t["old"], let new = t["new"], !(old.isEmpty && new.isEmpty) {
                VStack(alignment: .leading, spacing: 1) {
                    ForEach(Array(old.split(separator: "\n", omittingEmptySubsequences: false).prefix(12).enumerated()), id: \.offset) { _, l in
                        Text("- " + l).font(.jbMono(10.5)).foregroundStyle(JB.danger)
                    }
                    ForEach(Array(new.split(separator: "\n", omittingEmptySubsequences: false).prefix(12).enumerated()), id: \.offset) { _, l in
                        Text("+ " + l).font(.jbMono(10.5)).foregroundStyle(JB.done)
                    }
                }
            }
            if let out = t["out"], !out.isEmpty {
                ScrollView {
                    Text(out).font(.jbMono(10.5)).foregroundStyle(JB.ink2).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 160)
                .padding(6)
                .background(RoundedRectangle(cornerRadius: JB.rControl, style: .continuous).fill(JB.surface))
            }
        }
        .padding(.top, 4)
    }
}

/// Default model presets per coding-agent harness, merged with any server-reported options and the active model.
enum CodingAgentModelPresets {
    static let defaults: [String: [JBCodingModel]] = [
        "claude": [
            .init(id: "opus", label: "Opus"),
            .init(id: "sonnet", label: "Sonnet"),
            .init(id: "haiku", label: "Haiku"),
            .init(id: "default", label: "Default"),
        ],
        "agy": [
            .init(id: "gemini-4-neon-high", label: "Gemini 4 Neon (High)"),
            .init(id: "gemini-4-neon-medium", label: "Gemini 4 Neon (Medium)"),
            .init(id: "gemini-4-carbon-high", label: "Gemini 4 Carbon (High)"),
            .init(id: "gemini-4-hydrogen-high", label: "Gemini 4 Hydrogen (High)"),
            .init(id: "gemini-pro-orchestrator-neon", label: "Orchestrator (Neon)"),
            .init(id: "claude-opus-5-5-high", label: "Claude Opus 5.5 (High)"),
            .init(id: "claude-sonnet-5-5-high", label: "Claude Sonnet 5.5 (High)"),
        ],
        "codex": [
            .init(id: "gpt-6.2-sol", label: "GPT-6.2 Sol"),
            .init(id: "gpt-6.2-astra", label: "GPT-6.2 Astra"),
            .init(id: "gpt-6.1-terra", label: "GPT-6.1 Terra"),
            .init(id: "gpt-5-codex", label: "GPT-5 Codex"),
            .init(id: "gpt-5", label: "GPT-5"),
        ],
        "opencode": [
            .init(id: "qwen3-coder:30b", label: "Qwen3 Coder 30B"),
            .init(id: "llama3.3:70b", label: "Llama 3.3 70B"),
            .init(id: "deepseek-v3.2", label: "DeepSeek V3.2"),
        ],
    ]

    static func options(for harness: String, current: String?, server: [JBCodingModel]?) -> [JBCodingModel] {
        var seen = Set<String>()
        var out: [JBCodingModel] = []
        func add(_ m: JBCodingModel) {
            let k = m.id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !k.isEmpty, seen.insert(k).inserted else { return }
            out.append(m)
        }
        if let cur = current?.trimmingCharacters(in: .whitespacesAndNewlines), !cur.isEmpty {
            let preset = (server ?? defaults[harness] ?? []).first { $0.id.lowercased() == cur.lowercased() }
            add(preset ?? JBCodingModel(id: cur))
        }
        for m in server ?? [] { add(m) }
        for m in defaults[harness] ?? [] { add(m) }
        return out
    }

    static func displayLabel(_ model: String, in options: [JBCodingModel]) -> String {
        guard !model.isEmpty else { return "Model" }
        if let hit = options.first(where: { $0.id.lowercased() == model.lowercased() }) { return hit.label }
        return model.components(separatedBy: "/").last ?? model
    }
}

/// "Message from app via JoeBro: hi" / "[from app] hi" -> "hi" (how a delivered message is logged).
func handoverStripped(_ s: String) -> String {
    var t = s.replacingOccurrences(of: "[from app] ", with: "")
    if let r = t.range(of: #"^Message from [^:\n]{1,40}: "#, options: .regularExpression) { t.removeSubrange(r) }
    return t
}


/// Delivered-yet check: the feed collapses whitespace and clips long text, so compare normalised prefixes.
/// "@/path/to/shot.png" image references (how a terminal harness receives attached images), split from the text.
func splitImageRefs(_ text: String) -> (text: String, paths: [String]) {
    guard text.contains("@") else { return (text, []) }
    let rx = #/@(~?/[^\s"'`]+?\.(?i:png|jpe?g|gif|webp|heic|bmp|tiff?))(?=$|\s)/#
    var paths: [String] = []
    let stripped = text.replacing(rx) { m in
        paths.append(String(m.output.1))
        return ""
    }
    return (paths.isEmpty ? text : stripped.trimmingCharacters(in: .whitespacesAndNewlines), paths)
}

func sameMessage(_ feed: String, _ sent: String) -> Bool {
    func norm(_ s: String) -> String {
        splitImageRefs(handoverStripped(s)).text.replacingOccurrences(of: "🖼 image", with: "")
            .replacingOccurrences(of: "[image]", with: "").replacingOccurrences(of: "[Image]", with: "")
            .split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased()
    }
    let a = norm(feed), b = norm(sent)
    if a.isEmpty && b.isEmpty {
        let hasImage = { (x: String) in x.contains("🖼") || !splitImageRefs(x).paths.isEmpty }
        return hasImage(feed) && hasImage(sent)
    }
    guard !a.isEmpty, !b.isEmpty else { return false }
    if a == b { return true }
    let n = min(80, a.count, b.count)
    guard n >= 24 else { return false }
    if a.hasPrefix(b.prefix(n)) || b.hasPrefix(a.prefix(n)) { return true }
    // A terminal agent's input box can already hold half-typed text: what arrives is that text + ours.
    return b.count >= 24 && a.hasSuffix(String(b.suffix(min(b.count, 120))))
}

/// Tool calls read like terminal output: a bare line on the plain palette, a small card only over a photo/scene.
struct ToolCard: ViewModifier {
    @State private var look = JBAppearance.shared
    func body(content: Content) -> some View {
        if look.backdrop == .palette {
            content.padding(.vertical, 3)
        } else {
            content
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: JB.rControl + 1, style: .continuous).fill(JB.readFill))
        }
    }
}

/// A run of a coding agent's tool calls, collapsed to one line (the latest), like JoeBro's tool rows.
struct AgentToolGroup: View {
    /// "Bash: ls -la" -> tool name a step brighter than its arguments, like a terminal agent's log line.
    static func toolLine(_ raw: String) -> Text {
        let s = jbPrettyTool(raw)
        guard let r = s.range(of: ": "), s.distance(from: s.startIndex, to: r.lowerBound) <= 40 else {
            return Text(s).foregroundStyle(JB.ink2)
        }
        return Text(s[..<r.lowerBound]).foregroundStyle(JB.ink).fontWeight(.medium)
            + Text(" " + s[r.upperBound...]).foregroundStyle(JB.ink3)
    }

    let calls: [JBAgentMessage]
    private var lines: [String] { calls.map(\.content) }
    var running = false
    @State private var expanded = false
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button { withAnimation(JB.snap) { expanded.toggle() } } label: {
                HStack(spacing: 8) {
                    JBStatusDot(color: running ? JB.live : JB.ink3, live: running, size: 6)
                    Self.toolLine(lines.last ?? "").font(.jbMono(11.5)).lineLimit(1).truncationMode(.tail)
                    if lines.count > 1 { Text("\(lines.count)").font(.jb(11)).foregroundStyle(JB.ink3) }
                    Image(systemName: "chevron.right").font(.jb(7, .bold)).foregroundStyle(JB.ink3)
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                }
                .frame(minHeight: 22)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if expanded {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(calls.enumerated()), id: \.offset) { _, call in ToolCallDetail(call: call) }
                }
                .padding(.leading, 14)
                .transition(.opacity)
            }
        }
        .modifier(ToolCard())
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The agent is thinking (shared Core Animation line from JBAscii).
struct AgentThinkingLine: View {
    var width: CGFloat = 34
    var height: CGFloat = 12
    var tint: Color = JB.live
    var body: some View { JBThinkingLine(width: width, height: height, tint: tint) }
}


/// A composer's text, kept out of SwiftUI's per-keystroke diffing: observers see only flags that change
/// rarely, so typing doesn't re-lay out the whole thread (the composer lag on long threads).
@Observable final class ComposerDraft {
    @ObservationIgnored private(set) var text = ""
    private(set) var isEmpty = true
    private(set) var revision = 0          // bumped when code (not the field) changes the text

    private(set) var slash: String?
    func typed(_ new: String) {
        text = new
        if new.isEmpty != isEmpty { isEmpty = new.isEmpty }
        let query = new.hasPrefix("/") && !new.contains(where: { $0.isWhitespace }) ? new.lowercased() : nil
        if query != slash { slash = query }
    }
    func set(_ new: String) { guard new != text else { return }; typed(new); revision += 1 }
}

/// "mcp__codex_apps__google_drive__upload_file: x" -> "Google Drive · upload file: x" (MCP tool names in plain words).
func jbPrettyTool(_ s: String) -> String {
    guard s.hasPrefix("mcp__") else { return s }
    let end = s.range(of: ": ")?.lowerBound ?? s.endIndex
    let parts = s[s.index(s.startIndex, offsetBy: 5)..<end].components(separatedBy: "__").filter { !$0.isEmpty }
    guard let tool = parts.last else { return s }
    let human = { (x: String) in x.replacingOccurrences(of: "_", with: " ") }
    let server = parts.count > 1 ? human(parts[parts.count - 2]).capitalized.replacingOccurrences(of: "Joebro", with: "JoeBro") : ""
    let head = server.isEmpty ? human(tool) : server + " · " + human(tool)
    return head + s[end...]
}
