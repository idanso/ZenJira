import Foundation

/// The coding session of an issue.
struct Session: Codable, Equatable {
    var worktree: String          // Orca's id for the workspace
    var agent: String             // "claude"
    var branch: String?
    var started = Date()
}

/// What the person chose the last time they started work on this kind of issue.
struct StartChoice: Codable, Equatable {
    var repo: String
    var agent: String
    var template: String
    var move = true
    var focus = true
    /// The agent's own command line in a terminal, or Orca's chat window.
    var terminal = true
    /// By agent, because each has its own. Nothing here means that the agent decides.
    var models: [String: String] = [:]
    var efforts: [String: String] = [:]

    var model: String {
        get { models[agent] ?? "" }
        set { models[agent] = newValue.isEmpty ? nil : newValue }
    }
    var effort: String {
        get { efforts[agent] ?? "" }
        set { efforts[agent] = newValue.isEmpty ? nil : newValue }
    }
    /// The same way of working, for a project where nothing was started yet.
    var elsewhere: StartChoice { var c = self; c.repo = ""; return c }
}
extension StartChoice {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(repo: try c.decode(String.self, forKey: .repo), agent: try c.decode(String.self, forKey: .agent), template: try c.decode(String.self, forKey: .template))
        move = try c.decodeIfPresent(Bool.self, forKey: .move) ?? true
        focus = try c.decodeIfPresent(Bool.self, forKey: .focus) ?? true
        terminal = try c.decodeIfPresent(Bool.self, forKey: .terminal) ?? true
        models = try c.decodeIfPresent([String: String].self, forKey: .models) ?? [:]
        efforts = try c.decodeIfPresent([String: String].self, forKey: .efforts) ?? [:]
    }
}

/// A model that an agent can run, and how hard it can be told to think.
struct AgentModel: Codable, Equatable, Identifiable {
    struct Effort: Codable, Equatable, Identifiable { var id: String; var name: String }
    var id: String
    var name: String
    var isDefault = false
    var efforts: [Effort]

    /// The levels an agent takes when nothing is known about the model.
    static func levels(_ agent: String) -> [Effort] {
        let names = ["none": "None", "minimal": "Minimal", "low": "Low", "medium": "Medium", "high": "High", "xhigh": "Extra high", "max": "Max"]
        let ids: [String]
        switch agent {
        case "claude": ids = ["low", "medium", "high", "xhigh", "max"]
        case "copilot": ids = ["none", "minimal", "low", "medium", "high", "xhigh", "max"]
        default: ids = ["low", "medium", "high"]
        }
        return ids.map { Effort(id: $0, name: names[$0] ?? $0) }
    }
    /// What can be chosen when Orca has no list. Claude Code knows these names in every version.
    static func usual(_ agent: String) -> [AgentModel] {
        agent == "claude" ? ["Fable", "Opus", "Sonnet", "Haiku"].map { AgentModel(id: $0.lowercased(), name: $0, efforts: levels(agent)) } : []
    }
}

/// A workspace in Orca and the agent in it.
struct AgentStatus: Equatable {
    enum State: Equatable { case working, needsYou, finished, idle }
    var worktree: String
    var agent: String
    var state: State
    var said: String
    var since: Date?
    var address: String?
    var orcaSession: String?
    /// Its place in Orca, which stays the same when the terminal gets a new address.
    var pane: String?
    /// The address of a running terminal. Orca leaves it out while the terminal is asleep, and gives chats another kind.
    var terminal: String? { address.flatMap { $0.hasPrefix("term_") ? $0 : nil } }
    var branch: String
    var keys: [String]            // Jira issues linked to the workspace in Orca

    static func name(_ agent: String) -> String {
        switch agent {
        case "claude": return "Claude Code"
        case "copilot": return "Copilot"
        case "codex": return "Codex"
        case "gemini": return "Gemini"
        case "": return "Agent"
        default: return agent.prefix(1).uppercased() + agent.dropFirst()
        }
    }
    var agentName: String { Self.name(agent) }

