#if canImport(AppKit)
import SwiftUI

/// The whole window: tabs on top, and Home or one issue under them.
struct MainView: View {
    @ObservedObject var model: AppModel
    var openSwitcher: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            if model.guide {
                GuideView(model: model)
            } else {
                TabBar(model: model, openSwitcher: openSwitcher)
                if model.settingsShown { SettingsView(model: model) }
                else if let key = model.tab { IssueView(model: model, key: key).id(key) }
                else { HomeView(model: model) }
            }
        }
        .frame(minWidth: 720, minHeight: 480)
        .background(Look.back)
        .overlay(alignment: .bottom) { ToastView(model: model) }
        .animation(.easeOut(duration: 0.15), value: model.toast)
        .sheet(item: $model.sheet) { sheet in
            switch sheet {
            case .view(let view, let isNew): ViewEditor(model: model, view: view, isNew: isNew)
            case .start(let key): StartView(model: model, key: key)
            case .move(let key, let step, let suggestion): MoveView(model: model, key: key, step: step, suggestion: suggestion)
            }
        }
        .ignoresSafeArea()
    }
}

struct TabBar: View {
    @ObservedObject var model: AppModel
    var openSwitcher: () -> Void

    var body: some View {
        HStack(alignment: .bottom, spacing: 4) {
            Color.clear.frame(width: 74, height: 1)      // room for the window's own buttons
            Tab(title: "Home", dot: nil, on: model.tab == nil && !model.settingsShown, help: "Home  ⌘0") { model.select(0) }
            ForEach(Array(model.state.tabs.enumerated()), id: \.element) { n, key in
                let known = model.summary(key)
                Tab(title: model.title(key), dot: known.map { Look.dot($0, model.agents[key], model.settings) } ?? Look.quiet,
                    on: model.tab == key && !model.settingsShown, help: "\(key)  \(model.title(key))" + (n < 9 ? "  ⌘\(n + 1)" : ""),
                    close: { model.close(key) }) { model.open(key) }
            }
            Spacer(minLength: 8)
            Group {
                if model.release != nil {
                    Button { model.settingsShown = true } label: { Image(systemName: "arrow.down.circle.fill").foregroundStyle(Color.accentColor) }.help("A new version is available").accessibilityLabel("A new version is available")
                }
                Button(action: openSwitcher) { Image(systemName: "magnifyingglass") }.help("Find an issue  ⌘K").accessibilityLabel("Find an issue")
                Button { model.settingsShown.toggle() } label: { Image(systemName: "gearshape") }.help("Settings  ⌘,").accessibilityLabel("Settings")
            }
            .buttonStyle(.bare).padding(.bottom, 4)
        }
        .padding(.trailing, 12).padding(.top, 8)
        .frame(height: 48, alignment: .bottom)
        .background(WindowDrag())
        .background(Look.bar)
    }

    private struct Tab: View {
        var title: String, dot: Color?, on: Bool, help: String
        var close: (() -> Void)?
        var action: () -> Void
        @Local private var over = false

        var body: some View {
            HStack(spacing: 8) {
                if let dot { Dot(color: dot) }
                Text(title).lineLimit(1).truncationMode(.tail).fontWeight(on ? .semibold : .regular)
                if let close, over || on {
                    Button(action: close) { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).frame(width: 18, height: 18).contentShape(Rectangle()) }
                        .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("Close \(title)")
                }
            }
            .font(.system(size: 13))
            .padding(.horizontal, 14)
            .frame(maxWidth: dot == nil ? nil : 230, minHeight: 38, maxHeight: 38)
            .background(on ? AnyShapeStyle(Look.back) : AnyShapeStyle(.quaternary.opacity(over ? 0.6 : 0)), in: UnevenRoundedRectangle(topLeadingRadius: 11, topTrailingRadius: 11))
            .contentShape(Rectangle())
            .onTapGesture(perform: action)
            .onHover { over = $0 }
            .help(help)
            .accessibilityElement(children: .combine).accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton).accessibilityAction(.default, action)
        }
    }
}

/// Lets the empty part of the tab bar move the window.
struct WindowDrag: NSViewRepresentable {
    final class Handle: NSView {
        override func mouseDown(with event: NSEvent) { event.clickCount == 2 ? window?.zoom(nil) : window?.performDrag(with: event) }
    }
    func makeNSView(context: Context) -> NSView { Handle() }
    func updateNSView(_ view: NSView, context: Context) {}
}

