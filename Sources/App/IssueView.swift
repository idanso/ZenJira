#if canImport(AppKit)
import SwiftUI
import UniformTypeIdentifiers

/// One issue: the person's fields and the talk on the left, the coding agent on the right.
struct IssueView: View {
    @ObservedObject var model: AppModel
    var key: String
    /// While the line between the two sides is dragged.
    @Local var live: Double?
    @Local var before: Double?

    var body: some View {
        if let issue = model.issues[key] {
            GeometryReader { space in
                let total = Double(space.size.width), full = model.full.contains(key)
                // Side by side when there is room, under each other when there isn't.
                if total > 900 { sides(issue, total, full) }
                else {
                    ZStack {
                        page(issue) { if !full { AgentPane(model: model, issue: issue, full: false).frame(height: max(420, space.size.height * 0.85)) } }
                        if full { AgentPane(model: model, issue: issue, full: true) }
                    }
                }
            }
            .task { model.readTalk(key) }
            .onAppear { model.look(key) }
            .onDisappear { model.lookAway(key) }
        } else {
            VStack(spacing: 14) {
                if let problem = model.issueProblems[key] {
                    Text(problem).multilineTextAlignment(.center)
                    HStack { Button("Try again") { model.load(key) }.buttonStyle(.quiet); if let link = model.link(key) { Link("Open in Jira", destination: link) } }
                } else { ProgressView() }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onAppear { model.load(key) }
        }
    }
}

extension IssueView {
    private func page(_ issue: Issue, @ViewBuilder _ below: () -> some View) -> some View { IssuePage(model: model, issue: issue, below: below()) }

    private func sides(_ issue: Issue, _ total: Double, _ full: Bool) -> some View {
        let session = model.session(key) != nil
        let width = Divide.width(live ?? model.settings.agentWidth, total: total, session: session)
        // The issue stays under the agent's full page, so nothing that is being typed there gets lost.
        return ZStack(alignment: .topTrailing) {
            page(issue) { EmptyView() }.frame(width: total - width).frame(maxWidth: .infinity, alignment: .leading)
                // Out of the way, or it would still catch the scroll wheel.
                .offset(x: full ? -2 * total : 0).allowsHitTesting(!full).accessibilityHidden(full)
            AgentPane(model: model, issue: issue, full: full).frame(width: full ? total : width)
            if !full, session { line(width, total).offset(x: 9 - width) }
        }
    }

    /// Dragged to divide the page.
    private func line(_ width: Double, _ total: Double) -> some View {
        Capsule().fill(.tertiary).frame(width: 5, height: 48)
            .frame(width: 18).frame(maxHeight: .infinity).contentShape(Rectangle())
            .pointerStyle(.columnResize)
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { drag in
                    let start = before ?? width
                    if before == nil { before = start }
                    live = Divide.width(start - Double(drag.translation.width), total: total, session: true)
                }
                .onEnded { _ in keep(live); live = nil; before = nil })
            .simultaneousGesture(TapGesture(count: 2).onEnded { keep(nil) })
            .help("Drag to change the width. Double-click for the usual one.")
            .accessibilityElement().accessibilityLabel("Width of the agent's side")
            .accessibilityAdjustableAction { keep(Divide.width(width + ($0 == .increment ? 60 : -60), total: total, session: true)) }
    }
    private func keep(_ width: Double?) { model.edit { $0.settings.agentWidth = width?.rounded() } }
}

/// The parts of the page, in their order.
enum Part: String, CaseIterable { case description = "Description", files = "Files", comments = "Comments", links = "Links", history = "History" }

/// The issue on one page, with a bar that stays in view and jumps to its parts.
private struct IssuePage<Below: View>: View {
    @ObservedObject var model: AppModel
    var issue: Issue
    var below: Below
    /// Where the parts and the bar are on the page.
    @Local var tops: [Part: CGFloat] = [:]
    @Local var barTop: CGFloat = .infinity
    @Local var place = Place()
    /// The last part that was clicked. A short part at the end can't come to the top, so its place alone doesn't tell.
    @Local var picked: (part: Part, at: Date)?

    struct Place: Equatable { var part = Part.description; var stuck = false }
    private static var space: String { "issue page" }
    private static var bar: CGFloat { 45 }
    private static func name(_ part: Part) -> String { "part " + part.rawValue }

