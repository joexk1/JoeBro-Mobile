import Foundation

// The agent registry covers research runs, chats doing direct work, and
// background tasks. The legacy briefing kind is decoded for filtering.
//
// NOTE: this mirrors the registry being added to the backend in parallel.
// Decoding is deliberately lenient — every field but `id` is optional — so a
// field named differently on the server degrades to a missing value instead of
// failing the whole list.

public enum JBAgentKind: String, Decodable, Sendable, CaseIterable {
    case research, chat, task, briefing, subagent, coding, unknown

    public init(from decoder: Decoder) throws {
        let raw = (try? String(from: decoder))?.lowercased() ?? ""
        self = JBAgentKind(rawValue: raw) ?? .unknown
    }

    public var label: String {
        switch self {
        case .research: "Research"
        case .chat: "Chat"
        case .task: "Task"
        case .briefing: "Briefing"
        case .subagent: "Subagent"
        case .coding: "Coding"
        case .unknown: "Agent"
        }
    }

    public var symbol: String {
        switch self {
        case .research: "magnifyingglass"
        case .chat: "bubble.left.and.bubble.right"
        case .task: "clock.arrow.circlepath"
        case .briefing: "sun.max.fill"
        case .subagent: "arrow.triangle.branch"
        case .coding: "chevron.left.forwardslash.chevron.right"
        case .unknown: "sparkles"
        }
    }
}

/// A question or menu a coding agent is showing (AskUserQuestion, a permission or trust prompt…),
/// read off its terminal by the backend and answered with POST …/answer.
public struct JBAgentPrompt: Decodable, Sendable, Hashable {
    public struct Option: Decodable, Sendable, Hashable {
        public let key: String
        public let label: String
        public let description: String
        public let freeform: Bool
        enum CodingKeys: String, CodingKey { case key, label, description, freeform }
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            key = (try? c.decode(String.self, forKey: .key)) ?? ""
            label = (try? c.decode(String.self, forKey: .label)) ?? ""
            description = (try? c.decode(String.self, forKey: .description)) ?? ""
            freeform = (try? c.decode(Bool.self, forKey: .freeform)) ?? false
        }
    }
    public let question: String
    public let header: String
    public let options: [Option]
    enum CodingKeys: String, CodingKey { case question, header, options }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        question = (try? c.decode(String.self, forKey: .question)) ?? ""
        header = (try? c.decode(String.self, forKey: .header)) ?? ""
        options = (try? c.decode([Option].self, forKey: .options)) ?? []
    }
}

public struct JBCodingModel: Decodable, Sendable, Hashable, Identifiable {
    public let id: String
    public let label: String
    public init(id: String, label: String? = nil) {
        self.id = id
        self.label = label?.isEmpty == false ? label! : (id.components(separatedBy: "/").last ?? id)
    }
    enum CodingKeys: String, CodingKey { case id, label }
    public init(from decoder: Decoder) throws {
        if let s = try? String(from: decoder) { self.init(id: s); return }
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let id = (try? c.decode(String.self, forKey: .id)) ?? ""
        let label = try? c.decode(String.self, forKey: .label)
        self.init(id: id, label: label)
    }
}

public struct JBAgentContext: Decodable, Sendable, Hashable {
    let used: Int?
    let window: Int?
}

public struct JBUsageWindow: Decodable, Sendable, Hashable {
    let used: Double?
    let resets: Double?
    enum CodingKeys: String, CodingKey { case used, resets }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let r = try? c.decode(Double.self, forKey: .resets)
        // A window whose reset time has passed has rolled over: nothing used yet, next reset unknown.
        let past = r.map { $0 < Date().timeIntervalSince1970 } ?? false
        used = past ? 0 : (try? c.decode(Double.self, forKey: .used))
        resets = past ? nil : r
    }
}

/// A message the backend holds for a busy coding agent; `id` is the message id the app sent it with.
public struct JBQueuedMessage: Decodable, Sendable, Hashable {
    public let id: String
    public let text: String
    public let images: Int
}

public struct JBPermissionMode: Decodable, Sendable, Hashable, Identifiable {
    public let id: String
    let label: String
}

