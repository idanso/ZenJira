#if canImport(AppKit)
import SwiftUI
import UniformTypeIdentifiers

/// One issue: the person's fields and the talk on the left, the coding agent on the right.
struct IssueView: View {
    @ObservedObject var model: AppModel
    var key: String

    var body: some View {
        if let issue = model.issues[key] {
            GeometryReader { space in
                // Side by side when there is room, under each other when there isn't.
                if space.size.width > 900 {
                    HStack(spacing: 0) {
                        ScrollView { Details(model: model, issue: issue).padding(.horizontal, 36).padding(.vertical, 26) }
                        Divider()
                        ScrollView { AgentPane(model: model, issue: issue).padding(24) }.frame(width: min(420, space.size.width * 0.36)).background(Look.pane)
                    }
                } else {
                    ScrollView { VStack(spacing: 0) {
                        Details(model: model, issue: issue).padding(26)
                        AgentPane(model: model, issue: issue).padding(24).background(Look.pane)
                    } }
                }
            }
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

private struct Details: View {
    @ObservedObject var model: AppModel
    var issue: Issue
    @Local private var allFields = false
    @Local private var search = ""
    @Local private var editingTitle = false
    @Local private var title = ""
    @Local private var editingText = false
    @Local private var text = ""

    private let columns = [GridItem(.adaptive(minimum: 230), spacing: 28, alignment: .topLeading)]

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 14) {
                if let link = model.link(issue.key) { Link(issue.key, destination: link).help("Open in Jira") }
                if let parent = issue.summary.parentKey {
                    Button(issue.summary.parentSummary ?? parent) { model.open(parent) }.buttonStyle(.plain).foregroundStyle(.secondary).help("Open \(parent)")
                }
                Text(issue.summary.type).foregroundStyle(.secondary)
                Spacer()
                if model.busy.contains("change-" + issue.key) || model.busy.contains("issue-" + issue.key) { ProgressView().controlSize(.small) }
            }
            heading
            StatusButton(model: model, issue: issue)
            fields
            description
            Talk(model: model, issue: issue)
        }
        .frame(maxWidth: 820, alignment: .leading).frame(maxWidth: .infinity, alignment: .leading)
        .textSelection(.enabled)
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

    private var fields: some View {
        let pins = model.pins(issue), found = issue.fields.filter { !pins.contains($0.id) && (search.isEmpty || $0.name.localizedCaseInsensitiveContains(search)) }
        return VStack(alignment: .leading, spacing: 6) {
            LazyVGrid(columns: columns, alignment: .leading, spacing: 0) {
                ForEach(issue.pinned(pins)) { field in FieldRow(model: model, issue: issue, field: field, pinned: true, showPin: allFields) }
            }
            if allFields {
                Divider().padding(.vertical, 4)
                TextField("Find a field", text: $search).textFieldStyle(.roundedBorder)
                LazyVGrid(columns: columns, alignment: .leading, spacing: 0) {
                    ForEach(found) { field in FieldRow(model: model, issue: issue, field: field, pinned: false, showPin: true) }
                }
            }
            Button(allFields ? "Show only my fields" : "Show all fields") { allFields.toggle(); search = "" }.buttonStyle(.plain).foregroundStyle(Color.accentColor).fontWeight(.medium).padding(.vertical, 6)
        }
        .padding(.horizontal, 18).padding(.vertical, 8)
        .background(Look.pane, in: RoundedRectangle(cornerRadius: 16))
    }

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
                if issue.description.isEmpty { Text("No description.").foregroundStyle(.secondary) } else { RichText(document: issue.description).font(.system(size: 15)).lineSpacing(3) }
                if issue.canEditDescription { Button("Edit description") { text = issue.description.markdown; editingText = true }.buttonStyle(.plain).foregroundStyle(.secondary) }
                else if !issue.description.editable, let link = model.link(issue.key) {
                    HStack(spacing: 4) { Text("This has parts that only Jira can edit, like a table or a picture.").foregroundStyle(.secondary); Link("Edit in Jira", destination: link) }.font(.system(size: 13))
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

private struct FieldRow: View {
    @ObservedObject var model: AppModel
    var issue: Issue
    var field: FieldInfo
    var pinned: Bool
    var showPin: Bool
    @Local private var editing = false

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
            if showPin { Button(pinned ? "Unpin" : "Pin") { model.pin(issue, field.id, !pinned) }.buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(Color.accentColor) }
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
    /// nil means nothing changes.
    var done: ([String]?) -> Void

    @Local private var text = ""
    @Local private var date = Date()
    @Local private var picked: Set<String> = []
    @Local private var options: [FieldInfo.Option] = []
    @Local private var problem: String?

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
                list(options, clear: !field.required) { id in done(field.kind == .people ? field.chosen.filter { $0 != id } + (field.chosen.contains(id) ? [] : [id]) : [id]) }
            case .readOnly: EmptyView()
            }
        }
        .padding(16).frame(minWidth: 260)
        .onAppear(perform: begin)
        .task(id: text) { await find() }
    }