    var body: some View {
        let tops = tops, barTop = barTop
        ScrollViewReader { reader in
            ScrollView {
                VStack(spacing: 0) {
                    VStack(alignment: .leading, spacing: 20) {
                        Top(model: model, issue: issue)
                        bar(reader).onGeometryChange(for: CGFloat.self) { $0.frame(in: .named(Self.space)).minY } action: { self.barTop = $0 }.padding(.top, -8)
                        ForEach(Part.allCases, id: \.self) { part in
                            section(part)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                // Leaves room for the bar above a part that was jumped to.
                                // The name differs from the one that ForEach gives, or the page would scroll to that, without the room.
                                .padding(.top, Self.bar + 14).id(Self.name(part))
                                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named(Self.space)).minY } action: { self.tops[part] = $0 }
                                .padding(.top, -(Self.bar + 14))
                                .padding(.top, part == .description ? 0 : 8)
                        }
                    }
                    .textSelection(.enabled).padding(.horizontal, 32).padding(.vertical, 26)
                    below
                }
                .coordinateSpace(.named(Self.space))
            }
            .onScrollGeometryChange(for: Place.self) { scroll in
                let y = scroll.contentOffset.y + scroll.contentInsets.top
                return Place(part: Part.allCases.last { (tops[$0] ?? .infinity) <= y + 40 } ?? .description, stuck: y > barTop)
            } action: { _, new in
                place = new
                if let picked, Date().timeIntervalSince(picked.at) > 1 { self.picked = nil }
            }
            .overlay(alignment: .top) { if place.stuck { bar(reader).padding(.horizontal, 32).background(Look.back) } }
            .onChange(of: model.toComment) { _, _ in DispatchQueue.main.async { withAnimation { reader.scrollTo(CommentsView.box, anchor: .center) } } }
        }
    }

    @ViewBuilder private func section(_ part: Part) -> some View {
        switch part {
        case .description: DescriptionView(model: model, issue: issue)
        case .files: FilesView(model: model, issue: issue)
        case .comments: CommentsView(model: model, issue: issue)
        case .links: LinksView(model: model, issue: issue)
        case .history: HistoryView(issue: issue)
        }
    }

    private func count(_ part: Part) -> Int {
        switch part {
        case .files: return issue.files.count
        case .comments: return issue.commentCount
        case .links: return issue.links.count + issue.children.count
        default: return 0
        }
    }

    private func bar(_ reader: ScrollViewProxy) -> some View {
        ViewThatFits(in: .horizontal) {
            names(reader, 24)
            names(reader, 13)
            names(reader, 9, size: 13)
            ScrollView(.horizontal) { names(reader, 16) }.scrollIndicators(.never)
        }
        .frame(maxWidth: .infinity, alignment: .leading).frame(height: Self.bar)
        .overlay(alignment: .bottom) { Rectangle().fill(.quaternary).frame(height: 1) }
        .accessibilityElement(children: .contain).accessibilityLabel("Parts of the issue")
    }

    private func names(_ reader: ScrollViewProxy, _ gap: CGFloat, size: CGFloat = 14) -> some View {
        let now = picked?.part ?? place.part, fresh = issue.comments.contains { model.isNew($0, issue.key) }
        return HStack(spacing: gap) {
            ForEach(Part.allCases, id: \.self) { part in
                Button {
                    picked = (part, Date())
                    withAnimation { reader.scrollTo(Self.name(part), anchor: .top) }
                } label: {
                    HStack(spacing: 5) {
                        Text(part.rawValue).fontWeight(.semibold)
                        if count(part) > 0 { Text("\(count(part))").foregroundStyle(.secondary) }
                        if part == .comments, fresh { Circle().fill(Look.me).frame(width: 7, height: 7).accessibilityLabel("New") }
                    }
                    .font(.system(size: size)).lineLimit(1).fixedSize()
                    .foregroundStyle(part == now ? .primary : .secondary)
                    .frame(height: Self.bar).contentShape(Rectangle())
                    .overlay(alignment: .bottom) { if part == now { Capsule().fill(Color.accentColor).frame(height: 3) } }
                }
                .buttonStyle(.plain).accessibilityAddTraits(part == now ? .isSelected : [])
            }
        }
    }
}

