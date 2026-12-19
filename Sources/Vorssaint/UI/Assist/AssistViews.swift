// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import SwiftUI

struct AssistSettings: View {
    @ObservedObject private var library = AssistLibrary.shared
    @ObservedObject private var l10n = L10n.shared
    @AppStorage(DefaultsKey.panelUtilityAssist) private var showInPanel = true
    @AppStorage(DefaultsKey.assistKeepIndentation) private var keep = false
    @AppStorage(DefaultsKey.assistShortcutEnabled) private var enabled = false
    @State private var model = false
    @State private var editing: AssistAction?
    @State private var search = ""

    var body: some View {
        if model {
            VStack(spacing: 0) {
                header("Models and providers") { model = false }
                AssistModelEditor()
            }
        } else if let tool = editing {
            VStack(spacing: 0) {
                header(tool.name.isEmpty ? "New tool" : tool.name) { editing = nil }
                AssistToolEditor(draft: tool, back: { editing = nil }).id(tool.id)
            }
        } else {
            home
        }
    }

    private func header(_ title: String, back: @escaping () -> Void) -> some View {
        HStack {
            Button(action: back) { Label("Assist", systemImage: "chevron.left") }
            Text(title).font(.headline)
            Spacer()
        }.padding(.horizontal, 20).padding(.top, 10)
    }

    private var home: some View {
        Form {
            Section {
                HStack(spacing: 14) {
                    Image(systemName: AppFeature.assist.symbolName).font(.system(size: 31, weight: .medium))
                        .foregroundStyle(.white).frame(width: 54, height: 54)
                        .background(Color.accentColor.gradient, in: RoundedRectangle(cornerRadius: 13))
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("Assist").font(.title2.bold())
                            Text("Phase 6").font(.caption.weight(.medium)).foregroundStyle(Color.accentColor)
                        }
                        Text("Choose a tool for selected text, an entire field or a draft in Utilities.")
                            .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }.padding(.vertical, 5)
                Button { model = true } label: {
                    HStack {
                        Label("Models", systemImage: "cpu")
                        Spacer()
                        Text(library.config.label(library.config.defaultModel)).lineLimit(1).foregroundStyle(Color.accentColor)
                        Image(systemName: "chevron.right").foregroundStyle(.secondary)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
                Toggle(isOn: $showInPanel) {
                    Label(l10n.s.panelShowItem, systemImage: "wrench.and.screwdriver")
                }
            }
            AssistSelectionSettings()
            Section {
                HStack {
                    TextField("Find a tool", text: $search)
                    Button { editing = AssistAction(pinned: true) } label: {
                        Label("New tool", systemImage: "plus")
                    }
                }
                Text("The first four pins appear in Assist. Use All tools to see the rest.").font(.caption).foregroundStyle(.secondary)
                if !library.problem.isEmpty { Text(library.problem).foregroundStyle(.red) }
                if !enabled { Text("Enable Global shortcut above to use direct shortcuts.").font(.caption) }
                ForEach(library.config.ordered.filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) }) { tool in
                    toolRow(tool)
                }
            } header: { Text("Tools and shortcuts") }
            Section("Local preferences") {
                Toggle(AssistStrings(l10n.language).indent, isOn: $keep)
            }
        }.formStyle(.grouped)
    }

    private func toolRow(_ tool: AssistAction) -> some View {
        HStack(spacing: 10) {
            Button {
                var updated = tool
                updated.pinned.toggle()
                do { try library.store(updated); library.problem = "" }
                catch { library.problem = error.localizedDescription }
            } label: {
                Image(systemName: tool.pinned ? "pin.fill" : "pin")
                    .foregroundStyle(tool.pinned ? Color.accentColor : Color.secondary)
            }.buttonStyle(.plain).help(tool.pinned ? "Unpin" : "Pin")
            Button { editing = tool } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(tool.name)
                        Text(library.routeLabel(tool) + " · " + tool.mode.title).lineLimit(1)
                            .foregroundStyle(.secondary).font(.caption)
                    }
                    Spacer()
                    if library.conflicts.contains(tool.id) { Text("Shortcut unavailable").foregroundStyle(.orange) }
                    if let raw = tool.shortcut, let value = GlobalShortcut(storageValue: raw) {
                        Text(value.displayString).font(.callout).foregroundStyle(.secondary)
                    }
                    Image(systemName: "chevron.right").foregroundStyle(.secondary)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            Button {
                var copy = tool
                copy.id = UUID()
                copy.name += " copy"
                copy.mode = .preview
                copy.shortcut = nil
                editing = copy
            } label: { Image(systemName: "plus.square.on.square") }
                .buttonStyle(.plain).help("Duplicate and edit")
        }
    }
}