public struct JBAgentRecord: Decodable, Identifiable, Sendable, Hashable {
    public let id: String
    public let kind: JBAgentKind?
    public let title: String?
    public let status: String?
    public let live: Bool?
    public let open: Bool?      // coding: still a conversation in its terminal (the backend's one rule)
    public let source: String?  // coding: claude | codex | opencode | agy
    public var hostUp: Bool? = nil
    public let host: String?    // coding: linked computer slug
    public let cwd: String?     // coding: working folder
    public let pinned: Bool?
    public var unread: Bool?
    public let model: String?
    public let availableModels: [JBCodingModel]?
    public var sidebarKept: Bool? = nil
    public var structured: Bool? = nil
    public var queued: [JBQueuedMessage]? = nil   // coding: messages the backend holds for the busy agent (T3 queue)
    public var messagesTotal: Int? = nil          // coding: full thread length when only the tail was sent
    public var effort: String? = nil
    public var effortOptions: [String]? = nil
    public var permission: String? = nil
    public var permissionModes: [JBPermissionMode]? = nil
    public var context: JBAgentContext? = nil
    public var limits: [String: JBUsageWindow]? = nil
    public var limited: Bool? = nil
    public var lastWork: String? = nil
    public var pinOrder: Double? = nil
    public var providerSessionID: String? = nil
    public var slashCommands: [String]? = nil
    public var taskTitle: String? = nil       // what the session is about (harness title, else the first thing asked)
    public var folder: String? = nil
    public var claudeProfile: String? = nil
    public let progress: String?
    public let result: String?
    public let error: String?
    public let sessionID: String?
    public let parentID: String?
    public let createdAt: String?
    public let startedAt: String?
    public let finishedAt: String?
    public let resultChars: Int?
    public let resultTruncated: Bool?
    public let sourceCount: Int?
    public let sources: [JBResearchSource]?
    public let cancelRequested: Bool?
    public let messages: [JBAgentMessage]?
    public var prompt: JBAgentPrompt?    // coding: the question / menu on its screen while it waits on you

    /// Agent-mode chats do not create a registry row unless they are a spawned
    /// background run. Surface those sessions in All without inventing a run.
    public init(agentModeSession session: JBSession, kind sessionKind: JBAgentKind = .chat) {
        id = "session:" + session.id
        kind = sessionKind
        title = session.name
        status = "idle"; live = nil; open = nil
        source = nil; host = nil; cwd = nil
        pinned = nil; unread = nil
        model = session.model
        availableModels = nil
        progress = nil
        result = nil
        error = nil
        sessionID = session.id
        parentID = nil
        createdAt = session.createdAt
        startedAt = nil
        finishedAt = nil
        resultChars = nil
        resultTruncated = nil
        sourceCount = nil
        sources = nil
        cancelRequested = nil
        messages = nil
    }

    /// Local chat streaming state can be newer than a completed registry row.
    public init(copying original: JBAgentRecord, localStatus: String) {
        id = original.id
        kind = original.kind
        title = original.title
        status = localStatus; live = nil; open = original.open
        source = original.source; host = original.host; hostUp = original.hostUp; cwd = original.cwd
        pinned = original.pinned; unread = original.unread
        model = original.model
        availableModels = original.availableModels
        progress = localStatus == "running" ? "Working in Chats" : original.progress
        result = original.result
        error = original.error
        sessionID = original.sessionID
        parentID = original.parentID
        createdAt = original.createdAt
        startedAt = original.startedAt
        finishedAt = original.finishedAt
        resultChars = original.resultChars
        resultTruncated = original.resultTruncated
        sourceCount = original.sourceCount
        sources = original.sources
        cancelRequested = original.cancelRequested
        messages = original.messages
        prompt = original.prompt
        sidebarKept = original.sidebarKept
        structured = original.structured
        queued = original.queued
        messagesTotal = original.messagesTotal
        effort = original.effort
        effortOptions = original.effortOptions
        permission = original.permission
        permissionModes = original.permissionModes
        context = original.context
        limits = original.limits
        limited = original.limited
        lastWork = original.lastWork
        pinOrder = original.pinOrder
        providerSessionID = original.providerSessionID
        slashCommands = original.slashCommands
        taskTitle = original.taskTitle
        folder = original.folder
        claudeProfile = original.claudeProfile
    }

