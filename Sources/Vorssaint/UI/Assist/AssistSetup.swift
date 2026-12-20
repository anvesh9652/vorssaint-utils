// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import SwiftUI

struct AssistModelEditor: View {
    @ObservedObject private var library = AssistLibrary.shared
    @State private var editing: AssistProvider?
    @State private var expanded = Set<UUID>()
    @State private var problem = ""

    var body: some View {
        if let editing {
            AssistProviderEditor(draft: editing) { self.editing = nil }.id(editing.id)
        } else {
            Form {
                Section("Default model") {
                    AssistModelPicker(selection: library.config.defaultModel, inherits: false) { choice in
                        if let choice { attempt { try library.setDefault(choice) } }
                    }
                    Text("Used for custom instructions and tools with no available override. This may send input to a different provider.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Section {
                    HStack {
                        Button { editing = AssistProvider() } label: { Label("Add provider", systemImage: "plus") }
                        Spacer()
                        Button { library.discover(force: true) } label: { Label("Refresh", systemImage: "arrow.clockwise") }
                    }
                    if library.config.providers.isEmpty {
                        Text("Connect an OpenAI-compatible endpoint to discover its models.").foregroundStyle(.secondary)
                    }
                    ForEach(library.config.providers) { profile in
                        providerRow(profile)
                    }
                } header: { Text("Providers") }
                if !problem.isEmpty { Text(problem).foregroundStyle(.red) }
            }.formStyle(.grouped).onAppear { library.discover() }
        }
    }

    private func attempt(_ change: () throws -> Void) {
        do { try change(); problem = "" } catch { problem = error.localizedDescription }
    }

    private func providerRow(_ profile: AssistProvider) -> some View {
        let id = profile.id
        let active = library.config.active(id)
        let models = library.models[id] ?? []
        return VStack(alignment: .leading, spacing: 7) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(profile.name).font(.headline)
                    Text(profile.baseURL).foregroundStyle(.secondary).font(.caption).lineLimit(1)
                }
                Spacer()
                if library.loading[id] != nil { ProgressView().controlSize(.small) }
                Button("Edit") { editing = profile }.accessibilityLabel("Edit " + profile.name)
                Toggle(profile.name, isOn: Binding(get: { active }, set: { value in
                    attempt { try library.enable(id, value) }
                })).labelsHidden().toggleStyle(.switch).controlSize(.small)
            }
            if !active { Text("Inactive").font(.caption).foregroundStyle(.secondary) }
            else if let issue = library.issues[id] { Text(issue).font(.caption).foregroundStyle(.orange) }
            else if !models.isEmpty {
                DisclosureGroup("\(models.count) models", isExpanded: Binding(
                    get: { expanded.contains(id) }, set: { if $0 { expanded.insert(id) } else { expanded.remove(id) } }
                )) {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 6) {
                            ForEach(models, id: \.self) { model in
                                Text(verbatim: model).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }.frame(height: min(CGFloat(models.count) * 24, 160))
                }.font(.callout)
            }
        }.padding(.vertical, 4)
    }
}

