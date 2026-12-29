import Foundation

/// One field of an issue, with what is needed to change it.
struct FieldInfo: Equatable, Identifiable {
    struct Option: Equatable, Hashable { var id: String; var name: String }
    enum Kind: Equatable {
        case text, longText, number, date, choice, choices, person, people, labels, parent, sprint
        /// Jira has no simple way to set it from outside, or it can't be changed.
        case readOnly
    }
    var id: String
    var name: String
    var kind: Kind
    var required = false
    var options: [Option] = []
    /// Options are sent back by id, or by name for the few fields that want that.
    var value: JSONValue

    static func == (a: FieldInfo, b: FieldInfo) -> Bool { a.id == b.id && a.name == b.name && a.kind == b.kind && a.text == b.text && a.options == b.options }

    /// `meta` is Jira's description of an editable field.
    init(id: String, meta: JSONValue, value: JSONValue) {
        self.id = id
        self.value = value
        name = meta["name"].string ?? id
        required = meta["required"].bool ?? false
        let schema = meta["schema"], custom = schema["custom"].string ?? "", system = schema["system"].string ?? ""
        let canSet = meta["operations"].array.contains { $0.string == "set" }
        options = meta["allowedValues"].array.compactMap { o in
            guard let id = o["id"].string, let name = o["name"].string ?? o["value"].string else { return nil }
            return Option(id: id, name: name)
        }
        switch (schema["type"].string ?? "", schema["items"].string ?? "") {
        case _ where !canSet: kind = .readOnly
        case _ where custom.hasSuffix(":gh-sprint"): kind = .sprint
        case _ where system == "parent" || id == "parent": kind = .parent
        case _ where system == "description" || system == "environment" || custom.hasSuffix(":textarea"): kind = .longText
        case ("string", _): kind = .text
        case ("number", _): kind = .number
        case ("date", _): kind = .date
        case ("user", _): kind = .person
        case ("option", _), ("priority", _), ("resolution", _), ("version", _), ("securitylevel", _): kind = options.isEmpty ? .readOnly : .choice
        case ("array", "user"): kind = .people
        case ("array", "string"): kind = .labels
        case ("array", "option"), ("array", "version"), ("array", "component"): kind = options.isEmpty ? .readOnly : .choices
        default: kind = .readOnly
        }
    }

    init(id: String, name: String, readOnly value: JSONValue) {
        self.id = id; self.name = name; self.value = value; kind = .readOnly
    }

    // MARK: Showing it

    var text: String {
        if kind == .date, let s = value.string { return JiraDate.friendly(s) }
        return Self.text(value)
    }

    static func text(_ v: JSONValue) -> String {
        if let s = v.string { return JiraDate.time(s).map { JiraDate.friendly(JiraDate.dayText($0)) } ?? s }
        if v.raw is [Any] { return v.array.map(text).filter { !$0.isEmpty }.joined(separator: ", ") }
        if v["type"].string == "doc" { return Document(adf: v).markdown }
        for key in ["displayName", "name", "value", "title"] {
            if let s = v[key].string { return v["child"].exists ? s + " / " + text(v["child"]) : s }
        }
        if let key = v["key"].string { return key }
        if let n = v.raw as? NSNumber { return Double(truncating: n).rounded() == Double(truncating: n) ? "\(n.int64Value)" : "\(n)" }
        return ""
    }

    /// Ids or names of what is chosen now.
    var chosen: [String] {
        let all = value.raw is [Any] ? value.array : value.exists ? [value] : []
        return kind == .labels ? all.compactMap(\.string) : all.compactMap { $0["id"].string ?? $0["accountId"].string }
    }

    // MARK: Changing it

    /// What the field holds now, in the form that `payload` takes. A choice that isn't offered here doesn't count.
    var filled: [String] {
        switch kind {
        case .choice, .choices: let offered = Set(options.map(\.id)); return chosen.filter(offered.contains)
        case .labels, .person, .people: return chosen
        case .parent: return value["key"].string.map { [$0] } ?? []
        case .sprint: return (restore as? Int).map { ["\($0)"] } ?? []
        case .date: return value.string.map { [$0] } ?? []
        case .text, .number, .longText, .readOnly: return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? [] : [text]
        }
    }

    enum Problem: Error { case message(String) }

