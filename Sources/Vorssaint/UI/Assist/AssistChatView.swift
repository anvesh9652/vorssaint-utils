// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Anvesh

import SwiftUI

struct AssistChatView: View {
    @ObservedObject var chat: AssistChat
    @ObservedObject private var library = AssistLibrary.shared
    @AppStorage("assist.chat.command") private var command = false
    @State private var index = 0
    @State private var preset: ChatPreset?
    @State private var values: [String: String] = [:]
    @State private var dismissed = false

    private var matches: [ChatPreset] {
        dismissed ? [] : ChatPreset.matches(chat.draft, in: chat.presets)
    }

    var body: some View {
        VStack(spacing: 0) {
            composer
            Divider()
            if let preset {
                fields(preset)
            } else if !matches.isEmpty {
                suggestions
            } else if !chat.turns.isEmpty || chat.pending != nil {
                transcript
            } else { Spacer(minLength: 0) }
            if !chat.error.isEmpty {
                Text(chat.error).foregroundStyle(.orange).font(.callout).padding(10).textSelection(.enabled)
            }
            footer
        }
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 17))
        .overlay(RoundedRectangle(cornerRadius: 17).strokeBorder(Color.primary.opacity(0.13)))
        .environment(\.openURL, OpenURLAction { url in
            ["https","http"].contains(url.scheme?.lowercased() ?? "") ? .systemAction : .discarded
        })
        .onChange(of: chat.draft) { _, text in
            index = 0
            dismissed = false
            if text.first == "/" || text.contains("\n") || text.count > 70 { chat.expand() }
        }
    }

    private var composer: some View {
        HStack(spacing: 10) {
            Menu {
                Button("Browse commands") { chat.draft = "/"; dismissed = false; chat.focus = UUID() }.disabled(!chat.draft.isEmpty)
                Toggle("Web search for next send", isOn: $chat.web)
                Divider()
                Button("Insert local date and time") { insert(Date().formatted()) }
                Button("Insert clipboard text") { insert(NSPasteboard.general.string(forType: .string) ?? "") }
            } label: {
                Image(systemName: chat.web ? "globe" : "plus.circle").font(.title3)
                    .foregroundStyle(chat.web ? Color.accentColor : Color.secondary)
            }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().disabled(chat.pending != nil)
                .help("Commands, web search and inserts").accessibilityLabel("Chat tools")
            if chat.web {
                Button("Web ×") { chat.web = false }.disabled(chat.pending != nil)
                    .help("Request web search from the selected provider for this message")
            }
            ZStack(alignment: .topLeading) {
                if chat.draft.isEmpty {
                    Text(chat.turns.isEmpty ? "Ask anything, or type / for a command" : "Ask a follow-up…")
                        .foregroundStyle(.tertiary).allowsHitTesting(false).padding(.top, 2)
                }
                ChatInput(value: $chat.draft, focus: chat.focus, enabled: chat.pending == nil, handle: handle)
            }.frame(height: chat.draft.contains("\n") || chat.draft.count > 70 ? 72 : 26)
            if chat.pending != nil {
                Button { chat.stop() } label: { Image(systemName: "stop.circle.fill") }.help("Stop")
            } else {
                Button { submit() } label: { Image(systemName: "arrow.up.circle.fill") }
                    .disabled(chat.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || preset != nil)
                    .help("Send")
            }
        }.font(.system(size: 15)).buttonStyle(.plain).padding(.horizontal, 16).padding(.vertical, 14)
    }

    private var suggestions: some View {
        let list = matches
        return ScrollViewReader { reader in
            ScrollView {
                VStack(spacing: 3) {
                    ForEach(list.indices, id: \.self) { i in
                        Button { select(list[i]) } label: {
                            HStack {
                                Text("/" + list[i].name).fontWeight(.medium)
                                Text(list[i].template).foregroundStyle(.secondary).lineLimit(1)
                                Spacer()
                                if i == index { Image(systemName: "return") }
                            }.padding(9).contentShape(Rectangle())
                                .background(i == index ? Color.accentColor.opacity(0.15) : .clear, in: RoundedRectangle(cornerRadius: 8))
                        }.buttonStyle(.plain).id(i)
                    }
                }.padding(9)
            }.onChange(of: index) { _, i in reader.scrollTo(i) }
        }
    }

    private func fields(_ item: ChatPreset) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text("/" + item.name).font(.headline)
                Text(item.template).foregroundStyle(.secondary)
                ForEach(item.fields(), id: \.self) { key in
                    TextField(key, text: Binding(get: { values[key] ?? "" }, set: { values[key] = $0 }))
                        .textFieldStyle(.roundedBorder)
                }
                HStack {
                    Button("Cancel") { preset = nil; chat.focus = UUID() }
                    Button("Insert prompt") { apply(item) }.keyboardShortcut(.defaultAction)
                }
            }.padding(16)
        }
    }

    private var transcript: some View {
        ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
                    ForEach(chat.turns) { turn in ChatReply(turn: turn) }
                    if let turn = chat.pending { ChatReply(turn: turn, streaming: true) }
                    Color.clear.frame(height: 1).id("end")
                }.padding(.horizontal, 18).padding(.top, 14)
            }
            .onAppear { scroll.scrollTo("end", anchor: .bottom) }
            .onChange(of: chat.pending?.output.answer.count) { _, _ in scroll.scrollTo("end", anchor: .bottom) }
        }
    }

    private var footer: some View {
        HStack(spacing: 12) {
            AssistModelPicker(selection: chat.model ?? library.config.defaultModel, inherits: false) { ref in
                chat.model = ref
                chat.error = ""
                chat.focus = UUID()
            }.disabled(chat.pending != nil).frame(minWidth: 120)
                .help("Changing models sends this conversation to the selected provider on your next message.")
            Spacer(minLength: 0)
            ViewThatFits {
                Text(command ? "⌘↩ Send    ↩ New line" : "↩ Send    ⇧↩ New line").fixedSize()
                EmptyView()
            }
            Button { preset = nil; chat.reset() } label: { Label("New", systemImage: "square.and.pencil") }
                .keyboardShortcut("n").help("New Chat (⌘N)")
            Button {
                chat.hide()
                chat.settings = true
                SettingsRouter.shared.page = .assist
                appDelegate()?.openSettingsWindow()
            } label: { Image(systemName: "gearshape") }.help("Chat settings")
            Button { chat.hide() } label: { Image(systemName: "xmark") }.help("Close (Esc)")
        }.buttonStyle(.plain).font(.caption).foregroundStyle(.secondary)
            .padding(.horizontal, 16).padding(.vertical, 10).background(Color.primary.opacity(0.035))
            .clipShape(RoundedRectangle(cornerRadius: 15))
    }

    private func insert(_ text: String) {
        chat.draft += text
        chat.focus = UUID()
    }

    private func select(_ item: ChatPreset) {
        values = [:]
        if item.fields().isEmpty { apply(item); return }
        values["date"] = Date().formatted(date: .abbreviated, time: .omitted)
        values["time"] = Date().formatted(date: .omitted, time: .shortened)
        preset = item
    }

    private func apply(_ item: ChatPreset) {
        chat.draft = item.expand(values)
        preset = nil
        chat.focus = UUID()
    }

    private func submit() {
        let list = matches
        if list.indices.contains(index) { select(list[index]) }
        else if preset == nil { chat.send() }
    }

    private func handle(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags
        let key = event.keyCode
        if key == 53 {
            if preset != nil { preset = nil }
            else if !matches.isEmpty { dismissed = true }
            else { chat.hide() }
            return true
        }
        if !matches.isEmpty && preset == nil {
            if key == 125 || key == 126 || (flags.contains(.control) && (key == 35 || key == 45)) {
                let count = matches.count
                index = (index + (key == 126 || key == 35 ? -1 : 1) + count) % count
                return true
            }
        }
        guard key == 36 || key == 76 else { return false }
        if !matches.isEmpty || ChatPolicy.sends(command: flags.contains(.command), shift: flags.contains(.shift),
                                                 commandRequired: command) {
            submit()
            return true
        }
        return false
    }
}

