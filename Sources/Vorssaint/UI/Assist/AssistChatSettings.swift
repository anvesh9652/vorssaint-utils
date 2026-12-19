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
    @AppStorage("assist.chat.system") private var system = ""
    @AppStorage("assist.chat.tools") private var tools = false
    @AppStorage("assist.chat.autoCopy") private var autoCopy = false
    @State private var editing: ChatPreset?

    var body: some View {
        Form {
            Section("Conversation") {
                Button("Open Chat") { chat.show() }
                Toggle("Global shortcut", isOn: $enabled)
                    .onChange(of: enabled) { _, _ in AssistSession.shared.sync() }
                if enabled {
                    HStack {
                        Text("Open or hide Chat")
                        Spacer()
                        AssistRecorder(raw: key) { raw in
                            try AssistLibrary.shared.validateShortcut(raw, tool: nil, chat: true)
                            key = raw
                            AssistSession.shared.sync()
                        }
                        Button("Reset") { key = AssistChat.standardKey; AssistSession.shared.sync() }
                    }
                    if chat.keyFailed { Text("Shortcut unavailable. Record another combination or check Accessibility.").foregroundStyle(.orange) }
                }
                Picker("Start fresh after inactivity", selection: $minutes) {
                    Text("15 minutes").tag(15)
                    Text("30 minutes").tag(30)
                    Text("1 hour").tag(60)
                    Text("Never").tag(0)
                }
                Text("Checked when you reopen Chat. Only one conversation lives in memory. New Chat and quitting Relay clear it.")
                    .font(.callout).foregroundStyle(.secondary)
                Picker("Send with", selection: $command) {
                    Text("Return").tag(false)
                    Text("⌘ Return").tag(true)
                }
                Toggle("Show reasoning when available", isOn: $reasoning)
                Toggle("Auto-copy completed replies", isOn: $autoCopy)
                    .help("Skips copying if you changed the clipboard while waiting.")
                Toggle("Show tokens per second", isOn: $stats)
                Text("Rates include wait time. ≈ indicates estimated tokens when the provider omits usage.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("System prompt") {
                TextField("Optional instructions for new chats", text: $system, axis: .vertical)
                    .lineLimit(3...10).textFieldStyle(.roundedBorder)
                Text("Resolved on the first send of a new chat. Leave blank for ordinary conversation.")
                    .foregroundStyle(.secondary)
                ChatFieldList(text: $system)
                if system.contains("{selection}") || system.contains("{clipboard}") {
                    Label("This sends private text with the conversation, including when you switch providers.",
                          systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                }
            }
            Section("Tool calling") {
                Toggle("Let the model use tools", isOn: $tools)
                Text("Requires a model that supports function calls. Web requests may incur provider charges. The + menu can still request a single web search.")
                    .foregroundStyle(.secondary)
                ForEach(ChatTool.allCases, id: \.self) { tool in
                    ChatToolToggle(tool: tool).disabled(!tools)
                }
            }
            Section("Chat commands") {
                Text("Type / in Chat to insert a prompt. Use {{topic}} for a field, {{date}} or {{time}} for local values. Review the draft before sending.")
                    .foregroundStyle(.secondary)
                ForEach(chat.presets) { preset in
                    Button { editing = preset } label: {
                        HStack {
                            Text("/" + preset.name).fontWeight(.medium)
                            Text(preset.template).lineLimit(1).foregroundStyle(.secondary)
                            Spacer()
                            Image(systemName: "pencil")
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
                if let draft = editing {
                    ChatPresetEditor(draft: draft) { editing = nil }.id(draft.id)
                } else {
                    Button("Add command") { editing = ChatPreset(name: "", template: "") }
                }
            }
        }.formStyle(.grouped)
    }
}

private struct ChatPresetEditor: View {
    @ObservedObject private var chat = AssistChat.shared
    @State var draft: ChatPreset
    let close: () -> Void

    var body: some View {
        let name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let duplicate = chat.presets.contains { $0.id != draft.id && $0.name.caseInsensitiveCompare(name) == .orderedSame }
        VStack(alignment: .leading) {
            TextField("Command name without /", text: $draft.name)
            TextField("Prompt with optional {{fields}}", text: $draft.template, axis: .vertical).lineLimit(3...10)
            ChatFieldList(text: $draft.template)
            if duplicate { Text("Choose a unique name.").foregroundStyle(.orange) }
            HStack {
                if chat.presets.contains(where: { $0.id == draft.id }) {
                    Button("Delete", role: .destructive) { chat.presets.removeAll { $0.id == draft.id }; close() }
                }
                Spacer()
                Button("Cancel", action: close)
                Button("Save") {
                    draft.name = name
                    if let index = chat.presets.firstIndex(where: { $0.id == draft.id }) { chat.presets[index] = draft }
                    else { chat.presets.append(draft) }
                    close()
                }.disabled(duplicate || !name.contains(where: { $0.isLetter || $0.isNumber }) || name.contains("/")
                           || draft.template.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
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
    @State private var open = false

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
