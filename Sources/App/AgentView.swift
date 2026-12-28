#if canImport(AppKit)
import SwiftUI

/// The coding agent of an issue: the conversation, and a place to answer. Beside the issue, or over the whole window.
struct AgentPane: View {
    @ObservedObject var model: AppModel
    var issue: Issue
    var full: Bool
    @Local var note = ""

    /// Longer lines are hard to read.
    private let widest: CGFloat = 860
    private var key: String { issue.key }

    var body: some View {
        let status = model.agents[key], session = model.session(key)
        VStack(spacing: 0) {
            if session != nil {
                line { header(status) }.padding(.top, 16).padding(.bottom, 12)
                Divider()
                ConversationView(model: model, key: key, status: status, talk: model.talks[key] ?? Conversation(), full: full, widest: widest)
                Divider()
                line { bottom(status) }.padding(.vertical, 14)
            } else {
                ScrollView { line { start }.padding(.vertical, 24) }
            }
        }
        .font(.system(size: 14))
        .background(Look.pane)
        .overlay(alignment: .leading) { if !full { Rectangle().fill(.quaternary).frame(width: 1) } }
        .onAppear { note = model.state.notes[key] ?? "" }
        .onChange(of: model.state.notes[key] ?? "") { _, new in if new != note { note = new } }
        .task(id: note) { try? await Task.sleep(nanoseconds: 600_000_000); if !Task.isCancelled { model.note(key, note) } }
        .onDisappear { model.note(key, note) }
    }

    /// The same edges for every part.
    private func line(@ViewBuilder _ content: () -> some View) -> some View {
        content().frame(maxWidth: widest, alignment: .leading).padding(.horizontal, 24).frame(maxWidth: .infinity, alignment: full ? .center : .leading)
    }

    // MARK: Parts

    /// In a narrow window the button only has its picture.
    private func header(_ status: AgentStatus?) -> some View {
        ViewThatFits(in: .horizontal) { header(status, words: true); header(status, words: false) }
    }
    private func header(_ status: AgentStatus?, words: Bool) -> some View {
        HStack(spacing: 9) {
            Dot(color: status?.state == .working ? Look.good : status?.state == .needsYou ? Look.warn : Look.quiet)
            Text(title(status)).fontWeight(.semibold).lineLimit(1)
            if let since = status?.since { Text(JiraDate.ago(since)).foregroundStyle(.secondary).lineLimit(1).layoutPriority(1) }
            Spacer(minLength: 4)
            Menu {
                Button("Start another agent") { model.sheet = .start(key) }
                Button("Forget this session") { model.forgetSession(key) }.disabled(model.state.sessions[key] == nil)
            } label: { Image(systemName: "ellipsis") }
                .menuStyle(.button).buttonStyle(.quiet).menuIndicator(.hidden).fixedSize().help("More").accessibilityLabel("More about the session")
            Button { if full { model.full.remove(key) } else { model.full.insert(key) } } label: {
                let name = full ? "Beside the issue" : "Full screen", picture = full ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right"
                if words { Label(name, systemImage: picture) } else { Image(systemName: picture).accessibilityLabel(name) }
            }
            .buttonStyle(.quiet).fixedSize().keyboardShortcut("f", modifiers: [.command, .shift]).help(full ? "Show the issue again  esc" : "Read it in the whole window  ⇧⌘F")
        }
    }

    private func title(_ status: AgentStatus?) -> String {
        guard let status else { return "The session isn't open" }
        switch status.state {
        case .working: return "\(status.agentName) is working"
        case .needsYou: return "\(status.agentName) is waiting for you"
        case .finished: return "\(status.agentName) is finished"
        case .idle: return status.agent.isEmpty ? "No agent is running" : "\(status.agentName) is idle"
        }
    }

    private func bottom(_ status: AgentStatus?) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            let suggestions = model.suggestions(key)
            if !suggestions.isEmpty {
                ScrollView { VStack(spacing: 10) { ForEach(suggestions) { SuggestionCard(model: model, suggestion: $0) } } }
                    .frame(maxHeight: 220).fixedSize(horizontal: false, vertical: true)
            }
            if let status, status.address != nil || status.orcaSession != nil { reply(status) }
            HStack(alignment: .bottom, spacing: 8) {
                noteField(1)
                Button("Open in Orca") { model.openSession(key) }.buttonStyle(Pill(kind: .quiet, height: 36))
            }
        }
    }

    private func reply(_ status: AgentStatus) -> some View {
        let text = Binding(get: { model.messages[key] ?? "" }, set: { model.messages[key] = $0 })
        let clean = text.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines)
        func send() { if !clean.isEmpty { model.reply(key, clean) } }
        return HStack(alignment: .bottom, spacing: 8) {
            Writing(placeholder: status.state == .needsYou ? "Answer \(status.agentName)" : "Message \(status.agentName)", text: text, lines: 2, send: send)
                .padding(.horizontal, 9).padding(.vertical, 10)
                .background(Look.back, in: RoundedRectangle(cornerRadius: 13)).overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(.tertiary))
                .help("Return sends it. Shift-Return starts a new line.")
            Button("Send", action: send).buttonStyle(Pill(kind: .main, height: 36)).disabled(clean.isEmpty || model.busy.contains("reply-" + key))
        }
    }

    private func noteField(_ lines: Int) -> some View {
        Writing(placeholder: "Note to myself", text: $note, lines: lines, most: 120).padding(.horizontal, 9).padding(.vertical, 9)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 13))
            .help("A note about where you left off. Only on this Mac, never in Jira.")
    }

    private var start: some View {
        VStack(alignment: .leading, spacing: 22) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Work on this with an agent").font(.system(size: 16, weight: .semibold))
                Text("Starts Claude Code or Copilot in Orca, in its own copy of the code, with this issue and your prompt.").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Button("Start work") { model.sheet = .start(key) }.buttonStyle(Pill(kind: .main, height: 38)).padding(.top, 4)
            }
            ForEach(model.suggestions(key)) { SuggestionCard(model: model, suggestion: $0) }
            VStack(alignment: .leading, spacing: 7) {
                noteField(3)
                Text("Only on this Mac, never in Jira.").font(.system(size: 12)).foregroundStyle(.secondary)
            }
        }
    }
}

