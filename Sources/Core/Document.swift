import Foundation

/// Jira's rich text, in a form that can be shown, edited as Markdown and sent back.
struct Document: Equatable {
    struct Inline: Equatable {
        enum Mark: String { case strong, em, code, strike, underline }
        var text: String
        var marks: Set<Mark> = []
        var link: String?
        var mention: String?      // account id
    }
    /// A picture or a file inside the text.
    struct Media: Equatable {
        var id = ""               // the file service's id, not the one of the file in Jira
        var name = ""
        var link: String?         // a picture on another website
        var width: Double?
        var height: Double?
        /// The width somebody gave it in Jira.
        var shown: Double?
    }
    indirect enum Block: Equatable {
        case media([Media])
        case paragraph([Inline])
        case heading(Int, [Inline])
        case list(ordered: Bool, items: [[Block]])
        case code(language: String, String)
        case quote([Block])
        case rule
        /// The first row holds the titles.
        case table([[[Inline]]])
        /// Something Markdown has no form for, like a table or a picture. Shown as plain text.
        case other(String)
    }

    var blocks: [Block] = []
    /// False when editing would lose something, so the app sends people to Jira for that.
    var editable = true

    // MARK: From Jira

    init(blocks: [Block] = []) { self.blocks = blocks }

    init(adf: JSONValue) {
        var ok = true
        blocks = adf["content"].array.flatMap { Self.block($0, &ok) }
        editable = ok
    }

    private static func block(_ node: JSONValue, _ ok: inout Bool) -> [Block] {
        let children = node["content"].array
        switch node["type"].string ?? "" {
        case "paragraph":
            // Files between words come right after their paragraph.
            let inside = children.filter { $0["type"].string == "mediaInline" }.flatMap { media($0) }
            guard !inside.isEmpty else { return [.paragraph(inlines(children, &ok))] }
            ok = false
            let words = inlines(children.filter { $0["type"].string != "mediaInline" }, &ok)
            return (words.contains { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } ? [.paragraph(words)] : []) + [.media(inside)]
        case "heading": return [.heading(min(6, max(1, node["attrs"]["level"].int ?? 1)), inlines(children, &ok))]
        case "bulletList", "orderedList":
            var items: [[Block]] = []
            for item in children { items.append(item["content"].array.flatMap { block($0, &ok) }) }
            return [.list(ordered: node["type"].string == "orderedList", items: items)]
        case "codeBlock": return [.code(language: node["attrs"]["language"].string ?? "", children.compactMap { $0["text"].string }.joined())]
        case "blockquote": return [.quote(children.flatMap { block($0, &ok) })]
        case "rule": return [.rule]
        case "panel", "expand", "nestedExpand":
            ok = false
            let title = node["attrs"]["title"].string ?? ""
            return (title.isEmpty ? [] : [.paragraph([Inline(text: title, marks: [.strong])])]) + children.flatMap { block($0, &ok) }
        case "taskList", "decisionList":
            ok = false
            var items: [[Block]] = []
            for item in children {
                let mark = item["attrs"]["state"].string == "DONE" ? "☑ " : "☐ "
                items.append([.paragraph([Inline(text: mark)] + inlines(item["content"].array, &ok))])
            }
            return [.list(ordered: false, items: items)]
        case "table":
            if let rows = simple(children) { return [.table(rows)] }
            ok = false
            return [.other(children.map { row in row["content"].array.map { plain($0) }.joined(separator: " | ") }.joined(separator: "\n"))] + (media(node).isEmpty ? [] : [.media(media(node))])
        case "mediaSingle", "mediaGroup", "media":
            ok = false
            let captions = children.filter { $0["type"].string == "caption" }.map { Block.paragraph(inlines($0["content"].array, &ok).map { var i = $0; i.marks.insert(.em); return i }) }
            return [.media(media(node))] + captions
        case "blockCard", "embedCard":
            ok = false
            let url = node["attrs"]["url"].string ?? ""
            return url.isEmpty ? [] : [.paragraph([Inline(text: url, link: url)])]
        default:
            ok = false
            let text = plain(node)
            return text.isEmpty ? [] : [.other(text)]
        }
    }

