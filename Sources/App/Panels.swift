#if canImport(AppKit)
import SwiftUI

/// ⌥Space: find an issue or do something, from any app.
struct SwitcherView: View {
    @ObservedObject var model: AppModel
    var close: () -> Void
    var home: () -> Void
    @Local var text = ""
    @Local var chosen = 0
    @Local var found: [IssueSummary] = []
    @Local var searching = false

    private struct Item: Identifiable { var id: String; var name: String; var detail: String; var side: String; var dot: Color; var key: String?; var run: () -> Void }

    private var items: [Item] {
        let words = text.lowercased().split(separator: " ")
        let linked = issueKey(in: text)
        var out: [Item] = []
        func issue(_ s: IssueSummary) -> Item {
            let agent = model.agents[s.key]
            let state = agent?.state == .needsYou ? "\(agent!.agentName) is waiting for you" : agent?.state == .working ? "\(agent!.agentName) is working" : s.status
            return Item(id: s.key, name: s.summary, detail: state, side: s.key, dot: Look.dot(s, agent, model.settings), key: s.key) { model.open(s.key) }
        }
        let known = model.known.filter { s in words.allSatisfy { "\(s.key) \(s.summary) \(s.assignee ?? "")".lowercased().contains($0) } }
        let waiting = Set(model.needs.map(\.key))
        out += known.sorted { (waiting.contains($0.key) ? 0 : 1) < (waiting.contains($1.key) ? 0 : 1) }.prefix(text.isEmpty ? 5 : 6).map(issue)
        if let linked, !out.contains(where: { $0.key == linked }) { out.insert(Item(id: linked, name: "Open \(linked)", detail: "From Jira", side: "", dot: .accentColor, key: linked) { model.open(linked) }, at: 0) }
        out += found.filter { f in !out.contains { $0.key == f.key } }.prefix(5).map(issue)
        let actions: [Item] = model.state.views.map { v in Item(id: v.id, name: v.name, detail: "View", side: "", dot: Look.quiet) { model.viewID = v.id; model.tab = nil; model.settingsShown = false; home() } } + [
            Item(id: "new", name: "New view", detail: "Make a list of your own", side: "", dot: Look.quiet) { model.tab = nil; model.settingsShown = false; home(); model.sheet = .view(SavedView(name: "New view", rules: [Rule(.status, not: true, [Rule.done])]), isNew: true) },
            Item(id: "refresh", name: "Check Jira now", detail: "Reads all views again", side: "", dot: Look.quiet) { model.refresh() }]
        out += actions.filter { a in words.allSatisfy { a.name.lowercased().contains($0) } }.prefix(text.isEmpty ? 3 : 4)
        return out
    }

    var body: some View {
        let items = items, chosen = min(chosen, max(0, items.count - 1))
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Image(systemName: "magnifyingglass").font(.system(size: 18)).foregroundStyle(.secondary)
                KeyField(placeholder: "Issue, Jira link or view", text: $text, size: 20, move: { self.chosen = max(0, min(items.count - 1, chosen + $0)) },
                         enter: { command in if items.indices.contains(chosen) { go(items[chosen], work: command) } }, cancel: close)
                if searching { ProgressView().controlSize(.small) }
            }
            .padding(.horizontal, 22).frame(height: 62)
            Divider()
            VStack(spacing: 2) {
                ForEach(Array(items.enumerated()), id: \.element.id) { n, item in
                    Button { go(item, work: false) } label: {
                        HStack(spacing: 13) {
                            Dot(color: n == chosen ? .white : item.dot)
                            VStack(alignment: .leading, spacing: 1) { Text(item.name).fontWeight(.medium).lineLimit(1); Text(item.detail).font(.system(size: 12)).opacity(0.8) }
                            Spacer()
                            Text(item.side).font(.system(size: 13)).opacity(0.8)
                        }
                        .foregroundStyle(n == chosen ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                        .padding(.horizontal, 12).frame(minHeight: 46)
                        .background(n == chosen ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: 11)).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                if items.isEmpty { Text(searching ? "Looking in Jira" : "Nothing found.").foregroundStyle(.secondary).padding(20) }
            }
            .padding(10)
            Divider()
            HStack(spacing: 20) { Text("↩ Open"); Text("⌘↩ Start work or open in Orca"); Text("esc Close"); Spacer() }.font(.system(size: 12)).foregroundStyle(.secondary).padding(.horizontal, 22).padding(.vertical, 10)
        }
        .frame(width: 640).fixedSize(horizontal: false, vertical: true)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22))
        .overlay(RoundedRectangle(cornerRadius: 22).strokeBorder(.quaternary))
        .frame(maxHeight: .infinity, alignment: .top)
        .task(id: text) {
            self.chosen = 0
            found = []
            guard text.trimmingCharacters(in: .whitespaces).count > 2, issueKey(in: text) == nil, let client = model.client else { searching = false; return }
            searching = true
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard !Task.isCancelled else { return }
            let new = (try? await client.search("text ~ \(JQL.quote(text)) ORDER BY updated DESC", limit: 8)) ?? []
            if !Task.isCancelled { found = new; searching = false }
        }
    }
    private func go(_ item: Item, work: Bool) {
        close()
        if work, let key = item.key { model.open(key); model.openSession(key) } else { item.run() }
    }
}