    init?(_ w: JSONValue) {
        guard let id = w["worktreeId"].string else { return nil }
        worktree = id
        branch = (w["branch"].string ?? "").replacingOccurrences(of: "refs/heads/", with: "")
        keys = w["linkedItems"].array.filter { $0["provider"].string == "jira" }.compactMap { $0["jiraIdentifier"].string }
        func rank(_ a: JSONValue) -> Int {
            switch a["state"].string { case "waiting", "blocked": return 2; case "working": return 1; default: return 0 }
        }
        func time(_ a: JSONValue) -> Double { (a["updatedAt"].raw as? NSNumber)?.doubleValue ?? 0 }
        // Orca may hold several agents. The one that needs the person counts, then the newest.
        let best = w["agents"].array.filter { !$0["parentPaneKey"].exists }.max { (rank($0), time($0)) < (rank($1), time($1)) }
        guard let a = best else { agent = ""; state = .idle; said = ""; return }
        agent = a["agentType"].string ?? ""
        switch a["state"].string {
        case "waiting", "blocked": state = .needsYou
        case "working": state = .working
        case "done": state = .finished
        default: state = .idle
        }
        said = (a["lastAssistantMessage"].string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        since = (a["stateStartedAt"].raw as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue / 1000) }
        address = a["address"].string
        orcaSession = a["orcaSessionId"].string
        pane = a["paneKey"].string
    }
}

/// Runs the `orca` command that comes with the Orca app.
struct Orca {
    enum Answer { case ok(JSONValue), failed(code: String, message: String), silent }
    struct Problem: Error, Equatable { var message: String; var code = "" }
    struct Repo: Equatable, Hashable, Identifiable { var id: String; var name: String; var base: String? }

    var run: (_ arguments: [String], _ timeout: TimeInterval) -> Answer
    var pause: (TimeInterval) -> Void = { Thread.sleep(forTimeInterval: $0) }

    static func command(at path: String) -> Orca {
        Orca(run: { arguments, timeout in
            guard let answer = Shell.run(path, arguments, timeout: timeout) else { return .silent }
            let json = JSONValue(data: answer.output)
            if json["ok"].bool == false || (answer.status != 0 && json["error"].exists) {
                return .failed(code: json["error"]["code"].string ?? "", message: json["error"]["message"].string ?? "")
            }
            return answer.status == 0 && json.exists ? .ok(json["result"].exists ? json["result"] : json) : .silent
        })
    }

    private func ask(_ arguments: [String], _ timeout: TimeInterval = 15) throws -> JSONValue {
        switch run(arguments + ["--json"], timeout) {
        case .ok(let json): return json
        case .failed(let code, let message):
            if code.contains("unavailable") || code.contains("not_running") { throw Problem(message: "Orca isn't running. Open it and try again.") }
            if code == "agent_prompt_blocked" { throw Problem(message: "The agent is showing a permission question. Answer it in Orca.") }
            let first = message.split(separator: "\n").first.map(String.init) ?? ""
            throw Problem(message: first.isEmpty ? "Orca couldn't do this." : "Orca: \(first)", code: code)
        case .silent: throw Problem(message: "Orca didn't answer. Open it and try again.")
        }
    }