struct HomeView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                if !model.needs.isEmpty { NeedsBox(model: model, limit: 5) }
                Flow(gap: 22) {
                    ForEach(model.state.views) { view in
                        let on = view.id == model.view?.id
                        Button { model.viewID = view.id } label: {
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Text(view.name).font(.system(size: on ? 25 : 17, weight: on ? .bold : .medium)).foregroundStyle(on ? .primary : .secondary)
                                if let n = model.lists[view.id]?.count { Text("\(n)").font(.system(size: 14)).foregroundStyle(.secondary) }
                            }
                        }
                        .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
                        .contextMenu { ViewMenu(model: model, view: view) }
                    }
                    if let view = model.view {
                        Menu { ViewMenu(model: model, view: view) } label: { Image(systemName: "ellipsis") }
                            .menuStyle(.button).buttonStyle(.bare).menuIndicator(.hidden).fixedSize().help("Change this view").accessibilityLabel("Change this view")
                    }
                    Button("New view") { model.sheet = .view(SavedView(name: "New view", rules: [Rule(.status, not: true, [Rule.done])]), isNew: true) }.buttonStyle(.quiet)
                }
                if let view = model.view { IssueList(model: model, view: view).id(view.id) }
            }
            .padding(.horizontal, 28).padding(.top, 30).padding(.bottom, 60)
            .frame(maxWidth: 940).frame(maxWidth: .infinity)
        }
    }
}

struct ViewMenu: View {
    @ObservedObject var model: AppModel
    var view: SavedView
    var body: some View {
        Button("Edit View…") { model.sheet = .view(view, isNew: false) }
        Button("Duplicate") {
            var copy = view
            copy.id = UUID().uuidString
            copy.name += " 2"
            model.sheet = .view(copy, isNew: true)
        }
        Divider()
        Button("Move Left") { model.shift(view, by: -1) }.disabled(model.state.views.first?.id == view.id)
        Button("Move Right") { model.shift(view, by: 1) }.disabled(model.state.views.last?.id == view.id)
        Divider()
        Button("Copy JQL") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(view.query(model.settings), forType: .string) }
        Button("Delete View", role: .destructive) { model.delete(view) }
    }
}

/// What waits for the person, with a button for each.
struct NeedsBox: View {
    @ObservedObject var model: AppModel
    var limit: Int
    var compact = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(model.needs.prefix(limit)) { item in
                let layout = compact ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 16))
                layout {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.title).fontWeight(.semibold).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                        Text(item.detail).foregroundStyle(.secondary).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    HStack(spacing: 4) {
                        Button(item.kind == .mention ? "Reply" : item.kind == .agent ? "Answer" : "Look") { model.open(item.key) }.buttonStyle(.main)
                        Button("Dismiss") { model.dismiss(item) }.buttonStyle(.bare).foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 11)
            }
            if model.needs.count > limit { Text("and \(model.needs.count - limit) more").foregroundStyle(.secondary).padding(.bottom, 10) }
        }
        .padding(.horizontal, compact ? 14 : 20).padding(.vertical, 5)
        .background(Look.ask, in: RoundedRectangle(cornerRadius: 17))
        .accessibilityElement(children: .contain).accessibilityLabel("Needs you")
    }
}

struct IssueList: View {
    @ObservedObject var model: AppModel
    var view: SavedView
    var limit = 200
    @Local private var unfolded: Set<String> = []

    var body: some View {
        let all = model.lists[view.id]
        VStack(alignment: .leading, spacing: 0) {
            if let problem = model.listProblems[view.id] {
                HStack { Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(Look.warn); Spacer(); Button("Edit view") { model.sheet = .view(view, isNew: false) }.buttonStyle(.quiet) }.padding(.bottom, 14)
            }
            if let all {
                if all.isEmpty, model.listProblems[view.id] == nil { Text("Nothing here.").foregroundStyle(.secondary).padding(.vertical, 12) }
                ForEach(view.sections(all, model.settings), id: \.name) { section in
                    let open = !section.folded || unfolded.contains(section.name)
                    if !section.name.isEmpty {
                        Button { if section.folded { if !unfolded.insert(section.name).inserted { unfolded.remove(section.name) } } } label: {
                            HStack(spacing: 6) {
                                if section.folded { Image(systemName: open ? "chevron.down" : "chevron.right").font(.system(size: 10, weight: .bold)).frame(width: 12) }
                                Text(section.name).fontWeight(.semibold)
                                Text("\(section.issues.count)").foregroundStyle(.secondary)
                                Spacer()
                            }
                            .font(.system(size: 13)).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).padding(.top, 20).padding(.bottom, 8)
                    }
                    if open {
                        LazyVStack(spacing: 0) { ForEach(section.issues.prefix(limit)) { IssueRow(model: model, issue: $0, view: view, depth: 0) } }
                        if section.issues.count > limit { Text("\(section.issues.count - limit) more. Narrow the view to see them.").foregroundStyle(.secondary).padding(.vertical, 12) }
                    }
                }
            } else if model.listProblems[view.id] == nil { ProgressView().controlSize(.small).padding(.vertical, 12) }
        }
    }
}