/// What was said, with the newest answer in view.
private struct ConversationView: View {
    @ObservedObject var model: AppModel
    var key: String
    var status: AgentStatus?
    var talk: Conversation
    var full: Bool
    var widest: CGFloat
    @Local var atEnd = true
    @Local var unseen = false

    var body: some View {
        let last = talk.lastAnswer
        ScrollViewReader { reader in
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if talk.entries.isEmpty {
                        Text(status == nil ? "Open it in Orca to go on." : status?.state == .working ? "Its first answer will appear here." : "Nothing was said yet.").foregroundStyle(.secondary)
                    }
                    if talk.more { Text("Earlier messages are in Orca.").font(.system(size: 13)).foregroundStyle(.secondary) }
                    ForEach(talk.entries) { entry in
                        EntryView(model: model, key: key, entry: entry, last: entry.id == last?.id).id(entry.id)
                    }
                }
                .frame(maxWidth: widest, alignment: .leading).padding(.horizontal, 24).padding(.vertical, 20)
                .frame(maxWidth: .infinity, alignment: full ? .center : .leading)
            }
            .onScrollGeometryChange(for: Bool.self) { $0.contentSize.height - $0.visibleRect.maxY < 60 } action: { _, end in atEnd = end; if end { unseen = false } }
            .onAppear { jump(reader) }
            .onChange(of: talk.whole) { _, _ in jump(reader) }
            .onChange(of: full) { _, _ in jump(reader) }
            // Someone who is reading isn't pulled away.
            .onChange(of: last?.text) { _, _ in if atEnd { jump(reader) } else { unseen = true } }
            .overlay(alignment: .bottom) {
                if unseen { Button("New answer", systemImage: "arrow.down") { jump(reader) }.buttonStyle(.main).padding(.bottom, 12) }
            }
        }
        .frame(maxHeight: .infinity)
    }

    /// To the beginning of the newest answer, because a long one is read from there.
    private func jump(_ reader: ScrollViewProxy) {
        unseen = false
        guard let id = talk.lastAnswer?.id else { return }
        DispatchQueue.main.async { reader.scrollTo(id, anchor: .top) }
    }
}

private struct EntryView: View {
    @ObservedObject var model: AppModel
    var key: String
    var entry: Conversation.Entry
    var last: Bool
    @Local var open = false
    @Local var copied = false

    var body: some View {
        switch entry.kind {
        case .mine: mine
        case .agent:
            VStack(alignment: .leading, spacing: 14) {
                answer
                if last {
                    HStack(spacing: 8) {
                        Button("Use as a comment") { model.useAsComment(key, entry.text) }.buttonStyle(.quiet).help("Puts it in the comment box, where you can change it before you send it")
                        Button(copied ? "Copied" : "Copy", action: copy).buttonStyle(.quiet)
                    }
                }
            }
            .contextMenu { Button("Copy", action: copy); Button("Use as a Comment") { model.useAsComment(key, entry.text) } }
        case .question: answer.padding(16).background(Look.ask, in: RoundedRectangle(cornerRadius: 16))
        case .problem: Text(entry.text).foregroundStyle(Look.bad).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        case .steps(let n): Text(n == 1 ? "1 step" : "\(n) steps").font(.system(size: 13)).foregroundStyle(.secondary).help("Files it read or changed, and commands it ran. Orca shows them.")
        }
    }

    private var answer: some View {
        VStack(alignment: .leading, spacing: 8) {
            RichText(document: entry.document).font(.system(size: 15)).lineSpacing(3).textSelection(.enabled)
            if entry.shortened { Text("This was shortened. Open it in Orca to read the rest.").font(.system(size: 13)).foregroundStyle(.secondary) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The first message is a whole prompt, so only its beginning is shown.
    private var mine: some View {
        let long = entry.text.count > 300 || entry.text.filter { $0 == "\n" }.count > 4
        return HStack {
            Spacer(minLength: 48)
            VStack(alignment: .leading, spacing: 6) {
                Text(entry.text).lineLimit(long && !open ? 4 : nil).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                if long { Button(open ? "Show less" : "Show all") { open.toggle() }.buttonStyle(.plain).foregroundStyle(Color.accentColor).fontWeight(.medium) }
            }
            .padding(.horizontal, 15).padding(.vertical, 10)
            .background(.quaternary.opacity(0.8), in: RoundedRectangle(cornerRadius: 16))
        }
    }

    private func copy() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(entry.text, forType: .string)
        copied = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { copied = false }
    }
}
#endif
