// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import SwiftUI

struct AssistModelEditor: View {
    @ObservedObject private var library = AssistLibrary.shared
    @State private var draft: AssistProvider
    @State private var key = ""
    @State private var clear = false
    @State private var models: [String] = []
    @State private var status = ""
    @State private var failed = false
    @State private var work: Task<Void, Never>?
    @State private var remove = false
    var back: () -> Void

    init(back: @escaping () -> Void) {
        self.back = back
        _draft = State(initialValue: AssistLibrary.shared.config.provider ??
            AssistProvider(name: "On this Mac", baseURL: "http://127.0.0.1:1234/v1"))
    }

    private var sameEndpoint: Bool { draft.baseURL == library.config.provider?.baseURL }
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
            Section("Model") {
                HStack {
                    TextField("Model ID", text: $draft.model, prompt: Text("Choose or type a model ID"))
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
                    if library.config.provider != nil {
                        Button("Disconnect…", role: .destructive) { remove = true }
                    }
                    Spacer()
                    Button("Save connection") {
                        do { try library.connect(draft, key: key, clear: clear); back() }
                        catch { report(error) }
                    }.buttonStyle(.borderedProminent)
                }.disabled(work != nil)
            }
        }
        .formStyle(.grouped)
        .onChange(of: draft.baseURL) { _, _ in models = []; key = ""; clear = false; status = "" }
        .onChange(of: draft.model) { _, _ in status = "" }
        .onDisappear { stop(); key = "" }
        .alert("Disconnect and remove the stored key?", isPresented: $remove) {
            Button("Cancel", role: .cancel) {}
            Button("Disconnect", role: .destructive) {
                do { try library.disconnect(); back() } catch { report(error) }
            }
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
        let profile = draft
        let token = override
        work = Task {
            do {
                if discover {
                    let list = try await AssistClient.models(profile, keyOverride: token)
                    try Task.checkCancellation()
                    models = Array(Set(list)).sorted()
                    status = list.isEmpty ? "No models returned. Enter the model ID manually." : "Choose a model above."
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
                    }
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
            Section("Shortcut behavior") {
                Toggle("Require selected text", isOn: $draft.selectionOnly)
                Picker("Output", selection: $draft.mode) {
                    ForEach(AssistMode.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                HStack {
                    Text("Direct shortcut")
                    Spacer()
                    ShortcutRecorderButton(shortcut: draft.shortcut.flatMap(GlobalShortcut.init(storageValue:)) ?? .assistDefault,
                        isEnabled: true, waitingTitle: "Press keys", emptyTitle: draft.shortcut == nil ? "Record" : nil,
                        clearAction: { draft.shortcut = nil }, invalidAction: { error = "Choose another shortcut." },
                        captureAction: { draft.shortcut = $0.storageValue; error = "" })
                        .frame(width: 145, height: 25)
                    if draft.shortcut != nil { Button("Clear") { draft.shortcut = nil } }
                }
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

    private func tryExample() {
        if let work { work.cancel(); self.work = nil; return }
        error = ""
        sample = ""
        let tool = draft
        work = Task {
            do {
                let output = try await tool.run(input: example, provider: library.config.provider,
                    keepIndentation: UserDefaults.standard.bool(forKey: DefaultsKey.assistKeepIndentation)) { value in
                        if !Task.isCancelled { sample = value }
                    }
                if !Task.isCancelled { sample = output }
            } catch let failure { if !Task.isCancelled { error = failure.localizedDescription } }
            if !Task.isCancelled { work = nil }
        }
    }
}