struct IssueRow: View {
    @ObservedObject var model: AppModel
    var issue: IssueSummary
    var view: SavedView
    var depth: Int
    @Local private var open = false

    var body: some View {
        let agent = model.agents[issue.key], inside = model.children[issue.key]
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 4) {
                if view.tree {
                    Button { open.toggle(); if open { model.inside([issue.key]) } } label: { Image(systemName: open ? "chevron.down" : "chevron.right").font(.system(size: 10, weight: .bold)).frame(width: 18, height: 28).contentShape(Rectangle()) }
                        .buttonStyle(.plain).foregroundStyle(.secondary).opacity(inside?.isEmpty == true ? 0 : 1).disabled(inside?.isEmpty == true)
                        .accessibilityLabel(open ? "Hide what is inside" : "Show what is inside")
                }
                Button { model.open(issue.key) } label: {
                    HStack(spacing: 14) {
                        Dot(color: Look.dot(issue, agent, model.settings))
                        Text(issue.summary).font(.system(size: depth == 0 ? 15 : 14, weight: .medium)).lineLimit(1)
                        Spacer(minLength: 12)
                        if view.tree, let inside, !inside.isEmpty { DoneBar(done: inside.filter { $0.isDone(model.settings) }.count, all: inside.count) }
                        if let agent, agent.state == .working || agent.state == .needsYou {
                            Text(agent.state == .working ? "\(agent.agentName) working" : "\(agent.agentName) needs you").foregroundStyle(agent.state == .working ? Look.good : Look.warn)
                        }
                        ForEach(view.columns, id: \.self) { column in
                            Text(text(column)).foregroundStyle(late(column) ? Look.warn : .secondary).lineLimit(1).monospacedDigit().frame(minWidth: column == .key ? 74 : nil, maxWidth: 170, alignment: .trailing).fixedSize(horizontal: column == .key, vertical: true)
                        }
                    }
                    .font(.system(size: 13)).padding(.vertical, 11)
                }
                .buttonStyle(RowButton(inset: 6))
                .contextMenu {
                    Button("Open") { model.open(issue.key) }
                    Button(model.session(issue.key) == nil ? "Start Work…" : "Open in Orca") { model.openSession(issue.key) }
                    Divider()
                    if let link = model.link(issue.key) {
                        Button("Open in Jira") { NSWorkspace.shared.open(link) }
                        Button("Copy Link") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(link.absoluteString, forType: .string) }
                    }
                }
            }
            .padding(.leading, CGFloat(depth) * 26)
            if open {
                if let inside { ForEach(inside) { IssueRow(model: model, issue: $0, view: view, depth: depth + 1) } }
                else { ProgressView().controlSize(.small).padding(10) }
            }
        }
    }

    private func late(_ c: SavedView.Column) -> Bool {
        guard c == .due, let due = issue.due, let day = JiraDate.day(due), !issue.isDone(model.settings) else { return false }
        return day < Date()
    }
    private func text(_ c: SavedView.Column) -> String {
        switch c {
        case .status: return issue.status
        case .assignee: return issue.assignee ?? "Nobody"
        case .reporter: return issue.reporter ?? ""
        case .due: return issue.due.map { JiraDate.friendly($0) } ?? ""
        case .priority: return issue.priority ?? ""
        case .type: return issue.type
        case .feature: return issue.parentSummary ?? ""
        case .updated: return issue.updated.map { JiraDate.ago($0) } ?? ""
        case .key: return issue.key
        }
    }
}

struct DoneBar: View {
    var done: Int, all: Int
    var body: some View {
        HStack(spacing: 10) {
            Capsule().fill(.quaternary).frame(width: 90, height: 6)
                .overlay(alignment: .leading) { Capsule().fill(Color.accentColor).frame(width: 90 * CGFloat(done) / CGFloat(max(1, all)), height: 6) }
            Text("\(done) of \(all) done").foregroundStyle(.secondary).monospacedDigit()
        }
        .fixedSize()
    }
}
#endif
