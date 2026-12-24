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
                if !model.settings.needsInWindow, !model.needs.isEmpty { NeedsBell(model: model) { model.edit { $0.settings.needsInWindow = true }; model.select(0) } }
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
        @Local var over = false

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
    /// The widths while a line between two columns is dragged.
    @Local var live: [Double]?

    var body: some View {
        GeometryReader { space in
            // What a row has, inside the page's margins and its own.
            let total = Double(space.size.width) - 2 * 28 - 2 * Double(IssueRow.inset)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                    VStack(alignment: .leading, spacing: 24) {
                        if !model.needs.isEmpty, model.settings.needsInWindow { NeedsBox(model: model, limit: 5) }
                        names
                    }
                    .padding(.top, 30).padding(.bottom, 16)
                    if let view = model.view {
                        let widths = live.flatMap { $0.count == view.columns.count ? $0 : nil } ?? view.columnWidths(total: total)
                        Section {
                            IssueList(model: model, view: view, widths: widths).id(view.id)
                        } header: {
                            ColumnHeader(model: model, view: view, widths: widths, total: total, live: $live).id("columns-" + view.id)
                        }
                    }
                }
                .padding(.horizontal, 28).padding(.bottom, 60)
            }
        }
    }

    private var names: some View {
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
    }
}

/// Names the columns. Drag a name to move its column, and the line in front of it to change the widths.
struct ColumnHeader: View {
    @ObservedObject var model: AppModel
    var view: SavedView
    var widths: [Double]
    var total: Double
    @Binding var live: [Double]?
    @Local var before: [Double]?
    @Local var moving: SavedView.Column?
    @Local var shift: CGFloat = 0

    var body: some View {
        HStack(spacing: 0) {
            Text("Issue").padding(.leading, view.tree ? 45 : 23).frame(maxWidth: .infinity, alignment: .leading)
            ForEach(Array(view.columns.enumerated()), id: \.element) { i, column in cell(i, column) }
        }
        .font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
        .padding(.horizontal, IssueRow.inset)
        .background(Look.back)
        .contentShape(Rectangle())
        .contextMenu {
            ForEach(SavedView.Column.allCases, id: \.self) { column in
                Toggle(column.name, isOn: Binding(get: { view.columns.contains(column) }, set: { on in model.arrange(view) { $0.show(column, on) } }))
            }
            Divider()
            Button("Usual Widths") { model.arrange(view) { $0.widths = [:] } }.disabled(view.widths.isEmpty)
        }
        .accessibilityElement(children: .contain).accessibilityLabel("Columns")
    }