    enum CodingKeys: String, CodingKey {
        case hostUp = "host_up"
        case id, kind, title, status, live, open, source, host, cwd, pinned, unread, model, progress, result, error, messages, prompt
        case availableModels = "available_models"
        case structured, queued, effort, permission, context, limits, messagesTotal = "messages_total"
        case effortOptions = "effort_options", sidebarKept = "sidebar_kept"
        case permissionModes = "permission_modes"
        case limited, lastWork = "last_work", pinOrder = "pin_order"
        case providerSessionID = "provider_session_id", slashCommands = "slash_commands"
        case taskTitle = "task_title", folder, claudeProfile = "claude_profile"
        case parentID = "parent_id", sessionID = "session_id", createdAt = "created_at", startedAt = "started_at", finishedAt = "finished_at"
        case resultChars = "result_chars", resultTruncated = "result_truncated", cancelRequested = "cancel_requested"
        case sourceCount = "source_count", sources
    }

    public init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? box.decode(String.self, forKey: .id))
            ?? (try? box.decode(Int.self, forKey: .id)).map(String.init) ?? UUID().uuidString
        kind = try? box.decode(JBAgentKind.self, forKey: .kind)
        title = try? box.decode(String.self, forKey: .title)
        status = try? box.decode(String.self, forKey: .status)
        live = try? box.decode(Bool.self, forKey: .live)
        open = try? box.decode(Bool.self, forKey: .open)
        source = try? box.decode(String.self, forKey: .source)
        host = try? box.decode(String.self, forKey: .host)
        hostUp = try? box.decode(Bool.self, forKey: .hostUp)
        cwd = try? box.decode(String.self, forKey: .cwd)
        pinned = try? box.decode(Bool.self, forKey: .pinned)
        unread = try? box.decode(Bool.self, forKey: .unread)
        model = try? box.decode(String.self, forKey: .model)
        availableModels = try? box.decode([JBCodingModel].self, forKey: .availableModels)
        progress = try? box.decode(String.self, forKey: .progress)
        result = try? box.decode(String.self, forKey: .result)
        error = try? box.decode(String.self, forKey: .error)
        sessionID = try? box.decode(String.self, forKey: .sessionID)
        let parent = (try? box.decode(String.self, forKey: .parentID))
            ?? (try? box.decode(Int.self, forKey: .parentID)).map(String.init)
        parentID = parent?.isEmpty == false ? parent : nil
        createdAt = try? box.decode(String.self, forKey: .createdAt)
        startedAt = try? box.decode(String.self, forKey: .startedAt)
        finishedAt = try? box.decode(String.self, forKey: .finishedAt)
        resultChars = try? box.decode(Int.self, forKey: .resultChars)
        resultTruncated = try? box.decode(Bool.self, forKey: .resultTruncated)
        sourceCount = try? box.decode(Int.self, forKey: .sourceCount)
        sources = try? box.decode([JBResearchSource].self, forKey: .sources)
        cancelRequested = try? box.decode(Bool.self, forKey: .cancelRequested)
        messages = try? box.decode([JBAgentMessage].self, forKey: .messages)
        prompt = try? box.decode(JBAgentPrompt.self, forKey: .prompt)
        sidebarKept = try? box.decode(Bool.self, forKey: .sidebarKept)
        structured = try? box.decode(Bool.self, forKey: .structured)
        queued = try? box.decode([JBQueuedMessage].self, forKey: .queued)
        messagesTotal = try? box.decode(Int.self, forKey: .messagesTotal)
        effort = try? box.decode(String.self, forKey: .effort)
        effortOptions = try? box.decode([String].self, forKey: .effortOptions)
        permission = try? box.decode(String.self, forKey: .permission)
        permissionModes = try? box.decode([JBPermissionMode].self, forKey: .permissionModes)
        context = try? box.decode(JBAgentContext.self, forKey: .context)
        limits = try? box.decode([String: JBUsageWindow].self, forKey: .limits)
        limited = try? box.decode(Bool.self, forKey: .limited)
        lastWork = (try? box.decode(String.self, forKey: .lastWork))
            ?? (try? box.decode(Double.self, forKey: .lastWork)).map { String(format: "%015.3f", $0) }
        pinOrder = try? box.decode(Double.self, forKey: .pinOrder)
        providerSessionID = try? box.decode(String.self, forKey: .providerSessionID)
        slashCommands = try? box.decode([String].self, forKey: .slashCommands)
        taskTitle = try? box.decode(String.self, forKey: .taskTitle)
        folder = try? box.decode(String.self, forKey: .folder)
        claudeProfile = try? box.decode(String.self, forKey: .claudeProfile)
    }

    /// Stopped by a usage limit or an error (the harness's own words in `progress`): never a done tick.
    public var isLimited: Bool {
        !isLive && (limited == true || status == "limited" || (progress ?? "").hasPrefix("⚠"))
    }
    /// What it's doing right now: last tool call, the question it waits on, or how it ended.
    public var activity: String {
        var p = (progress ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if p.hasPrefix("Needs you — ") { p = String(p.dropFirst("Needs you — ".count)) }
        if p.hasPrefix("⚠ ") { p = String(p.dropFirst(2)) }
        if status == "waiting" { return p.isEmpty ? "Waiting for you" : p }
        if isLive { return p.isEmpty || p == host ? "Thinking…" : jbPrettyTool(p) }
        if isLimited { return Self.friendlyError(p) }
        // Not working: where it is (quiet metadata, like a mail list), not its last raw line.
        var meta = [folder ?? URL(fileURLWithPath: cwd ?? "").lastPathComponent]
        if Flavor.isPersonal, let pr = claudeProfile, !pr.isEmpty { meta.append(pr.capitalized) }
        let m = meta.filter { !$0.isEmpty && $0 != "/" }.joined(separator: " · ")
        return m.isEmpty ? (p.isEmpty ? "Done" : p) : m
    }

    /// The project it works in (its folder): rows are grouped under it, so rows don't repeat it.
    public var project: String {
        let f = folder ?? URL(fileURLWithPath: cwd ?? "").lastPathComponent
        return f.isEmpty || f == "/" ? "Other" : f
    }
    /// Only something worth reading under the title: what it's doing, what it needs, or a recent stop.
    public var detailLine: String? {
        if status == "waiting" || isLive { return activity }
        if isLimited { return activity }
        return nil
    }

    /// Harness errors in plain words.
    static func friendlyError(_ s: String) -> String {
        let l = s.lowercased()
        if ["rate_limit", "rate limit", "usage limit", "usage_limit", "hit your", "quota"].contains(where: l.contains) { return "Usage limit reached" }
        if l.contains("timed out") { return "Timed out" }
        if ["sign in", "signed in", "log in", "logged in", "login", "not authenticated"].contains(where: l.contains) { return "Needs signing in" }
        if l.contains("still open in another codex") { return "Open in a terminal" }
        // Its last line was a message or a reply, not an error: say only that it stopped.
        return s.isEmpty || s.hasPrefix("›") || s.hasPrefix("✓") ? "Stopped" : s
    }

    /// "now", "4m", "2h", "3d", or a date: when it last did anything.
    public var lastWorkAgo: String {
        guard let t = Double(lastWork ?? ""), t > 0 else { return "" }
        let s = Date().timeIntervalSince1970 - t
        if s < 60 { return "now" }
        if s < 3600 { return "\(Int(s / 60))m" }
        if s < 86400 { return "\(Int(s / 3600))h" }
        if s < 7 * 86400 { return "\(Int(s / 86400))d" }
        return Date(timeIntervalSince1970: t).formatted(.dateTime.day().month(.abbreviated))
    }

    /// "Active" on the Agents page: running, or a coding agent still open in its terminal,
    /// so its Coding count always matches the coding agents in Chats (and on the Mac).
    public var isActive: Bool { isLive || (kind == .coding && parentID == nil && (open == true || status == "waiting")) }

    /// A run of the phone agent itself: its own chat, or one of its scheduled tasks.
    public var isMainAgent: Bool { sessionID == Flavor.mainSessionID || sessionID?.hasPrefix("task_session_ptask_") == true }
    public var displayTitle: String {
        let name = (title?.isEmpty == false ? title : nil) ?? "Untitled agent"
        return Flavor.isPersonal && isMainAgent ? Flavor.mainAgentName + " · " + name : name
    }
    /// Harness slug for a coding agent ("claude", "codex", "opencode", "agy"), works even on older backends.
    public var harness: String {
        if let s = source, !s.isEmpty { return s.lowercased() }
        let parts = id.split(separator: ":")
        if parts.first == "code", parts.count >= 3 { return String(parts[2]).lowercased() }
        let t = (title ?? "").lowercased()
        if t.hasPrefix("claude") { return "claude" }
        if t.hasPrefix("codex") { return "codex" }
        if t.hasPrefix("opencode") { return "opencode" }
        if t.hasPrefix("agy") || t.hasPrefix("antigravity") { return "agy" }
        return ""
    }
    public var isSessionOnly: Bool { id.hasPrefix("session:") }
    public var isLive: Bool {
        guard hostUp != false, limited != true,
              !["limited", "done", "ended", "idle", "failed", "stale", "cancelled", "completed"].contains(status ?? "") else { return false }
        return live ?? ["running", "queued", "working", "waiting", "needs_approval"].contains(status ?? "")
    }
    public var failed: Bool { ["error", "failed"].contains(status ?? "") }
}

