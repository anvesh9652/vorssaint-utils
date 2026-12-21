// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Anvesh

import SwiftUI

struct AssistChatSettings: View {
    @ObservedObject private var chat = AssistChat.shared
    @AppStorage("assist.chat.enabled") private var enabled = true
    @AppStorage(AssistChat.shortcutKey) private var key = AssistChat.standardKey
    @AppStorage("assist.chat.minutes") private var minutes = 30
    @AppStorage("assist.chat.command") private var command = false
    @AppStorage("assist.chat.stats") private var stats = false
    @AppStorage("assist.chat.reasoning") private var reasoning = true
    @AppStorage("assist.chat.tools") private var tools = false
    @AppStorage("assist.chat.autoCopy") private var autoCopy = false
    private enum Tab: String, CaseIterable {
        case general = "General", commands = "Presets", tools = "Tools"
    }
    @State private var tab = Tab.general
    @State private var editing: ChatPreset?
    @State private var deleting: ChatPreset?
    @State private var resetting = false

    var body: some View {
        VStack(spacing: 0) {
            Picker("Chat settings", selection: $tab) {
                ForEach(Tab.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented).labelsHidden().padding(.horizontal, 20).padding(.top, 14)
            Form {
                switch tab {
                case .general: general
                case .commands: commands
                case .tools: toolSettings
                }
            }.formStyle(.grouped).id(tab)
        }
    }

    private var general: some View {
        Group {
            Section("Launch") {
                Button("Open Chat") { chat.show() }
                Toggle("Global shortcut", isOn: $enabled)
                    .onChange(of: enabled) { _, _ in AssistSession.shared.sync() }
                if enabled {
                    HStack {
                        Text("Open or hide Chat")
                        Spacer()
                        AssistRecorder(raw: key) { raw in
                            try AssistLibrary.shared.validateShortcut(raw, tool: nil, chat: true)
                            setShortcut(raw)
                        }
                        Button("Reset") { setShortcut(AssistChat.standardKey) }
                    }
                    if chat.keyFailed { Text("Shortcut unavailable. Record another combination or check Accessibility.").foregroundStyle(.orange) }
                }
            }
            Section("Conversation") {
                Picker("Start fresh after inactivity", selection: $minutes) {
                    Text("15 minutes").tag(15)
                    Text("30 minutes").tag(30)
                    Text("1 hour").tag(60)
                    Text("Never").tag(0)
                }
                Text("Checked when you reopen Chat. Only one conversation lives in memory. New Chat and quitting \(AppInfo.name) clear it.")
                    .font(.callout).foregroundStyle(.secondary)
                Picker("Send with", selection: $command) {
                    Text("Return").tag(false)
                    Text("⌘ Return").tag(true)
                }
            }
            Section("Responses") {
                Toggle("Show reasoning when available", isOn: $reasoning)
                Toggle("Auto-copy completed replies", isOn: $autoCopy)
                    .help("Skips copying if you changed the clipboard while waiting.")
                Toggle("Show tokens per second", isOn: $stats)
                Text("Rates include wait time. ≈ indicates estimated tokens when the provider omits usage.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func setShortcut(_ value: String) {
        key = value
        UserDefaults.standard.set(value, forKey: AssistChat.shortcutKey)
        AssistSession.shared.sync()
    }

    private var toolSettings: some View {
        Group {
            Section("Tool calling") {
                Toggle("Let the model use tools", isOn: $tools)
                Text("Automatic tools need a model that supports function calls. For any model, choose + → Web search to send your typed query to Exa. No search key required. Free usage limits apply.")
                    .foregroundStyle(.secondary)
                ForEach(ChatTool.allCases, id: \.self) { tool in
                    ChatToolToggle(tool: tool).disabled(!tools)
                }
            }
        }
    }

    private var commands: some View {
        Group {
            if let draft = editing {
                Section("Slash command") {
                    ChatPresetEditor(draft: draft) { editing = nil }.id(draft.id)
                }
            } else {
                Section("Prompt presets") {
                    HStack {
                        Text("Type / in Chat or assign a global shortcut to a preset.")
                            .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        Button("New preset") { editing = ChatPreset(name: "", template: "") }
                    }
                    if chat.presets.isEmpty {
                        Text("No presets yet. Create one or restore the built-in preset.").foregroundStyle(.secondary)
                    }
                    ForEach(chat.presets) { preset in
                        HStack(spacing: 12) {
                            Button { editing = preset } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text("/" + preset.name).fontWeight(.medium)
                                        Text(verbatim: preset.template).lineLimit(1).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Image(systemName: "pencil")
                                }.contentShape(Rectangle())
                            }.buttonStyle(.plain).help("Edit /\(preset.name)")
                            if let raw = preset.shortcut {
                                if chat.presetFailures.contains(preset.id) {
                                    Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
                                        .help("Shortcut unavailable. Check Accessibility or record another shortcut.")
                                }
                                Text(AssistBinding.label(raw)).foregroundStyle(.secondary)
                                if preset.sendImmediately == true {
                                    Image(systemName: "paperplane").help("Sends immediately")
                                }
                            }
                            Button(role: .destructive) { deleting = preset } label: {
                                Image(systemName: "trash")
                            }.buttonStyle(.borderless).help("Delete /\(preset.name)")
                                .accessibilityLabel("Delete /\(preset.name)")
                        }
                    }
                    Button("Reset presets…") { resetting = true }
                        .disabled(chat.presets == [.summary])
                }
                .alert("Delete /\(deleting?.name ?? "")?", isPresented: Binding(
                    get: { deleting != nil }, set: { if !$0 { deleting = nil } }
                ), presenting: deleting) { item in
                    Button("Delete", role: .destructive) { chat.presets.removeAll { $0.id == item.id } }
                    Button("Cancel", role: .cancel) {}
                }
                .alert("Reset chat presets?", isPresented: $resetting) {
                    Button("Reset presets", role: .destructive) { chat.presets = [.summary] }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("This removes all custom chat presets and restores /summarize. Assist actions are unchanged.")
                }
            }
        }
    }
}

private struct ChatPresetEditor: View {
    @ObservedObject private var chat = AssistChat.shared
    @State var draft: ChatPreset
    let close: () -> Void
    private enum Field { case name, prompt }
    @FocusState private var focus: Field?

    private var shortcutIssue: String? {
        guard let raw = draft.shortcut else { return nil }
        do { try AssistLibrary.shared.validateShortcut(raw, tool: nil, preset: draft.id) }
        catch { return error.localizedDescription }
        return nil
    }

    var body: some View {
        let issue = draft.validationError(in: chat.presets) ?? shortcutIssue
        VStack(alignment: .leading, spacing: 10) {
            Text("Command name").font(.headline)
            HStack(spacing: 5) {
                Text("/").font(.headline).foregroundStyle(.secondary)
                TextField("Command name", text: $draft.name, prompt: Text("summarize"))
                    .labelsHidden().textFieldStyle(.roundedBorder).focused($focus, equals: .name)
                    .onSubmit { focus = .prompt }
            }
            HStack {
                Text("Global shortcut")
                Spacer()
                AssistRecorder(raw: draft.shortcut) { raw in
                    try AssistLibrary.shared.validateShortcut(raw, tool: nil, preset: draft.id)
                    draft.shortcut = raw
                }
                if draft.shortcut != nil {
                    Button("Clear") { draft.shortcut = nil; draft.sendImmediately = nil }
                }
            }
            if draft.shortcut != nil {
                Toggle("Send immediately on shortcut", isOn: Binding(
                    get: { draft.sendImmediately == true }, set: { draft.sendImmediately = $0 }
                ))
                Text(draft.sendImmediately == true
                     ? "Sends the preset and its placeholders to the chat model. Custom fields and active replies wait for review."
                     : "Opens Chat with the command ready for you to edit and send.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Text("Prompt").font(.headline)
            TextEditor(text: $draft.template)
                .font(.body).scrollContentBackground(.hidden)
                .padding(6).frame(maxWidth: .infinity, minHeight: 108, idealHeight: 124, maxHeight: 180)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6)
                    .stroke(focus == .prompt ? Color.accentColor : Color.secondary.opacity(0.3)))
                .focused($focus, equals: .prompt).accessibilityLabel("Prompt")
            Text("Click a placeholder below to append it. Use {{audience}} or another custom field to ask for a value each time.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                if let issue { Text(issue).font(.callout).foregroundStyle(.secondary) }
                Spacer()
                Button("Cancel", action: close).keyboardShortcut(.cancelAction)
                Button("Save") {
                    var saved = draft
                    saved.name = draft.command
                    if let index = chat.presets.firstIndex(where: { $0.id == saved.id }) { chat.presets[index] = saved }
                    else { chat.presets.append(saved) }
                    close()
                }.keyboardShortcut("s", modifiers: .command).disabled(issue != nil)
            }
            Divider()
            ChatFieldList(text: $draft.template)
        }
        .multilineTextAlignment(.leading)
        .onAppear { focus = draft.name.isEmpty ? .name : .prompt }
    }
}

private struct ChatToolToggle: View {
    let tool: ChatTool
    @AppStorage private var enabled: Bool

    init(tool: ChatTool) {
        self.tool = tool
        _enabled = AppStorage(wrappedValue: tool.local, tool.key)
    }

    var body: some View {
        Toggle(isOn: $enabled) {
            VStack(alignment: .leading, spacing: 3) {
                Text(tool.title)
                Text(tool.detail).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

private struct ChatFieldList: View {
    @Binding var text: String
    @State private var open = true

    var body: some View {
        DisclosureGroup("Insert a placeholder", isExpanded: $open) {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(ChatField.allCases, id: \.self) { field in
                    Button {
                        if let end = text.last, !end.isWhitespace { text += " " }
                        text += field.token
                    } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(field.token).font(.system(size: 13, weight: .medium, design: .monospaced))
                                .foregroundStyle(Color.accentColor).frame(width: 110, alignment: .leading)
                            Text(field.detail).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                            Spacer()
                            Image(systemName: "plus").foregroundStyle(.secondary)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }.padding(.vertical, 6)
        }
    }
}
