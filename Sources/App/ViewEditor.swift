#if canImport(AppKit)
import SwiftUI

/// Makes or changes a view, with the result beside it.
struct ViewEditor: View {
    @ObservedObject var model: AppModel
    var isNew: Bool
    @Local private var view: SavedView
    @Local private var result: [IssueSummary] = []
    @Local private var problem: String?
    @Local private var loading = false
    @Local private var adding: Rule.ID?

    init(model: AppModel, view: SavedView, isNew: Bool) {
        self.model = model
        self.isNew = isNew
        _view = Local(wrappedValue: view)
    }

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                ScrollView { form.padding(.horizontal, 32).padding(.vertical, 28) }
                Divider()
                HStack(spacing: 10) {
                    Button("Save view") { model.save(view); model.sheet = nil }.buttonStyle(Pill(kind: .main, height: 36)).keyboardShortcut(.return, modifiers: .command)
                        .disabled(view.name.trimmingCharacters(in: .whitespaces).isEmpty || view.query(model.settings).isEmpty)
                    Button("Cancel") { model.sheet = nil }.buttonStyle(Pill(kind: .quiet, height: 36)).keyboardShortcut(.cancelAction)
                    Spacer()
                }
                .padding(.horizontal, 32).padding(.vertical, 14)
            }
            .frame(width: 520)
            Divider()
            preview.frame(width: 400).frame(maxHeight: .infinity, alignment: .top).background(Look.pane)
        }
        .frame(height: 640)
        .font(.system(size: 14))
        .task(id: view.query(model.settings)) { await look() }
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 26) {
            VStack(alignment: .leading, spacing: 4) {
                Text("View name").foregroundStyle(.secondary)
                TextField("Name", text: $view.name).textFieldStyle(.plain).font(.system(size: 24, weight: .bold))
                Divider()
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Show issues where").font(.system(size: 15, weight: .semibold))
                    Spacer()
                    Picker("", selection: Binding(get: { view.jql != nil }, set: { view.jql = $0 ? view.query(model.settings) : nil })) { Text("Rules").tag(false); Text("JQL").tag(true) }
                        .pickerStyle(.segmented).labelsHidden().frame(width: 130)
                }
                if view.jql != nil {
                    TextEditor(text: Binding(get: { view.jql ?? "" }, set: { view.jql = $0 })).font(.system(size: 13, design: .monospaced)).scrollContentBackground(.hidden)
                        .autocorrectionDisabled().frame(height: 120).padding(10).background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 12))
                    Text("Going back to Rules drops what you wrote here.").font(.system(size: 12)).foregroundStyle(.secondary)
                } else {
                    ForEach($view.rules) { rule in
                        RuleRow(model: model, rule: rule, open: Binding(get: { adding == rule.wrappedValue.id }, set: { adding = $0 ? rule.wrappedValue.id : nil })) {
                            view.rules.removeAll { $0.id == rule.wrappedValue.id }
                        }
                    }
                    Menu("Add a rule") { ForEach(Rule.Field.allCases, id: \.self) { f in Button(f.name) { add(f) } } }.menuStyle(.button).buttonStyle(.quiet).fixedSize()
                }
            }
            VStack(alignment: .leading, spacing: 10) {
                Text("Show on each row").font(.system(size: 15, weight: .semibold))
                Flow { ForEach(SavedView.Column.allCases, id: \.self) { c in
                    let on = view.columns.contains(c)
                    Button(c.name) { if on { view.columns.removeAll { $0 == c } } else { view.columns = SavedView.Column.allCases.filter { view.columns.contains($0) || $0 == c } } }
                        .buttonStyle(on ? Pill(kind: .main, height: 30) : Pill(kind: .quiet, height: 30)).accessibilityAddTraits(on ? .isSelected : [])
                } }
            }
            VStack(alignment: .leading, spacing: 10) {
                Text("Order").font(.system(size: 15, weight: .semibold))
                HStack {
                    Picker("Group", selection: $view.grouping) { ForEach(SavedView.Grouping.allCases, id: \.self) { Text($0.name).tag($0) } }.disabled(view.short)
                    if view.jql == nil { Picker("Sort", selection: $view.sort) { ForEach(SavedView.Sort.allCases, id: \.self) { Text($0.name).tag($0) } } }
                }
                Toggle("Keep it short: fold what isn't started or due within a week", isOn: $view.short)
                Toggle("Show the issues inside each one, for features and epics", isOn: $view.tree)
            }
            VStack(alignment: .leading, spacing: 8) {
                Text("Tell me when").font(.system(size: 15, weight: .semibold))
                Text("Everything is off unless you turn it on.").foregroundStyle(.secondary)
                ForEach(SavedView.Alert.allCases, id: \.self) { a in
                    Toggle(a.name, isOn: Binding(get: { view.alerts.contains(a) }, set: { if $0 { view.alerts.append(a) } else { view.alerts.removeAll { $0 == a } } }))
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var preview: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack { Text("Live preview").foregroundStyle(.secondary); Spacer(); if loading { ProgressView().controlSize(.small) } }
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(view.name).font(.system(size: 20, weight: .bold)).lineLimit(1)
                Text(result.count >= 50 ? "50 or more" : plural(result.count, "issue")).foregroundStyle(.secondary)
            }
            .padding(.bottom, 8)
            if let problem { Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(Look.warn).fixedSize(horizontal: false, vertical: true) }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(view.sections(result, model.settings), id: \.name) { section in
                        if !section.name.isEmpty { Text("\(section.name) \(section.issues.count)").fontWeight(.semibold).padding(.top, 16).padding(.bottom, 6) }
                        ForEach(section.issues) { i in
                            VStack(alignment: .leading, spacing: 2) {
                                Divider().padding(.bottom, 8)
                                Text(i.summary).fontWeight(.medium).lineLimit(2)
                                Text([i.key, i.status, i.assignee ?? "Nobody", i.due.map { "Due " + JiraDate.friendly($0) }].compactMap { $0 }.joined(separator: " · ")).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                            }
                            .padding(.bottom, 8)
                        }
                    }
                }
            }
        }
        .padding(28)
    }

    private func add(_ field: Rule.Field) {
        let rule: Rule
        switch field {
        case .status: rule = Rule(.status, not: true, [Rule.done])
        case .assignee, .reporter: rule = Rule(field, [Rule.me])
        case .due, .updated: rule = Rule(field, ["7"])
        case .sprint: rule = Rule(.sprint, [Rule.open])
        case .type: rule = Rule(.type, model.settings.featureTypes.isEmpty ? [] : [Rule.features])
        default: rule = Rule(field)
        }
        view.rules.append(rule)
        if rule.values.isEmpty { DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { adding = rule.id } }
    }

    private func look() async {
        loading = true
        try? await Task.sleep(nanoseconds: 450_000_000)
        guard !Task.isCancelled else { return }
        let answer = await model.preview(view)
        guard !Task.isCancelled else { return }
        loading = false
        switch answer {
        case .success(let found): result = found; problem = nil
        case .failure(let error): problem = error.message
        }
    }
}

