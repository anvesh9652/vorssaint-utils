// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import SwiftUI

struct AssistSettings: View {
    @ObservedObject private var library = AssistLibrary.shared
    @ObservedObject private var l10n = L10n.shared
    @AppStorage(DefaultsKey.panelUtilityAssist) private var showInPanel = true
    @AppStorage(DefaultsKey.assistKeepIndentation) private var keep = false
    @AppStorage(DefaultsKey.assistShortcutEnabled) private var enabled = false
    @ObservedObject private var chat = AssistChat.shared
    @ObservedObject private var permissions = Permissions.shared
    @AppStorage(DefaultsKey.assistShortcut) private var shortcut = GlobalShortcut.assistDefault.storageValue
    @AppStorage(AssistChat.shortcutKey) private var chatKey = AssistChat.standardKey
    @AppStorage("assist.chat.enabled") private var chatEnabled = true
    @State private var demand = UUID()
    private enum Page: String {
        case tools = "Text tools", models = "Models and providers", access = "Permissions"
    }
    @State private var page: Page?
    @State private var editing: AssistAction?
    @State private var search = ""

    var body: some View {
        VStack(spacing: 0) {
            if chat.settings {
                header("Chat") { chat.settings = false }
                AssistChatSettings()
            } else if let tool = editing {
                header(tool.name.isEmpty ? "New tool" : tool.name, parent: "Text tools") { editing = nil }
                AssistToolEditor(draft: tool, back: { editing = nil }).id(tool.id)
            } else if let page {
                header(page.rawValue) { self.page = nil }
                switch page {
                case .models: AssistModelEditor()
                case .tools: tools
                case .access: Form { AssistSelectionSettings() }.formStyle(.grouped)
                }
            } else {
                home
            }
        }
        .onAppear { permissions.setActivePermissionSurface(demand, visible: true) }
        .onDisappear { permissions.setActivePermissionSurface(demand, visible: false) }
    }

    private func header(_ title: String, parent: String = "Assist", back: @escaping () -> Void) -> some View {
        HStack {
            Button(action: back) { Label(parent, systemImage: "chevron.left") }
            Text(title).font(.headline).lineLimit(1)
            Spacer()
        }.padding(.horizontal, 20).padding(.top, 12)
    }