    /// The cells of a table that Markdown can hold: titles in the first row, and one line in each cell.
    private static func simple(_ rows: [JSONValue]) -> [[[Inline]]]? {
        var out: [[[Inline]]] = [], ok = true
        for (n, row) in rows.enumerated() {
            var line: [[Inline]] = []
            for cell in row["content"].array {
                let inside = cell["content"].array, a = cell["attrs"]
                guard cell["type"].string == (n == 0 ? "tableHeader" : "tableCell"), (a["colspan"].int ?? 1) == 1, (a["rowspan"].int ?? 1) == 1, !a["background"].exists,
                      inside.count <= 1, inside.first.map({ $0["type"].string == "paragraph" }) ?? true else { return nil }
                let words = inlines(inside.first?["content"].array ?? [], &ok)
                if !ok || words.contains(where: { $0.text.contains("\n") }) { return nil }
                line.append(words)
            }
            out.append(line)
        }
        guard let count = out.first?.count, count > 0, out.allSatisfy({ $0.count == count }) else { return nil }
        return out
    }

    /// Every picture and file in a part of the text.
    private static func media(_ node: JSONValue, shown: Double? = nil) -> [Media] {
        let a = node["attrs"]
        func number(_ key: String) -> Double? { (a[key].raw as? NSNumber)?.doubleValue }
        switch node["type"].string ?? "" {
        case "media", "mediaInline":
            let external = a["type"].string == "external", link = a["url"].string
            return [Media(id: a["id"].string ?? "", name: a["alt"].string ?? "", link: external ? link ?? "" : nil, width: number("width"), height: number("height"), shown: shown)]
        case "mediaSingle": return node["content"].array.flatMap { media($0, shown: a["widthType"].string == "pixel" ? number("width") : nil) }
        default: return node["content"].array.flatMap { media($0) }
        }
    }
    var media: [Media] { Self.media(blocks) }
    private static func media(_ blocks: [Block]) -> [Media] {
        blocks.flatMap { block -> [Media] in
            switch block {
            case .media(let all): return all
            case .list(_, let items): return items.flatMap { media($0) }
            case .quote(let inside): return media(inside)
            default: return []
            }
        }
    }

    private static func inlines(_ nodes: [JSONValue], _ ok: inout Bool) -> [Inline] {
        var out: [Inline] = []
        for node in nodes {
            switch node["type"].string ?? "" {
            case "text":
                var inline = Inline(text: node["text"].string ?? "")
                for mark in node["marks"].array {
                    let type = mark["type"].string ?? ""
                    if type == "link" { inline.link = mark["attrs"]["href"].string }
                    else if let known = Inline.Mark(rawValue: type) { inline.marks.insert(known); if known == .underline { ok = false } }
                    else { ok = false }
                }
                out.append(inline)
            case "hardBreak": out.append(Inline(text: "\n"))
            case "mention":
                let name = node["attrs"]["text"].string ?? "@someone"
                out.append(Inline(text: name.hasPrefix("@") ? name : "@" + name, mention: node["attrs"]["id"].string))
            case "emoji": out.append(Inline(text: node["attrs"]["text"].string ?? node["attrs"]["shortName"].string ?? ""))
            case "inlineCard": let url = node["attrs"]["url"].string ?? ""; out.append(Inline(text: url, link: url))
            case "date":
                ok = false
                let seconds = (Double(node["attrs"]["timestamp"].string ?? "") ?? 0) / 1000
                out.append(Inline(text: JiraDate.dayText(Date(timeIntervalSince1970: seconds))))
            case "status": ok = false; out.append(Inline(text: node["attrs"]["text"].string ?? "", marks: [.strong]))
            default: ok = false; out.append(Inline(text: plain(node)))
            }
        }
        return out
    }

    private static func plain(_ node: JSONValue) -> String {
        if let text = node["text"].string { return text }
        if let text = node["attrs"]["text"].string { return text }
        return node["content"].array.map(plain).joined(separator: ["tableCell", "tableHeader", "table"].contains(node["type"].string ?? "") ? " " : "")
    }