    /// Turns what the person typed or picked into what Jira expects. Nothing typed clears the field.
    func payload(_ input: [String]) throws -> Any {
        let clean = input.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        let first = clean.first
        if first == nil, required { throw Problem.message("\(name) can't be empty.") }
        switch kind {
        case .text: return first ?? NSNull()
        case .longText: return first.map { Document(markdown: $0).adf as Any } ?? NSNull()
        case .number:
            guard let first else { return NSNull() }
            guard let n = Double(first.replacingOccurrences(of: ",", with: ".")) else { throw Problem.message("\(name) has to be a number.") }
            return n.rounded() == n && abs(n) < 1e15 ? Int(n) as Any : n
        case .date:
            guard let first else { return NSNull() }
            guard first.count == 10, JiraDate.day(first) != nil else { throw Problem.message("Write the date as 2026-12-28.") }
            return first
        case .choice: return first.map { ["id": $0] as Any } ?? NSNull()
        case .choices: return clean.map { ["id": $0] }
        case .person: return first.map { ["accountId": $0] as Any } ?? NSNull()
        case .people: return clean.map { ["accountId": $0] }
        case .labels:
            if let bad = clean.first(where: { $0.contains(" ") }) { throw Problem.message("A label can't have spaces: \(bad)") }
            return clean
        case .parent:
            guard let first else { return NSNull() }
            guard let key = issueKey(in: first) else { throw Problem.message("Type an issue key, like OPS-12.") }
            return ["key": key]
        case .sprint:
            guard let first else { return NSNull() }
            guard let id = Int(first) else { throw Problem.message("Pick a sprint from the list.") }
            return id
        case .readOnly: throw Problem.message("\(name) can only be changed in Jira.")
        }
    }

    /// The current value in the same form as `payload`, to undo a change.
    var restore: Any {
        switch kind {
        case .text, .number, .date, .longText, .labels: return value.raw ?? (kind == .labels ? [String]() : NSNull())
        case .choice: return value["id"].string.map { ["id": $0] as Any } ?? NSNull()
        case .choices: return value.array.compactMap { $0["id"].string }.map { ["id": $0] }
        case .person: return value["accountId"].string.map { ["accountId": $0] as Any } ?? NSNull()
        case .people: return value.array.compactMap { $0["accountId"].string }.map { ["accountId": $0] }
        case .parent: return value["key"].string.map { ["key": $0] as Any } ?? NSNull()
        case .sprint: return value.array.last { $0["state"].string != "closed" }?["id"].int ?? NSNull() as Any
        case .readOnly: return NSNull()
        }
    }
}

/// A step that the workflow allows from the current status.
struct Transition: Equatable, Identifiable {
    var id: String
    var name: String
    var to: String
    /// What Jira asks for on the way, with what the issue already has.
    var fields: [FieldInfo]
    /// What still has to be filled in.
    var missing: [FieldInfo] { fields.filter { $0.filled.isEmpty } }

    /// The fields to send, and those that stay as they are.
    func answers(_ values: [String: [String]]) throws -> (new: [String: Any], kept: [String: Any]) {
        var new: [String: Any] = [:], kept: [String: Any] = [:]
        for field in fields {
            let input = values[field.id] ?? field.filled
            if !input.isEmpty, input == field.filled { if field.kind != .readOnly { kept[field.id] = field.restore } }
            else { new[field.id] = try field.payload(input) }
        }
        return (new, kept)
    }

    init?(_ json: JSONValue, values: JSONValue = JSONValue(nil)) {
        guard let id = json["id"].string else { return nil }
        self.id = id
        name = json["name"].string ?? ""
        to = json["to"]["name"].string ?? name
        let all = json["fields"].raw as? [String: Any] ?? [:]
        fields = all.keys.sorted().map { FieldInfo(id: $0, meta: JSONValue(all[$0]), value: values[$0]) }
            .filter { $0.required && JSONValue(all[$0.id])["hasDefaultValue"].bool != true }
    }
    var title: String { name.caseInsensitiveCompare(to) == .orderedSame || to.isEmpty ? name : "\(name) → \(to)" }
}

struct Comment: Equatable, Identifiable {
    var id: String
    var author: String
    var authorID: String
    var date: Date
    var body: Document
    var mentions: Set<String>
    var edited = false
    /// Who may see it, when not everybody does.
    var visibility: [String: String] = [:]

