#if canImport(AppKit)
import ServiceManagement
import SwiftUI

struct SettingsView: View {
    @ObservedObject var model: AppModel
    @Local var shortcut = HotKey.choice
    @Local var agentAlerts = UserDefaults.standard.bool(forKey: "agentAlerts")
    @Local var login = SMAppService.mainApp.status == .enabled
    @Local var editing: PromptTemplate?

    private func setting<T>(_ path: WritableKeyPath<Settings, T>) -> Binding<T> { Binding(get: { model.settings[keyPath: path] }, set: { new in model.edit { $0.settings[keyPath: path] = new } }) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 32) {
                HStack { Text("Settings").font(.system(size: 25, weight: .bold)); Spacer(); Button("Done") { model.settingsShown = false }.buttonStyle(.main).keyboardShortcut(.cancelAction) }
                if model.release != nil || model.updateProblem != nil { update }
                group("Jira") {
                    if let site = model.client?.site {
                        row("Connected as \(site.name)", site.host) { Button("Disconnect") { model.disconnect() }.buttonStyle(.quiet) }
                    }
                    row("Statuses that also mean done", "For statuses that Jira doesn't count as done, like Completed") {
                        Several(all: model.vocabulary.statuses.filter { $0.category != "done" }.map(\.name), chosen: setting(\.doneStatuses)) { model.refresh() }
                    }
                    row("What counts as a feature", "Used by the Type rule in your views") { Several(all: model.vocabulary.types, chosen: setting(\.featureTypes)) { model.refresh() } }
                    row("Check Jira every", nil) { Picker("", selection: setting(\.intervalSeconds)) { Text("minute").tag(60); Text("2 minutes").tag(120); Text("5 minutes").tag(300); Text("15 minutes").tag(900) }.labelsHidden().fixedSize() }
                }
                group("Coding agents") {
                    row("Orca", model.orca == nil ? "Not found on this Mac" : "Ready. Work you start opens there") { if model.orca == nil, let url = URL(string: "https://onorca.dev") { Link("Get Orca", destination: url) } }
                    AgentRows(model: model)
                    row("Tell me when an agent needs me", "Otherwise it waits in Needs you") {
                        Toggle("", isOn: Binding(get: { agentAlerts }, set: { agentAlerts = $0; UserDefaults.standard.set($0, forKey: "agentAlerts"); if $0 { model.notifier.requestPermission() } })).labelsHidden().toggleStyle(.switch)
                    }
                }
                group("Prompts") {
                    ForEach(model.state.templates) { t in row(t.name, t.text) { Button("Edit") { editing = t }.buttonStyle(.quiet) } }
                    Button("New prompt") { editing = PromptTemplate(name: "", text: "Work on {key}. ") }.buttonStyle(.quiet).padding(.vertical, 10)
                }
                group("App") {
                    row("Quick switcher", "Opens from any app") {
                        Picker("", selection: Binding(get: { shortcut }, set: { new in
                            shortcut = new; HotKey.choice = new
                            if !model.shortcutChanged() { model.say("Another app already uses \(new.name)") }
                        })) { ForEach(HotKey.Choice.allCases, id: \.self) { Text($0.name).tag($0) } }.labelsHidden().fixedSize()
                    }
                    row("Show the menu bar icon", nil) { Toggle("", isOn: setting(\.menuBar)).labelsHidden().toggleStyle(.switch) }
                    row("Show Needs you in the window", "Comments that mention you, and coding agents that wait") { Toggle("", isOn: setting(\.needsInWindow)).labelsHidden().toggleStyle(.switch) }
                    row("Show Needs you in the menu bar", "Also the number next to the icon") { Toggle("", isOn: setting(\.needsInMenu)).labelsHidden().toggleStyle(.switch) }
                    row("Open at login", nil) {
                        Toggle("", isOn: Binding(get: { login }, set: { on in
                            do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } } catch { model.say("macOS refused: \(error.localizedDescription)") }
                            login = SMAppService.mainApp.status == .enabled
                        })).labelsHidden().toggleStyle(.switch)
                    }
                    FilesRow(shelf: model.shelf)
                    row("Check for updates", "Version \(model.version)") { HStack { Button("Check now") { model.lookForUpdate(asked: true) }.buttonStyle(.quiet); Toggle("", isOn: setting(\.checkForUpdates)).labelsHidden().toggleStyle(.switch) } }
                }
            }
            .padding(.horizontal, 28).padding(.vertical, 30).frame(maxWidth: 760).frame(maxWidth: .infinity)
        }
        .font(.system(size: 14))
        .onAppear { model.checkSetups() }
        .sheet(item: $editing) { t in TemplateEditor(model: model, template: t) { editing = nil } }
    }

    private var update: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                if let r = model.release { Text("Version \(r.version) is available").fontWeight(.semibold) }
                if let p = model.updateProblem { Text(p).foregroundStyle(Look.warn) } else { Text(model.builtHere ? "It is built on this Mac, which takes about a minute. Your views and settings stay." : "Opens the download page.").foregroundStyle(.secondary) }
            }
            Spacer()
            if model.updating { ProgressView().controlSize(.small) } else if model.release != nil { Button(model.builtHere ? "Update" : "Download") { model.installUpdate() }.buttonStyle(.main) }
        }
        .padding(18).background(Look.ask, in: RoundedRectangle(cornerRadius: 16))
    }

    private func group<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.system(size: 17, weight: .semibold))
            VStack(alignment: .leading, spacing: 0) { content() }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 18).padding(.vertical, 6).background(Look.pane, in: RoundedRectangle(cornerRadius: 16))
        }
    }
    private func row<C: View>(_ title: String, _ detail: String?, @ViewBuilder _ control: () -> C) -> some View { SettingRow(title: title, detail: detail, control: control()) }
}