    /// Markdown as people read it: mentions are only names, and `people` says who they are.
    static func readable(_ markdown: String) -> (text: String, people: [String: String]) {
        var text = "", people: [String: String] = [:], rest = markdown[...]
        while let found = rest.range(of: #"\[@[^\]\n]+\]\(mention:[^)\s]+\)"#, options: .regularExpression) {
            let parts = rest[found].dropFirst().dropLast().components(separatedBy: "](mention:")
            text += rest[..<found.lowerBound]
            // Two people with the same name stay apart.
            if parts.count == 2, people[parts[0]] == nil || people[parts[0]] == parts[1] { people[parts[0]] = parts[1]; text += parts[0] }
            else { text += rest[found] }
            rest = rest[found.upperBound...]
        }
        return (text + rest, people)
    }
    /// Turns the names back into mentions.
    static func mentioning(_ text: String, _ people: [String: String]) -> String {
        let names = people.keys.sorted { $0.count > $1.count }
        var out = "", i = text.startIndex
        while i < text.endIndex {
            if text[i] == "@", i == text.startIndex || text[text.index(before: i)] != "[", let name = names.first(where: { text[i...].hasPrefix($0) }) {
                out += "[\(name)](mention:\(people[name]!))"
                i = text.index(i, offsetBy: name.count)
            } else { out.append(text[i]); i = text.index(after: i) }
        }
        return out
    }

    /// Everyone mentioned, by account id.
    static func mentions(in node: JSONValue) -> Set<String> {
        var found = Set(node["content"].array.flatMap { mentions(in: $0) })
        if node["type"].string == "mention", let id = node["attrs"]["id"].string { found.insert(id) }
        return found
    }

    // MARK: To Jira

    var adf: [String: Any] {
        let content = Self.adf(blocks)
        return ["type": "doc", "version": 1, "content": content.isEmpty ? [["type": "paragraph", "content": [Any]()]] : content]
    }

    /// Jira takes no titles, lines, tables or quotes inside a list or a quote.
    private static func plain(_ blocks: [Block]) -> [Block] {
        blocks.flatMap { block -> [Block] in
            switch block {
            case .heading(_, let i): return [.paragraph(i.map { var x = $0; x.marks.insert(.strong); return x })]
            case .rule: return []
            case .table(let rows): return rows.map { .paragraph(Array($0.joined(separator: [Inline(text: "  ")]))) }
            case .quote(let inside): return plain(inside)
            default: return [block]
            }
        }
    }

    private static func adf(_ blocks: [Block]) -> [[String: Any]] {
        blocks.map { block in
            switch block {
            case .paragraph(let i): return ["type": "paragraph", "content": adf(i)]
            case .heading(let level, let i): return ["type": "heading", "attrs": ["level": level], "content": adf(i)]
            case .list(let ordered, let items):
                return ["type": ordered ? "orderedList" : "bulletList", "content": items.map { item -> [String: Any] in
                    let inside = adf(plain(item))
                    return ["type": "listItem", "content": inside.isEmpty ? [["type": "paragraph", "content": [Any]()]] : inside]
                }]
            case .code(let language, let text):
                return ["type": "codeBlock", "attrs": language.isEmpty ? [:] : ["language": language],
                        "content": text.isEmpty ? [] : [["type": "text", "text": text]]]
            case .quote(let inside): return ["type": "blockquote", "content": adf(plain(inside))]
            case .rule: return ["type": "rule"]
            case .table(let rows):
                return ["type": "table", "content": rows.enumerated().map { n, row -> [String: Any] in
                    ["type": "tableRow", "content": row.map { ["type": n == 0 ? "tableHeader" : "tableCell", "content": [["type": "paragraph", "content": adf($0)] as [String: Any]]] as [String: Any] }]
                }]
            case .other(let text): return ["type": "paragraph", "content": adf([Inline(text: text)])]
            case .media: return ["type": "paragraph", "content": adf([Inline(text: words([block]))])]
            }
        }
    }

