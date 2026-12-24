#if canImport(AppKit)
import SwiftUI

/// Chooses the agent, the repository and the prompt, and starts work in Orca.
struct StartView: View {
    @ObservedObject var model: AppModel
    var key: String
    @Local var repos: [Orca.Repo] = []
    @Local var agents: [FieldInfo.Option] = []
    @Local var choice = StartChoice(repo: "", agent: "", template: "implement")
    @Local var branch = ""
    @Local var text = ""
    @Local var reuse = false
    @Local var ready = false
    @Local var starting = false
    @Local var problem: String?
    @Local var whole = false
    @Local var typing = false

    private var template: PromptTemplate? { model.state.templates.first { $0.id == choice.template } ?? model.state.templates.first }
    private var edited: PromptTemplate { var t = template ?? PromptTemplate.standard[0]; t.text = text; return t }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Start work on \(key)").font(.system(size: 20, weight: .bold))
                Text(model.title(key)).foregroundStyle(.secondary).lineLimit(1)
            }
            if ready { form } else if let problem {
                Text(problem).foregroundStyle(Look.warn)
                HStack { Button("Try again") { self.problem = nil; Task { await load() } }.buttonStyle(.main); Button("Close") { model.sheet = nil }.buttonStyle(.quiet).keyboardShortcut(.cancelAction)
                    if model.orca == nil, let url = URL(string: "https://onorca.dev") { Link("Get Orca", destination: url) } }
            } else {
                HStack(spacing: 10) { ProgressView().controlSize(.small); Text("Asking Orca for your repositories").foregroundStyle(.secondary) }
                Button("Cancel") { model.sheet = nil }.buttonStyle(.quiet).keyboardShortcut(.cancelAction)
            }
        }
        .font(.system(size: 14))
        .padding(28).frame(width: 640, alignment: .leading)
        .task { model.checkSetups(); if model.issues[key] == nil { model.load(key) }; await load() }
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 16) {
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 11) {
                GridRow {
                    label("Agent")
                    Flow { ForEach(agents.sorted { rank($0.id) < rank($1.id) }.prefix(5), id: \.id) { a in
                        Button(a.name) { choice.agent = a.id; typing = false; model.readModels(a.id) }.buttonStyle(Pill(kind: choice.agent == a.id ? .main : .quiet, height: 34)).accessibilityAddTraits(choice.agent == a.id ? .isSelected : [])
                    } }
                }
                GridRow {
                    label("Open in")
                    Flow {
                        way("Terminal", true, "The agent's own command line, in an Orca terminal")
                        way("Orca chat", false, "Orca's chat window for this agent")
                    }
                }
                GridRow { label("Model"); modelRow }
                if model.session(key) != nil {
                    GridRow { label(""); Toggle("Use the workspace this issue already has", isOn: $reuse) }
                }
                if !reuse {
                    GridRow { label("Repository"); Picker("", selection: $choice.repo) { Text("Choose").tag(""); ForEach(repos) { Text($0.name).tag($0.id) } }.labelsHidden() }
                    GridRow { label("Branch"); TextField("Branch", text: $branch).textFieldStyle(.roundedBorder).font(.system(size: 13, design: .monospaced)) }
                }
                GridRow {
                    label("Prompt")
                    Flow { ForEach(model.state.templates) { t in
                        Button(t.name) { choice.template = t.id; text = own(t) }.buttonStyle(Pill(kind: choice.template == t.id ? .main : .quiet, height: 30)).accessibilityAddTraits(choice.template == t.id ? .isSelected : [])
                    } }
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack { Text("What the agent gets").fontWeight(.semibold); Spacer(); Button(whole ? "Show only my prompt" : "Show everything") { whole.toggle() }.buttonStyle(.bare).foregroundStyle(Color.accentColor) }
                if whole { ScrollView { Text(model.prompt(key, edited, agent: choice.agent)).font(.system(size: 12, design: .monospaced)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }.frame(height: 150) }
                else {
                    TextEditor(text: $text).font(.system(size: 14)).scrollContentBackground(.hidden).frame(height: 74)
                    Text("With the issue's fields, description and latest comments" + ((model.state.notes[key] ?? "").isEmpty ? "." : ", and your note.")).foregroundStyle(.secondary).font(.system(size: 12))
                }
            }
            .padding(16).background(Look.pane, in: RoundedRectangle(cornerRadius: 14))
            VStack(alignment: .leading, spacing: 8) {
                Toggle("Move the issue to the next status in Jira if it isn't started", isOn: $choice.move)
                Toggle("Bring Orca to the front", isOn: $choice.focus)
            }
            if let problem { Text(problem).foregroundStyle(Look.warn).fixedSize(horizontal: false, vertical: true) }
            HStack(spacing: 10) {
                if starting { ProgressView().controlSize(.small); Text("Orca is making the workspace").foregroundStyle(.secondary) }
                Spacer()
                Button("Cancel") { model.sheet = nil }.buttonStyle(Pill(kind: .quiet, height: 36)).keyboardShortcut(.cancelAction)
                Button("Start \(agents.first { $0.id == choice.agent }?.name ?? "")", action: start).buttonStyle(Pill(kind: .main, height: 36)).keyboardShortcut(.return, modifiers: .command)
                    .disabled(starting || choice.agent.isEmpty || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || (!reuse && (choice.repo.isEmpty || branch.isEmpty)))
            }
        }
    }

    private func way(_ name: String, _ terminal: Bool, _ help: String) -> some View {
        Button(name) { choice.terminal = terminal }.buttonStyle(Pill(kind: choice.terminal == terminal ? .main : .quiet, height: 30)).help(help).accessibilityAddTraits(choice.terminal == terminal ? .isSelected : [])
    }

    private var offered: [AgentModel] {
        var all = model.models[choice.agent] ?? AgentModel.usual(choice.agent)
        if !typing, !choice.model.isEmpty, !all.contains(where: { $0.id == choice.model }) { all.append(AgentModel(id: choice.model, name: choice.model, efforts: AgentModel.levels(choice.agent))) }
        return all
    }
    private var modelRow: some View {
        let all = offered, efforts = choice.model.isEmpty ? [] : all.first { $0.id == choice.model }?.efforts ?? AgentModel.levels(choice.agent)
        return HStack(spacing: 10) {
            Picker("Model", selection: Binding(get: { typing ? "?" : choice.model }, set: { new in
                typing = new == "?"
                choice.model = typing ? "" : new
                fitEffort()
            })) {
                Text("Agent's default").tag("")
                ForEach(all) { Text($0.name).tag($0.id) }
                Divider()
                Text("Type a name…").tag("?")
            }.labelsHidden().fixedSize()
            if typing { TextField("Model name", text: $choice.model).textFieldStyle(.roundedBorder).font(.system(size: 13, design: .monospaced)).frame(minWidth: 110) }
            Text("Effort").foregroundStyle(.secondary).padding(.leading, 6)
            Picker("Effort", selection: $choice.effort) {
                Text("Default").tag("")
                ForEach(efforts) { Text($0.name).tag($0.id) }
            }.labelsHidden().fixedSize().disabled(efforts.isEmpty).help(choice.model.isEmpty ? "Choose a model first" : "How hard the model thinks")
            if model.readingModels.contains(choice.agent) { ProgressView().controlSize(.small).help("Asking for the models you can use") }
        }
    }
    /// Another model may not know the level that was chosen.
    private func fitEffort() {
        let levels = typing ? AgentModel.levels(choice.agent) : offered.first { $0.id == choice.model }?.efforts ?? []
        if !levels.contains(where: { $0.id == choice.effort }) { choice.effort = "" }
    }

    private func label(_ s: String) -> some View { Text(s).foregroundStyle(.secondary).gridColumnAlignment(.trailing) }
    private func own(_ t: PromptTemplate) -> String { t.own(key: key, summary: model.title(key)) }
    private func rank(_ id: String) -> Int { ["claude", "copilot", "codex"].firstIndex(of: id) ?? 9 }

    private func load() async {
        switch await model.startOptions() {
        case .failure(let e): problem = e.message
        case .success(let found):
            repos = found.repos
            agents = found.agents
            if let last = model.choice(for: key) { choice = last }
            if !repos.contains(where: { $0.id == choice.repo }) { choice.repo = repos.count == 1 ? repos[0].id : "" }
            if !agents.contains(where: { $0.id == choice.agent }) { choice.agent = agents.min { rank($0.id) < rank($1.id) }?.id ?? "" }
            model.readModels(choice.agent)
            branch = branchName(key, model.title(key) == key ? "" : model.title(key))
            text = template.map(own) ?? ""
            choice.template = template?.id ?? ""
            reuse = model.session(key) != nil
            problem = agents.isEmpty ? "Orca found no coding agents. Turn one on in Orca's settings." : repos.isEmpty ? "Add a repository in Orca first." : nil
            ready = !agents.isEmpty && !repos.isEmpty
        }
    }
    private func start() {
        starting = true
        problem = nil
        Task { @MainActor in
            problem = await model.begin(key, choice, template: edited, branch: branch.trimmingCharacters(in: .whitespaces), reuse: reuse)
            starting = false
            if problem == nil { model.sheet = nil }
        }
    }
}
#endif