/// What the menu bar icon shows.
struct MenuPanel: View {
    @ObservedObject var model: AppModel
    var close: () -> Void
    var openApp: () -> Void
    @Local var text = ""

    private var view: SavedView? { model.state.views.first { $0.id == model.settings.menuView } ?? model.state.views.first }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !model.connected {
                Text("Connect your Jira to begin.").padding(8)
                Button("Set up ZenJira") { close(); openApp() }.buttonStyle(.main)
            } else {
                HStack(spacing: 9) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    KeyField(placeholder: "Find an issue or paste a link", text: $text, enter: { _ in if let first = results.first { open(first.key) } else if let key = issueKey(in: text) { open(key) } }, cancel: close)
                }
                .padding(.horizontal, 13).frame(height: 36).background(.quaternary.opacity(0.6), in: Capsule())
                if text.isEmpty {
                    if !model.needs.isEmpty, model.settings.needsInMenu { NeedsBox(model: model, limit: 3, compact: true) }
                    if let view {
                        VStack(alignment: .leading, spacing: 0) {
                            Menu { ForEach(model.state.views) { v in Button(v.name) { model.edit { $0.settings.menuView = v.id } } } } label: { Text(view.name).font(.system(size: 15, weight: .semibold)) }
                                .menuStyle(.borderlessButton).fixedSize().padding(.horizontal, 6).padding(.bottom, 4)
                            let all = model.lists[view.id] ?? []
                            rows(Array((view.sections(all, model.settings).first?.issues ?? []).prefix(6)))
                            if all.isEmpty { Text(model.listProblems[view.id] ?? "Nothing here.").foregroundStyle(.secondary).padding(6) }
                        }
                    }
                } else if results.isEmpty, let key = issueKey(in: text) { Button("Open \(key)") { open(key) }.buttonStyle(.quiet) }
                else { rows(results); if results.isEmpty { Text("Not in your views. Press ⌥Space to search all of Jira.").foregroundStyle(.secondary).padding(6) } }
                Divider()
                HStack {
                    Button("Open ZenJira") { close(); openApp() }.buttonStyle(.bare)
                    Spacer()
                    if let last = model.lastRefresh { Text("Checked \(JiraDate.ago(last))" + (JiraDate.ago(last) == "now" ? "" : " ago")).font(.system(size: 12)).foregroundStyle(.secondary) }
                    if !model.settings.needsInMenu, !model.needs.isEmpty { NeedsBell(model: model) { model.edit { $0.settings.needsInMenu = true } } }
                    Button { model.refresh() } label: { Image(systemName: "arrow.clockwise") }.buttonStyle(.bare).help("Check now").accessibilityLabel("Check now")
                    Button { close(); model.settingsShown = true; openApp() } label: { Image(systemName: "gearshape") }.buttonStyle(.bare).help("Settings").accessibilityLabel("Settings")
                }
            }
        }
        .font(.system(size: 13)).padding(14).frame(width: 400, alignment: .leading)
    }

    private var results: [IssueSummary] {
        let words = text.lowercased().split(separator: " ")
        return words.isEmpty ? [] : Array(model.known.filter { s in words.allSatisfy { "\(s.key) \(s.summary)".lowercased().contains($0) } }.prefix(7))
    }
    private func open(_ key: String) { close(); model.open(key) }
    private func rows(_ issues: [IssueSummary]) -> some View {
        ForEach(issues) { i in
            Button { open(i.key) } label: {
                let agent = model.agents[i.key]
                HStack(spacing: 10) {
                    Dot(color: Look.dot(i, agent, model.settings))
                    Text(i.summary).lineLimit(1); Spacer(minLength: 8)
                    Text(agent?.state == .needsYou ? "Needs you" : agent?.state == .working ? "Agent working" : i.status).foregroundStyle(agent?.state == .needsYou ? Look.warn : .secondary).fixedSize()
                }.frame(minHeight: 34)
            }
            .buttonStyle(RowButton(inset: 6))
        }
    }
}
#endif