    private func cell(_ i: Int, _ column: SavedView.Column) -> some View {
        let held = moving == column, x: CGFloat = held ? shift : aside(i)
        return Text(column.name).lineLimit(1)
            .padding(.leading, IssueRow.gap).frame(width: width(i), height: 34, alignment: .leading)
            .background(held ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
            .offset(x: x).zIndex(held ? 1 : 0)
            .animation(held ? nil : .easeOut(duration: 0.15), value: x)
            .gesture(drag(i, column))
            .overlay(alignment: .leading) { line(i) }
            .help("Drag to move this column")
    }
    private func drag(_ i: Int, _ column: SavedView.Column) -> some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .global)
            .onChanged { moving = column; shift = $0.translation.width }
            .onEnded { drag in
                let place = SavedView.landing(widths, from: i, by: Double(drag.translation.width))
                moving = nil; shift = 0
                if place != i { model.arrange(view) { $0.move(column, to: place) } }
            }
    }

    private func width(_ i: Int) -> CGFloat { widths.indices.contains(i) ? CGFloat(widths[i]) : 100 }

    /// The other columns make room for the one that is dragged.
    private func aside(_ i: Int) -> CGFloat {
        guard let moving, let from = view.columns.firstIndex(of: moving), from != i else { return 0 }
        let to = SavedView.landing(widths, from: from, by: Double(shift))
        if i > from, i <= to { return -width(from) }
        if i < from, i >= to { return width(from) }
        return 0
    }

    private func line(_ i: Int) -> some View {
        Rectangle().fill(.tertiary).frame(width: 1, height: 14)
            .frame(width: 12, height: 34).contentShape(Rectangle())
            .pointerStyle(.columnResize)
            .highPriorityGesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { drag in
                    let start = before ?? widths
                    if before == nil { before = start }
                    live = SavedView.dragLine(start, before: i, by: Double(drag.translation.width), total: total)
                }
                .onEnded { _ in
                    if let live { model.arrange(view) { $0.keep(live) } }
                    live = nil; before = nil
                })
            .offset(x: -6).opacity(moving == nil ? 1 : 0)
            .help("Drag to change the width")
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
    @Local var all = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Text("Needs you").font(.system(size: compact ? 14 : 16, weight: .semibold)).accessibilityAddTraits(.isHeader)
                Text("\(model.needs.count)").foregroundStyle(.secondary)
                Spacer()
                Button("Hide") {
                    model.edit { if compact { $0.settings.needsInMenu = false } else { $0.settings.needsInWindow = false } }
                    if !compact { model.say("Hidden. Click the bell at the top to show it again.") }
                }
                .buttonStyle(.bare).foregroundStyle(.secondary).help(compact ? "Hide this here. The bell below brings it back" : "Hide this here. The bell at the top brings it back")
            }
            .padding(.top, 5)
            if !compact { Text("Comments that mention you, and coding agents that wait for your answer").foregroundStyle(.secondary).padding(.bottom, 5) }
            ForEach(model.needs.prefix(all ? 100 : limit)) { item in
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
                .padding(.vertical, 10)
            }
            if model.needs.count > limit {
                if compact { Text("and \(model.needs.count - limit) more").foregroundStyle(.secondary).padding(.bottom, 10) }
                else { Button(all ? "Show fewer" : "Show \(model.needs.count - limit) more") { all.toggle() }.buttonStyle(.bare).foregroundStyle(.secondary).padding(.leading, -6).padding(.bottom, 4) }
            }
        }
        .padding(.horizontal, compact ? 14 : 20).padding(.vertical, 7)
        .background(Look.ask, in: RoundedRectangle(cornerRadius: 17))
        .accessibilityElement(children: .contain).accessibilityLabel("Needs you")
    }
}

/// Brings back what "Hide" took away.
struct NeedsBell: View {
    @ObservedObject var model: AppModel
    var action: () -> Void
    var body: some View {
        Button(action: action) { HStack(spacing: 4) { Image(systemName: "bell"); Text("\(model.needs.count)").monospacedDigit() } }
            .buttonStyle(.bare).help("Show what needs you").accessibilityLabel("Show what needs you, \(model.needs.count)")
    }
}

struct IssueList: View {
    @ObservedObject var model: AppModel
    var view: SavedView
    var widths: [Double]
    var limit = 200
    @Local var over: String?

    var body: some View {
        let all = model.lists[view.id]
        VStack(alignment: .leading, spacing: 0) {
            if let problem = model.listProblems[view.id] {
                HStack { Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(Look.warn); Spacer(); Button("Edit view") { model.sheet = .view(view, isNew: false) }.buttonStyle(.quiet) }.padding(.vertical, 14)
            }
            if let all {
                let sections = view.sections(all, model.settings), names = sections.map(\.name)
                if all.isEmpty, model.listProblems[view.id] == nil { Text("Nothing here.").foregroundStyle(.secondary).padding(.vertical, 12) }
                if sections.first?.name.isEmpty == false { Divider() }
                ForEach(sections, id: \.name) { section in
                    if section.name.isEmpty { rows(section) }
                    else if view.short { VStack(spacing: 0) { GroupTitle(model: model, view: view, section: section, names: []); rows(section) } }
                    else {
                        VStack(spacing: 0) { GroupTitle(model: model, view: view, section: section, names: names); rows(section) }
                            .background(over == section.name ? AnyShapeStyle(Color.accentColor.opacity(0.14)) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: 10))
                            .contentShape(Rectangle())
                            .dropDestination(for: String.self) { dropped, _ in
                                guard let name = dropped.first.flatMap(GroupTitle.name), names.contains(name), name != section.name else { return false }
                                model.arrange(view) { $0.moveGroup(name, to: section.name, shown: names) }
                                return true
                            } isTargeted: { on in if on { over = section.name } else if over == section.name { over = nil } }
                    }
                }
            } else if model.listProblems[view.id] == nil { ProgressView().controlSize(.small).padding(.vertical, 12) }
        }
    }

    @ViewBuilder private func rows(_ section: SavedView.Section) -> some View {
        if section.name.isEmpty || view.isOpen(section) {
            LazyVStack(spacing: 0) { ForEach(section.issues.prefix(limit)) { IssueRow(model: model, issue: $0, view: view, widths: widths, depth: 0) } }
            if section.issues.count > limit { Text("\(section.issues.count - limit) more. Narrow the view to see them.").foregroundStyle(.secondary).padding(.vertical, 12) }
        }
    }
}