/// The title, the status and the fields that matter.
private struct Top: View {
    @ObservedObject var model: AppModel
    var issue: Issue
    @Local var allFields = false
    @Local var search = ""
    @Local var editingTitle = false
    @Local var title = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                if let link = model.link(issue.key) { Link(issue.key, destination: link).help("Open in Jira") }
                if let parent = issue.summary.parentKey {
                    Button(issue.summary.parentSummary ?? parent) { model.open(parent) }.buttonStyle(.plain).foregroundStyle(.secondary).lineLimit(1).help("Open \(parent)")
                }
                Text(issue.summary.type).foregroundStyle(.secondary).lineLimit(1)
                Spacer()
                if model.busy.contains("change-" + issue.key) || model.busy.contains("issue-" + issue.key) { ProgressView().controlSize(.small) }
            }
            heading
            line
            if allFields { panel }
        }
    }

    @ViewBuilder private var heading: some View {
        if editingTitle {
            TextField("Title", text: $title, axis: .vertical).textFieldStyle(.plain).font(.system(size: 26, weight: .bold))
                .onSubmit { model.rename(issue.key, title); editingTitle = false }
                .onExitCommand { editingTitle = false }
        } else {
            Text(issue.summary.summary).font(.system(size: 26, weight: .bold)).fixedSize(horizontal: false, vertical: true)
                .onTapGesture { if issue.canEditSummary { title = issue.summary.summary; editingTitle = true } }
                .help(issue.canEditSummary ? "Click to change the title" : "")
                .accessibilityAddTraits(.isHeader)
        }
    }

    /// The pinned fields after each other. Empty ones only take space here if the person picked them.
    private var line: some View {
        let picked = model.state.pinned[issue.summary.type] != nil
        let shown = issue.pinned(model.pins(issue)).filter { picked || (!$0.text.isEmpty && $0.id != "parent") }
        return Flow(gap: 20, lineGap: 4) {
            StatusButton(model: model, issue: issue)
            ForEach(shown) { FieldChip(model: model, issue: issue, field: $0) }
            Button(allFields ? "Fewer fields" : "All fields") { allFields.toggle(); search = "" }
                .buttonStyle(.plain).foregroundStyle(Color.accentColor).fontWeight(.medium).frame(height: 30)
        }
        .font(.system(size: 14))
    }

    private var panel: some View {
        let pins = model.pins(issue), found = issue.fields.filter { !pins.contains($0.id) && (search.isEmpty || $0.name.localizedCaseInsensitiveContains(search)) }
        let columns = [GridItem(.adaptive(minimum: 230), spacing: 28, alignment: .topLeading)]
        return VStack(alignment: .leading, spacing: 6) {
            Text("Pinned fields are always shown under the title.").font(.system(size: 13)).foregroundStyle(.secondary).padding(.top, 8)
            LazyVGrid(columns: columns, alignment: .leading, spacing: 0) {
                ForEach(issue.pinned(pins)) { field in FieldRow(model: model, issue: issue, field: field, pinned: true) }
            }
            Divider().padding(.vertical, 4)
            TextField("Find a field", text: $search).textFieldStyle(.roundedBorder)
            LazyVGrid(columns: columns, alignment: .leading, spacing: 0) {
                ForEach(found) { field in FieldRow(model: model, issue: issue, field: field, pinned: false) }
            }
        }
        .padding(.horizontal, 18).padding(.vertical, 8)
        .background(Look.pane, in: RoundedRectangle(cornerRadius: 16))
    }
}

private struct DescriptionView: View {
    @ObservedObject var model: AppModel
    var issue: Issue
    @Local var editingText = false
    @Local var text = ""

    var body: some View { description }

    @ViewBuilder private var description: some View {
        if editingText {
            VStack(alignment: .leading, spacing: 10) {
                TextEditor(text: $text).font(.system(size: 14)).scrollContentBackground(.hidden).frame(minHeight: 220).padding(10).background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 12))
                HStack {
                    Button("Save") { model.describe(issue.key, text); editingText = false }.buttonStyle(.main).keyboardShortcut(.return, modifiers: .command)
                    Button("Cancel") { editingText = false }.buttonStyle(.bare)
                    Text("**bold**, *slanted*, `code`, - lists, # headings").font(.system(size: 12)).foregroundStyle(.secondary)
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 8) {
                if issue.description.isEmpty { Text("No description.").foregroundStyle(.secondary) } else { RichText(document: issue.description, media: { AnyView(MediaView(shelf: model.shelf, issue: issue, media: $0)) }).font(.system(size: 15)).lineSpacing(3) }
                if issue.canEditDescription { Button("Edit description") { text = issue.description.markdown; editingText = true }.buttonStyle(.plain).foregroundStyle(.secondary) }
                else if !issue.description.editable, let link = model.link(issue.key) {
                    HStack(spacing: 4) { Text("This has parts that only Jira can edit, like a picture or a panel.").foregroundStyle(.secondary); Link("Edit in Jira", destination: link) }.font(.system(size: 13))
                }
            }
        }
    }
}

