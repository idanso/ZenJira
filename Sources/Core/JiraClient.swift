import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

enum JiraError: Error, Equatable {
    case offline, badToken, missingScope, forbidden(String), notFound, busy(TimeInterval), refused(String), odd(Int)

    var message: String {
        switch self {
        case .offline: return "Jira can't be reached. Check your connection."
        case .badToken: return "Jira didn't accept your token. It may have expired: connect again in Settings."
        case .missingScope: return "Your token is missing a scope that this needs. Make a new one with \(JiraClient.scopes.map(\.name).joined(separator: ", ")), then connect again in Settings."
        case .forbidden(let why): return why.isEmpty ? "Your Jira account or token isn't allowed to do this." : why
        case .notFound: return "Jira can't find this, or you don't have access to it."
        case .busy: return "Jira asked for a short break. Trying again soon."
        case .refused(let why): return why
        case .odd(let code): return "Jira answered with an error (\(code))."
        }
    }
}

/// Never sends the token to another server than the one it was made for.
private final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        let to = request.url, from = task.originalRequest?.url
        completionHandler(to?.host == from?.host && to?.port == from?.port && to?.scheme == from?.scheme ? request : nil)
    }
}

final class JiraClient: @unchecked Sendable {
    let site: Site
    private let token: String
    private static let session = URLSession(configuration: .ephemeral, delegate: NoRedirects(), delegateQueue: nil)

    init(site: Site, token: String) { self.site = site; self.token = token }

    // MARK: Requests

    private var authorization: String { "Basic " + Data("\(site.email):\(token)".utf8).base64EncodedString() }
    func signed(_ url: URL) -> URLRequest {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        request.setValue(authorization, forHTTPHeaderField: "Authorization")
        return request
    }

    func call(_ method: String, _ path: String, _ query: [String: String] = [:], body: Any? = nil,
              data: (type: String, bytes: Data)? = nil) async throws -> JSONValue {
        var parts = URLComponents(string: site.base + path)
        if !query.isEmpty {
            // URLComponents leaves "+" alone, which servers read as a space.
            parts?.percentEncodedQuery = query.sorted { $0.key < $1.key }.map { "\(Self.escape($0.key))=\(Self.escape($0.value))" }.joined(separator: "&")
        }
        guard let url = parts?.url else { throw JiraError.notFound }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        request.httpMethod = method
        request.setValue(authorization, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        if let data {
            request.httpBody = data.bytes
            request.setValue(data.type, forHTTPHeaderField: "Content-Type")
            request.setValue("no-check", forHTTPHeaderField: "X-Atlassian-Token")
        }
        let (bytes, response) = try await Self.send(request)
        let json = JSONValue(data: bytes)
        switch response.statusCode {
        case 200..<300: return json
        // Atlassian's gateway answers "Unauthorized; scope does not match" when the token itself is fine.
        case 401: throw (Self.reason(json) ?? "").lowercased().contains("scope") ? JiraError.missingScope : .badToken
        case 403: throw JiraError.forbidden(Self.reason(json) ?? "")
        case 404: throw JiraError.notFound
        case 429: throw JiraError.busy(TimeInterval(response.value(forHTTPHeaderField: "Retry-After") ?? "") ?? 60)
        case 400, 409, 422: throw JiraError.refused(Self.reason(json) ?? "Jira didn't accept this.")
        default: throw JiraError.odd(response.statusCode)
        }
    }

    private static func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        try await withCheckedThrowingContinuation { done in
            session.dataTask(with: request) { data, response, _ in
                guard let response = response as? HTTPURLResponse else { return done.resume(throwing: JiraError.offline) }
                done.resume(returning: (data ?? Data(), response))
            }.resume()
        }
    }

    /// Loads straight to the disk, so a large file doesn't fill the memory.
    static func fetch(_ request: URLRequest) async throws -> (URL?, HTTPURLResponse) {
        try await withCheckedThrowingContinuation { done in
            session.downloadTask(with: request) { file, response, _ in
                guard let response = response as? HTTPURLResponse else { return done.resume(throwing: JiraError.offline) }
                // The file is gone when this block ends.
                let mine = FileManager.default.temporaryDirectory.appendingPathComponent("zenjira-" + UUID().uuidString)
                let moved = file.map { (try? FileManager.default.moveItem(at: $0, to: mine)) != nil } ?? false
                done.resume(returning: (moved ? mine : nil, response))
            }.resume()
        }
    }

