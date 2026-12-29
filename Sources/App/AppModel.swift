#if canImport(AppKit)
import AppKit
import SwiftUI

/// Everything the windows show, and everything they can do.
@MainActor
final class AppModel: ObservableObject {
    enum Sheet: Identifiable, Equatable {
        case view(SavedView, isNew: Bool), start(String), move(String, Transition, suggestion: String?)
        var id: String {
            switch self {
            case .view(let v, _): return "view-" + v.id
            case .start(let key): return "start-" + key
            case .move(let key, let t, _): return "move-\(key)-\(t.id)"
            }
        }
    }
    struct Toast: Equatable { var id = UUID(); var text: String; var undo = false }

    let store: Store
    let notifier = Notifier()

    @Published private(set) var state = AppState()
    @Published private(set) var client: JiraClient?
    @Published private(set) var vocabulary = JiraClient.Vocabulary()
    @Published private(set) var lists: [String: [IssueSummary]] = [:]
    @Published private(set) var listProblems: [String: String] = [:]
    @Published private(set) var children: [String: [IssueSummary]] = [:]
    @Published private(set) var issues: [String: Issue] = [:]
    @Published private(set) var issueProblems: [String: String] = [:]
    @Published private(set) var agents: [String: AgentStatus] = [:]
    /// What was said in the sessions of the issues that were open.
    @Published private(set) var talks: [String: Conversation] = [:]
    /// The comment that is being changed, for each issue. It stays until it is saved, so nothing gets lost.
    struct CommentEdit: Equatable { var id: String; var text: String; var people: [String: String]; var old: String; var changed: Bool { text != old } }
    @Published var edits: [String: CommentEdit] = [:]
    /// When each open issue was looked at before this time.
    @Published private(set) var seenBefore: [String: Date] = [:]
    /// Issues whose agent fills the window.
    @Published var full: Set<String> = []
    /// What is being typed to the agents.
    @Published var messages: [String: String] = [:]
    /// Goes up when something was put in a comment box, so the page moves there.
    @Published private(set) var toComment = 0
    @Published private(set) var needs: [NeedsYou] = []
    let shelf: Shelf
    private var nextSweep = Date().addingTimeInterval(3600)
    @Published private(set) var models: [String: [AgentModel]] = [:]
    @Published private(set) var readingModels: Set<String> = []
    private var askedModels: Set<String> = []
    @Published private(set) var busy: Set<String> = []
    @Published private(set) var lastRefresh: Date?
    @Published var tab: String?                  // an issue key, or nil for Home
    @Published var viewID: String?
    @Published var sheet: Sheet?
    @Published var toast: Toast?
    @Published var guide = false
    @Published var settingsShown = false
    @Published var drafts: [String: String] = [:]

    @Published private(set) var agentSetups: [AgentSetup.Status] = []
    @Published private(set) var release: Release?
    @Published private(set) var updating = false
    @Published private(set) var updateProblem: String?

    private var mentions: [JiraClient.Mention] = []
    private var seenMentions: Set<String>?
    private var seenNeeds: Set<String>?
    private var undoChange: (() async throws -> Void)?
    private var cache: Store.Cache
    private var timer: Timer?
    private var watcher: DispatchSourceFileSystemObject?
    private var nextLists = Date.distantPast, nextAgents = Date.distantPast, nextMentions = Date.distantPast, nextUpdate = Date.distantPast
    private var pausedUntil = Date.distantPast
    private var answering: Set<String> = []
    private var updater: Process?

    /// Set by the app delegate.
    var showWindow: () -> Void = {}
    var needsChanged: (Int) -> Void = { _ in }
    var shortcutChanged: () -> Bool = { true }

    var settings: Settings { state.settings }
    var connected: Bool { client != nil }
    let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    /// Set by install.sh. Only then can the app rebuild itself.
    let builtHere = Bundle.main.object(forInfoDictionaryKey: "BuiltOnThisMac") as? Bool ?? false

    init(store: Store) {
        self.store = store
        cache = store.readCache()
        lists = cache.lists
        vocabulary = cache.vocabulary
        models = cache.models ?? [:]
        state = (try? store.read()) ?? AppState()
        // In Caches, which macOS may empty and Time Machine leaves out.
        let own = ProcessInfo.processInfo.environment["ZENJIRA_HOME"] != nil ? store.directory : FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("io.github.idanso.zenjira")
        shelf = Shelf(store: FileStore(directory: own.appendingPathComponent("files")))
        if let site = state.site, let token = Keychain.token(for: site.host) { client = JiraClient(site: site, token: token) }
        guide = client == nil || !UserDefaults.standard.bool(forKey: "guideDone")
        viewID = state.views.first?.id
        shelf.client = { [weak self] in self?.client }
        notifier.open = { [weak self] key in self?.open(key) }
    }