    private var labels: [String] { text.split { $0 == "," || $0 == " " }.map(String.init) }

    private func begin() {
        switch field.kind {
        case .labels: text = field.chosen.joined(separator: ", ")
        case .date: date = field.value.string.flatMap(JiraDate.day) ?? Date()
        case .choices: picked = Set(field.chosen)
        case .parent: text = field.value["key"].string ?? ""
        case .longText: text = Document(adf: field.value).markdown
        case .text, .number: text = field.text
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
                        HStack { Text(o.name); Spacer(); if field.chosen.contains(o.id) { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) } }.frame(minHeight: 30)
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
    @Local private var values: [String: [String]] = [:]
    @Local private var editing: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Move \(key) to \(step.to)").font(.system(size: 18, weight: .bold))
            Text("Your workflow asks for this first.").foregroundStyle(.secondary)
            ForEach(step.fields) { field in
                HStack {
                    Text(field.name).frame(width: 130, alignment: .leading).foregroundStyle(.secondary)
                    Button(shown(field)) { editing = field.id }.buttonStyle(.quiet)
                        .popover(isPresented: Binding(get: { editing == field.id }, set: { if !$0 { editing = nil } })) {
                            FieldEditor(model: model, key: key, field: field) { input in editing = nil; if let input { values[field.id] = input } }
                        }
                }
            }
            HStack {
                Button("Move") { model.sheet = nil; model.move(key, step, values: values, suggestion: suggestion) }.buttonStyle(.main).disabled(step.fields.contains { values[$0.id]?.isEmpty ?? true })
                Button("Cancel") { model.sheet = nil }.buttonStyle(.quiet).keyboardShortcut(.cancelAction)
            }
        }
        .padding(28).frame(width: 460, alignment: .leading)
    }
    private func shown(_ field: FieldInfo) -> String {
        guard let value = values[field.id], !value.isEmpty else { return "Choose" }
        return value.map { v in field.options.first { $0.id == v }?.name ?? v }.joined(separator: ", ")
    }
}

// MARK: Comments, history, links and files

private struct Talk: View {
    enum Part: String, CaseIterable { case comments = "Comments", history = "History", links = "Links", files = "Files" }
    @ObservedObject var model: AppModel
    var issue: Issue
    @Local private var part = Part.comments
    @Local private var mentioning = false
    @Local private var linking = false
    @Local private var picking = false
    /// People picked with @, so their names become real mentions.
    @Local private var people: [String: String] = [:]