struct StatusButton: View {
    @ObservedObject var model: AppModel
    var issue: Issue
    var body: some View {
        Menu {
            Section("Move to") { ForEach(issue.transitions) { step in Button(step.title) { model.move(issue.key, step) } } }
            if issue.transitions.isEmpty { Text("Your workflow has no next step here") }
        } label: { Text(issue.summary.status).font(.system(size: 14, weight: .semibold)).padding(.horizontal, 4) }
            .menuStyle(.button).buttonStyle(.borderedProminent).buttonBorderShape(.capsule).controlSize(.large).fixedSize()
            .accessibilityLabel("Status: \(issue.summary.status)")
    }
}

// MARK: Fields

/// A field and its value on one line. A click changes it.
private struct FieldChip: View {
    @ObservedObject var model: AppModel
    var issue: Issue
    var field: FieldInfo
    @Local var editing = false

    var body: some View {
        Button { if field.kind != .readOnly { editing = true } } label: {
            HStack(spacing: 7) {
                Text(field.name).foregroundStyle(.secondary)
                Text(field.text.isEmpty ? (field.kind == .readOnly ? "None" : "Add") : field.text.replacingOccurrences(of: "\n", with: " "))
                    .fontWeight(field.text.isEmpty ? .regular : .medium).foregroundStyle(field.text.isEmpty ? .secondary : .primary).frame(maxWidth: 260, alignment: .leading)
            }
            .lineLimit(1).frame(height: 30)
        }
        .buttonStyle(RowButton(inset: 0)).fixedSize().disabled(field.kind == .readOnly)
        .help(field.kind == .readOnly ? "This can only be changed in Jira" : "Change \(field.name)")
        .popover(isPresented: $editing, arrowEdge: .bottom) {
            FieldEditor(model: model, key: issue.key, field: field) { input in editing = false; if let input { model.set(issue.key, field, input) } }
        }
    }
}

private struct FieldRow: View {
    @ObservedObject var model: AppModel
    var issue: Issue
    var field: FieldInfo
    var pinned: Bool
    @Local var editing = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(field.name).foregroundStyle(.secondary).lineLimit(2).frame(width: 96, alignment: .leading)
            Button { if field.kind != .readOnly { editing = true } } label: {
                Text(field.text.isEmpty ? (field.kind == .readOnly ? "None" : "Add") : field.text.replacingOccurrences(of: "\n", with: " ")).fontWeight(field.text.isEmpty ? .regular : .medium)
                    .foregroundStyle(field.text.isEmpty ? .secondary : .primary).lineLimit(2).multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading).contentShape(Rectangle())
            }
            .buttonStyle(.plain).disabled(field.kind == .readOnly)
            .help(field.kind == .readOnly ? "This can only be changed in Jira" : "Change \(field.name)")
            .popover(isPresented: $editing, arrowEdge: .bottom) {
                FieldEditor(model: model, key: issue.key, field: field) { input in editing = false; if let input { model.set(issue.key, field, input) } }
            }
            Button(pinned ? "Unpin" : "Pin") { model.pin(issue, field.id, !pinned) }.buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(Color.accentColor)
        }
        .font(.system(size: 14))
        .accessibilityElement(children: .contain)
    }
}

/// The right way to enter a value for each kind of field.
struct FieldEditor: View {
    @ObservedObject var model: AppModel
    var key: String
    var field: FieldInfo
    /// What was picked here before but isn't in Jira yet.
    var picks: [String]?
    /// nil means nothing changes.
    var done: ([String]?) -> Void