    init?(_ json: JSONValue) {
        guard let id = json["id"].string else { return nil }
        self.id = id
        author = json["author"]["displayName"].string ?? "Someone"
        authorID = json["author"]["accountId"].string ?? ""
        date = json["created"].string.flatMap(JiraDate.time) ?? Date(timeIntervalSince1970: 0)
        body = Document(adf: json["body"])
        mentions = Document.mentions(in: json["body"])
        if let changed = json["updated"].string.flatMap(JiraDate.time) { edited = changed.timeIntervalSince(date) > 1 }
        for part in ["type", "identifier", "value"] { visibility[part] = json["visibility"][part].string }
    }

    /// Shown shortened at first.
    var isLong: Bool { let text = body.markdown; return text.count > 900 || text.filter { $0 == "\n" }.count > 16 }
}

/// How people are told apart at a glance.
enum People {
    /// "Maya Rosen" becomes "MR".
    static func initials(_ name: String) -> String {
        let words = name.split { $0.isWhitespace || $0 == "." || $0 == "_" || $0 == "-" }.filter { $0.first?.isLetter ?? false }
        guard let first = words.first?.first else { return "?" }
        return (String(first) + (words.count > 1 ? String(words[words.count - 1].first!) : "")).uppercased()
    }
    /// A number below `count` for each person, by id. It stays the same everywhere, unless two people on a page would share one.
    static func colors(_ ids: [String], count: Int) -> [String: Int] {
        var out: [String: Int] = [:], taken = Set<Int>()
        for id in Set(ids).sorted() {
            var n = Int(id.unicodeScalars.reduce(UInt32(7)) { ($0 &* 31) &+ $1.value } % UInt32(count))
            if taken.count < count { while taken.contains(n) { n = (n + 1) % count } }
            out[id] = n; taken.insert(n)
        }
        return out
    }
}

/// An issue with everything the app shows about it.
struct Issue: Equatable {
    struct Change: Equatable, Identifiable { var id: String; var who: String; var date: Date; var text: String }
    struct Link: Equatable, Identifiable { var id: String; var how: String; var key: String; var summary: String; var status: String }
    struct File: Equatable, Identifiable { var id: String; var name: String; var size: Int; var type = ""; var who = ""; var date = Date(timeIntervalSince1970: 0) }

    var key: String
    var summary: IssueSummary
    var description: Document
    /// Every field that can be edited, and some that can only be read.
    var fields: [FieldInfo]
    var transitions: [Transition]
    /// Oldest first. Jira hands over the newest, and older ones when somebody asks.
    var comments: [Comment]
    /// How many there are in Jira.
    var commentCount = 0
    var history: [Change]
    var links: [Link]
    var files: [File]
    var children: [Link]
    var canEditSummary: Bool
    var canEditDescription: Bool

    private static let elsewhere: Set<String> = ["summary", "description", "comment", "attachment", "issuelinks", "status"]