    func repos() throws -> [Repo] {
        try ask(["repo", "list"])["repos"].array.compactMap { r in
            guard let id = r["id"].string, r["kind"].string != "folder" else { return nil }
            return Repo(id: id, name: r["displayName"].string ?? id, base: r["worktreeBaseRef"].string)
        }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// The agents that Orca can start on this Mac.
    func agents() throws -> [FieldInfo.Option] {
        try ask(["agent", "installed"], 30)["agents"].array.compactMap { a in a["id"].string.map { .init(id: $0, name: a["name"].string ?? AgentStatus.name($0)) } }
    }

    /// The models an agent offers with this person's account. The first time Orca has to ask the agent, which takes a while.
    func models(_ agent: String) throws -> [AgentModel] {
        try ask(["agent", "models", "--agent", agent], 100)["models"].array.compactMap { m in
            guard let id = m["id"].string, !id.isEmpty else { return nil }
            let efforts = m["effortsKnown"].bool == false ? AgentModel.levels(agent)
                : m["efforts"].array.compactMap { e in e["value"].string.map { .init(id: $0, name: e["label"].string ?? $0) } }
            return AgentModel(id: id, name: m["label"].string ?? id, isDefault: m["isDefault"].bool ?? false, efforts: efforts)
        }
    }

    /// How the agent runs. Orca takes an effort only together with a model.
    private static func way(_ terminal: Bool, _ model: String, _ effort: String) -> [String] {
        let model = model.trimmingCharacters(in: .whitespaces)
        return ["--surface", terminal ? "terminal" : "chat"] + (model.isEmpty ? [] : ["--model", model] + (effort.isEmpty ? [] : ["--effort", effort]))
    }

    func statuses() throws -> [AgentStatus] {
        try ask(["worktree", "ps", "--limit", "500"])["worktrees"].array.compactMap(AgentStatus.init)
    }

    /// What was said in a session. Falls back to the last answer, which Orca always knows.
    func conversation(_ status: AgentStatus) -> Conversation {
        guard let id = status.orcaSession, !id.isEmpty,
              let json = try? ask(["agent", "read", id.hasPrefix("orca_session_id:") ? id : "orca_session_id:" + id, "--limit", "100"], 20) else {
            return status.said.isEmpty ? Conversation() : Conversation(said: status.said, session: status.orcaSession)
        }
        return Conversation(json, said: status.said, session: id)
    }

    struct Start { var repo: String; var name: String; var branch: String; var agent: String; var prompt: String; var link: String; var focus: Bool
        var terminal = true; var model = ""; var effort = "" }

    /// Opens a new workspace with an agent that gets the prompt.
    func start(_ s: Start) throws -> Session {
        // A prompt that starts with a dash would be read as an option.
        let prompt = s.prompt.hasPrefix("-") ? "Task: " + s.prompt : s.prompt
        var arguments = ["worktree", "create", "--repo", "id:" + s.repo, "--name", s.name, "--branch", s.branch, "--no-parent",
                         "--agent", s.agent, "--prompt", prompt] + Self.way(s.terminal, s.model, s.effort)
        if s.focus { arguments.append("--activate") }
        let result: JSONValue
        do { result = try ask(arguments + ["--reference", s.link], 180) }
        catch let problem as Problem where problem.message.lowercased().contains("reference") || problem.message.lowercased().contains("jira") {
            // Orca only knows Jira issues once Jira is connected there. The session works without that link.
            result = try ask(arguments, 180)
        }
        guard let id = result["worktree"]["id"].string ?? result["launch"]["worktreeId"].string else {
            throw Problem(message: "Orca made the workspace but didn't say which one. Look for \(s.name) in Orca.")
        }
        let branch = result["worktree"]["branch"].string?.replacingOccurrences(of: "refs/heads/", with: "")
        return Session(worktree: id, agent: s.agent, branch: branch ?? s.branch)
    }

    /// Starts another agent in a workspace that exists.
    func startAgain(_ session: Session, agent: String, prompt: String, focus: Bool, terminal: Bool = true, model: String = "", effort: String = "") throws {
        let text = prompt.hasPrefix("-") ? "Task: " + prompt : prompt
        _ = try ask(["agent", "launch", "--agent", agent, "--worktree", "id:" + session.worktree, "--prompt", text] + Self.way(terminal, model, effort) + (focus ? ["--focus"] : []), 120)
    }

    /// Gives the agent a message. When its terminal is asleep, for example after Orca restarted, it is woken first.
    func reply(_ text: String, to status: AgentStatus, waking: () -> Void = {}) throws {
        if let handle = status.terminal {
            if try type(text, handle) { return }
        } else if let id = status.orcaSession ?? status.address {
            // Orca only takes this for a chat. It says so before anything is sent.
            if try chat(text, id) { return }
        } else if status.pane == nil {
            throw Problem(message: "This session can't take messages from here. Open it in Orca.")
        }
        // An agent that is working right now takes a message for later. Any other has to show its prompt.
        if let handle = terminal(of: status), try status.state == .working || ready(handle, 15), try type(text, handle) { return }
        waking()
        _ = try ask(["worktree", "activate", "--worktree", "id:" + status.worktree], 30)
        for _ in 0..<30 {
            if let handle = terminal(of: status) {
                // Without the agent this would be typed into a plain shell, so it has to show its prompt first.
                if try ready(handle, 45), try type(text, handle) { return }
                break
            }
            pause(1)
        }
        throw Problem(message: "The session is opening in Orca but isn't ready yet. Your message is still here: send it again in a moment.")
    }

    /// False when the terminal is gone. Nothing was typed then.
    private func type(_ text: String, _ handle: String) throws -> Bool {
        let arguments = ["terminal", "send", "--terminal", handle, "--text", text.hasPrefix("-") ? " " + text : text, "--enter"]
        do { return try ask(arguments, 30)["send"]["accepted"].bool ?? true }
        catch let problem as Problem where ["terminal_handle_stale", "terminal_gone", "terminal_exited", "terminal_not_writable"].contains(problem.code) { return false }
    }
    /// False when the agent runs in a terminal.
    private func chat(_ text: String, _ id: String) throws -> Bool {
        let arguments = ["agent", "send", id.hasPrefix("orca_session_id:") ? id : "orca_session_id:" + id, text.hasPrefix("-") ? " " + text : text]
        do { _ = try ask(arguments, 30); return true }
        catch let problem as Problem where problem.code == "agent_terminal_unsupported" { return false }
    }

    /// The terminal an agent runs in, when Orca didn't say it with the agent.
    func terminal(of status: AgentStatus) -> String? {
        guard let all = try? ask(["terminal", "list", "--worktree", "id:" + status.worktree])["terminals"].array else { return nil }
        let live = all.filter { $0["connected"].bool != false && $0["writable"].bool != false }
        if let pane = status.pane, let same = live.first(where: { "\($0["tabId"].string ?? ""):\($0["leafId"].string ?? "")" == pane || $0["recordedPaneKey"].string == pane }) { return same["handle"].string }
        // It may have come back in another place. Only one of its kind can be the right one.
        let kind = live.filter { $0["agentIdentity"].string == status.agent }
        return kind.count == 1 ? kind[0]["handle"].string : nil
    }

    /// Whether the agent shows its prompt within some seconds.
    private func ready(_ handle: String, _ seconds: Int) throws -> Bool {
        if case .ok(let json) = run(["terminal", "wait", "--terminal", handle, "--for", "tui-idle", "--timeout-ms", "\(seconds * 1000)", "--json"], TimeInterval(seconds + 10)) { return json["wait"]["satisfied"].bool ?? false }
        return false
    }

    func open(_ session: Session, _ status: AgentStatus?) throws {
        _ = try ask(["worktree", "activate", "--worktree", "id:" + session.worktree], 30)
        // Best effort: also show the right terminal.
        if let status, let handle = status.terminal ?? terminal(of: status) { _ = run(["terminal", "switch", "--terminal", handle, "--json"], 10) }
    }

    /// The Jira that Orca is connected to, to fill in the setup guide.
    func jira() -> (host: String, email: String)? {
        guard case .ok(let json) = run(["jira", "connection", "--json"], 8) else { return nil }
        let site = json["sites"].array.first { $0["authType"].string != "server" }
        guard let site, let host = JiraClient.host(in: site["siteUrl"].string ?? "") else { return nil }
        return (host, site["email"].string ?? json["viewer"]["email"].string ?? "")
    }
}

/// "ops-420-move-build-cache-to-object"
func branchName(_ key: String, _ summary: String) -> String {
    let words = summary.lowercased().folding(options: .diacriticInsensitive, locale: nil)
        .split { !($0.isASCII && ($0.isLetter || $0.isNumber)) }.map(String.init)
    var name = key.lowercased()
    for word in words { if name.count + word.count > 48 { break }; name += "-" + word }
    return name
}