public struct JBAgentMessage: Decodable, Sendable, Hashable {
    public let role: String
    public let content: String
    public let createdAt: String?
    public var messageID: String? = nil
    public var tool: [String: String]? = nil
    public var images: [String]? = nil

    public init(role: String, content: String, createdAt: String? = nil) {
        self.role = role
        self.content = content
        self.createdAt = createdAt
    }

    enum CodingKeys: String, CodingKey {
        case role, content, tool, images
        case messageID = "message_id"
        case createdAt = "created_at"
    }

    /// Lenient: a tool field that isn't a string (a number, a list) must not drop the whole transcript.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        role = (try? c.decode(String.self, forKey: .role)) ?? ""
        content = (try? c.decode(String.self, forKey: .content)) ?? ""
        createdAt = try? c.decode(String.self, forKey: .createdAt)
        messageID = try? c.decode(String.self, forKey: .messageID)
        images = try? c.decode([String].self, forKey: .images)
        if let raw = try? c.decode([String: JBJSON].self, forKey: .tool) {
            var out: [String: String] = [:]
            for (k, v) in raw {
                switch v {
                case .string(let s): out[k] = s
                case .number(let n): out[k] = n == n.rounded() ? String(Int(n)) : String(n)
                case .bool(let b): out[k] = b ? "true" : "false"
                case .array(let a): out[k] = a.compactMap(\.stringValue).joined(separator: "\n")
                default: break
                }
            }
            tool = out
        }
    }
}

