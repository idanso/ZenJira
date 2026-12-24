import Foundation

/// One condition of a view, like "Status is not done".
struct Rule: Codable, Equatable, Identifiable {
    enum Field: String, Codable, CaseIterable {
        case project, type, status, priority, assignee, reporter, label, sprint, due, updated, parent, text

        var name: String {
            switch self {
            case .project: return "Project"
            case .type: return "Type"
            case .status: return "Status"
            case .priority: return "Priority"
            case .assignee: return "Assignee"
            case .reporter: return "Reporter"
            case .label: return "Label"
            case .sprint: return "Sprint"
            case .due: return "Due"
            case .updated: return "Updated"
            case .parent: return "Parent"
            case .text: return "Text"
            }
        }
        var jql: String { self == .type ? "issuetype" : self == .label ? "labels" : rawValue }
        /// These take a number of days or free text, so "is not" makes no sense.
        var hasOpposite: Bool { ![.due, .updated, .text].contains(self) }
    }

    /// Values with a meaning of their own.
    static let me = "@me", nobody = "@nobody", done = "@done", features = "@features", open = "@open", late = "@late"

    var id = UUID().uuidString
    var field: Field
    var not = false
    var values: [String] = []

    init(_ field: Field, not: Bool = false, _ values: [String] = []) { self.field = field; self.not = not; self.values = values }

    var verb: String {
        switch field {
        case .due: return values == [Self.late] ? "is" : "within"
        case .updated: return "within"
        case .text: return "contains"
        default: return not ? "is not" : "is"
        }
    }
    static func name(_ value: String, for field: Field) -> String {
        switch value {
        case me: return "me"
        case nobody: return "nobody"
        case done: return "done"
        case features: return "a feature"
        case open: return "an open sprint"
        case late: return "overdue"
        default: return field == .due || field == .updated ? plural(Int(value) ?? 0, "day") : value
        }
    }
    var valueText: String {
        let all = values.map { Self.name($0, for: field) }
        return all.count < 2 ? all.first ?? "" : all.dropLast().joined(separator: ", ") + " or " + all.last!
    }

    /// This rule as JQL, or nil while it has no value.
    func jql(_ settings: Settings) -> String? {
        let typed = values.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard !typed.isEmpty else { return nil }
        switch field {
        case .text: return "text ~ \(JQL.quote(typed[0]))"
        case .updated: return "updated >= -\(max(1, Int(typed[0]) ?? 7))d"
        case .due: return typed == [Self.late] ? "duedate < startOfDay()" : "duedate <= \(max(0, Int(typed[0]) ?? 7))d"
        case .sprint where typed.contains(Self.open): return not ? "sprint NOT IN openSprints()" : "sprint IN openSprints()"
        default: break
        }
        var plain = typed.filter { !$0.hasPrefix("@") }.map(JQL.quote)
        var parts: [String] = []
        if typed.contains(Self.me) { plain.insert("currentUser()", at: 0) }
        if typed.contains(Self.features) { plain += settings.featureTypes.map(JQL.quote) }
        if typed.contains(Self.done) {
            parts.append("statusCategory \(not ? "!=" : "=") Done")
            plain += settings.doneStatuses.map(JQL.quote)
        }
        if plain.count == 1 { parts.append("\(field.jql) \(not ? "!=" : "=") \(plain[0])") }
        if plain.count > 1 { parts.append("\(field.jql) \(not ? "NOT IN" : "IN") (\(plain.joined(separator: ", ")))") }
        if typed.contains(Self.nobody) { parts.append("\(field.jql) IS \(not ? "NOT " : "")EMPTY") }
        // In JQL "is not" also drops issues where the field is empty, which nobody expects.
        else if not, [.assignee, .priority, .label, .sprint, .parent].contains(field) {
            return "(\(parts.joined(separator: " AND ")) OR \(field.jql) IS EMPTY)"
        }
        guard !parts.isEmpty else { return nil }
        return parts.count == 1 ? parts[0] : "(\(parts.joined(separator: not ? " AND " : " OR ")))"
    }
}