    @Local var text = ""
    @Local var date = Date()
    @Local var picked: Set<String> = []
    @Local var options: [FieldInfo.Option] = []
    @Local var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(field.name).font(.headline)
            switch field.kind {
            case .text, .number, .parent:
                TextField(field.kind == .parent ? "OPS-12" : field.name, text: $text).textFieldStyle(.roundedBorder).onSubmit { done([text]) }
                buttons { done([text]) }
            case .labels:
                TextField("Labels, with commas between", text: $text).textFieldStyle(.roundedBorder).onSubmit { done(labels) }
                buttons { done(labels) }
            case .longText:
                TextEditor(text: $text).font(.system(size: 13)).frame(width: 420, height: 200).overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.quaternary))
                buttons { done([text]) }
            case .date:
                DatePicker("", selection: $date, displayedComponents: .date).datePickerStyle(.graphical).labelsHidden()
                buttons { done([JiraDate.dayText(date)]) }
            case .choice:
                list(field.options, clear: !field.required) { done([$0]) }
            case .choices:
                ScrollView { VStack(alignment: .leading, spacing: 6) { ForEach(field.options, id: \.id) { o in
                    Toggle(o.name, isOn: Binding(get: { picked.contains(o.id) }, set: { if $0 { picked.insert(o.id) } else { picked.remove(o.id) } }))
                } }.frame(maxWidth: .infinity, alignment: .leading) }.frame(maxHeight: 280)
                buttons { done(field.options.map(\.id).filter(picked.contains)) }
            case .person, .people, .sprint:
                TextField(field.kind == .sprint ? "Find a sprint" : "Find a person", text: $text).textFieldStyle(.roundedBorder)
                if let problem { Text(problem).foregroundStyle(Look.warn) }
                if field.kind == .person, let me = model.client?.site { Button("Assign to me") { done([me.accountID]) }.buttonStyle(.quiet) }
                list(options, clear: !field.required) { id in done(field.kind == .people ? chosen.filter { $0 != id } + (chosen.contains(id) ? [] : [id]) : [id]) }
            case .readOnly: EmptyView()
            }
        }
        .padding(16).frame(minWidth: 260)
        .onAppear(perform: begin)
        .task(id: text) { await find() }
    }

    private var chosen: [String] { picks ?? field.chosen }
    private var labels: [String] { text.split { $0 == "," || $0 == " " }.map(String.init) }

    private func begin() {
        switch field.kind {
        case .labels: text = chosen.joined(separator: ", ")
        case .date: date = (picks?.first ?? field.value.string).flatMap(JiraDate.day) ?? Date()
        case .choices: picked = Set(chosen)
        case .parent: text = picks?.first ?? field.value["key"].string ?? ""
        case .longText: text = picks?.first ?? Document(adf: field.value).markdown
        case .text, .number: text = picks?.first ?? field.text
        default: break
        }
    }

    private func find() async {
        guard [.person, .people, .sprint].contains(field.kind), let client = model.client else { return }
        try? await Task.sleep(nanoseconds: 250_000_000)
        guard !Task.isCancelled else { return }
        do {
            options = field.kind == .sprint ? try await client.suggestions("sprint", text) : try await client.people(text, for: key).map { .init(id: $0.id, name: $0.name) }
            problem = nil
        } catch { if !Task.isCancelled { problem = AppModel.message(error) } }
    }

    private func buttons(_ save: @escaping () -> Void) -> some View {
        HStack {
            Button("Save", action: save).buttonStyle(.main).keyboardShortcut(.defaultAction)
            if !field.required, !field.text.isEmpty { Button("Clear") { done([]) }.buttonStyle(.bare) }
        }
    }

    private func list(_ options: [FieldInfo.Option], clear: Bool, _ pick: @escaping (String) -> Void) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(options, id: \.id) { o in
                    Button { pick(o.id) } label: {
                        HStack { Text(o.name); Spacer(); if chosen.contains(o.id) { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) } }.frame(minHeight: 30)
                    }
                    .buttonStyle(RowButton())
                }
                if clear, !field.text.isEmpty { Button { done([]) } label: { Text("None").foregroundStyle(.secondary).frame(minHeight: 30) }.buttonStyle(RowButton()) }
            }
        }
        .frame(maxHeight: 300).fixedSize(horizontal: false, vertical: true)
    }
}

/// Asks for what a workflow step needs.
struct MoveView: View {
    @ObservedObject var model: AppModel
    var key: String
    var step: Transition
    var suggestion: String?
    @Local var values: [String: [String]] = [:]
    @Local var editing: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Move \(key) to \(step.to)").font(.system(size: 18, weight: .bold))
            Text("Your workflow asks for this first.").foregroundStyle(.secondary)
            ForEach(step.missing + step.fields.filter { !$0.filled.isEmpty && $0.kind != .readOnly }) { field in
                HStack {
                    Text(field.name).frame(width: 130, alignment: .leading).foregroundStyle(.secondary)
                    Button(shown(field)) { editing = field.id }.buttonStyle(.quiet)
                        .popover(isPresented: Binding(get: { editing == field.id }, set: { if !$0 { editing = nil } })) {
                            FieldEditor(model: model, key: key, field: field, picks: values[field.id]) { input in editing = nil; if let input { values[field.id] = input } }
                        }
                }
            }
            HStack {
                Button("Move") { model.sheet = nil; model.move(key, step, values: values, suggestion: suggestion) }.buttonStyle(.main).disabled(step.fields.contains { (values[$0.id] ?? $0.filled).isEmpty })
                Button("Cancel") { model.sheet = nil }.buttonStyle(.quiet).keyboardShortcut(.cancelAction)
            }
        }
        .padding(28).frame(width: 460, alignment: .leading)
    }
    private func shown(_ field: FieldInfo) -> String {
        let value = values[field.id] ?? field.filled
        if value.isEmpty { return "Choose" }
        if value == field.filled { return field.text }
        return value.map { v in field.options.first { $0.id == v }?.name ?? v }.joined(separator: ", ")
    }
}