    private static func adf(_ inlines: [Inline]) -> [[String: Any]] {
        inlines.flatMap { inline -> [[String: Any]] in
            if let id = inline.mention { return [["type": "mention", "attrs": ["id": id, "text": inline.text]]] }
            // Jira refuses code that is also bold or slanted.
            let kept = inline.marks.contains(.code) ? [.code] : inline.marks
            var marks: [[String: Any]] = kept.sorted { $0.rawValue < $1.rawValue }.map { ["type": $0.rawValue] }
            if let link = inline.link { marks.append(["type": "link", "attrs": ["href": link]]) }
            let lines = inline.text.components(separatedBy: "\n")
            return lines.enumerated().flatMap { i, line -> [[String: Any]] in
                var out: [[String: Any]] = i > 0 ? [["type": "hardBreak"]] : []
                if !line.isEmpty { out.append(marks.isEmpty ? ["type": "text", "text": line] : ["type": "text", "text": line, "marks": marks]) }
                return out
            }
        }
    }

    // MARK: Markdown

    var markdown: String { Self.markdown(blocks) }

    /// Only the words, on one line.
    var words: String { Self.words(blocks).split(whereSeparator: \.isWhitespace).joined(separator: " ") }
    private static func words(_ blocks: [Block]) -> String {
        blocks.map { block -> String in
            switch block {
            case .paragraph(let parts), .heading(_, let parts): return parts.map(\.text).joined()
            case .list(_, let items): return items.map { words($0) }.joined(separator: " ")
            case .quote(let inside): return words(inside)
            case .code(_, let text), .other(let text): return text
            case .rule: return ""
            case .table(let rows): return rows.map { $0.map { $0.map(\.text).joined() }.joined(separator: " ") }.joined(separator: " ")
            case .media(let all): return all.map { "[File: \($0.name.isEmpty ? $0.link ?? "picture" : $0.name)]" }.joined(separator: " ")
            }
        }.joined(separator: " ")
    }

    private static func markdown(_ blocks: [Block]) -> String {
        blocks.map { block -> String in
            switch block {
            case .paragraph(let i): return markdown(i)
            case .heading(let level, let i): return String(repeating: "#", count: level) + " " + markdown(i)
            case .list(let ordered, let items):
                return items.enumerated().map { n, item -> String in
                    let lead = ordered ? "\(n + 1). " : "- "
                    let pad = String(repeating: " ", count: lead.count)
                    let inside = item.enumerated().map { i, b -> String in
                        // A list directly under its line, other blocks after a blank line.
                        let text = markdown([b])
                        if i == 0 { return text }
                        if case .list = b { return "\n" + text }
                        return "\n\n" + text
                    }.joined()
                    return lead + inside.components(separatedBy: "\n").enumerated().map { $0 == 0 || $1.isEmpty ? $1 : pad + $1 }.joined(separator: "\n")
                }.joined(separator: "\n")
            case .code(let language, let text): return "```\(language)\n\(text)\n```"
            case .quote(let inside): return markdown(inside).components(separatedBy: "\n").map { $0.isEmpty ? ">" : "> " + $0 }.joined(separator: "\n")
            case .rule: return "---"
            case .table(let rows):
                var lines = rows.map { "| " + $0.map { markdown($0).replacingOccurrences(of: "|", with: "\\|").replacingOccurrences(of: "\n", with: " ") }.joined(separator: " | ") + " |" }
                lines.insert("|" + String(repeating: "---|", count: rows.first?.count ?? 0), at: min(1, lines.count))
                return lines.joined(separator: "\n")
            case .other(let text): return text
            case .media: return words([block])
            }
        }.joined(separator: "\n\n")
    }