    static func escape(_ s: String) -> String {
        s.addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")) ?? s
    }

    private static func reason(_ json: JSONValue) -> String? {
        var all = json["errorMessages"].array.compactMap(\.string)
        all += (json["errors"].raw as? [String: Any] ?? [:]).sorted { $0.key < $1.key }.compactMap { $0.value as? String }
        if all.isEmpty, let one = json["message"].string { all = [one] }
        return all.isEmpty ? nil : all.joined(separator: " ")
    }

    // MARK: Connecting

    /// What a token with scopes needs. A token without scopes can do all of this already.
    static let scopes: [(name: String, why: String)] = [
        ("read:jira-work", "Read issues, comments and fields"),
        ("write:jira-work", "Edit issues, change status, comment"),
        ("read:jira-user", "Sign you in and find people"),
    ]

    /// Accepts "acme", "acme.atlassian.net" or any link from the site.
    static func host(in text: String) -> String? {
        var s = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let r = s.range(of: "://") { s = String(s[r.upperBound...]) }
        s = String(s.prefix { $0 != "/" && $0 != "?" && $0 != "#" })
        guard s.range(of: #"\A[a-z0-9][a-z0-9.-]*[a-z0-9]\z"#, options: .regularExpression) != nil else { return nil }
        return s.contains(".") ? s : s + ".atlassian.net"
    }

    /// Finds out who the person is, and whether the token works on the site or only on Atlassian's gateway.
    static func connect(host: String, email: String, token: String, root: String? = nil, gateway: String = "https://api.atlassian.com") async throws -> Site {
        let root = root ?? "https://\(host)"
        func who(_ base: String) async throws -> Site {
            var site = Site(host: host, base: base, email: email, accountID: "", name: "")
            let me = try await JiraClient(site: site, token: token).call("GET", "/rest/api/3/myself")
            guard let id = me["accountId"].string else { throw JiraError.notFound }
            site.accountID = id
            site.name = me["displayName"].string ?? email
            return site
        }
        do { return try await who(root) } catch let first as JiraError {
            guard [.badToken, .missingScope, .notFound].contains(first) || first == .forbidden("") else { throw first }
            guard let url = URL(string: root + "/_edge/tenant_info"),
                  let (data, _) = try? await send(URLRequest(url: url, timeoutInterval: 20)),
                  let cloud = JSONValue(data: data)["cloudId"].string else {
                throw first == .notFound ? JiraError.refused("There is no Jira at \(host).") : first
            }
            do {
                let site = try await who("\(gateway)/ex/jira/\(escape(cloud))")
                // Signing in needs one scope and reading issues another. Better to find that out now than on an empty page.
                _ = try await JiraClient(site: site, token: token).call("GET", "/rest/api/3/issuetype")
                return site
            }
            catch JiraError.missingScope { throw JiraError.refused("This token is missing a scope. Make a new one with all three: \(scopes.map(\.name).joined(separator: ", ")).") }
            catch JiraError.badToken { throw JiraError.refused("Jira didn't accept this email and token. Check that the email is the one you sign in to Jira with, and that the whole token was copied.") }
        }
    }

    // MARK: Reading

    func search(_ jql: String, limit: Int = 100) async throws -> [IssueSummary] {
        var found: [IssueSummary] = [], page: String?
        repeat {
            var body: [String: Any] = ["jql": jql, "fields": IssueSummary.fields, "maxResults": min(100, limit - found.count)]
            if let page { body["nextPageToken"] = page }
            let json = try await call("POST", "/rest/api/3/search/jql", body: body)
            found += json["issues"].array.compactMap(IssueSummary.init)
            page = json["isLast"].bool == true ? nil : json["nextPageToken"].string
        } while page != nil && found.count < limit
        return found
    }

    func issue(_ key: String) async throws -> Issue {
        let path = "/rest/api/3/issue/\(Self.escape(key))"
        async let main = call("GET", path, ["fields": "*all", "expand": "editmeta,changelog"])
        async let steps = call("GET", path + "/transitions", ["expand": "transitions.fields"])
        async let talk = call("GET", path + "/comment", ["orderBy": "-created", "maxResults": "50"])
        let said = try? await talk
        guard var issue = Issue(try await main, comments: said?["comments"].array ?? [], transitions: (try? await steps)?["transitions"].array ?? [])
        else { throw JiraError.notFound }
        issue.commentCount = max(issue.commentCount, said?["total"].int ?? 0)
        return issue
    }

    /// The next comments, going back in time.
    func olderComments(_ key: String, after count: Int) async throws -> [Comment] {
        try await call("GET", "/rest/api/3/issue/\(Self.escape(key))/comment", ["orderBy": "-created", "startAt": "\(count)", "maxResults": "50"])["comments"].array.compactMap(Comment.init)
    }

    /// The issues inside these, by parent.
    func children(of keys: [String]) async throws -> [String: [IssueSummary]] {
        guard !keys.isEmpty else { return [:] }
        var out: [String: [IssueSummary]] = [:]
        for start in stride(from: 0, to: keys.count, by: 40) {
            let some = keys[start..<min(start + 40, keys.count)].map(JQL.quote).joined(separator: ", ")
            for issue in try await search("parent IN (\(some)) ORDER BY rank", limit: 1000) { out[issue.parentKey ?? "", default: []].append(issue) }
        }
        return out
    }

    struct Mention: Equatable, Identifiable {
        var id: String; var key: String; var summary: String; var who: String; var text: String; var date: Date
    }

    /// Comments that mention the person, unless they wrote something on that issue afterwards.
    func mentions(since: Date) async throws -> [Mention] {
        let days = max(1, Int(Date().timeIntervalSince(since) / 86400) + 1)
        var out: [Mention] = []
        for issue in try await search("comment ~ currentUser() AND updated >= -\(days)d ORDER BY updated DESC", limit: 25) {
            let json = try await call("GET", "/rest/api/3/issue/\(Self.escape(issue.key))/comment", ["orderBy": "-created", "maxResults": "20"])
            let comments = json["comments"].array.compactMap(Comment.init).sorted { $0.date > $1.date }
            for c in comments {
                if c.authorID == site.accountID || c.date < since { break }
                if c.mentions.contains(site.accountID) {
                    out.append(Mention(id: c.id, key: issue.key, summary: issue.summary, who: c.author, text: c.body.words, date: c.date))
                    break
                }
            }
        }
        return out
    }

    /// What this Jira has, for the view builder.
    struct Vocabulary: Codable, Equatable {
        struct Status: Codable, Equatable { var name: String; var category: String }
        var projects: [String] = []
        var types: [String] = []
        /// How high each type stands: 0 for a story, 1 for an epic, 2 and up for what holds epics.
        var levels: [String: Int] = [:]
        var statuses: [Status] = []
        var priorities: [String] = []

        /// Good guesses, so nobody has to set these up.
        var likelyDone: [String] {
            let words = ["done", "completed", "complete", "closed", "resolved", "cancelled", "canceled", "rejected", "released", "won't do", "wont do", "declined"]
            return statuses.filter { $0.category != "done" && words.contains($0.name.lowercased()) }.map(\.name)
        }
        var likelyFeatures: [String] {
            let named = types.filter { $0.lowercased().split(separator: " ").contains("feature") && (levels[$0] ?? 0) > 0 }
            return !named.isEmpty ? named : types.filter { (levels[$0] ?? 0) == (levels.values.max() ?? 1) && (levels[$0] ?? 0) > 0 }
        }
    }

    func vocabulary() async throws -> Vocabulary {
        async let projects = call("GET", "/rest/api/3/project/search", ["maxResults": "100", "orderBy": "-lastIssueUpdatedTime"])
        async let types = call("GET", "/rest/api/3/issuetype")
        async let statuses = call("GET", "/rest/api/3/status")
        async let priorities = call("GET", "/rest/api/3/priority")
        func unique(_ s: [String]) -> [String] { var seen = Set<String>(); return s.filter { seen.insert($0).inserted } }
        var v = Vocabulary()
        v.projects = unique(try await projects["values"].array.compactMap { $0["key"].string })
        for t in try await types.array { if let n = t["name"].string { v.types.append(n); v.levels[n] = max(v.levels[n] ?? -1, t["hierarchyLevel"].int ?? 0) } }
        v.types = unique(v.types).sorted()
        var seen = Set<String>()
        for s in try await statuses.array { if let n = s["name"].string, seen.insert(n).inserted { v.statuses.append(.init(name: n, category: s["statusCategory"]["key"].string ?? "")) } }
        v.statuses.sort { $0.name < $1.name }
        v.priorities = unique(((try? await priorities) ?? JSONValue(nil)).array.compactMap { $0["name"].string })
        return v
    }

    struct Person: Equatable, Identifiable, Hashable { var id: String; var name: String }

    func people(_ text: String, for key: String? = nil) async throws -> [Person] {
        let json: JSONValue
        if let key { json = try await call("GET", "/rest/api/3/user/assignable/search", ["issueKey": key, "query": text, "maxResults": "20"]) }
        else { json = try await call("GET", "/rest/api/3/user/search", ["query": text, "maxResults": "20"]) }
        return json.array.compactMap { p in p["accountId"].string.map { Person(id: $0, name: p["displayName"].string ?? $0) } }
    }

    /// Values Jira suggests for a field, like the names of sprints or labels.
    func suggestions(_ field: String, _ text: String) async throws -> [FieldInfo.Option] {
        try await call("GET", "/rest/api/3/jql/autocompletedata/suggestions", ["fieldName": field, "fieldValue": text])["results"].array.compactMap { r in
            guard let value = r["value"].string else { return nil }
            let name = (r["displayName"].string ?? value).replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            return .init(id: value.trimmingCharacters(in: CharacterSet(charactersIn: "\"")), name: name)
        }
    }

    // MARK: Changing

    func set(_ key: String, _ field: String, _ value: Any) async throws {
        _ = try await call("PUT", "/rest/api/3/issue/\(Self.escape(key))", body: ["fields": [field: value]])
    }

    /// `kept` are fields that the step needs and the issue already has. They are only sent if Jira insists,
    /// so a change that somebody else made meanwhile isn't overwritten.
    func move(_ key: String, _ transition: String, fields: [String: Any] = [:], kept: [String: Any] = [:]) async throws {
        func go(_ fields: [String: Any]) async throws {
            var body: [String: Any] = ["transition": ["id": transition]]
            if !fields.isEmpty { body["fields"] = fields }
            _ = try await call("POST", "/rest/api/3/issue/\(Self.escape(key))/transitions", body: body)
        }
        do { try await go(fields) }
        catch JiraError.refused where !kept.isEmpty { try await go(kept.merging(fields) { $1 }) }
    }

    func comment(_ key: String, _ markdown: String) async throws {
        _ = try await call("POST", "/rest/api/3/issue/\(Self.escape(key))/comment", body: ["body": Document(markdown: markdown).adf])
    }

    /// Changes a comment. The same people can see it afterwards.
    func edit(_ key: String, _ comment: Comment, _ markdown: String) async throws -> Comment {
        var body: [String: Any] = ["body": Document(markdown: markdown).adf]
        var who = comment.visibility
        if who["identifier"] != nil { who["value"] = nil }
        if !who.isEmpty { body["visibility"] = who }
        guard let new = Comment(try await call("PUT", "/rest/api/3/issue/\(Self.escape(key))/comment/\(Self.escape(comment.id))", body: body)) else { throw JiraError.odd(200) }
        return new
    }

    func linkTypes() async throws -> [FieldInfo.Option] {
        try await call("GET", "/rest/api/3/issueLinkType")["issueLinkTypes"].array.flatMap { t -> [FieldInfo.Option] in
            guard let name = t["name"].string, let out = t["outward"].string, let back = t["inward"].string else { return [] }
            return out == back ? [.init(id: name + ">", name: out)] : [.init(id: name + ">", name: out), .init(id: name + "<", name: back)]
        }
    }

    /// `type` is an id from `linkTypes`: the name, and which way it points.
    func link(_ key: String, _ type: String, to other: String) async throws {
        let out = type.hasSuffix(">")
        _ = try await call("POST", "/rest/api/3/issueLink", body: ["type": ["name": String(type.dropLast())],
            "inwardIssue": ["key": out ? key : other], "outwardIssue": ["key": out ? other : key]])
    }
    func unlink(_ id: String) async throws { _ = try await call("DELETE", "/rest/api/3/issueLink/\(Self.escape(id))") }

    func attach(_ key: String, name: String, _ bytes: Data) async throws {
        let boundary = "zenjira-\(UUID().uuidString)"
        let safe = name.map { "\"\\\r\n".contains($0) ? "_" : String($0) }.joined()
        var body = Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(safe)\"\r\nContent-Type: application/octet-stream\r\n\r\n".utf8)
        body += bytes + Data("\r\n--\(boundary)--\r\n".utf8)
        _ = try await call("POST", "/rest/api/3/issue/\(Self.escape(key))/attachments", data: ("multipart/form-data; boundary=\(boundary)", body))
    }
}