/// The name of a group. A click folds it, and dragging it onto another group takes that group's place.
struct GroupTitle: View {
    @ObservedObject var model: AppModel
    var view: SavedView
    var section: SavedView.Section
    /// Every group on the page. Empty when their order is fixed.
    var names: [String]
    @Local var hover = false

    private static let mark = "zenjira-group:"
    static func name(_ dropped: String) -> String? { dropped.hasPrefix(mark) ? String(dropped.dropFirst(mark.count)) : nil }

    var body: some View {
        if names.count > 1 {
            title.draggable(Self.mark + section.name) { Text(section.name).font(.system(size: 13, weight: .semibold)).padding(.horizontal, 12).padding(.vertical, 7) }
                .contextMenu {
                    let i = names.firstIndex(of: section.name) ?? 0
                    Button("Move Up") { move(i - 1) }.disabled(i == 0)
                    Button("Move Down") { move(i + 1) }.disabled(i == names.count - 1)
                    Button("Move to Top") { move(0) }.disabled(i == 0)
                }
                .help("Drag to move this group. Click to fold it")
        } else { title }
    }

    private var title: some View {
        let open = view.isOpen(section)
        return HStack(spacing: 6) {
            Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold)).rotationEffect(.degrees(open ? 90 : 0)).foregroundStyle(.secondary).frame(width: 12)
            Text(section.name).fontWeight(.semibold)
            Text("\(section.issues.count)").foregroundStyle(.secondary)
            Spacer()
            if hover, names.count > 1 { Image(systemName: "line.3.horizontal").foregroundStyle(.tertiary).padding(.trailing, IssueRow.inset) }
        }
        .font(.system(size: 13)).padding(.top, 18).padding(.bottom, 8).padding(.leading, 4)
        .contentShape(Rectangle())
        .onTapGesture(perform: flip).onHover { hover = $0 }
        .accessibilityElement(children: .combine).accessibilityAddTraits([.isButton, .isHeader]).accessibilityValue(open ? "Open" : "Folded").accessibilityAction(.default, flip)
    }

    private func flip() { model.arrange(view) { $0.flip(section.name) } }
    private func move(_ i: Int) { if names.indices.contains(i) { model.arrange(view) { $0.moveGroup(section.name, to: names[i], shown: names) } } }
}

struct IssueRow: View {
    @ObservedObject var model: AppModel
    var issue: IssueSummary
    var view: SavedView
    var widths: [Double]
    var depth: Int
    @Local var open = false

    static let inset: CGFloat = 6, gap: CGFloat = 14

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
                    HStack(spacing: 0) { HStack(spacing: 14) {
                        Dot(color: Look.dot(issue, agent, model.settings))
                        Text(issue.summary).font(.system(size: depth == 0 ? 15 : 14, weight: .medium)).lineLimit(1)
                        Spacer(minLength: 12)
                        if view.tree, let inside, !inside.isEmpty { DoneBar(done: inside.filter { $0.isDone(model.settings) }.count, all: inside.count) }
                        if let agent, agent.state == .working || agent.state == .needsYou {
                            Text(agent.state == .working ? "\(agent.agentName) working" : "\(agent.agentName) needs you").foregroundStyle(agent.state == .working ? Look.good : Look.warn).lineLimit(1)
                        }
                    }.frame(maxWidth: .infinity)
                        ForEach(Array(zip(view.columns, widths)), id: \.0) { column, width in
                            Text(text(column)).foregroundStyle(late(column) ? Look.warn : .secondary).lineLimit(1).monospacedDigit().padding(.leading, Self.gap).frame(width: CGFloat(width), alignment: .leading)
                        }
                    }
                    .font(.system(size: 13)).padding(.vertical, 11)
                }
                .buttonStyle(RowButton(inset: Self.inset))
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
                if let inside { ForEach(inside) { IssueRow(model: model, issue: $0, view: view, widths: widths, depth: depth + 1) } }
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