    private static func markdown(_ inlines: [Inline]) -> String {
        inlines.map { i -> String in
            if let id = i.mention { return "[\(i.text)](mention:\(id))" }
            if i.marks.contains(.code) { return "`\(i.text)`" }
            var text = i.text
            if i.link == text { return text }                       // a bare link
            text = text.map { "\\`*[]~".contains($0) ? "\\\($0)" : String($0) }.joined()
            text = text.components(separatedBy: "\n").map { line in
                line.range(of: #"^(#{1,6} |[-+] |>|\d+\. |---)"#, options: .regularExpression) == nil ? line : "\\" + line
            }.joined(separator: "\n")
            func wrap(_ mark: String) {
                let body = text.trimmingCharacters(in: .whitespaces)
                guard !body.isEmpty, let r = text.range(of: body) else { return }
                text.replaceSubrange(r, with: mark + body + mark)
            }
            if i.marks.contains(.em) { wrap("*") }
            if i.marks.contains(.strong) { wrap("**") }
            if i.marks.contains(.strike) { wrap("~~") }
            if let link = i.link { text = "[\(text)](\(link))" }
            return text
        }.joined()
    }

    init(markdown: String) {
        blocks = Self.parse(markdown.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n"))
    }

    private static func item(_ line: String) -> (ordered: Bool, lead: Int)? {
        guard let r = line.range(of: #"^([-*+]|\d{1,9}[.)]) +"#, options: .regularExpression) else { return nil }
        return (line.first!.isNumber, line.distance(from: line.startIndex, to: r.upperBound))
    }

    private static func cells(_ line: String) -> [String] {
        var out = [""], escaped = false
        for c in line.trimmingCharacters(in: .whitespaces) {
            if escaped { out[out.count - 1] += c == "|" ? "|" : "\\" + String(c); escaped = false }
            else if c == "\\" { escaped = true }
            else if c == "|" { out.append("") }
            else { out[out.count - 1].append(c) }
        }
        if escaped { out[out.count - 1] += "\\" }
        out = out.map { $0.trimmingCharacters(in: .whitespaces) }
        if out.count > 1, out[0].isEmpty { out.removeFirst() }
        if out.count > 1, out[out.count - 1].isEmpty { out.removeLast() }
        return out
    }
    /// The number of columns when a table starts with these two lines.
    private static func table(_ title: String, _ line: String) -> Int? {
        guard title.contains("|"), line.contains("|"), line.range(of: #"^\s*\|?\s*:?-+:?\s*(\|\s*:?-+:?\s*)*\|?\s*$"#, options: .regularExpression) != nil else { return nil }
        let count = cells(title).count
        return cells(line).count == count ? count : nil
    }

    private static func parse(_ lines: [String]) -> [Block] {
        var out: [Block] = [], text: [String] = [], i = 0
        func flush() { if !text.isEmpty { out.append(.paragraph(inline(text.joined(separator: "\n")))); text = [] } }
        while i < lines.count {
            let line = lines[i], bare = line.trimmingCharacters(in: .whitespaces)
            if bare.isEmpty { flush(); i += 1; continue }
            if bare.hasPrefix("```") {
                flush()
                var code: [String] = []
                i += 1
                while i < lines.count, !lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("```") { code.append(lines[i]); i += 1 }
                out.append(.code(language: String(bare.dropFirst(3)).trimmingCharacters(in: .whitespaces), code.joined(separator: "\n")))
                i += 1
            } else if i + 1 < lines.count, let count = table(line, lines[i + 1]) {
                flush()
                var rows = [cells(line)]
                i += 2
                while i < lines.count, lines[i].contains("|") { rows.append(cells(lines[i])); i += 1 }
                out.append(.table(rows.map { row in (0..<count).map { $0 < row.count ? inline(row[$0]) : [] } }))
            } else if let r = line.range(of: #"^#{1,6} +"#, options: .regularExpression) {
                flush()
                out.append(.heading(line[r].filter { $0 == "#" }.count, inline(String(line[r.upperBound...]))))
                i += 1
            } else if bare.range(of: #"^(-{3,}|\*{3,}|_{3,})$"#, options: .regularExpression) != nil {
                flush(); out.append(.rule); i += 1
            } else if line.hasPrefix(">") {
                flush()
                var inside: [String] = []
                while i < lines.count, lines[i].hasPrefix(">") {
                    let rest = lines[i].dropFirst()
                    inside.append(String(rest.hasPrefix(" ") ? rest.dropFirst() : rest)); i += 1
                }
                out.append(.quote(parse(inside)))
            } else if let first = item(line) {
                flush()
                var items: [[Block]] = []
                while i < lines.count, let next = item(lines[i]), next.ordered == first.ordered {
                    var inside = [String(lines[i].dropFirst(next.lead))]
                    i += 1
                    while i < lines.count {
                        let l = lines[i]
                        let blank = l.trimmingCharacters(in: .whitespaces).isEmpty
                        let indent = l.prefix { $0 == " " }.count
                        if blank {
                            // Part of the item only if more of it follows.
                            guard i + 1 < lines.count, lines[i + 1].prefix(while: { $0 == " " }).count >= min(2, next.lead),
                                  !lines[i + 1].trimmingCharacters(in: .whitespaces).isEmpty else { break }
                            inside.append("")
                        } else if indent >= min(2, next.lead) { inside.append(String(l.dropFirst(min(indent, next.lead)))) }
                        else if item(l) == nil, inside.last != "" { inside.append(l) }
                        else { break }
                        i += 1
                    }
                    items.append(parse(inside))
                    while i + 1 < lines.count, lines[i].trimmingCharacters(in: .whitespaces).isEmpty, item(lines[i + 1])?.ordered == first.ordered { i += 1 }
                }
                out.append(.list(ordered: first.ordered, items: items))
            } else {
                text.append(line); i += 1
            }
        }
        flush()
        return out
    }

    private static func inline(_ source: String) -> [Inline] {
        var out: [Inline] = [], plain = ""
        let s = Array(source)
        var i = 0
        func flush() { if !plain.isEmpty { out.append(Inline(text: plain)); plain = "" } }
        func find(_ mark: String, from start: Int) -> Int? {
            let m = Array(mark)
            var j = start
            while j + m.count <= s.count {
                if s[j] == "\\" { j += 2; continue }
                if Array(s[j..<(j + m.count)]) == m, j > start, !(m.count == 1 && m[0] == "*" && j + 1 < s.count && s[j + 1] == "*") { return j }
                j += 1
            }
            return nil
        }
        while i < s.count {
            let c = s[i]
            if c == "\\", i + 1 < s.count, "\\`*_[]~#-+>.()!".contains(s[i + 1]) || s[i + 1].isNumber {
                // Before a number, as in "\1. ", only the backslash goes.
                plain.append(s[i + 1]); i += 2; continue
            }
            if c == "`", let end = find("`", from: i + 1) {
                flush(); out.append(Inline(text: String(s[(i + 1)..<end]), marks: [.code])); i = end + 1; continue
            }
            var matched = false
            for (mark, kind) in [("**", Inline.Mark.strong), ("~~", .strike), ("*", .em)] where !matched {
                let m = Array(mark)
                guard i + m.count < s.count, Array(s[i..<(i + m.count)]) == m, !s[i + m.count].isWhitespace,
                      let end = find(mark, from: i + m.count), !s[end - 1].isWhitespace else { continue }
                flush()
                out += inline(String(s[(i + m.count)..<end])).map { var x = $0; x.marks.insert(kind); return x }
                i = end + m.count
                matched = true
            }
            if matched { continue }
            if c == "[", let close = find("]", from: i + 1), close + 1 < s.count, s[close + 1] == "(",
               let end = s[(close + 2)...].firstIndex(of: ")") {
                let target = String(s[(close + 2)..<end]), label = inline(String(s[(i + 1)..<close]))
                if target.hasPrefix("mention:") {
                    flush(); out.append(Inline(text: label.map(\.text).joined(), mention: String(target.dropFirst(8)))); i = end + 1; continue
                }
                if target.range(of: #"^(https?|mailto):"#, options: .regularExpression) != nil {
                    flush(); out += label.map { var x = $0; x.link = target; return x }; i = end + 1; continue
                }
            }
            if c == "h", i == 0 || !(s[i - 1].isLetter || s[i - 1].isNumber) {
                let rest = String(s[i...])
                if let r = rest.range(of: #"^https?://[^\s<>\[\]]*[^\s<>\[\].,;:!?)'"]"#, options: .regularExpression) {
                    flush(); let url = String(rest[r]); out.append(Inline(text: url, link: url)); i += url.count; continue
                }
            }
            plain.append(c); i += 1
        }
        flush()
        return out
    }

    /// Without any formatting, for agents and search.
    var isEmpty: Bool { markdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}