// MARK: Comments, history and links

struct PartTitle<More: View>: View {
    var name: String
    var count = 0
    @ViewBuilder var more: More
    var body: some View {
        HStack(spacing: 8) {
            Text(name).font(.system(size: 17, weight: .bold)).accessibilityAddTraits(.isHeader)
            if count > 0 { Text("\(count)").font(.system(size: 16)).foregroundStyle(.secondary) }
            Spacer(minLength: 8)
            more
        }
    }
}

private struct CommentsView: View {
    static let box = "comment box"
    @ObservedObject var model: AppModel
    var issue: Issue
    /// People picked with @, so their names become real mentions.
    @Local var people: [String: String] = [:]

    var body: some View {
        let oldest = model.settings.oldestFirst, hues = People.colors(issue.comments.map(\.authorID), count: Look.people.count), last = issue.comments.last?.id
        VStack(alignment: .leading, spacing: 12) {
            PartTitle(name: "Comments", count: issue.commentCount) {
                if issue.commentCount > 1 {
                    Button { model.edit { $0.settings.oldestFirst.toggle() } } label: { Label(oldest ? "Oldest first" : "Newest first", systemImage: oldest ? "arrow.up" : "arrow.down") }
                        .buttonStyle(.quiet).help(oldest ? "Show the newest first" : "Show the oldest first")
                }
            }
            write.id(Self.box)
            if oldest { older }
            ForEach(oldest ? issue.comments : issue.comments.reversed()) { c in
                CommentCard(model: model, issue: issue, comment: c, hue: hues[c.authorID] ?? 0, last: c.id == last)
            }
            if !oldest { older }
            if issue.comments.isEmpty { Text("No comments yet.").foregroundStyle(.secondary) }
        }
        .font(.system(size: 14))
    }

    @ViewBuilder private var older: some View {
        let left = issue.commentCount - issue.comments.count
        if left > 0 {
            Button(model.busy.contains("older-" + issue.key) ? "Loading" : "Load older comments (\(left))") { model.loadOlder(issue.key) }
                .buttonStyle(.quiet).disabled(model.busy.contains("older-" + issue.key)).frame(maxWidth: .infinity)
        }
    }

    private var write: some View {
        let draft = Binding(get: { model.drafts[issue.key] ?? "" }, set: { model.drafts[issue.key] = $0 })
        return HStack(alignment: .bottom, spacing: 8) {
            Box { Writing(placeholder: "Write a comment", text: draft, most: 260) }
            MentionButton(model: model, key: issue.key, text: draft, people: $people)
            Button("Send") { model.comment(issue.key, Document.mentioning(draft.wrappedValue, people)) }
            // While a comment is being changed, ⌘Return saves that one.
            .buttonStyle(.quiet).keyboardShortcut(model.edits[issue.key] == nil ? KeyboardShortcut(.return, modifiers: .command) : nil).help("Send the comment  ⌘↩").disabled(draft.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }
}

private struct MentionButton: View {
    @ObservedObject var model: AppModel
    var key: String
    @Binding var text: String
    @Binding var people: [String: String]
    @Local var open = false

    var body: some View {
        Button { open = true } label: { Image(systemName: "at") }.buttonStyle(.quiet).help("Mention someone").accessibilityLabel("Mention someone")
            .popover(isPresented: $open) {
                PeoplePicker(model: model, key: key) { person in
                    open = false
                    people["@" + person.name] = person.id
                    text += (text.isEmpty || text.last!.isWhitespace ? "" : " ") + "@\(person.name) "
                }
            }
    }
}

/// One comment. Who wrote it and when is clear before reading it.
private struct CommentCard: View {
    @ObservedObject var model: AppModel
    var issue: Issue
    var comment: Comment
    var hue: Int
    var last: Bool
    /// What the person chose, or nil for the usual.
    @Local var open: Bool?

    var body: some View {
        let mine = comment.authorID == model.client?.site.accountID, new = model.isNew(comment, issue.key)
        let long = comment.isLong, whole = open ?? (last || new), editing = model.edits[issue.key]?.id == comment.id
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 11) {
                Text(People.initials(comment.author)).font(.system(size: 13, weight: .bold)).foregroundStyle(.white)
                    .frame(width: 34, height: 34).background(mine ? Look.me : Look.people[hue % Look.people.count], in: Circle()).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Text(comment.author).font(.system(size: 15, weight: .semibold))
                        if mine { Text("You").font(.system(size: 13)).foregroundStyle(.secondary) }
                    }
                    Text(JiraDate.exact(comment.date) + (comment.edited ? ", edited" : "")).font(.system(size: 13)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                if new { Text("New").font(.system(size: 12, weight: .semibold)).foregroundStyle(.white).padding(.horizontal, 10).padding(.vertical, 3).background(Look.me, in: Capsule()) }
                if mine, !editing { change }
            }
            .accessibilityElement(children: .contain)
            if editing { editor } else {
            RichText(document: comment.body, media: { AnyView(MediaView(shelf: model.shelf, issue: issue, media: $0)) }).lineSpacing(2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .modifier(Shortened(on: long && !whole))
            if long { Button(whole ? "Show less" : "Show all") { open = !whole }.buttonStyle(.plain).foregroundStyle(Color.accentColor).fontWeight(.semibold) }
            }
        }
        .padding(.horizontal, 18).padding(.top, 14).padding(.bottom, 16)
        .background(mine ? Look.mine : Look.card, in: RoundedRectangle(cornerRadius: 16))
        .overlay { if mine { RoundedRectangle(cornerRadius: 16).strokeBorder(Look.mineEdge) } }
        .contextMenu { Button("Copy") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(comment.body.markdown, forType: .string) }
            if mine, comment.body.editable, model.edits[issue.key] == nil { Button("Edit") { model.startEdit(issue.key, comment) } }
        }
    }