private struct ChatInput: NSViewRepresentable {
    @Binding var value: String
    let focus: UUID
    let enabled: Bool
    let handle: (NSEvent) -> Bool

    final class Editor: NSTextView {
        var handle: ((NSEvent) -> Bool)?
        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            if event.modifierFlags.contains(.command), event.keyCode == 36 || event.keyCode == 76,
               !hasMarkedText(), handle?(event) == true { return true }
            return super.performKeyEquivalent(with: event)
        }

        override func keyDown(with event: NSEvent) {
            if !hasMarkedText(), handle?(event) == true { return }
            if !hasMarkedText(), event.keyCode == 36 || event.keyCode == 76 { insertNewline(nil); return }
            super.keyDown(with: event)
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var owner: ChatInput
        var focused: UUID?
        init(_ owner: ChatInput) { self.owner = owner }
        func textDidChange(_ notification: Notification) {
            if let view = notification.object as? Editor { owner.value = view.string }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        let view = Editor(frame: .zero)
        view.delegate = context.coordinator
        view.isRichText = false
        view.drawsBackground = false
        view.font = .systemFont(ofSize: 15)
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.textContainerInset = NSSize(width: 0, height: 2)
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = true
        view.autoresizingMask = [.width]
        view.isVerticallyResizable = true
        view.setAccessibilityLabel("Chat message")
        scroll.documentView = view
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? Editor else { return }
        context.coordinator.owner = self
        view.handle = handle
        view.isEditable = enabled
        if view.string != value && !view.hasMarkedText() { view.string = value }
        if context.coordinator.focused != focus && enabled {
            context.coordinator.focused = focus
            DispatchQueue.main.async { [weak view] in
                guard let view else { return }
                view.window?.makeFirstResponder(view)
                view.setSelectedRange(NSRange(location: view.string.utf16.count, length: 0))
            }
        }
    }
}