    private func count(_ p: Part) -> Int {
        switch p { case .comments: return issue.comments.count; case .history: return 0; case .links: return issue.links.count + issue.children.count; case .files: return issue.files.count }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 18) {
                ForEach(Part.allCases, id: \.self) { p in
                    Button { part = p } label: { Text(p.rawValue + (count(p) > 0 ? " \(count(p))" : "")).font(.system(size: 14, weight: .semibold)).foregroundStyle(part == p ? .primary : .secondary) }
                        .buttonStyle(.plain).accessibilityAddTraits(part == p ? .isSelected : [])
                }
            }
            switch part {
            case .comments: comments
            case .history:
                ForEach(issue.history) { h in Text("\(Text(h.who).fontWeight(.semibold)) \(h.text) \(Text(JiraDate.ago(h.date)).foregroundStyle(.secondary))").fixedSize(horizontal: false, vertical: true) }
                if issue.history.isEmpty { Text("No changes yet.").foregroundStyle(.secondary) }
            case .links: links
            case .files: files
            }
        }
        .font(.system(size: 14))
    }

    @ViewBuilder private var comments: some View {
        ForEach(issue.comments) { c in
            VStack(alignment: .leading, spacing: 4) {
                Text("\(Text(c.author).fontWeight(.semibold)) \(Text(JiraDate.ago(c.date)).foregroundStyle(.secondary))")
                RichText(document: c.body)
            }
        }
        let draft = Binding(get: { model.drafts[issue.key] ?? "" }, set: { model.drafts[issue.key] = $0 })
        HStack(alignment: .bottom, spacing: 8) {
            Box { TextField("Write a comment", text: draft, axis: .vertical).textFieldStyle(.plain).lineLimit(1...12) }
            Button { mentioning = true } label: { Image(systemName: "at") }.buttonStyle(.quiet).help("Mention someone").accessibilityLabel("Mention someone")
                .popover(isPresented: $mentioning) {
                    PeoplePicker(model: model, key: issue.key) { person in
                        mentioning = false
                        people["@" + person.name] = person.id
                        let old = draft.wrappedValue
                        draft.wrappedValue = old + (old.isEmpty || old.hasSuffix(" ") ? "" : " ") + "@\(person.name) "
                    }
                }
            Button("Send") {
                var text = draft.wrappedValue
                for (name, id) in people.sorted(by: { $0.key.count > $1.key.count }) { text = text.replacingOccurrences(of: name, with: "[\(name)](mention:\(id))") }
                model.comment(issue.key, text)
            }
            .buttonStyle(.quiet).keyboardShortcut(.return, modifiers: .command).disabled(draft.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }

    @ViewBuilder private var links: some View {
        ForEach(issue.children) { c in linkRow(c, "Subtask") }
        ForEach(issue.links) { l in linkRow(l, l.how).contextMenu { Button("Remove Link", role: .destructive) { model.removeLink(issue.key, l) } } }
        Button("Link an issue") { linking = true }.buttonStyle(.quiet).popover(isPresented: $linking) { LinkPicker(model: model, key: issue.key) { linking = false } }
    }
    private func linkRow(_ l: Issue.Link, _ how: String) -> some View {
        Button { model.open(l.key) } label: {
            HStack(spacing: 10) {
                Text(how).foregroundStyle(.secondary).frame(width: 110, alignment: .leading)
                Text(l.summary).lineLimit(1); Spacer()
                Text(l.status).foregroundStyle(.secondary); Text(l.key).foregroundStyle(.secondary)
            }.frame(minHeight: 32)
        }
        .buttonStyle(RowButton())
    }

    @ViewBuilder private var files: some View {
        ForEach(issue.files) { f in
            // Opened in the browser, where the person is signed in to Jira.
            Button { if let url = URL(string: f.url), url.scheme == "https" { NSWorkspace.shared.open(url) } } label: {
                HStack { Image(systemName: "doc"); Text(f.name).lineLimit(1); Spacer(); Text(ByteCountFormatter.string(fromByteCount: Int64(f.size), countStyle: .file)).foregroundStyle(.secondary) }.frame(minHeight: 32)
            }
            .buttonStyle(RowButton())
        }
        Button("Add files") { picking = true }.buttonStyle(.quiet)
            .fileImporter(isPresented: $picking, allowedContentTypes: [.item], allowsMultipleSelection: true) { if case .success(let urls) = $0, !urls.isEmpty { model.attach(issue.key, urls) } }
    }
}

struct PeoplePicker: View {
    @ObservedObject var model: AppModel
    var key: String
    var pick: (JiraClient.Person) -> Void
    @Local private var text = ""
    @Local private var found: [JiraClient.Person] = []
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
    @Local private var types: [FieldInfo.Option] = []
    @Local private var type = ""
    @Local private var other = ""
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

// MARK: The coding agent

private struct AgentPane: View {
    @ObservedObject var model: AppModel
    var issue: Issue
    @Local private var message = ""
    @Local private var note = ""

    var body: some View {
        let key = issue.key, status = model.agents[key], session = model.session(key)
        VStack(alignment: .leading, spacing: 22) {
            if session != nil { SessionCard(model: model, key: key, status: status, message: $message) }
            else {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Work on this with an agent").font(.system(size: 16, weight: .semibold))
                    Text("Starts Claude Code or Copilot in Orca, in its own copy of the code, with this issue and your prompt.").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Button("Start work") { model.sheet = .start(key) }.buttonStyle(Pill(kind: .main, height: 38)).padding(.top, 4)
                }
            }
            ForEach(model.suggestions(key)) { SuggestionCard(model: model, suggestion: $0) }
            if session != nil {
                VStack(alignment: .leading, spacing: 8) {
                    Text("More").fontWeight(.semibold)
                    Flow { Button("Start another agent") { model.sheet = .start(key) }.buttonStyle(.quiet); Button("Forget this session") { model.forgetSession(key) }.buttonStyle(.quiet).disabled(model.state.sessions[key] == nil).help("The session stays in Orca") }
                }
            }
            VStack(alignment: .leading, spacing: 7) {
                Text("Note to myself").fontWeight(.semibold)
                TextField("Where you left off", text: $note, axis: .vertical).textFieldStyle(.plain).lineLimit(3...12).padding(11).background(Look.back, in: RoundedRectangle(cornerRadius: 12)).overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.quaternary))
                Text("Only on this Mac, never in Jira.").font(.system(size: 12)).foregroundStyle(.secondary)
            }
        }
        .font(.system(size: 14))
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear { note = model.state.notes[key] ?? "" }
        .onChange(of: model.state.notes[key] ?? "") { _, new in if new != note { note = new } }
        .task(id: note) { try? await Task.sleep(nanoseconds: 600_000_000); if !Task.isCancelled { model.note(key, note) } }
        .onDisappear { model.note(key, note) }
    }
}