    /// Jira edits what Markdown can't hold, so nothing gets lost.
    @ViewBuilder private var change: some View {
        if !comment.body.editable, let link = model.link(issue.key) {
            Link("Edit in Jira", destination: link.appending(queryItems: [URLQueryItem(name: "focusedCommentId", value: comment.id)])).font(.system(size: 13))
                .help("This comment has parts that only Jira can edit, like a picture or a panel")
        } else {
            Button("Edit") { model.startEdit(issue.key, comment) }.buttonStyle(.plain).foregroundStyle(.secondary).fontWeight(.medium)
                .disabled(model.edits[issue.key] != nil).help(model.edits[issue.key] == nil ? "Change this comment" : "Save or cancel the other comment first")
        }
    }

    private var editor: some View {
        let text = Binding(get: { model.edits[issue.key]?.text ?? "" }, set: { model.edits[issue.key]?.text = $0 })
        let people = Binding(get: { model.edits[issue.key]?.people ?? [:] }, set: { model.edits[issue.key]?.people = $0 })
        let saving = model.busy.contains("change-" + issue.key)
        return VStack(alignment: .leading, spacing: 10) {
            Writing(placeholder: "Write a comment", text: text, lines: 3, most: 420).background { Cursor() }
                .padding(.horizontal, 9).padding(.vertical, 10)
                .background(Look.back, in: RoundedRectangle(cornerRadius: 13)).overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(.tertiary))
            HStack(spacing: 8) {
                Button("Save") { model.saveEdit(issue.key) }.buttonStyle(.main).keyboardShortcut(.return, modifiers: .command).help("Save  ⌘↩")
                    .disabled(saving || text.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Button("Cancel") { model.edits[issue.key] = nil }.buttonStyle(.bare).disabled(saving)
                Spacer(minLength: 0)
                MentionButton(model: model, key: issue.key, text: text, people: people)
            }
        }
    }
}

/// Shows only the beginning, and fades it out.
private struct Shortened: ViewModifier {
    var on: Bool
    func body(content: Content) -> some View {
        content.frame(maxHeight: on ? 150 : nil, alignment: .top).clipped()
            .mask { LinearGradient(stops: [.init(color: .black, location: on ? 0.6 : 1), .init(color: on ? .clear : .black, location: 1)], startPoint: .top, endPoint: .bottom) }
            .contentShape(Rectangle())
    }
}

