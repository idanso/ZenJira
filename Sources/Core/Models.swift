import Foundation

/// One line in a view.
struct IssueSummary: Codable, Equatable, Identifiable {
    enum Category: String, Codable { case todo = "new", doing = "indeterminate", done, unknown = "undefined" }
    var id: String { key }
    var key: String
    var summary: String
    var type = ""
    var status = ""
    var category = Category.unknown
    var priority: String?
    var assignee: String?
    var assigneeID: String?
    var reporter: String?
    var due: String?              // "2026-12-28"
    var updated: Date?
    var parentKey: String?
    var parentSummary: String?
    var labels: [String] = []
    var project: String { String(key.prefix { $0 != "-" }) }

    static let fields = ["summary", "status", "issuetype", "priority", "assignee", "reporter", "duedate", "updated", "parent", "labels"]

    init(key: String, summary: String) { self.key = key; self.summary = summary }

    init?(_ json: JSONValue) {
        guard let key = json["key"].string else { return nil }
        let f = json["fields"]
        self.key = key
        summary = f["summary"].string ?? ""
        type = f["issuetype"]["name"].string ?? ""
        status = f["status"]["name"].string ?? ""
        category = f["status"]["statusCategory"]["key"].string.flatMap(Category.init) ?? .unknown
        priority = f["priority"]["name"].string
        assignee = f["assignee"]["displayName"].string
        assigneeID = f["assignee"]["accountId"].string
        reporter = f["reporter"]["displayName"].string
        due = f["duedate"].string
        updated = f["updated"].string.flatMap(JiraDate.time)
        parentKey = f["parent"]["key"].string
        parentSummary = f["parent"]["fields"]["summary"].string
        labels = f["labels"].array.compactMap(\.string)
    }

    /// Finished, also when Jira files the status under something else.
    func isDone(_ settings: Settings) -> Bool {
        category == .done || settings.doneStatuses.contains { $0.caseInsensitiveCompare(status) == .orderedSame }
    }

    /// Started, late, or due within a week.
    func isCurrent(_ settings: Settings, today: Date = Date()) -> Bool {
        guard !isDone(settings) else { return false }
        if category == .doing { return true }
        guard let due, let day = JiraDate.day(due) else { return false }
        return day < today.addingTimeInterval(7 * 86400)
    }
}

enum JiraDate {
    private static func formatter(_ format: String) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = format
        return f
    }
    private static let times = formatter("yyyy-MM-dd'T'HH:mm:ss.SSSZ")
    private static let days = formatter("yyyy-MM-dd")

    static func time(_ s: String) -> Date? { times.date(from: s) }
    static func day(_ s: String) -> Date? { days.date(from: String(s.prefix(10))) }
    static func dayText(_ d: Date) -> String { days.string(from: d) }
    static func timeText(_ d: Date) -> String { times.string(from: d) }

    /// "Today", "Tomorrow", "Mon 28 Dec", "6 Jan 2028"
    static func friendly(_ s: String, now: Date = Date()) -> String {
        guard let date = day(s) else { return s }
        let calendar = Calendar.current
        let distance = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: date).day ?? 0
        switch distance {
        case 0: return "Today"
        case 1: return "Tomorrow"
        case -1: return "Yesterday"
        default:
            let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: now)
            return formatter(!sameYear ? "d MMM yyyy" : abs(distance) < 7 ? "EEE d MMM" : "d MMM").string(from: date)
        }
    }

    private static let clock = formatter("HH:mm")
    /// "Today at 08:41", "Fri 25 Dec at 14:32"
    static func exact(_ date: Date, now: Date = Date()) -> String { "\(friendly(dayText(date), now: now)) at \(clock.string(from: date))" }

    /// "now", "12 min", "3 h", "2 days", then the date.
    static func ago(_ date: Date, now: Date = Date()) -> String {
        let minutes = Int(now.timeIntervalSince(date) / 60)
        if minutes < 1 { return "now" }
        if minutes < 60 { return "\(minutes) min" }
        if minutes < 24 * 60 { return "\(minutes / 60) h" }
        if minutes < 7 * 24 * 60 { return plural(minutes / 1440, "day") }
        return friendly(dayText(date), now: now)
    }
}

/// What the app needs to know about the person's Jira. The token is not here: it stays in the Keychain.
struct Site: Codable, Equatable {
    var host: String              // "acme.atlassian.net"
    /// Where requests go. Tokens with limited permissions need Atlassian's gateway instead of the site itself.
    var base: String
    var email: String
    var accountID: String
    var name: String

    func link(_ key: String) -> String { "https://\(host)/browse/\(key)" }
}