struct SettingRow<C: View>: View {
    var title: String, detail: String?, control: C
    var body: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 2) { Text(title); if let detail { Text(detail).font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(2) } }
            Spacer(minLength: 12)
            control
        }
        .padding(.vertical, 10)
    }
}

/// One line for each coding agent on this Mac.
struct AgentRows: View {
    @ObservedObject var model: AppModel
    var body: some View {
        ForEach(model.agentSetups, id: \.id) { a in
            SettingRow(title: a.name, detail: a.problem ?? (a.todo.isEmpty ? "Connected. It can read issues and suggest changes" : a.done.isEmpty ? "Not connected" : "Needs an update"),
                       control: HStack {
                if a.todo.isEmpty { Button("Remove") { model.setUp([a.id], adding: false) }.buttonStyle(.bare).foregroundStyle(.secondary) }
                else { Button(a.done.isEmpty ? "Connect" : "Update") { model.setUp([a.id]) }.buttonStyle(.quiet).help("Changes " + a.files.joined(separator: ", ") + ". A copy of each file is kept.") }
            }.disabled(model.busy.contains("setup")))
        }
        if model.agentSetups.isEmpty { Text("No coding agents found on this Mac.").foregroundStyle(.secondary).padding(.vertical, 10) }
    }
}

private struct Several: View {
    var all: [String]
    @Binding var chosen: [String]
    var changed: () -> Void
    @Local var open = false
    @Local var text = ""
    var body: some View {
        Button { open = true } label: { Text(chosen.isEmpty ? "None" : chosen.count == 1 ? chosen[0] : "\(chosen[0]) and \(chosen.count - 1) more").lineLimit(1) }.buttonStyle(.quiet)
            .popover(isPresented: $open) {
                VStack(spacing: 10) {
                    TextField("Find", text: $text).textFieldStyle(.roundedBorder)
                    ScrollView { VStack(alignment: .leading, spacing: 6) { ForEach(all.filter { text.isEmpty || $0.localizedCaseInsensitiveContains(text) }, id: \.self) { name in
                        Toggle(name, isOn: Binding(get: { chosen.contains(name) }, set: { if $0 { chosen.append(name) } else { chosen.removeAll { $0 == name } } }))
                    } }.frame(maxWidth: .infinity, alignment: .leading) }.frame(height: 260)
                }
                .padding(14).frame(width: 260)
            }
            .onChange(of: open) { _, now in if !now { changed() } }
    }
}

