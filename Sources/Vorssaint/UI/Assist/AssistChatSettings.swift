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
                Toggle("Show tokens per second", isOn: $stats)
                Text("Rates include wait time. ≈ indicates estimated tokens when the provider omits usage.")
                    .font(.caption).foregroundStyle(.secondary)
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