struct AssistChoices: View {
    @ObservedObject private var library = AssistLibrary.shared
    let run: (AssistAction) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 7) {
                ForEach(library.config.ordered.filter(\.pinned).prefix(4)) { tool in
                    Button { run(tool) } label: {
                        HStack(spacing: 6) {
                            Image(systemName: tool.symbol).foregroundStyle(Color.accentColor)
                            Text(tool.name).lineLimit(1)
                            if tool.usesModel { Text("AI").font(.caption2).foregroundStyle(.secondary) }
                            Spacer(minLength: 0)
                        }
                        .padding(8).background(Color.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
                    }.buttonStyle(.plain).help(tool.detail.isEmpty ? tool.name : tool.detail)
                }
            }
            Menu("All tools") {
                ForEach(library.config.ordered) { tool in
                    Button((tool.pinned ? "★ " : "") + tool.name + (tool.usesModel ? " · AI" : " · Local")) { run(tool) }
                }
            }
        }
    }
}

struct AssistPanel: View {
    @ObservedObject private var library = AssistLibrary.shared
    @State private var currentTool: AssistAction?
    @State private var input = ""
    @State private var result = ""
    @State private var status = ""
    @State private var work: Task<Void, Never>?
    @State private var instruction = ""
    @AppStorage(DefaultsKey.assistKeepIndentation) private var keep = false
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Button(action: close) { Label("Assist", systemImage: "chevron.left").font(.headline) }.buttonStyle(.plain)
                Spacer()
                Button(library.routeLabel(currentTool)) {
                    SettingsRouter.shared.page = .assist
                    appDelegate()?.openSettingsWindow()
                }.lineLimit(1).buttonStyle(.link)
            }
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Text("Type or paste text").foregroundStyle(.secondary)
                    Spacer()
                    Button("Clear") { input = ""; instruction = ""; result = ""; status = ""; currentTool = nil }
                        .buttonStyle(.link).disabled(work != nil)
                }
                TextEditor(text: $input).font(.body).frame(height: 76).padding(5)
                    .background(.background, in: RoundedRectangle(cornerRadius: 7))
                    .accessibilityLabel("Input").disabled(work != nil)
                AssistChoices(run: run).disabled(work != nil)
                TextField("Custom instruction…", text: $instruction).onSubmit {
                    if !instruction.isEmpty { run(AssistAction(name: "Custom", instruction: instruction)) }
                }.disabled(work != nil)
                HStack {
                    Text(status.isEmpty ? "Preview" : status).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    if work != nil { Button("Stop") { stop() } }
                    else {
                        Button("Copy") { copy(result) }.disabled(result.isEmpty).buttonStyle(.borderedProminent)
                    }
                }
                ScrollView {
                    Text(verbatim: result).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(8)
                }.frame(height: 82).background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
            }.panelCard()
        }
        .onChange(of: input) { result = ""; status = "" }
        .onDisappear { stop(); input = ""; instruction = "" }
    }

    private func run(_ tool: AssistAction) {
        guard work == nil else { return }
        let source = input
        result = ""
        currentTool = tool
        status = tool.name
        work = Task {
            do {
                let output = try await library.run(tool, input: source, keepIndentation: keep) { partial in
                    if !Task.isCancelled { result = partial }
                }
                try Task.checkCancellation()
                result = output
                status = "Preview"
                if tool.mode == .copy { copy(output) }
            } catch { if !Task.isCancelled { status = error.localizedDescription; result = "" } }
            if !Task.isCancelled { work = nil }
        }
    }

    private func copy(_ text: String) {
        GeneralPasteboardAccess.shared.async({
            NSPasteboard.general.clearContents()
            return NSPasteboard.general.setString(text, forType: .string)
        }, then: { ok in
            if result == text { status = ok ? "Copied" : "Copy failed" }
        })
    }

    private func stop() { work?.cancel(); work = nil; result = ""; status = "" }
}