struct AssistModelPicker: View {
    @ObservedObject private var library = AssistLibrary.shared
    let selection: AssistModelRef?
    let inherits: Bool
    var compact = false
    var choose: (AssistModelRef?) -> Void
    @State private var open = false
    @State private var query = ""
    @FocusState private var searching: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { query = ""; open = true } label: {
                HStack(spacing: 6) {
                    Image(systemName: "cpu")
                    Text(inherits && selection == nil ? "Use default" : library.config.label(selection)).lineLimit(1)
                    if !compact { Spacer() }
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: compact ? 12 : 10, weight: .medium))
                        .fixedSize()
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).foregroundStyle(Color.accentColor)
                .popover(isPresented: $open) { results }
            if inherits && selection == nil {
                Text(library.config.label(library.config.defaultModel)).font(.caption).foregroundStyle(.secondary)
            } else if let selection, library.loading[selection.providerID] == nil,
                      library.config.resolve(selection, in: library.models) == nil {
                Text(inherits ? "Unavailable. Uses the default when available." : "Default unavailable. Choose another model.")
                    .font(.caption).foregroundStyle(.orange)
            }
        }.onAppear { library.discover() }
    }

    private var results: some View {
        let items = library.config.choices(in: library.models, search: query)
        return VStack(spacing: 8) {
            HStack {
                TextField("Search providers and models", text: $query).focused($searching)
                if !library.loading.isEmpty { ProgressView().controlSize(.small) }
                Button { library.discover(force: true) } label: { Image(systemName: "arrow.clockwise") }
                    .accessibilityLabel("Refresh models")
            }
            Divider()
            if inherits { row(nil) }
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(items, id: \.self) { ref in row(ref) }
                    if items.isEmpty && library.loading.isEmpty {
                        Text(query.isEmpty ? "No models available from active providers." : "No matches.")
                            .foregroundStyle(.secondary).padding()
                    }
                }
            }
        }.padding(12).frame(width: 360, height: 320)
            .onAppear { library.discover(); searching = true }
    }

    private func row(_ ref: AssistModelRef?) -> some View {
        Button { choose(ref); open = false } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(ref?.model ?? "Use default").lineLimit(2)
                    Text(ref.flatMap { library.config.provider($0.providerID)?.name }
                         ?? library.config.label(library.config.defaultModel)).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if ref == selection { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) }
            }.padding(6).contentShape(Rectangle())
                .background(Color.accentColor.opacity(ref == selection ? 0.10 : 0), in: RoundedRectangle(cornerRadius: 6))
        }.buttonStyle(.plain)
    }
}

private struct AssistProviderEditor: View {
    @ObservedObject private var library = AssistLibrary.shared
    @State var draft: AssistProvider
    @State private var key = ""
    @State private var clear = false
    @State private var models: [String] = []
    @State private var status = ""
    @State private var failed = false
    @State private var work: Task<Void, Never>?
    @State private var remove = false
    var back: () -> Void

    private var existing: AssistProvider? { library.config.provider(draft.id) }
    private var sameEndpoint: Bool { draft.baseURL == existing?.baseURL }
    private var override: String? {
        if clear { return "" }
        return key.isEmpty && sameEndpoint ? nil : key
    }