private struct SessionCard: View {
    @ObservedObject var model: AppModel
    var key: String
    var status: AgentStatus?
    @Binding var message: String

    private var title: String {
        guard let status else { return "The session isn't open" }
        switch status.state {
        case .working: return "\(status.agentName) is working"
        case .needsYou: return "\(status.agentName) is waiting for you"
        case .finished: return "\(status.agentName) is finished"
        case .idle: return status.agent.isEmpty ? "No agent is running" : "\(status.agentName) is idle"
        }
    }
    private var color: Color { status?.state == .working ? Color(red: 0.38, green: 0.82, blue: 0.54) : status?.state == .needsYou ? Color(red: 1, green: 0.7, blue: 0.33) : .gray }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 9) {
                Dot(color: color); Text(title).fontWeight(.semibold); Spacer()
                if let since = status?.since { Text(JiraDate.ago(since)).foregroundStyle(.white.opacity(0.7)) }
            }
            if let said = status?.said, !said.isEmpty {
                ScrollView { Text(said).font(.system(size: 12, design: .monospaced)).foregroundStyle(.white.opacity(0.86)).frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled) }
                    .frame(maxHeight: 190).fixedSize(horizontal: false, vertical: true)
            }
            if let status, status.address != nil || status.orcaSession != nil {
                HStack(spacing: 8) {
                    TextField("", text: $message, prompt: Text(status.state == .needsYou ? "Answer" : "Tell the agent something").foregroundStyle(.white.opacity(0.6)), axis: .vertical)
                        .textFieldStyle(.plain).lineLimit(1...6).padding(.horizontal, 12).padding(.vertical, 9).background(.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
                        .onSubmit(send).accessibilityLabel("Message to the agent")
                    Button("Send", action: send).buttonStyle(Pill(kind: .quiet, height: 34)).disabled(message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            Button { model.openSession(key) } label: { Text("Open in Orca").frame(maxWidth: .infinity) }.buttonStyle(Pill(kind: .main, height: 38))
        }
        .foregroundStyle(.white)
        .padding(17)
        .background(Look.session, in: RoundedRectangle(cornerRadius: 17))
        .overlay(RoundedRectangle(cornerRadius: 17).strokeBorder(.white.opacity(0.08)))
        .environment(\.colorScheme, .dark)
    }
    private func send() {
        let text = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        model.reply(key, text)
        message = ""
    }
}

private struct SuggestionCard: View {
    @ObservedObject var model: AppModel
    var suggestion: Suggestion
    @Local private var editing = false
    @Local private var text = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).fontWeight(.semibold)
            if editing { TextField("", text: $text, axis: .vertical).textFieldStyle(.plain).lineLimit(2...14).padding(9).background(Look.back, in: RoundedRectangle(cornerRadius: 10)) }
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