private struct TemplateEditor: View {
    @ObservedObject var model: AppModel
    @Local var template: PromptTemplate
    var close: () -> Void
    init(model: AppModel, template: PromptTemplate, close: @escaping () -> Void) { self.model = model; _template = Local(wrappedValue: template); self.close = close }
    var body: some View {
        let known = model.state.templates.contains { $0.id == template.id }
        VStack(alignment: .leading, spacing: 14) {
            TextField("Name", text: $template.name).textFieldStyle(.plain).font(.system(size: 20, weight: .bold))
            TextEditor(text: $template.text).font(.system(size: 14)).scrollContentBackground(.hidden).padding(10).frame(height: 180).background(Look.pane, in: RoundedRectangle(cornerRadius: 12))
            Text("{key} becomes the issue key and {summary} its title. The issue itself is always added below your prompt.").font(.system(size: 12)).foregroundStyle(.secondary)
            HStack {
                Button("Save") {
                    model.edit { s in if let i = s.templates.firstIndex(where: { $0.id == template.id }) { s.templates[i] = template } else { s.templates.append(template) } }
                    close()
                }.buttonStyle(.main).disabled(template.name.isEmpty || template.text.isEmpty)
                Button("Cancel", action: close).buttonStyle(.quiet).keyboardShortcut(.cancelAction)
                Spacer()
                if known, model.state.templates.count > 1 { Button("Delete") { model.edit { $0.templates.removeAll { $0.id == template.id } }; close() }.buttonStyle(.bare).foregroundStyle(Look.bad) }
            }
        }
        .padding(26).frame(width: 540)
    }
}

/// The first run: Jira, then the coding agents. Everything that can be guessed is filled in.
struct GuideView: View {
    @ObservedObject var model: AppModel
    @Local var step = 1
    @Local var site = ""
    @Local var email = ""
    @Local var token = ""
    @Local var problem: String?
    @Local var checking = false
    @Local var copied = ""

    var body: some View {
        GeometryReader { space in ScrollView { VStack {
            Spacer(minLength: 56)
            VStack(alignment: .leading, spacing: 22) { if step == 1, !model.connected { jira } else { agents } }.frame(width: 540, alignment: .leading)
            Spacer(minLength: 24)
        }.frame(maxWidth: .infinity, minHeight: space.size.height) } }
        .font(.system(size: 14)).frame(maxWidth: .infinity, maxHeight: .infinity).background(WindowDrag())
        .task {
            model.checkSetups()
            let guess = await model.guesses()
            if site.isEmpty { site = guess.host }
            if email.isEmpty { email = guess.email }
        }
    }