    init?(_ json: JSONValue, comments: [JSONValue] = [], transitions: [JSONValue] = []) {
        guard let summary = IssueSummary(json) else { return nil }
        key = summary.key
        self.summary = summary
        let values = json["fields"], meta = json["editmeta"]["fields"].raw as? [String: Any] ?? [:]
        description = Document(adf: values["description"])
        canEditSummary = meta["summary"] != nil
        canEditDescription = meta["description"] != nil && description.editable
        var fields = meta.keys.filter { !Self.elsewhere.contains($0) }.map { FieldInfo(id: $0, meta: JSONValue(meta[$0]), value: values[$0]) }
        for (id, name) in [("reporter", "Reporter"), ("priority", "Priority"), ("assignee", "Assignee"), ("created", "Created"), ("updated", "Updated"), ("parent", "Parent"), ("resolution", "Resolution")]
        where meta[id] == nil && values[id].exists { fields.append(FieldInfo(id: id, name: name, readOnly: values[id])) }
        self.fields = fields.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        self.transitions = transitions.compactMap { Transition($0, values: values) }
        self.comments = comments.compactMap(Comment.init).sorted { $0.date < $1.date }
        commentCount = self.comments.count
        history = json["changelog"]["histories"].array.flatMap { h -> [Change] in
            let who = h["author"]["displayName"].string ?? "Someone", date = h["created"].string.flatMap(JiraDate.time) ?? Date(timeIntervalSince1970: 0)
            return h["items"].array.enumerated().map { n, item in
                let field = item["field"].string ?? "", to = item["toString"].string ?? "", from = item["fromString"].string ?? ""
                let long = ["description", "Comment", "environment"].contains(field)
                let text = long ? "changed the \(field.lowercased())" : to.isEmpty ? "cleared \(field) (was \(from))" : from.isEmpty ? "set \(field) to \(to)" : "changed \(field) from \(from) to \(to)"
                return Change(id: "\(h["id"].string ?? "")-\(n)", who: who, date: date, text: text)
            }
        }.sorted { $0.date > $1.date }
        links = values["issuelinks"].array.compactMap { l in
            let out = l["outwardIssue"].exists, other = out ? l["outwardIssue"] : l["inwardIssue"]
            guard let id = l["id"].string, let key = other["key"].string else { return nil }
            return Link(id: id, how: l["type"][out ? "outward" : "inward"].string ?? "relates to", key: key,
                        summary: other["fields"]["summary"].string ?? "", status: other["fields"]["status"]["name"].string ?? "")
        }
        files = values["attachment"].array.compactMap { f in
            guard let id = f["id"].string else { return nil }
            return File(id: id, name: f["filename"].string ?? "File", size: f["size"].int ?? 0, type: f["mimeType"].string ?? "",
                        who: f["author"]["displayName"].string ?? "", date: f["created"].string.flatMap(JiraDate.time) ?? Date(timeIntervalSince1970: 0))
        }
        children = values["subtasks"].array.compactMap { s in
            guard let key = s["key"].string else { return nil }
            return Link(id: key, how: "", key: key, summary: s["fields"]["summary"].string ?? "", status: s["fields"]["status"]["name"].string ?? "")
        }
    }

    /// Adds comments that were read before or later than the others.
    mutating func add(_ more: [Comment]) {
        let known = Set(comments.map(\.id))
        comments = (comments + more.filter { !known.contains($0.id) }).sorted { $0.date < $1.date }
        commentCount = max(commentCount, comments.count)
    }
    /// Puts a changed comment in the place of the old one.
    mutating func replace(_ comment: Comment) { if let i = comments.firstIndex(where: { $0.id == comment.id }) { comments[i] = comment } }

    /// After a new reading: keeps the older comments that were loaded, but not those that were deleted since.
    mutating func keep(_ old: Issue?) {
        guard let old, commentCount > comments.count, let first = comments.first?.date else { return }
        add(old.comments.filter { $0.date < first })
    }

    func field(_ id: String) -> FieldInfo? { fields.first { $0.id == id } }

    /// Shown until the person pins their own.
    static let usual = ["assignee", "priority", "duedate", "reporter", "parent", "labels"]
    func pinned(_ ids: [String]?) -> [FieldInfo] { (ids ?? Self.usual).compactMap(field) }

    /// For coding agents.
    func text(link: String, comments count: Int = 10) -> String {
        var lines = ["\(key): \(summary.summary)", "Link: \(link)", "Type: \(summary.type)", "Status: \(summary.status)"]
        lines += transitions.isEmpty ? [] : ["Possible next statuses: " + transitions.map(\.to).joined(separator: ", ")]
        lines += fields.filter { !$0.text.isEmpty && !["created", "updated"].contains($0.id) }.map { "\($0.name): \($0.text.replacingOccurrences(of: "\n", with: " "))" }
        lines += ["", "Description:", description.isEmpty ? "(none)" : description.markdown]
        if !files.isEmpty { lines += ["", "Files in Jira: " + files.map(\.name).joined(separator: ", ")] }
        if !links.isEmpty { lines += ["", "Links:"] + links.map { "- \($0.how) \($0.key): \($0.summary) (\($0.status))" } }
        if !children.isEmpty { lines += ["", "Subtasks:"] + children.map { "- \($0.key): \($0.summary) (\($0.status))" } }
        if !comments.isEmpty {
            lines += ["", "Latest comments, oldest first:"]
            lines += comments.suffix(count).map { "[\(JiraDate.dayText($0.date))] \($0.author): \($0.body.markdown)" }
        }
        return lines.joined(separator: "\n")
    }
}