    var body: some View {
        Form {
            Section("OpenAI-compatible connection") {
                HStack {
                    Button("On this Mac") { preset("On this Mac", "http://127.0.0.1:1234/v1") }
                    Button("Ollama") { preset("Ollama", "http://localhost:11434/v1") }
                    Button("OpenAI") { preset("OpenAI", "https://api.openai.com/v1") }
                }
                TextField("Name", text: $draft.name)
                TextField("Base URL", text: $draft.baseURL, prompt: Text("https://example.com/v1"))
                    .autocorrectionDisabled()
                SecureField("API key", text: $key, prompt: Text(sameEndpoint && !clear ? "Leave blank to keep saved key" : "Optional"))
                    .disabled(clear)
                if sameEndpoint { Toggle("Remove saved key", isOn: $clear) }
                Text("Use the API base path, including /v1 when required. Keys are stored in Keychain. Changing the URL requires a new key.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }.disabled(work != nil)
            Section("Optional connection test") {
                HStack {
                    TextField("Model ID", text: $draft.model, prompt: Text("Only needed for a test request"))
                    if !models.isEmpty {
                        Menu("Choose") {
                            ForEach(models, id: \.self) { model in Button(model) { draft.model = model } }
                        }.fixedSize()
                    }
                }.disabled(work != nil)
                HStack {
                    if work != nil {
                        ProgressView().controlSize(.small)
                        Button("Cancel") { stop() }
                    } else {
                        Button("Find models") { test(discover: true) }
                        Button("Test connection") { test(discover: false) }.disabled(draft.model.isEmpty)
                    }
                }
                if !status.isEmpty {
                    Text(status).foregroundStyle(failed ? Color.red : Color.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text("Test sends a short sample request to this model. Your selection is never used for testing.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                HStack {
                    Button("Cancel") { back() }
                    if existing != nil {
                        Button("Disconnect…", role: .destructive) { remove = true }
                    }
                    Spacer()
                    Button("Save provider") {
                        do { try library.connect(draft, key: key, clear: clear); back() }
                        catch { report(error) }
                    }.buttonStyle(.borderedProminent)
                }.disabled(work != nil)
            }
        }
        .formStyle(.grouped)
        .onChange(of: draft.baseURL) { _, _ in models = []; draft.model = ""; key = ""; clear = false; status = "" }
        .onChange(of: key) { _, _ in models = []; draft.model = ""; status = "" }
        .onChange(of: clear) { _, _ in models = []; draft.model = ""; status = "" }
        .onChange(of: draft.model) { _, _ in status = "" }
        .onDisappear { stop(); key = "" }
        .alert("Remove this provider and its saved key?", isPresented: $remove) {
            Button("Cancel", role: .cancel) {}
            Button("Disconnect", role: .destructive) {
                do { try library.disconnect(draft.id); back() } catch { report(error) }
            }
        } message: {
            Text("Tools assigned to this provider will use the default. If this provider supplied the default, choose a new one.")
        }
    }

    private func preset(_ name: String, _ url: String) {
        draft.name = name
        draft.baseURL = url
        draft.model = ""
    }
    private func stop() { work?.cancel(); work = nil }
    private func report(_ error: Error) { status = error.localizedDescription; failed = true }
    private func test(discover: Bool) {
        status = ""
        failed = false
        if discover { models = [] }
        let profile = draft
        let token = override
        work = Task {
            do {
                if discover {
                    let list = try await AssistClient.models(profile, keyOverride: token)
                    try Task.checkCancellation()
                    models = Array(Set(list)).sorted()
                    status = list.isEmpty ? "No models returned." : "Models found. Save without picking one or select one to test."
                } else {
                    _ = try await AssistClient.complete(profile, messages: [
                        AssistMessage(role: "user", content: "Reply with only OK.")
                    ], keyOverride: token)
                    try Task.checkCancellation()
                    status = "Connected to " + profile.model
                }
            } catch { if !Task.isCancelled { report(error) } }
            if !Task.isCancelled { work = nil }
        }
    }
}

struct AssistToolEditor: View {
    @ObservedObject private var library = AssistLibrary.shared
    @State var draft: AssistAction
    @State private var error = ""
    @State private var example = ""
    @State private var sample = ""
    @State private var work: Task<Void, Never>?
    @State private var deleting = false
    var back: () -> Void
    private var saved: Bool { library.config.actions.contains { $0.id == draft.id } }

    var body: some View {
        Form {
            Section {
                TextField("Name", text: $draft.name)
                Picker("Type", selection: $draft.kind) {
                    ForEach(AssistKind.allCases, id: \.self) { Text($0.title).tag($0) }
                }.onChange(of: draft.kind) { _, kind in
                    draft.target = kind == .regex ? "javascript" : "json"
                    draft.instruction = kind == .regex ? "Write a {flavor} regex for {description}. Return only the pattern." : ""
                }
                if draft.kind == .convert {
                    Picker("Convert to", selection: $draft.target) {
                        Text("JSON").tag("json")
                        Text("YAML").tag("yaml")
                        Text("CSV").tag("csv")
                    }
                }
                if draft.kind == .convert {
                    Toggle("Use AI if local conversion fails", isOn: Binding(
                        get: { draft.fallbackToModel == true }, set: { enabled in
                            do {
                                try library.setFallback(enabled, for: draft.id)
                                draft.fallbackToModel = enabled
                                error = ""
                            } catch let failure { error = failure.localizedDescription }
                        }))
                    Text("Saved immediately for existing converters. Unsupported data or extra instructions use the configured model when enabled.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                if draft.kind == .regex { TextField("Regex flavor", text: $draft.target) }
                if draft.kind != .convert && draft.kind != .spacing {
                    VStack(alignment: .leading) {
                        Text(draft.kind == .fixed ? "Text to insert" : "Instructions").font(.headline)
                        TextEditor(text: $draft.instruction).font(.body).frame(height: 86)
                            .padding(5).background(.background, in: RoundedRectangle(cornerRadius: 7))
                            .accessibilityLabel("Tool content")
                        if draft.usesModel {
                            Text("Assist sends the input separately. Describe the change you want.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                Toggle("Pin to Assist", isOn: $draft.pinned)
            }
            if draft.usesModel {
                Section("Model") {
                    AssistModelPicker(selection: draft.modelOverride, inherits: true) { draft.modelOverride = $0 }
                    Text("If this model becomes unavailable, input goes to the default model, which may use another provider.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            Section("Shortcut behavior") {
                Toggle("Require selected text", isOn: $draft.selectionOnly)
                Picker("Output", selection: $draft.mode) {
                    ForEach(AssistMode.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                HStack {
                    Text("Direct shortcut")
                    Spacer()
                    AssistRecorder(raw: draft.shortcut) { raw in
                        try updateShortcut(raw)
                    }
                    if draft.shortcut != nil {
                        Button("Clear") {
                            do { try updateShortcut(nil) }
                            catch let failure { error = failure.localizedDescription }
                        }
                    }
                }
                if library.conflicts.contains(draft.id) {
                    Text("Shortcut unavailable. Choose another combination.").foregroundStyle(.orange)
                } else {
                    Text(saved ? "Shortcut changes apply immediately." : "Save the new tool to activate its shortcut.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Text("Press keys together or tap a modifier up to three times. Single letters replace normal typing in other apps.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if !draft.selectionOnly && draft.mode != .preview {
                    Text("Without a selection this operates on the entire focused field.").foregroundStyle(.orange)
                }
                if draft.usesModel {
                    Text("Running this tool sends its input to the active model.").font(.caption).foregroundStyle(.secondary)
                }
            }
            Section("Try an example") {
                if draft.kind != .fixed {
                    TextField("Sample input", text: $example, axis: .vertical).lineLimit(2...6)
                }
                Button(work == nil ? "Run example" : "Stop") { tryExample() }
                if !sample.isEmpty { Text(verbatim: sample).textSelection(.enabled) }
            }
            Section {
                if !error.isEmpty { Text(error).foregroundStyle(.red) }
                HStack {
                    if saved { Button("Delete tool…", role: .destructive) { deleting = true } }
                    Spacer()
                    Button("Save tool") {
                        do { try library.store(draft); back() }
                        catch let failure { error = failure.localizedDescription }
                    }.buttonStyle(.borderedProminent)
                }
            }
        }
        .formStyle(.grouped)
        .onDisappear { work?.cancel() }
        .alert("Delete this tool and its shortcut?", isPresented: $deleting) {
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) {
                do { try library.remove(draft); back() } catch let failure { error = failure.localizedDescription }
            }
        }
    }

    private func updateShortcut(_ shortcut: String?) throws {
        if saved {
            try library.setShortcut(shortcut, for: draft.id)
        } else if let shortcut {
            try library.validateShortcut(shortcut, tool: draft.id)
        }
        draft.shortcut = shortcut
        error = ""
    }

    private func tryExample() {
        if let work { work.cancel(); self.work = nil; return }
        error = ""
        sample = ""
        let tool = draft
        work = Task {
            do {
                let output = try await library.run(tool, input: example,
                    keepIndentation: UserDefaults.standard.bool(forKey: DefaultsKey.assistKeepIndentation)) { value in
                        if !Task.isCancelled { sample = value }
                    }
                if !Task.isCancelled { sample = output }
            } catch let failure { if !Task.isCancelled { error = failure.localizedDescription } }
            if !Task.isCancelled { work = nil }
        }
    }
}