    private var jira: some View {
        Group {
            VStack(alignment: .leading, spacing: 6) {
                Text("Connect your Jira").font(.system(size: 28, weight: .bold))
                Text("Two minutes, once. Step 1 of 2.").foregroundStyle(.secondary)
            }
            HStack(spacing: 14) {
                field("Any link from your Jira", "acme.atlassian.net", $site)
                field("The email you sign in with", "you@company.com", $email)
            }
            VStack(alignment: .leading, spacing: 8) {
                Text("API token").fontWeight(.medium)
                VStack(alignment: .leading, spacing: 11) {
                    HStack {
                        stepText(1, "Click **Create API token with scopes** and name it ZenJira.")
                        Spacer()
                        Button("Open the page") {
                            if let url = URL(string: "https://id.atlassian.com/manage-profile/security/api-tokens") { NSWorkspace.shared.open(url) }
                        }.buttonStyle(.quiet)
                    }
                    stepText(2, "Choose the **Jira** app, then find and tick these three scopes:")
                    VStack(spacing: 7) { ForEach(JiraClient.scopes, id: \.name) { scope in
                        HStack(spacing: 10) {
                            Text(scope.name).font(.system(size: 13, design: .monospaced)).textSelection(.enabled).frame(width: 128, alignment: .leading)
                            Text(scope.why).font(.system(size: 13)).foregroundStyle(.secondary)
                            Spacer()
                            Button(copied == scope.name ? "Copied" : "Copy") {
                                NSPasteboard.general.clearContents(); NSPasteboard.general.setString(scope.name, forType: .string); copied = scope.name
                            }.buttonStyle(.bare).foregroundStyle(copied == scope.name ? Look.good : Color.accentColor).accessibilityLabel("Copy \(scope.name)")
                        }
                    } }.padding(.leading, 22)
                    stepText(3, "Create it, copy the token, and paste it below.")
                }
                .padding(14).background(Look.pane, in: RoundedRectangle(cornerRadius: 14))
                SecureField("Paste the token", text: $token).textFieldStyle(.roundedBorder).controlSize(.large).onSubmit(connect)
            }
            if let problem { Text(problem).foregroundStyle(Look.warn).fixedSize(horizontal: false, vertical: true) }
            HStack(spacing: 12) {
                Button("Connect", action: connect).buttonStyle(Pill(kind: .main, height: 38)).disabled(checking || site.isEmpty || email.isEmpty || token.isEmpty)
                if checking { ProgressView().controlSize(.small) }
            }
            Text("The token stays in your Mac's Keychain and is only sent to Atlassian. One without scopes works too, but can do more than ZenJira needs.").fixedSize(horizontal: false, vertical: true).font(.system(size: 13)).foregroundStyle(.secondary)
        }
    }

    private var agents: some View {
        let missing = model.agentSetups.filter { !$0.todo.isEmpty && ["claude", "copilot", "codex"].contains($0.id) }.map(\.id)
        return Group {
            VStack(alignment: .leading, spacing: 6) {
                Text("Connect your coding agents").font(.system(size: 28, weight: .bold))
                Text("So Claude Code and Copilot can read an issue and suggest changes. Nothing reaches Jira without your click. Step 2 of 2.").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 0) {
                SettingRow(title: "Orca", detail: model.orca == nil ? "Not found. You need it to start work from an issue" : "Found. Work you start opens there",
                           control: Group { if model.orca == nil, let url = URL(string: "https://onorca.dev") { Link("Get Orca", destination: url) } else { Image(systemName: "checkmark.circle.fill").foregroundStyle(Look.good) } })
                AgentRows(model: model)
            }
            .padding(.horizontal, 18).padding(.vertical, 6).background(Look.pane, in: RoundedRectangle(cornerRadius: 16))
            HStack(spacing: 12) {
                if !missing.isEmpty { Button("Connect all") { model.setUp(missing) }.buttonStyle(Pill(kind: .main, height: 38)).disabled(model.busy.contains("setup")) }
                Button(missing.isEmpty ? "Open my issues" : "Skip for now") { model.finishGuide() }.buttonStyle(Pill(kind: missing.isEmpty ? .main : .quiet, height: 38))
                if model.busy.contains("setup") { ProgressView().controlSize(.small) }
            }
            Text("You can change all of this in Settings.").font(.system(size: 13)).foregroundStyle(.secondary)
        }
    }

    private func stepText(_ n: Int, _ text: LocalizedStringKey) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) { Text("\(n)").fontWeight(.semibold).foregroundStyle(.secondary).frame(width: 14); Text(text).fixedSize(horizontal: false, vertical: true) }
    }
    private func field(_ title: String, _ example: String, _ text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 6) { Text(title).fontWeight(.medium); TextField(example, text: text).textFieldStyle(.roundedBorder).controlSize(.large).onSubmit(connect) }
    }
    private func connect() {
        guard !checking, !site.isEmpty, !email.isEmpty, !token.isEmpty else { return }
        checking = true
        problem = nil
        Task { @MainActor in
            problem = await model.connect(site: site, email: email, token: token)
            checking = false
            if problem == nil { token = ""; step = 2 }
        }
    }
}
#endif