    func start() {
        watchFile()
        recount()
        timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in Task { @MainActor in self?.tick() } }
        timer?.tolerance = 1
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.nextLists = Date().addingTimeInterval(5); self?.nextMentions = Date().addingTimeInterval(8) }
        }
        tick()
        // The issues that were open last time are ready when the person gets to them.
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
            guard let self else { return }
            for key in state.tabs.prefix(5) where issues[key] == nil { load(key) }
        }
    }

    private func tick() {
        let now = Date()
        if now >= nextSweep { nextSweep = now.addingTimeInterval(3600); shelf.sweep() }
        if settings.checkForUpdates, now >= nextUpdate { nextUpdate = now.addingTimeInterval(6 * 3600); lookForUpdate() }
        if now >= nextAgents { nextAgents = now.addingTimeInterval(state.sessions.isEmpty && agents.isEmpty ? 60 : NSApp.isActive ? 10 : 30); checkAgents() }
        guard connected, now >= pausedUntil else { return }
        if now >= nextLists { nextLists = now.addingTimeInterval(TimeInterval(max(60, settings.intervalSeconds))); refreshLists() }
        if now >= nextMentions { nextMentions = now.addingTimeInterval(300); checkMentions() }
        answerAgents()
    }

    func refresh() {
        nextLists = .distantPast; nextAgents = .distantPast; nextMentions = .distantPast; pausedUntil = .distantPast
        children = [:]
        if let tab { load(tab) }
        tick()
    }

    // MARK: Saving

    @discardableResult
    func edit<T>(_ change: (inout AppState) -> T) -> T? {
        do {
            let result = try store.edit(change)
            reread()
            return result
        } catch { say("Couldn't save: \(error.localizedDescription)"); return nil }
    }

    private func reread() {
        guard let new = try? store.read() else { return }
        state = new
        recount()
    }

    /// Notices what the MCP server writes.
    private func watchFile() {
        let fd = Darwin.open(store.directory.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: .write, queue: .main)
        source.setEventHandler { [weak self] in Task { @MainActor in self?.reread(); self?.answerAgents() } }
        source.setCancelHandler { Darwin.close(fd) }
        source.resume()
        watcher = source
    }

    private func saveCache() { cache.lists = lists; cache.vocabulary = vocabulary; store.save(cache) }

    func say(_ text: String, undo: Bool = false) {
        let new = Toast(text: text, undo: undo)
        toast = new
        DispatchQueue.main.asyncAfter(deadline: .now() + (undo ? 8 : 5)) { [weak self] in if self?.toast == new { self?.toast = nil } }
    }

    static func message(_ error: Error) -> String {
        switch error {
        case let e as JiraError: return e.message
        case let e as Orca.Problem: return e.message
        case FieldInfo.Problem.message(let m): return m
        case let e as ConfigError: return e.message
        default: return error.localizedDescription
        }
    }

    private func work(_ id: String, _ body: @escaping () async throws -> Void, failed: ((String) -> Void)? = nil) {
        guard !busy.contains(id) else { return }
        busy.insert(id)
        Task { @MainActor in
            do { try await body() } catch {
                if case JiraError.busy(let wait) = error { pausedUntil = Date().addingTimeInterval(wait) }
                let text = Self.message(error)
                if let failed { failed(text) } else { say(text) }
            }
            busy.remove(id)
        }
    }

    // MARK: Connecting

    /// Returns what went wrong, or nil.
    func connect(site text: String, email: String, token: String) async -> String? {
        guard let host = JiraClient.host(in: text) else { return "Paste a link to your Jira, like acme.atlassian.net." }
        let token = token.trimmingCharacters(in: .whitespacesAndNewlines), email = email.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            let site = try await JiraClient.connect(host: host, email: email, token: token)
            guard Keychain.save(token, for: host) else { return "The Keychain refused to save the token." }
            let new = JiraClient(site: site, token: token)
            let sameSite = state.site?.host == host
            edit { s in
                s.site = site
                if !sameSite { s.settings.doneStatuses = []; s.settings.featureTypes = [] }
                if s.views.isEmpty { s.views = SavedView.starters() }
            }
            if viewID == nil { viewID = state.views.first?.id }
            client = new
            if let words = try? await new.vocabulary() {
                vocabulary = words
                edit { s in
                    if s.settings.doneStatuses.isEmpty { s.settings.doneStatuses = words.likelyDone }
                    if s.settings.featureTypes.isEmpty { s.settings.featureTypes = words.likelyFeatures }
                }
            }
            refresh()
            return nil
        } catch { return Self.message(error) }
    }

    func disconnect() {
        if let host = state.site?.host { Keychain.remove(host) }
        client = nil
        shelf.clear()
        issues = [:]; lists = [:]; children = [:]; mentions = []; tab = nil
        edit { $0.site = nil; $0.texts = [:] }
        saveCache()
        settingsShown = false
        guide = true
    }

    func finishGuide() {
        UserDefaults.standard.set(true, forKey: "guideDone")
        guide = false
        refresh()
    }

    // MARK: Views

    var view: SavedView? { state.views.first { $0.id == viewID } ?? state.views.first }

    func refreshLists() {
        guard let client else { return }
        for view in state.views { load(view, client) }
        if vocabulary.types.isEmpty { Task { if let v = try? await client.vocabulary() { vocabulary = v; saveCache() } } }
    }

    private func load(_ view: SavedView, _ client: JiraClient) {
        let query = view.query(settings)
        guard !query.isEmpty else { lists[view.id] = []; return }
        work("list-" + view.id) { [self] in
            let new = try await client.search(query, limit: 500)
            // Changed while Jira was answering: read it again instead of showing the old result.
            guard let current = state.views.first(where: { $0.id == view.id }) else { return }
            guard current.query(settings) == query else { nextLists = .distantPast; return }
            let old = lists[view.id]
            lists[view.id] = new
            listProblems[view.id] = nil
            lastRefresh = Date()
            saveCache()
            recount()
            if let old { notifier.show(view.changes(from: old, to: new)) }
            if view.tree { inside(new.map(\.key)) }
        } failed: { [self] text in listProblems[view.id] = text }
    }

    /// Reads what is inside features or epics.
    func inside(_ keys: [String]) {
        guard let client else { return }
        let new = keys.filter { children[$0] == nil }
        guard !new.isEmpty else { return }
        work("inside-" + new[0]) { [self] in
            let found = try await client.children(of: new)
            for key in new { children[key] = found[key] ?? [] }
        }
    }

    func save(_ view: SavedView) {
        let new = !state.views.contains { $0.id == view.id }
        edit { s in if let i = s.views.firstIndex(where: { $0.id == view.id }) { s.views[i] = view } else { s.views.append(view) } }
        if !view.alerts.isEmpty { notifier.requestPermission() }
        lists[view.id] = nil
        if new { viewID = view.id; tab = nil }
        if let client { load(view, client) }
    }

    /// Changes only how a view looks, so Jira doesn't have to be asked again.
    func arrange(_ view: SavedView, _ change: (inout SavedView) -> Void) {
        edit { s in
            guard let i = s.views.firstIndex(where: { $0.id == view.id }) else { return }
            change(&s.views[i])
        }
    }

    func delete(_ view: SavedView) {
        let place = state.views.firstIndex { $0.id == view.id } ?? 0
        edit { s in s.views.removeAll { $0.id == view.id } }
        if viewID == view.id { viewID = state.views.first?.id }
        undoChange = { [self] in edit { s in s.views.insert(view, at: min(place, s.views.count)) }; viewID = view.id }
        say("Deleted the view \(view.name)", undo: true)
    }

    func shift(_ view: SavedView, by n: Int) {
        edit { s in
            guard let i = s.views.firstIndex(where: { $0.id == view.id }), s.views.indices.contains(i + n) else { return }
            s.views.swapAt(i, i + n)
        }
    }

    /// For the live preview.
    func preview(_ view: SavedView) async -> Result<[IssueSummary], JiraError> {
        guard let client else { return .failure(.badToken) }
        let query = view.query(settings)
        guard !query.isEmpty else { return .success([]) }
        do { return .success(try await client.search(query, limit: 50)) } catch { return .failure(error as? JiraError ?? .offline) }
    }

    // MARK: Tabs

    func title(_ key: String) -> String { issues[key]?.summary.summary ?? summary(key)?.summary ?? key }
    func summary(_ key: String) -> IssueSummary? {
        if let known = issues[key]?.summary { return known }
        for list in lists.values { if let found = list.first(where: { $0.key == key }) { return found } }
        for list in children.values { if let found = list.first(where: { $0.key == key }) { return found } }
        return nil
    }
    /// Everything known by name, for the switcher.
    var known: [IssueSummary] {
        var seen = Set<String>()
        let tabs = state.tabs.compactMap(summary), listed = state.views.flatMap { lists[$0.id] ?? [] }
        return (tabs + listed + children.values.flatMap { $0 }).filter { seen.insert($0.key).inserted }
    }

    func open(_ key: String) {
        if !state.tabs.contains(key) { edit { $0.tabs.append(key) } }
        tab = key
        settingsShown = false
        load(key)
        showWindow()
    }

    func close(_ key: String) {
        guard let i = state.tabs.firstIndex(of: key) else { return }
        edit { $0.tabs.removeAll { $0 == key } }
        // A finished issue isn't needed again soon. Files of the others stay for a while.
        if let issue = issues[key], issue.summary.isDone(settings) { shelf.forget(issue.files) }
        issues[key] = nil
        talks[key] = nil; full.remove(key); edits[key] = nil
        if tab == key { tab = state.tabs.indices.contains(i) ? state.tabs[i] : state.tabs.last }
    }

    func select(_ number: Int) {
        if number == 0 { tab = nil; settingsShown = false }
        else if state.tabs.indices.contains(number - 1) { open(state.tabs[number - 1]) }
    }

    // MARK: One issue

    func load(_ key: String) {
        guard let client else { return }
        work("issue-" + key) { [self] in
            var issue = try await client.issue(key)
            guard state.tabs.contains(key) else { return }
            issue.keep(issues[key])
            issues[key] = issue
            shelf.prepare(issue)
            issueProblems[key] = nil
            if state.sessions[key] != nil { remember(issue) }
        } failed: { [self] text in issueProblems[key] = text }
    }

    func loadOlder(_ key: String) {
        guard let client, let count = issues[key]?.comments.count else { return }
        work("older-" + key) { [self] in
            let more = try await client.olderComments(key, after: count)
            issues[key]?.add(more)
            // Nothing more came, so some of the counted ones are hidden from this person.
            if more.isEmpty { issues[key]?.commentCount = count }
            if let issue = issues[key] { shelf.prepare(issue) }
        } failed: { [self] text in say(text) }
    }

    /// The issue is on the screen now. What came since the last time is marked as new.
    func look(_ key: String) {
        seenBefore[key] = state.seen[key]
        lookAway(key)
    }
    func lookAway(_ key: String) { edit { $0.seen[key] = Date() } }
    func isNew(_ comment: Comment, _ key: String) -> Bool {
        guard let before = seenBefore[key] else { return false }
        return comment.date > before && comment.authorID != client?.site.accountID
    }

    private func remember(_ issue: Issue) {
        guard let client else { return }
        let text = issue.text(link: client.site.link(issue.key))
        edit { $0.texts[issue.key] = .init(text: text, read: Date()); $0.asked[issue.key] = nil }
    }

    func link(_ key: String) -> URL? { client.flatMap { URL(string: $0.site.link(key)) } }

    /// Makes a change in Jira, then reads the issue again.
    private func change(_ key: String, _ said: String?, undo: ((JiraClient) async throws -> Void)? = nil, _ body: @escaping (JiraClient) async throws -> Void) {
        guard let client else { return }
        work("change-" + key) { [self] in
            try await body(client)
            if let said {
                if let undo { undoChange = { [self] in try await undo(client); await again(key) } }
                say(said, undo: undo != nil)
            }
            await again(key)
        }
    }
    private func again(_ key: String) async {
        if let client, var new = try? await client.issue(key) { new.keep(issues[key]); issues[key] = new; shelf.prepare(new); replace(new.summary) }
        nextLists = min(nextLists, Date().addingTimeInterval(4))
    }
    private func replace(_ s: IssueSummary) {
        for (id, list) in lists { if let i = list.firstIndex(where: { $0.key == s.key }) { lists[id]![i] = s } }
    }

    func undo() {
        guard let change = undoChange else { return }
        undoChange = nil
        toast = nil
        work("undo") { try await change() }
    }

    func set(_ key: String, _ field: FieldInfo, _ input: [String]) {
        do {
            let value = try field.payload(input), before = field.restore
            change(key, "Changed \(field.name)", undo: { try await $0.set(key, field.id, before) }) { try await $0.set(key, field.id, value) }
        } catch { say(Self.message(error)) }
    }

    func rename(_ key: String, _ title: String) {
        let new = title.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " ")
        guard !new.isEmpty, let old = issues[key]?.summary.summary, old != new else { return }
        change(key, "Changed the title", undo: { try await $0.set(key, "summary", old) }) { try await $0.set(key, "summary", new) }
    }

    func describe(_ key: String, _ markdown: String) {
        guard let old = issues[key]?.description, old.markdown != markdown else { return }
        let before: Any = old.isEmpty ? NSNull() : old.adf, new = Document(markdown: markdown)
        change(key, "Changed the description", undo: { try await $0.set(key, "description", before) }) {
            try await $0.set(key, "description", new.isEmpty ? NSNull() : new.adf as Any)
        }
    }

    /// Asks only when the step needs something that the issue doesn't have yet.
    func move(_ key: String, _ step: Transition, values: [String: [String]]? = nil, suggestion: String? = nil) {
        if values == nil, !step.missing.isEmpty {
            if let hard = step.missing.first(where: { $0.kind == .readOnly }) {
                let why = "\(hard.name) is needed first, and it can only be filled in Jira."
                settle(suggestion, .failed, why)
                return say(why)
            }
            sheet = .move(key, step, suggestion: suggestion); return
        }
        do {
            let (new, kept) = try step.answers(values ?? [:])
            change(key, "Moved to \(step.to)") { [self] client in
                do { try await client.move(key, step.id, fields: new, kept: kept); settle(suggestion, .done) }
                catch { settle(suggestion, .failed, Self.message(error)); throw error }
            }
        } catch { say(Self.message(error)) }
    }

    func comment(_ key: String, _ text: String, suggestion: String? = nil) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        change(key, "Comment added") { [self] client in
            do { try await client.comment(key, clean) } catch { settle(suggestion, .failed, Self.message(error)); throw error }
            drafts[key] = nil
            settle(suggestion, .done)
        }
    }

    func startEdit(_ key: String, _ comment: Comment) {
        let easy = Document.readable(comment.body.markdown)
        edits[key] = CommentEdit(id: comment.id, text: easy.text, people: easy.people, old: easy.text)
    }
    func saveEdit(_ key: String) {
        guard let edit = edits[key], let old = issues[key]?.comments.first(where: { $0.id == edit.id }) else { return }
        let text = Document.mentioning(edit.text.trimmingCharacters(in: .whitespacesAndNewlines), edit.people), before = old.body.markdown
        guard !text.isEmpty else { return }
        guard edit.changed else { edits[key] = nil; return }
        change(key, "Comment changed", undo: { [self] in issues[key]?.replace(try await $0.edit(key, old, before)) }) { [self] client in
            // An older comment isn't read again with the issue, so it is replaced here.
            issues[key]?.replace(try await client.edit(key, old, text))
            if edits[key]?.id == edit.id { edits[key] = nil }
        }
    }

    func addLink(_ key: String, _ type: String, _ other: String) {
        guard let target = issueKey(in: other) else { return say("Type an issue key, like OPS-12.") }
        change(key, "Linked to \(target)") { try await $0.link(key, type, to: target) }
    }
    func removeLink(_ key: String, _ link: Issue.Link) { change(key, "Removed the link to \(link.key)") { try await $0.unlink(link.id) } }

    func attach(_ key: String, _ files: [URL]) {
        change(key, files.count == 1 ? "Added \(files[0].lastPathComponent)" : "Added \(files.count) files") { client in
            for file in files { try await client.attach(key, name: file.lastPathComponent, try Data(contentsOf: file)) }
        }
    }

    func pins(_ issue: Issue) -> [String] { state.pinned[issue.summary.type] ?? Issue.usual }
    func pin(_ issue: Issue, _ id: String, _ on: Bool) {
        var all = pins(issue).filter { $0 != id }
        if on { all.append(id) }
        edit { $0.pinned[issue.summary.type] = all }
    }
    func note(_ key: String, _ text: String) { if state.notes[key] ?? "" != text { edit { $0.notes[key] = text.isEmpty ? nil : text } } }

    // MARK: Needs you

    private func recount() {
        let names = Dictionary(known.map { ($0.key, $0.summary) }, uniquingKeysWith: { a, _ in a })
        needs = NeedsYou.list(state, agents: agents, mentions: mentions, summaries: names)
        needsChanged(settings.needsInMenu ? needs.count : 0)
        let ids = Set(needs.map(\.id))
        if let seen = seenNeeds, UserDefaults.standard.bool(forKey: "agentAlerts") {
            notifier.show(needs.filter { !seen.contains($0.id) && $0.kind != .mention }.map { ViewChange(key: $0.key, title: $0.title, body: $0.detail) })
        }
        seenNeeds = (seenNeeds ?? []).union(ids)
    }

    func dismiss(_ item: NeedsYou) {
        if case .suggestion(let id) = item.kind { settle(id, .refused) }
        else { edit { $0.dismissed[item.id] = Date() } }
    }

    private func checkMentions() {
        guard let client else { return }
        work("mentions") { [self] in
            let new = try await client.mentions(since: Date().addingTimeInterval(-14 * 86400))
            if let seen = seenMentions {
                let watched = Set(state.views.filter { $0.alerts.contains(.mention) }.flatMap { lists[$0.id] ?? [] }.map(\.key))
                notifier.show(new.filter { !seen.contains($0.id) && watched.contains($0.key) }.map { ViewChange(key: $0.key, title: "\($0.who) mentioned you", body: "\($0.key) \($0.text)") })
            }
            seenMentions = Set(new.map(\.id))
            mentions = new
            recount()
        } failed: { _ in }
    }

    // MARK: Suggestions from agents

    func suggestions(_ key: String) -> [Suggestion] { state.suggestions.filter { $0.key == key && $0.state == .waiting } }

    func settle(_ id: String?, _ result: Suggestion.State, _ problem: String? = nil) {
        guard let id else { return }
        edit { s in if let i = s.suggestions.firstIndex(where: { $0.id == id }) { s.suggestions[i].state = result; s.suggestions[i].problem = problem } }
    }

    func accept(_ s: Suggestion, value: String? = nil) {
        let value = value ?? s.value
        guard let issue = issues[s.key] else { open(s.key); return }
        switch s.kind {
        case .comment: comment(s.key, value, suggestion: s.id)
        case .status:
            let match = issue.transitions.first { [$0.to, $0.name].contains { $0.caseInsensitiveCompare(value) == .orderedSame } }
            guard let match else {
                settle(s.id, .failed, "The workflow has no step to \(value) from \(issue.summary.status).")
                return say("The workflow has no step to \(value) from here.")
            }
            move(s.key, match, suggestion: s.id)
        case .field:
            let name = s.field ?? ""
            guard let field = issue.fields.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }), field.kind != .readOnly, let client else {
                settle(s.id, .failed, "\(name) can't be changed from here.")
                return say("\(name) can't be changed from here.")
            }
            change(s.key, "Changed \(field.name)", undo: { try await $0.set(s.key, field.id, field.restore) }) { [self] _ in
                do {
                    try await client.set(s.key, field.id, try field.payload(try await input(value, for: field, s.key, client)))
                    settle(s.id, .done)
                } catch { settle(s.id, .failed, Self.message(error)); throw error }
            }
        }
    }

    /// Agents write names; Jira wants ids.
    private func input(_ value: String, for field: FieldInfo, _ key: String, _ client: JiraClient) async throws -> [String] {
        let parts = value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        func option(_ name: String) throws -> String {
            guard let o = field.options.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) else { throw FieldInfo.Problem.message("\(field.name) has no \"\(name)\".") }
            return o.id
        }
        switch field.kind {
        case .choice: return [try option(value.trimmingCharacters(in: .whitespaces))]
        case .choices: return try parts.map(option)
        case .labels: return parts
        case .person, .people:
            var ids: [String] = []
            for name in field.kind == .person ? [value] : parts {
                guard let person = try await client.people(name, for: key).first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) else { throw FieldInfo.Problem.message("Nobody here is called \(name).") }
                ids.append(person.id)
            }
            return ids
        case .sprint:
            guard let sprint = try await client.suggestions("sprint", value).first(where: { $0.name.lowercased().contains(value.lowercased()) }) else { throw FieldInfo.Problem.message("There is no sprint \(value).") }
            return [sprint.id]
        default: return [value]
        }
    }

    /// Agents ask for issues through the shared file, because only the app has the token.
    private func answerAgents() {
        guard let client else { return }
        for key in state.asked.keys where !answering.contains(key) {
            answering.insert(key)
            Task { @MainActor in
                if let issue = try? await client.issue(key) { remember(issue) } else { edit { $0.asked[key] = nil } }
                answering.remove(key)
            }
        }
    }

    // MARK: Orca

    static let orcaID = "com.stablyai.orca"
    var orcaApp: URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.orcaID) }
    var orca: Orca? {
        let given = ProcessInfo.processInfo.environment["ZENJIRA_ORCA"]
        let places: [String?] = [given, orcaApp?.appendingPathComponent("Contents/Resources/bin/orca").path, "/usr/local/bin/orca", "/opt/homebrew/bin/orca"]
        return places.compactMap { $0 }.first(where: FileManager.default.isExecutableFile).map(Orca.command)
    }
    private var orcaRunning: Bool {
        ProcessInfo.processInfo.environment["ZENJIRA_ORCA"] != nil || !NSRunningApplication.runningApplications(withBundleIdentifier: Self.orcaID).isEmpty
    }

    private func checkAgents() {
        // Asking Orca while it is closed could start it.
        guard orcaRunning, let orca, !busy.contains("agents") else { if !agents.isEmpty, !orcaRunning { agents = [:]; recount() }; return }
        busy.insert("agents")
        Task { @MainActor in
            let all = await Task.detached { try? orca.statuses() }.value
            busy.remove("agents")
            guard let all else { return }
            var new: [String: AgentStatus] = [:]
            for status in all { for key in status.keys where new[key] == nil || status.state == .needsYou { new[key] = status } }
            for (key, session) in state.sessions { if let status = all.first(where: { $0.worktree == session.worktree }) { new[key] = status } }
            let shown = tab, before = shown.flatMap { agents[$0] }
            if new != agents { agents = new; recount() }
            if let shown, let status = new[shown], status != before || status.state == .working { readTalk(shown) }
        }
    }

    /// The session of an issue, also when it was started inside Orca.
    func session(_ key: String) -> Session? {
        state.sessions[key] ?? agents[key].map { Session(worktree: $0.worktree, agent: $0.agent, branch: $0.branch) }
    }

    func readTalk(_ key: String) {
        guard let status = agents[key], orcaRunning, let orca, !busy.contains("talk-" + key) else { return }
        if talks[key] == nil, !status.said.isEmpty { talks[key] = Conversation(said: status.said, session: status.orcaSession) }
        busy.insert("talk-" + key)
        Task { @MainActor in
            let new = await Task.detached { orca.conversation(status) }.value
            busy.remove("talk-" + key)
            let shown = new.after(talks[key])
            if shown != talks[key] { talks[key] = shown }
        }
    }

    /// Puts an answer in the comment box, where the person can still change it.
    func useAsComment(_ key: String, _ text: String) {
        let old = (drafts[key] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        drafts[key] = old.isEmpty ? text : old + "\n\n" + text
        full.remove(key)
        toComment += 1
        say("It's in the comment box. Edit it, then send it.")
    }

    private func wakeOrca() async throws -> Orca {
        guard let orca else { throw Orca.Problem(message: "Orca isn't installed on this Mac.") }
        if !orcaRunning, let app = orcaApp {
            _ = try? await NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration())
            for _ in 0..<30 {
                if await Task.detached(operation: { (try? orca.repos()) != nil }).value { break }
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
        return orca
    }
    private func showOrca() { if let app = orcaApp { NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration(), completionHandler: nil) } }

    func startOptions() async -> Result<(repos: [Orca.Repo], agents: [FieldInfo.Option]), Orca.Problem> {
        do {
            let orca = try await wakeOrca()
            return try await Task.detached { .success((try orca.repos(), try orca.agents())) }.value
        } catch { return .failure(error as? Orca.Problem ?? .init(message: error.localizedDescription)) }
    }

    /// Asks for the agent's models once each time the app runs. Until then the list from last time is shown.
    func readModels(_ agent: String) {
        guard !agent.isEmpty, let orca, !askedModels.contains(agent) else { return }
        askedModels.insert(agent)
        readingModels.insert(agent)
        Task { @MainActor in
            let found = await Task.detached { try? orca.models(agent) }.value
            readingModels.remove(agent)
            if let found, !found.isEmpty { models[agent] = found; cache.models = models; saveCache() } else { askedModels.remove(agent) }
        }
    }

    func choice(for key: String) -> StartChoice? {
        let s = summary(key), project = s?.project ?? String(key.prefix { $0 != "-" })
        return state.starts["\(project)|\(s?.type ?? "")"] ?? state.starts[project] ?? state.starts["*"]
    }

    func prompt(_ key: String, _ template: PromptTemplate, agent: String) -> String {
        guard let client, let issue = issues[key] else { return template.text }
        let ready = agentSetups.first { $0.id == agent }?.done.contains("MCP server") ?? false
        return template.prompt(key: key, summary: issue.summary.summary, issue: issue.text(link: client.site.link(key)), note: state.notes[key], tools: ready)
    }

    /// Returns what went wrong, or nil.
    func begin(_ key: String, _ choice: StartChoice, template: PromptTemplate, branch: String, reuse: Bool) async -> String? {
        guard let client else { return "Connect Jira first." }
        do {
            if issues[key] == nil { issues[key] = try await client.issue(key) }
            guard let issue = issues[key] else { return nil }
            remember(issue)
            let text = prompt(key, template, agent: choice.agent), orca = try await wakeOrca(), link = client.site.link(key)
            var session: Session
            if reuse, let old = self.session(key) {
                try await Task.detached { try orca.startAgain(old, agent: choice.agent, prompt: text, focus: choice.focus, terminal: choice.terminal, model: choice.model, effort: choice.effort) }.value
                session = old
                session.agent = choice.agent
            } else {
                let start = Orca.Start(repo: choice.repo, name: "\(key) \(String(issue.summary.summary.prefix(50)))", branch: branch, agent: choice.agent, prompt: text, link: link, focus: choice.focus,
                                       terminal: choice.terminal, model: choice.model, effort: choice.effort)
                session = try await Task.detached { try orca.start(start) }.value
            }
            let type = issue.summary.type, project = issue.summary.project, made = session
            edit { s in s.sessions[key] = made; s.starts["\(project)|\(type)"] = choice; s.starts[project] = choice; s.starts["*"] = choice.elsewhere }
            if choice.move, issue.summary.category == .todo, let step = issue.transitions.first(where: { t in
                vocabulary.statuses.first { $0.name == t.to }?.category == "indeterminate" && t.missing.isEmpty }) { move(key, step) }
            if choice.focus { showOrca() }
            nextAgents = .distantPast
            open(key)
            return nil
        } catch { return Self.message(error) }
    }

    func reply(_ key: String, _ text: String) {
        guard let status = agents[key] else { return say("The session isn't open in Orca.") }
        work("reply-" + key) { [self] in
            let orca = try await wakeOrca()
            try await Task.detached {
                try orca.reply(text, to: status, waking: { Task { @MainActor [weak self] in self?.say("The session is asleep. Opening it in Orca, then your message is sent.") } })
            }.value
            if messages[key]?.trimmingCharacters(in: .whitespacesAndNewlines) == text { messages[key] = nil }
            say("Sent to \(status.agentName)")
            nextAgents = Date().addingTimeInterval(2)
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in self?.readTalk(key) }
        }
    }

    func openSession(_ key: String) {
        guard let session = session(key) else { sheet = .start(key); return }
        let status = agents[key]
        work("session-" + key) { [self] in
            let orca = try await wakeOrca()
            try await Task.detached { try orca.open(session, status) }.value
            showOrca()
        }
    }
    func forgetSession(_ key: String) { edit { $0.sessions[key] = nil }; talks[key] = nil; full.remove(key) }

    // MARK: Coding agents

    private var setup: AgentSetup {
        let home = NSHomeDirectory()
        let text = Bundle.main.url(forResource: "agent-instructions", withExtension: "md").flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
        return AgentSetup(home: home, binary: Bundle.main.executablePath ?? "", instructions: text, claude: AgentSetup.claudeRunner(home: home))
    }
    func checkSetups() {
        let setup = setup
        Task { @MainActor in agentSetups = await Task.detached { setup.status() }.value }
    }
    func setUp(_ ids: [String], adding: Bool = true) {
        let setup = setup
        work("setup") { [self] in
            let problems = await Task.detached { ids.compactMap { id -> String? in
                do { if adding { try setup.setUp(id) } else { try setup.remove(id) }; return nil } catch { return (error as? ConfigError)?.message ?? error.localizedDescription }
            } }.value
            agentSetups = await Task.detached { setup.status() }.value
            say(problems.first ?? (adding ? "Connected. Restart sessions that are already open." : "Removed"))
        }
    }
    var setupCommand: String { "claude mcp add --scope user zenjira -- \"\(Bundle.main.executablePath ?? "")\" --mcp" }

    /// Guesses for the setup guide: the Jira in Orca, then the email in git.
    func guesses() async -> (host: String, email: String) {
        let orca = orcaRunning ? self.orca : nil
        return await Task.detached {
            if let known = orca?.jira() { return (known.host, known.email) }
            // Read directly: running git on a Mac without developer tools would open an installer.
            let config = (try? String(contentsOfFile: NSHomeDirectory() + "/.gitconfig", encoding: .utf8)) ?? ""
            let line = config.split(separator: "\n").first { $0.trimmingCharacters(in: .whitespaces).hasPrefix("email") }
            let email = line?.split(separator: "=", maxSplits: 1).last.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " \t\"")) } ?? ""
            return ("", email.hasSuffix("users.noreply.github.com") ? "" : email)
        }.value
    }

    // MARK: Updates

    func lookForUpdate(asked: Bool = false) {
        Task { @MainActor in
            let latest = await Release.latest()
            release = latest.flatMap { $0.isNewer(than: version) ? $0 : nil }
            if asked { say(release.map { "Version \($0.version) is available" } ?? (latest == nil ? "Couldn't check for updates" : "You have the newest version")) }
        }
    }
    private var updateLog: URL { store.directory.appendingPathComponent("update.log") }

    func installUpdate() {
        guard let release, updater == nil else { return }
        guard builtHere, let script = Bundle.main.path(forResource: "get", ofType: "sh") else {
            if let url = URL(string: release.page) { NSWorkspace.shared.open(url) }
            return
        }
        _ = FileManager.default.createFile(atPath: updateLog.path, contents: nil)
        guard let log = try? FileHandle(forWritingTo: updateLog) else { return }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = [script, release.tag]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = log
        process.standardError = log
        process.terminationHandler = { [weak self] ended in
            let ok = ended.terminationStatus == 0
            Task { @MainActor in self?.updateEnded(ok) }
        }
        updateProblem = nil
        do { try process.run(); updater = process; updating = true } catch { updateProblem = "The update couldn't start." }
    }
    /// Normally only reached when it failed, because the installer quits this app and opens the new one.
    private func updateEnded(_ ok: Bool) {
        updater = nil
        updating = false
        if ok { updateProblem = "The new version is installed. Quit ZenJira and open it again to use it."; return }
        let last = (try? String(contentsOf: updateLog, encoding: .utf8))?.split(separator: "\n").last.map(String.init)
        updateProblem = "The update didn't finish" + (last.map { ": " + $0.trimmingCharacters(in: .whitespaces) } ?? ".")
    }

    // MARK: Links into the app

    /// zenjira://issue/OPS-12, zenjira://start/OPS-12, zenjira://home, view/My%20work, new-view, settings, switcher, menu
    func handle(_ url: URL, switcher: () -> Void, menu: () -> Void) {
        guard url.scheme == "zenjira", !guide else { return showWindow() }
        let key = issueKey(in: url.lastPathComponent)
        switch (url.host ?? "", key) {
        case ("issue", let key?): open(key)
        case ("start", let key?): open(key); sheet = .start(key)
        case ("new-view", _): showWindow(); tab = nil; sheet = .view(SavedView(name: "New view", rules: [Rule(.status, not: true, [Rule.done])]), isNew: true)
        case ("view", _):
            guard let view = state.views.first(where: { $0.id == url.lastPathComponent || $0.name.lowercased() == url.lastPathComponent.lowercased() }) else { return showWindow() }
            tab = nil; settingsShown = false; viewID = view.id; showWindow()
        case ("settings", _): showWindow(); settingsShown = true
        case ("switcher", _): switcher()
        case ("menu", _): menu()
        default: tab = nil; settingsShown = false; showWindow()
        }
    }
}
#endif