struct Settings: Codable, Equatable {
    /// Statuses that mean finished although Jira files them elsewhere, like a "Completed" under In Progress.
    var doneStatuses: [String] = []
    /// What this Jira calls a feature.
    var featureTypes: [String] = []
    var intervalSeconds = 120
    var menuView: String?
    var menuBar = true
    var checkForUpdates = true
    /// Where "Needs you" is shown.
    var needsInWindow = true
    var needsInMenu = true
    /// How wide the agent's side of an issue is. The person drags it.
    var agentWidth: Double?
    /// The order of comments. The newest are on top unless the person turns it around.
    var oldestFirst = false

    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self), d = Settings()
        doneStatuses = try c.decodeIfPresent([String].self, forKey: .doneStatuses) ?? d.doneStatuses
        featureTypes = try c.decodeIfPresent([String].self, forKey: .featureTypes) ?? d.featureTypes
        intervalSeconds = try c.decodeIfPresent(Int.self, forKey: .intervalSeconds) ?? d.intervalSeconds
        menuView = try c.decodeIfPresent(String.self, forKey: .menuView)
        menuBar = try c.decodeIfPresent(Bool.self, forKey: .menuBar) ?? d.menuBar
        checkForUpdates = try c.decodeIfPresent(Bool.self, forKey: .checkForUpdates) ?? d.checkForUpdates
        needsInWindow = try c.decodeIfPresent(Bool.self, forKey: .needsInWindow) ?? d.needsInWindow
        needsInMenu = try c.decodeIfPresent(Bool.self, forKey: .needsInMenu) ?? d.needsInMenu
        agentWidth = try c.decodeIfPresent(Double.self, forKey: .agentWidth)
        oldestFirst = try c.decodeIfPresent(Bool.self, forKey: .oldestFirst) ?? d.oldestFirst
    }
}

/// A change that a coding agent would like to make in Jira. Only the person can carry it out.
struct Suggestion: Codable, Equatable, Identifiable {
    enum Kind: String, Codable { case comment, status, field }
    enum State: String, Codable { case waiting, done, refused, failed }
    var id: String
    var key: String
    var kind: Kind
    var field: String?            // for .field: its name
    var value: String
    var agent: String
    var made = Date()
    var state = State.waiting
    var problem: String?
}

/// Everything the app remembers, in one file that the MCP server also reads and writes.
struct AppState: Codable {
    var site: Site?
    var views: [SavedView] = []
    var tabs: [String] = []
    var notes: [String: String] = [:]
    /// Field ids that are always shown, for each issue type.
    var pinned: [String: [String]] = [:]
    var sessions: [String: Session] = [:]
    var suggestions: [Suggestion] = []
    var templates: [PromptTemplate] = PromptTemplate.standard
    var starts: [String: StartChoice] = [:]
    var settings = Settings()
    /// Needs you items that were dismissed.
    var dismissed: [String: Date] = [:]
    /// Issues as text, for agents. An agent can ask for one that isn't here yet.
    var texts: [String: IssueText] = [:]
    var asked: [String: Date] = [:]
    /// When each issue was last looked at, to mark the comments that came after.
    var seen: [String: Date] = [:]

    struct IssueText: Codable, Equatable { var text: String; var read: Date }

    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        site = try c.decodeIfPresent(Site.self, forKey: .site)
        views = try c.decodeIfPresent([SavedView].self, forKey: .views) ?? []
        tabs = try c.decodeIfPresent([String].self, forKey: .tabs) ?? []
        notes = try c.decodeIfPresent([String: String].self, forKey: .notes) ?? [:]
        pinned = try c.decodeIfPresent([String: [String]].self, forKey: .pinned) ?? [:]
        sessions = try c.decodeIfPresent([String: Session].self, forKey: .sessions) ?? [:]
        suggestions = try c.decodeIfPresent([Suggestion].self, forKey: .suggestions) ?? []
        templates = try c.decodeIfPresent([PromptTemplate].self, forKey: .templates) ?? PromptTemplate.standard
        starts = try c.decodeIfPresent([String: StartChoice].self, forKey: .starts) ?? [:]
        settings = try c.decodeIfPresent(Settings.self, forKey: .settings) ?? Settings()
        dismissed = try c.decodeIfPresent([String: Date].self, forKey: .dismissed) ?? [:]
        texts = try c.decodeIfPresent([String: IssueText].self, forKey: .texts) ?? [:]
        asked = try c.decodeIfPresent([String: Date].self, forKey: .asked) ?? [:]
        seen = try c.decodeIfPresent([String: Date].self, forKey: .seen) ?? [:]
    }

    mutating func tidy(now: Date = Date()) {
        let old = now.addingTimeInterval(-30 * 86400)
        suggestions.removeAll { $0.state != .waiting && $0.made < old }
        dismissed = dismissed.filter { $0.value > old }
        texts = texts.filter { $0.value.read > old }
        seen = seen.filter { $0.value > now.addingTimeInterval(-180 * 86400) }
        asked = asked.filter { $0.value > now.addingTimeInterval(-600) }
    }
}

/// Finds an issue key in a key, a link or a sentence.
func issueKey(in text: String) -> String? {
    guard let range = text.range(of: #"(?<![A-Za-z0-9_])[A-Z][A-Z0-9_]+-[0-9]+(?![A-Za-z0-9])"#, options: .regularExpression) else {
        let whole = text.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return whole.range(of: #"\A[A-Z][A-Z0-9_]+-[0-9]+\z"#, options: .regularExpression) == nil ? nil : whole
    }
    return String(text[range])
}