private struct RuleRow: View {
    @ObservedObject var model: AppModel
    @Binding var rule: Rule
    @Binding var open: Bool
    var remove: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Text(rule.field.name).frame(width: 76, alignment: .leading)
            if rule.field.hasOpposite {
                Menu(rule.verb) { Button("is") { rule.not = false }; Button("is not") { rule.not = true } }.menuStyle(.borderlessButton).fixedSize()
            } else { Text(rule.verb).foregroundStyle(.secondary) }
            Button { open = true } label: { Text(rule.valueText.isEmpty ? "Choose" : rule.valueText).fontWeight(.semibold).lineLimit(2).multilineTextAlignment(.leading).frame(maxWidth: .infinity, minHeight: 40, alignment: .leading).contentShape(Rectangle()) }
                .buttonStyle(.plain).foregroundStyle(rule.valueText.isEmpty ? Color.accentColor : .primary)
                .popover(isPresented: $open, arrowEdge: .bottom) { RuleValues(model: model, rule: $rule) }
            Button("Remove", action: remove).buttonStyle(.bare).foregroundStyle(.secondary)
        }
        .padding(.leading, 14).padding(.trailing, 4)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 12))
    }
}

private struct RuleValues: View {
    @ObservedObject var model: AppModel
    @Binding var rule: Rule
    @Local private var text = ""
    @Local private var found: [FieldInfo.Option] = []

    private var fixed: [String] {
        let v = model.vocabulary
        switch rule.field {
        case .project: return v.projects
        case .type: return (model.settings.featureTypes.isEmpty ? [] : [Rule.features]) + v.types
        case .status: return [Rule.done] + v.statuses.map(\.name)
        case .priority: return v.priorities
        case .assignee: return [Rule.me, Rule.nobody]
        case .reporter: return [Rule.me]
        case .sprint: return [Rule.open]
        case .due: return [Rule.late, "1", "7", "14", "30"]
        case .updated: return ["1", "3", "7", "14", "30", "90"]
        case .label, .parent, .text: return []
        }
    }
    private var single: Bool { [.due, .updated, .text].contains(rule.field) }
    private var searches: Bool { [.assignee, .reporter, .label, .sprint].contains(rule.field) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if searches || rule.field == .parent || rule.field == .text || fixed.count > 10 {
                TextField(rule.field == .parent ? "OPS-12" : rule.field == .text ? "Words to find" : "Find", text: $text).textFieldStyle(.roundedBorder).onSubmit(typed)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(rule.values.filter { !fixed.contains($0) }, id: \.self) { row($0, Rule.name($0, for: rule.field)) }
                    ForEach(fixed.filter { text.isEmpty || Rule.name($0, for: rule.field).localizedCaseInsensitiveContains(text) }, id: \.self) { row($0, Rule.name($0, for: rule.field)) }
                    ForEach(found.filter { !rule.values.contains($0.name) && !fixed.contains($0.name) }, id: \.id) { row($0.name, $0.name) }
                }
            }
            .frame(maxHeight: 300).fixedSize(horizontal: false, vertical: true)
        }
        .padding(14).frame(width: 280)
        .task(id: text) {
            guard searches, let client = model.client, !Task.isCancelled else { return }
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled else { return }
            let new = rule.field == .label ? try? await client.suggestions("labels", text)
                : rule.field == .sprint ? try? await client.suggestions("sprint", text)
                : text.isEmpty ? [] : (try? await client.people(text))?.map { FieldInfo.Option(id: $0.id, name: $0.name) }
            if !Task.isCancelled, let new { found = new }
        }
    }
    private func typed() {
        let clean = rule.field == .parent ? issueKey(in: text) ?? "" : text.trimmingCharacters(in: .whitespaces)
        guard rule.field == .parent || rule.field == .text || rule.field == .label, !clean.isEmpty else { return }
        rule.values = single ? [clean] : rule.values.filter { $0 != clean } + [clean]
        text = ""
    }
    private func row(_ value: String, _ name: String) -> some View {
        let on = rule.values.contains(value)
        return Button {
            if single { rule.values = [value] } else if on { rule.values.removeAll { $0 == value } } else { rule.values.append(value) }
        } label: { HStack { Text(name); Spacer(); if on { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) } }.frame(minHeight: 30) }
            .buttonStyle(RowButton()).accessibilityAddTraits(on ? .isSelected : [])
    }
}
#endif