extension JoeBroAPI {
    // The backend wraps these in an envelope: {"ok", "agents"} or {"ok", "agent"}.
    private struct AgentsEnvelope: Decodable {
        let agents: [JBAgentRecord]?
        var activeTurns: [String]? = nil
        /// Also tolerates a bare array, which earlier builds returned.
        init(from decoder: Decoder) throws {
            if let list = try? [JBAgentRecord](from: decoder) { agents = list; return }
            let box = try decoder.container(keyedBy: CodingKeys.self)
            agents = try? box.decode([JBAgentRecord].self, forKey: .agents)
            activeTurns = try? box.decode([String].self, forKey: .activeTurns)
        }
        enum CodingKeys: String, CodingKey { case agents, activeTurns = "active_turns" }
    }
    private struct AgentEnvelope: Decodable { let agent: JBAgentRecord }

    /// Every agent in the registry, newest first.
    public func agentRegistry() async throws -> [JBAgentRecord] {
        // include=coding: Claude Code / Codex / OpenCode sessions on your linked computers,
        // reported by the harness hooks, listed alongside JoeBro's own agents.
        try await fetch(AgentsEnvelope.self, "api/agents", query: [URLQueryItem(name: "include", value: "coding")]).agents ?? []
    }

    /// Registry plus the chat turns the server is still streaming (nil on older backends).
    public func agentSnapshot() async throws -> (agents: [JBAgentRecord], activeTurns: [String]?) {
        let env = try await fetch(AgentsEnvelope.self, "api/agents", query: [URLQueryItem(name: "include", value: "coding")])
        return (env.agents ?? [], env.activeTurns)
    }

    /// One agent with its full result text, rather than the list's preview.
    public func agentDetail(id: String) async throws -> JBAgentRecord {
        try await fetch(AgentEnvelope.self, "api/agents/\(segment(id))").agent
    }

    public func cancelAgent(id: String) async throws {
        _ = try await send(OK.self, "api/agents/\(segment(id))/cancel")
    }

    public func codingPin(id: String, pinned: Bool) async throws {
        _ = try await send(OK.self, "api/coding-agents/\(segment(id))/pin", json: ["pinned": pinned])
    }

    public func codingDelete(id: String) async throws {
        _ = try await send(OK.self, "api/coding-agents/\(segment(id))/delete", json: [:])
    }

}