enum JQL {
    static func quote(_ s: String) -> String {
        "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    /// Splits a query from its ORDER BY, ignoring those words inside quotes.
    static func split(_ jql: String) -> (query: String, order: String?) {
        let flat = jql.replacingOccurrences(of: "\n", with: " ")
        var quote: Character?, index = flat.startIndex
        while index < flat.endIndex {
            let c = flat[index]
            if c == "\\" { index = flat.index(index, offsetBy: 2, limitedBy: flat.endIndex) ?? flat.endIndex; continue }
            if let q = quote { if c == q { quote = nil } }
            else if c == "\"" || c == "'" { quote = c }
            else if let r = flat.range(of: #"^\s*\border\s+by\b"#, options: [.regularExpression, .caseInsensitive], range: index..<flat.endIndex),
                    index == flat.startIndex || c.isWhitespace || c == ")" {
                return (flat[..<index].trimmingCharacters(in: .whitespaces), flat[r.upperBound...].trimmingCharacters(in: .whitespaces))
            }
            index = flat.index(after: index)
        }
        return (flat.trimmingCharacters(in: .whitespaces), nil)
    }

    /// Adds a condition to a query without changing its meaning.
    static func and(_ jql: String, _ more: String) -> String {
        let parts = split(jql)
        let query = parts.query.isEmpty ? more : "(\(parts.query)) AND \(more)"
        return parts.order.map { "\(query) ORDER BY \($0)" } ?? query
    }
}

/// A list the person made.
struct SavedView: Codable, Equatable, Identifiable {
    enum Column: String, Codable, CaseIterable {
        case status, assignee, reporter, due, priority, type, feature, updated, key
        var name: String { self == .feature ? "Parent" : rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
    }
    enum Grouping: String, Codable, CaseIterable {
        case none, status, feature, assignee
        var name: String {
            switch self {
            case .none: return "No groups"
            case .status: return "By status"
            case .feature: return "By parent"
            case .assignee: return "By assignee"
            }
        }
    }
    enum Sort: String, Codable, CaseIterable {
        case updated, priority, due, created
        var name: String {
            switch self {
            case .updated: return "Last updated"
            case .priority: return "Priority"
            case .due: return "Due date"
            case .created: return "Newest"
            }
        }
        var jql: String {
            switch self {
            case .updated: return "updated DESC"
            case .priority: return "priority DESC, updated DESC"
            case .due: return "duedate ASC, priority DESC"
            case .created: return "created DESC"
            }
        }
    }
    enum Alert: String, Codable, CaseIterable {
        case mention, joins, status
        var name: String {
            switch self {
            case .mention: return "Someone mentions me"
            case .joins: return "An issue joins this view"
            case .status: return "A status changes"
            }
        }
    }

    var id = UUID().uuidString
    var name: String
    var rules: [Rule] = []
    /// Set when the person writes the query. The rules are ignored then.
    var jql: String?
    var columns: [Column] = [.status, .key]
    var grouping = Grouping.none
    var sort = Sort.updated
    /// Show each result with the issues inside it.
    var tree = false
    /// Show what is started or due soon, and fold the rest.
    var short = false
    var alerts: [Alert] = []
    /// Set by dragging in the table: widths by column, the order of the groups, and the groups that were folded or opened.
    var widths: [String: Double] = [:]
    var groupOrder: [String] = []
    var flipped: [String] = []

    init(name: String, rules: [Rule] = []) { self.name = name; self.rules = rules }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        rules = try c.decodeIfPresent([Rule].self, forKey: .rules) ?? []
        jql = try c.decodeIfPresent(String.self, forKey: .jql)
        columns = try c.decodeIfPresent([Column].self, forKey: .columns) ?? [.status, .key]
        grouping = try c.decodeIfPresent(Grouping.self, forKey: .grouping) ?? .none
        sort = try c.decodeIfPresent(Sort.self, forKey: .sort) ?? .updated
        tree = try c.decodeIfPresent(Bool.self, forKey: .tree) ?? false
        short = try c.decodeIfPresent(Bool.self, forKey: .short) ?? false
        alerts = try c.decodeIfPresent([Alert].self, forKey: .alerts) ?? []
        widths = try c.decodeIfPresent([String: Double].self, forKey: .widths) ?? [:]
        groupOrder = try c.decodeIfPresent([String].self, forKey: .groupOrder) ?? []
        flipped = try c.decodeIfPresent([String].self, forKey: .flipped) ?? []
    }

    func query(_ settings: Settings) -> String {
        if let jql { return jql.trimmingCharacters(in: .whitespacesAndNewlines) }
        let parts = rules.compactMap { $0.jql(settings) }
        return parts.isEmpty ? "" : parts.joined(separator: " AND ") + " ORDER BY " + sort.jql
    }

    static func starters() -> [SavedView] {
        var mine = SavedView(name: "My work", rules: [Rule(.assignee, [Rule.me]), Rule(.status, not: true, [Rule.done])])
        mine.short = true
        var asked = SavedView(name: "I asked for", rules: [Rule(.reporter, [Rule.me]), Rule(.assignee, not: true, [Rule.me]), Rule(.status, not: true, [Rule.done])])
        asked.columns = [.assignee, .status, .key]
        return [mine, asked]
    }

    struct Section: Equatable { var name: String; var issues: [IssueSummary]; var folded = false }

    /// The list as it is shown.
    func sections(_ issues: [IssueSummary], _ settings: Settings) -> [Section] {
        if short {
            let now = issues.filter { $0.isCurrent(settings) }, rest = issues.filter { !$0.isCurrent(settings) }
            if now.isEmpty { return rest.isEmpty ? [] : [Section(name: "", issues: rest)] }
            return [Section(name: "", issues: now)] + (rest.isEmpty ? [] : [Section(name: "Later", issues: rest, folded: true)])
        }
        func name(_ i: IssueSummary) -> String {
            switch grouping {
            case .none: return ""
            case .status: return i.status
            case .feature: return i.parentSummary ?? "No parent"
            case .assignee: return i.assignee ?? "Nobody"
            }
        }
        var order: [String] = [], groups: [String: [IssueSummary]] = [:]
        for issue in issues {
            let n = name(issue)
            if groups[n] == nil { order.append(n) }
            groups[n, default: []].append(issue)
        }
        return inOrder(order).map { Section(name: $0, issues: groups[$0]!) }
    }
}

/// What to tell the person after a view was read again.
struct ViewChange: Equatable { var key: String; var title: String; var body: String }

extension SavedView {
    func changes(from old: [IssueSummary], to new: [IssueSummary]) -> [ViewChange] {
        let before = Dictionary(old.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
        return new.compactMap { issue in
            guard let was = before[issue.key] else {
                return alerts.contains(.joins) ? ViewChange(key: issue.key, title: "New in \(name)", body: "\(issue.key) \(issue.summary)") : nil
            }
            guard alerts.contains(.status), was.status != issue.status else { return nil }
            return ViewChange(key: issue.key, title: "Now \(issue.status)", body: "\(issue.key) \(issue.summary)")
        }
    }
}