private struct LinksView: View {
    @ObservedObject var model: AppModel
    var issue: Issue
    @Local var linking = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            PartTitle(name: "Links", count: issue.links.count + issue.children.count) {
                Button("Link an issue") { linking = true }.buttonStyle(.plain).foregroundStyle(.secondary).popover(isPresented: $linking) { LinkPicker(model: model, key: issue.key) { linking = false } }
            }
            ForEach(issue.children) { c in row(c, "Subtask") }
            ForEach(issue.links) { l in row(l, l.how).contextMenu { Button("Remove Link", role: .destructive) { model.removeLink(issue.key, l) } } }
        }
        .font(.system(size: 14))
    }

    private func row(_ l: Issue.Link, _ how: String) -> some View {
        Button { model.open(l.key) } label: {
            HStack(spacing: 10) {
                Text(how).foregroundStyle(.secondary).frame(width: 90, alignment: .leading)
                Text(l.summary).lineLimit(1); Spacer()
                Text(l.status).foregroundStyle(.secondary).lineLimit(1); Text(l.key).foregroundStyle(.secondary).fixedSize()
            }.frame(minHeight: 32)
        }
        .buttonStyle(RowButton(inset: 0))
    }
}

private struct HistoryView: View {
    var issue: Issue
    @Local var all = false

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            PartTitle(name: "History") { EmptyView() }
            ForEach(all ? issue.history : Array(issue.history.prefix(6))) { h in
                VStack(alignment: .leading, spacing: 1) {
                    Text("\(Text(h.who).fontWeight(.semibold)) \(h.text)").fixedSize(horizontal: false, vertical: true)
                    Text(JiraDate.exact(h.date)).font(.system(size: 13)).foregroundStyle(.secondary)
                }
            }
            if issue.history.isEmpty { Text("No changes yet.").foregroundStyle(.secondary) }
            if issue.history.count > 6 { Button(all ? "Show fewer" : "Show all \(issue.history.count)") { all.toggle() }.buttonStyle(.plain).foregroundStyle(Color.accentColor).fontWeight(.medium) }
        }
        .font(.system(size: 14))
    }
}

struct PeoplePicker: View {
    @ObservedObject var model: AppModel
    var key: String
    var pick: (JiraClient.Person) -> Void
    @Local var text = ""
    @Local var found: [JiraClient.Person] = []
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField("Find a person", text: $text).textFieldStyle(.roundedBorder)
            ForEach(found.prefix(8)) { p in Button { pick(p) } label: { Text(p.name).frame(minHeight: 30) }.buttonStyle(RowButton()) }
        }
        .padding(14).frame(width: 260)
        .task(id: text) {
            try? await Task.sleep(nanoseconds: 250_000_000)
            if !Task.isCancelled, let people = try? await model.client?.people(text, for: key) { found = people }
        }
    }
}

private struct LinkPicker: View {
    @ObservedObject var model: AppModel
    var key: String
    var done: () -> Void
    @Local var types: [FieldInfo.Option] = []
    @Local var type = ""
    @Local var other = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("This issue", selection: $type) { ForEach(types, id: \.id) { Text($0.name).tag($0.id) } }
            TextField("Key or link of the other issue", text: $other).textFieldStyle(.roundedBorder)
            Button("Link") { model.addLink(key, type, other); done() }.buttonStyle(.main).disabled(type.isEmpty || issueKey(in: other) == nil)
        }
        .padding(16).frame(width: 300)
        .task { types = (try? await model.client?.linkTypes()) ?? []; type = types.first { $0.name.hasPrefix("relates") }?.id ?? types.first?.id ?? "" }
    }
}

// MARK: Suggestions from the agent

struct SuggestionCard: View {
    @ObservedObject var model: AppModel
    var suggestion: Suggestion
    @Local var editing = false
    @Local var text = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).fontWeight(.semibold)
            if editing { Writing(placeholder: "", text: $text, lines: 2).padding(9).background(Look.back, in: RoundedRectangle(cornerRadius: 10)) }
            else if suggestion.kind == .comment { RichText(document: Document(markdown: suggestion.value)) }
            else { Text(suggestion.kind == .field ? "\(suggestion.field ?? ""): \(suggestion.value)" : suggestion.value) }
            HStack(spacing: 6) {
                Button(suggestion.kind == .comment ? "Add comment" : suggestion.kind == .status ? "Move it" : "Change it") { model.accept(suggestion, value: editing ? text : nil) }.buttonStyle(.main)
                if !editing, suggestion.kind != .status { Button("Edit") { text = suggestion.value; editing = true }.buttonStyle(.quiet) }
                Button("No") { model.settle(suggestion.id, .refused) }.buttonStyle(.bare)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16).background(Look.ask, in: RoundedRectangle(cornerRadius: 16))
        .disabled(model.busy.contains("change-" + suggestion.key))
    }
    private var title: String {
        switch suggestion.kind {
        case .comment: return "\(suggestion.agent) wants to add a comment"
        case .status: return "\(suggestion.agent) wants to move the issue to"
        case .field: return "\(suggestion.agent) wants to change a field"
        }
    }
}
#endif
