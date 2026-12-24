import Foundation
#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif

/// The app's memory on disk, shared by the app and the MCP server.
/// Every edit happens under a file lock, so the two never overwrite each other.
/// It never contains the token: that stays in the macOS Keychain.
final class Store: @unchecked Sendable {
    let directory: URL
    private var file: URL { directory.appendingPathComponent("state.json") }
    private var lockPath: String { directory.appendingPathComponent(".lock").path }
    private var runningPath: String { directory.appendingPathComponent(".running").path }
    private var runningFD: Int32 = -1

    init(directory: URL? = nil) throws {
        if let directory { self.directory = directory }
        else if let path = ProcessInfo.processInfo.environment["ZENJIRA_HOME"] { self.directory = URL(fileURLWithPath: path) }
        else { self.directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("ZenJira") }
        // Issue texts are kept here, so only this user may look inside.
        try FileManager.default.createDirectory(at: self.directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }

    private func load() throws -> AppState {
        guard FileManager.default.fileExists(atPath: file.path) else { return AppState() }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return try decoder.decode(AppState.self, from: Data(contentsOf: file))
    }

    private func locked<T>(_ body: () throws -> T) throws -> T {
        let fd = open(lockPath, O_CREAT | O_RDWR, 0o600)
        guard fd >= 0 else { throw CocoaError(.fileWriteUnknown) }
        defer { close(fd) }
        while flock(fd, LOCK_EX) != 0 { if errno != EINTR { throw CocoaError(.fileWriteUnknown) } }
        defer { flock(fd, LOCK_UN) }
        return try body()
    }

    func read() throws -> AppState { try locked { try load() } }

    /// Read, change and save as one step.
    @discardableResult
    func edit<T>(_ change: (inout AppState) throws -> T) throws -> T {
        try locked {
            var state = try load()
            let result = try change(&state)
            state.tidy()
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .secondsSince1970
            encoder.outputFormatting = [.sortedKeys]
            try encoder.encode(state).write(to: file, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
            return result
        }
    }

    // MARK: The last known lists, so the app opens with something to show

    struct Cache: Codable { var lists: [String: [IssueSummary]] = [:]; var vocabulary = JiraClient.Vocabulary(); var models: [String: [AgentModel]]? }
    private var cacheFile: URL { directory.appendingPathComponent("cache.json") }
    func readCache() -> Cache { (try? Data(contentsOf: cacheFile)).flatMap { try? JSONDecoder().decode(Cache.self, from: $0) } ?? Cache() }
    func save(_ cache: Cache) { try? JSONEncoder().encode(cache).write(to: cacheFile, options: .atomic) }

    // MARK: One app at a time

    /// Held for as long as the app runs. Returns false if another copy already holds it.
    func claimRunning() -> Bool {
        let fd = open(runningPath, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard fd >= 0 else { return true }
        if flock(fd, LOCK_EX | LOCK_NB) != 0 { close(fd); return false }
        runningFD = fd
        return true
    }
    var appIsRunning: Bool {
        let fd = open(runningPath, O_RDWR)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        if flock(fd, LOCK_EX | LOCK_NB) == 0 { flock(fd, LOCK_UN); return false }
        return true
    }
}

/// Something that waits for the person.
struct NeedsYou: Equatable, Identifiable {
    enum Kind: Equatable { case agent, suggestion(String), mention }
    var id: String
    var kind: Kind
    var key: String
    var title: String
    var detail: String
    var date: Date

    static func list(_ state: AppState, agents: [String: AgentStatus], mentions: [JiraClient.Mention], summaries: [String: String]) -> [NeedsYou] {
        func about(_ key: String, _ title: String? = nil) -> String { (summaries[key] ?? title).map { "\(key) \($0)" } ?? key }
        func short(_ s: String, _ n: Int = 140) -> String {
            let flat = s.split(whereSeparator: \.isNewline).joined(separator: " ")
            return flat.count > n ? flat.prefix(n - 1) + "…" : flat
        }
        var out: [NeedsYou] = agents.filter { $0.value.state == .needsYou }.map { key, a in
            // Their last lines hold the question.
            let last = a.said.split(whereSeparator: \.isNewline).last { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.map(String.init) ?? ""
            return NeedsYou(id: "agent-\(key)-\(Int(a.since?.timeIntervalSince1970 ?? 0))", kind: .agent, key: key,
                            title: last.isEmpty ? "\(a.agentName) is waiting for you" : "\(a.agentName): \(short(last))", detail: about(key), date: a.since ?? Date())
        }
        out += state.suggestions.filter { $0.state == .waiting }.map { s in
            let what: String
            switch s.kind {
            case .comment: what = "wants to add a comment"
            case .status: what = "wants to move it to \(s.value)"
            case .field: what = "wants to set \(s.field ?? "a field") to \(short(s.value, 60))"
            }
            return NeedsYou(id: "suggestion-\(s.id)", kind: .suggestion(s.id), key: s.key, title: "\(s.agent) \(what)", detail: about(s.key), date: s.made)
        }
        out += mentions.map { NeedsYou(id: "mention-\($0.id)", kind: .mention, key: $0.key, title: "\($0.who): \(short($0.text))", detail: about($0.key, $0.summary.isEmpty ? nil : $0.summary), date: $0.date) }
        return out.filter { state.dismissed[$0.id] == nil }.sorted { $0.date > $1.date }
    }
}
