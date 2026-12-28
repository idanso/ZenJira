import Foundation

/// What the person and the agent said to each other in a session, ready to be shown.
struct Conversation: Equatable {
    struct Entry: Equatable, Identifiable {
        enum Kind: Equatable { case mine, agent, question, problem, steps(Int) }
        var id: Int
        var kind: Kind
        var text = ""
        var document = Document()
        /// Orca cut it. The whole text is there.
        var shortened = false
    }
    /// The session it was read from.
    var session: String?
    var entries: [Entry] = []
    /// There is more in Orca.
    var more = false
    /// False while only the last answer is known.
    var whole = false

    /// What was read last. The newest answer is what people come for.
    var lastAnswer: Entry? { entries.last { $0.kind == .agent || $0.kind == .question } }

    /// As many messages as somebody still scrolls back to. More would make the page slow.
    static let most = 40

    init() {}

    /// Only the last answer, for when Orca can't hand over the rest.
    init(said: String, session: String? = nil) {
        self.session = session
        add(.agent, said)
    }

    init(_ json: JSONValue, said: String, session: String?) {
        self.session = session
        whole = true
        more = json["limited"].bool ?? false
        var steps = 0
        func close() { if steps > 0 { entries.append(Entry(id: entries.count, kind: .steps(steps))); steps = 0 } }
        for e in json["entries"].array {
            let text = (e["text"].string ?? "").trimmingCharacters(in: .whitespacesAndNewlines), cut = e["shortened"].bool ?? false
            switch e["kind"].string {
            case "message":
                if !text.isEmpty {
                    switch e["role"].string {
                    case "user": close(); add(.mine, text, cut)
                    case "assistant": close(); add(.agent, text, cut)
                    default: break                      // Orca's own remarks
                    }
                }
                steps += e["tools"].array.count
            case "tool": steps += 1
            case "question", "approval": close(); if !text.isEmpty { add(.question, text, cut) }
            case "error": close(); if !text.isEmpty { add(.problem, text, cut) }
            default: break
            }
        }
        close()
        // The file it is read from can be a moment behind what the agent already reported.
        hear(said)
        if entries.count > Self.most { entries.removeFirst(entries.count - Self.most); more = true }
    }

    /// Adds what the agent said, unless it is there already.
    mutating func hear(_ said: String) {
        let start = Self.letters(said)
        if !start.isEmpty, !entries.contains(where: { $0.kind == .agent && Self.letters($0.text) == start }) { add(.agent, said) }
    }
    /// What to show after a new reading. Orca sometimes can't read a session for a moment, and that must not empty the page.
    func after(_ old: Conversation?) -> Conversation {
        guard !whole, var kept = old, kept.whole, kept.session == session else { return self }
        entries.forEach { kept.hear($0.text) }
        return kept
    }

    private mutating func add(_ kind: Entry.Kind, _ text: String, _ cut: Bool = false) {
        // What the person wrote is shown as it is.
        entries.append(Entry(id: (entries.last?.id ?? -1) + 1, kind: kind, text: text, document: kind == .agent || kind == .question ? Document(markdown: text) : Document(), shortened: cut))
    }
    /// The beginning, without the spaces that Orca changes in its short copy.
    private static func letters(_ text: String) -> String { String(text.lazy.filter { !$0.isWhitespace }.prefix(160)) }
}

/// The page of an issue, divided between the issue and the agent.
enum Divide {
    static let least = 340.0, issue = 360.0

    /// How wide the agent's side is. Without a session it only holds a button and a note.
    static func width(_ chosen: Double?, total: Double, session: Bool) -> Double {
        let want = session ? chosen ?? min(860, total * 0.46) : min(420, total * 0.36, chosen ?? 420)
        return min(max(want, least), max(least, total - issue))
    }
}

/// Divides the width of a table between its columns. `natural` is what each needs to stay on one line.
func tableWidths(_ natural: [Double], total: Double) -> [Double] {
    let sum = natural.reduce(0, +)
    guard sum > 0, total > 0 else { return natural }
    // What is left over goes to the columns in proportion.
    if sum <= total { return natural.map { $0 * total / sum } }
    let least = natural.map { min($0, 90) }, small = least.reduce(0, +)
    if small >= total { return least.map { $0 * total / small } }
    return zip(natural, least).map { n, l in l + (n - l) * (total - small) / (sum - small) }
}