    private func destination(_ title: String, symbol: String, detail: String, status: String,
                             action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: symbol).font(.system(size: 17)).foregroundStyle(Color.accentColor)
                    .frame(width: 24).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).fontWeight(.medium)
                    Text(detail).foregroundStyle(.secondary).font(.callout).fixedSize(horizontal: false, vertical: true)
                }.layoutPriority(1)
                Spacer(minLength: 6)
                Text(status).lineLimit(1).foregroundStyle(.secondary)
                    .frame(minWidth: 92, alignment: .trailing)
                    .font(.callout.weight(.medium)).help(status)
                Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.tertiary)
            }.padding(.vertical, 6).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private var home: some View {
        Form {
            Section {
                HStack(spacing: 14) {
                    Image(systemName: AppFeature.assist.symbolName).font(.system(size: 28, weight: .medium))
                        .foregroundStyle(.white).frame(width: 48, height: 48)
                        .background(Color.accentColor.gradient, in: RoundedRectangle(cornerRadius: 12))
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Assist").font(.title2.bold())
                        Text("Work with text or start a conversation from any app.")
                            .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                }.padding(.vertical, 5)
                Toggle(l10n.s.panelShowItem, isOn: $showInPanel)
            }
            Section("Tools and chat") {
                destination("Text tools", symbol: "text.cursor",
                            detail: "Shortcuts, editing and replacement.",
                            status: enabled ? AssistBinding.label(shortcut) : "Shortcut off") { page = .tools }
                destination("Chat", symbol: "bubble.left.and.text.bubble.right",
                            detail: "Preferences, commands and tools.",
                            status: chat.keyFailed ? "Shortcut unavailable" : (chatEnabled ? AssistBinding.label(chatKey) : "Shortcut off")) {
                    chat.settings = true
                }
            }
            Section("Shared settings") {
                let count = library.config.providers.filter { library.config.active($0.id) }.count
                destination("Models and providers", symbol: "cpu",
                            detail: count == 0 ? "Connect a provider to get started." : "\(count) active provider\(count == 1 ? "" : "s")",
                            status: library.config.label(library.config.defaultModel)) { page = .models }
                destination("Permissions", symbol: "hand.raised",
                            detail: "Read and replace text in other apps.",
                            status: permissions.accessibility ? l10n.s.permissionGranted : "Set up") { page = .access }
            }
        }.formStyle(.grouped)
    }

    private var tools: some View {
        let results = library.config.ordered.filter {
            search.isEmpty || $0.name.localizedCaseInsensitiveContains(search)
        }
        return Form {
            AssistShortcutSettings()
            Section {
                HStack {
                    TextField("Find a tool", text: $search)
                    Button { editing = AssistAction(pinned: true) } label: { Label("New tool", systemImage: "plus") }
                }
                if !library.problem.isEmpty { Text(library.problem).foregroundStyle(.red) }
                if results.isEmpty { Text("No matching tools").foregroundStyle(.secondary) }
            }
            ForEach([true, false], id: \.self) { pinned in
                let group = results.filter { $0.pinned == pinned }
                if !group.isEmpty {
                    Section(pinned ? "Pinned" : "More tools") {
                        ForEach(group) { tool in toolRow(tool) }
                    }
                }
            }
            Section("Clean up spacing") {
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
                    if let raw = tool.shortcut {
                        Text(AssistBinding.label(raw)).font(.callout).foregroundStyle(.secondary)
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

struct AssistPanel: View {
    @ObservedObject private var library = AssistLibrary.shared
    @State private var asking = false
    @State private var currentTool: AssistAction?
    @State private var input = ""
    @State private var result = ""
    @State private var status = ""
    @State private var work: Task<Void, Never>?
    @State private var command = AssistCommand()
    @AppStorage("assist.showDiff") private var diff = false
    @AppStorage(DefaultsKey.assistKeepIndentation) private var keep = false
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Button(action: close) { Label("Assist", systemImage: "chevron.left").font(.headline) }.buttonStyle(.plain)
                Spacer()
                Button("Chat") { AssistChat.shared.show() }
                Button(asking ? "Edit" : "Ask") { asking.toggle() }.disabled(work != nil)
                Button(library.routeLabel(asking ? nil : currentTool)) {
                    SettingsRouter.shared.page = .assist
                    appDelegate()?.openSettingsWindow()
                }.lineLimit(1).buttonStyle(.link)
            }
            if asking {
                AssistAsk(source: input).frame(height: 328).panelCard()
            } else {
                VStack(alignment: .leading, spacing: 9) {
                    HStack {
                        Text("Type or paste text").foregroundStyle(.secondary)
                        Spacer()
                        Button("Clear") { input = ""; command = AssistCommand(); result = ""; status = ""; currentTool = nil }
                            .buttonStyle(.link).disabled(work != nil)
                    }
                    TextEditor(text: $input).font(.body).frame(height: 76).padding(5)
                        .background(.background, in: RoundedRectangle(cornerRadius: 7))
                        .accessibilityLabel("Input").disabled(work != nil)
                    AssistComposer(command: $command, focusOnOpen: false, run: run).disabled(work != nil)
                    if command.browsing { AssistMatches(command: $command).frame(height: 114) }
                    else {
                        HStack {
                            Text(status.isEmpty ? "Preview" : status).font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            if work != nil { Button("Stop") { stop() } }
                            else {
                                if !result.isEmpty { Toggle("Diff", isOn: $diff).toggleStyle(.button).controlSize(.small) }
                                Button("Copy") { copy(result) }.disabled(result.isEmpty).buttonStyle(.borderedProminent)
                            }
                        }
                        ScrollView {
                            AssistComparedText(source: input, result: result, enabled: diff && work == nil && !result.isEmpty).padding(8)
                        }.frame(height: 82).background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                    }
                }.panelCard()
            }
        }
        .onChange(of: input) { result = ""; status = "" }
        .onDisappear { stop(); input = ""; command = AssistCommand() }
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
