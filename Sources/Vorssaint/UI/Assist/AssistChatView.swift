// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Anvesh

import SwiftUI

private struct ChatHeight: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value += nextValue() }
}

private struct TranscriptPosition: PreferenceKey {
    static let defaultValue: ChatScrollPosition? = nil
    static func reduce(value: inout ChatScrollPosition?, nextValue: () -> ChatScrollPosition?) {
        if let next = nextValue() { value = next }
    }
}

private extension View {
    func measureChatHeight() -> some View {
        background(GeometryReader { geometry in
            Color.clear.preference(key: ChatHeight.self, value: geometry.size.height)
        })
    }
}

struct AssistChatView: View {
    @ObservedObject var chat: AssistChat
    @ObservedObject private var library = AssistLibrary.shared
    @AppStorage("assist.chat.command") private var command = false
    @State private var index = 0
    private var customFields: [String] {
        ChatPreset.invocation(chat.draft, in: chat.presets)?.customFields ?? []
    }
    @State private var values: [String: String] = [:]
    @State private var dismissed = false
    @State private var following = true
    @State private var position: ChatScrollPosition?

    private var matches: [ChatPreset] {
        dismissed ? [] : ChatPreset.matches(chat.draft, in: chat.presets)
    }

    var body: some View {
        ScrollViewReader { scroll in
            content(scroll).onPreferenceChange(ChatHeight.self) { height in
                DispatchQueue.main.async {
                    if chat.fitContent(height), following {
                        scroll.scrollTo("end", anchor: .bottom)
                    }
                }
            }
        }
    }

    private func content(_ scroll: ScrollViewProxy) -> some View {
        VStack(spacing: 0) {
            composer.fixedSize(horizontal: false, vertical: true).measureChatHeight()
            Divider()
            if !customFields.isEmpty {
                fields
            } else if !matches.isEmpty {
                suggestions
            } else if !chat.turns.isEmpty || chat.pending != nil {
                transcript(scroll)
            } else { Spacer(minLength: 0) }
            if !chat.error.isEmpty {
                Text(chat.error).foregroundStyle(.orange).font(.system(size: 14)).padding(10).textSelection(.enabled).fixedSize(horizontal: false, vertical: true).measureChatHeight()
            }
            footer.fixedSize(horizontal: false, vertical: true).measureChatHeight()
        }
        .font(.system(size: 15))
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 17))
        .overlay(RoundedRectangle(cornerRadius: 17).strokeBorder(Color.primary.opacity(0.13)))
        .assistWindowHandles()
        .environment(\.openURL, OpenURLAction { url in
            ["https","http"].contains(url.scheme?.lowercased() ?? "") ? .systemAction : .discarded
        })
        .onChange(of: chat.pending?.id) { _, id in
            if id != nil || chat.turns.isEmpty {
                position = nil
                following = true
            }
        }
        .onChange(of: chat.draft) { _, _ in
            index = 0
            dismissed = false
            if customFields.isEmpty { values = [:] }
        }
    }

    private var composer: some View {
        HStack(spacing: 10) {
            Menu {
                Button("Fit height to conversation") { chat.resumeFitting() }
                Button("Browse commands") { chat.draft = "/"; dismissed = false; chat.focus = UUID() }.disabled(!chat.draft.isEmpty)
                Toggle("Web search for next send", isOn: $chat.web)
                Divider()
                Button("Insert local date and time") { chat.insert(.datetime) }
                Button("Insert clipboard text") { chat.insert(.clipboard) }
                Button("Insert selected text") { chat.insert(.selection) }
                Menu("Insert placeholder value") {
                    ForEach(ChatField.allCases, id: \.self) { field in
                        Button(field.token + "   " + field.detail) { chat.insert(field) }
                    }
                }
            } label: {
                Image(systemName: chat.web ? "globe" : "plus.circle").font(.system(size: 19))
                    .foregroundStyle(chat.web ? Color.accentColor : Color.secondary)
            }.menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .disabled(chat.pending != nil)
                .help("Commands, web search and inserts").accessibilityLabel("Chat tools")
            if chat.web {
                Button("Web ×") { chat.web = false }.disabled(chat.pending != nil)
                    .help("Request web search from the selected provider for this message")
            }
            ZStack(alignment: .topLeading) {
                if chat.draft.isEmpty {
                    Text(chat.turns.isEmpty ? "Ask anything, or type / for a command" : "Ask a follow-up…")
                        .foregroundStyle(.secondary).allowsHitTesting(false).padding(.top, 2)
                }
                ChatInput(value: $chat.draft, focus: chat.focus, enabled: chat.pending == nil, handle: handle)
            }.frame(height: chat.draft.contains("\n") || chat.draft.count > 70 ? 72 : 26)
            if chat.pending != nil {
                Button { chat.stop() } label: { Image(systemName: "stop.circle.fill").font(.system(size: 23)) }.help("Stop")
            } else {
                Button { submit() } label: { Image(systemName: "arrow.up.circle.fill").font(.system(size: 23)) }
                    .disabled(chat.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || missingValue)
                    .help("Send")
            }
        }.font(.system(size: 15)).buttonStyle(.plain).padding(.horizontal, 18).padding(.top, 13).padding(.bottom, 7)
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
                }.padding(9).measureChatHeight()
            }.onChange(of: index) { _, i in reader.scrollTo(i) }
        }
    }

    private var missingValue: Bool {
        customFields.contains { (values[$0] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    private var fields: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(customFields, id: \.self) { key in
                    TextField(key, text: Binding(get: { values[key] ?? "" }, set: { values[key] = $0 }), axis: .vertical)
                        .lineLimit(1...5).textFieldStyle(.roundedBorder)
                }
            }.padding(16).measureChatHeight()
        }
    }

    private func transcript(_ scroll: ScrollViewProxy) -> some View {
        let pending = chat.pending
        let turns = chat.turns + (pending.map { [$0] } ?? [])
        return GeometryReader { viewport in
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    ForEach(turns) { turn in
                        ChatReply(turn: turn, streaming: turn.id == pending?.id)
                    }
                }
                .padding(.horizontal, 20).padding(.vertical, 16).measureChatHeight()
                .background(GeometryReader { content in
                    let frame = content.frame(in: .named("chatTranscript"))
                    Color.clear.preference(key: TranscriptPosition.self, value: ChatScrollPosition(
                        offset: max(0, -frame.minY), remaining: frame.maxY - viewport.size.height))
                })
                .id("end")
            }
            .coordinateSpace(name: "chatTranscript")
            .onPreferenceChange(TranscriptPosition.self) { next in
                guard let next else { return }
                following = next.followsLatest(after: position, following: following)
                position = next
            }
            .overlay(alignment: .bottom) {
                if !following {
                    Button {
                        following = true
                        scroll.scrollTo("end", anchor: .bottom)
                    } label: {
                        Image(systemName: "arrow.down")
                            .font(.system(size: 15, weight: .semibold))
                            .frame(width: 32, height: 32)
                            .background(.regularMaterial, in: Circle())
                            .overlay(Circle().strokeBorder(.primary.opacity(0.15)))
                            .shadow(color: .black.opacity(0.16), radius: 4, y: 2)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Jump to latest reply")
                    .help("Jump to latest reply")
                    .padding(.bottom, 10)
                }
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 12) {
            AssistModelPicker(selection: library.config.chatModel(preferred: chat.model), inherits: false, compact: true) { ref in
                chat.model = ref
                chat.error = ""
                chat.focus = UUID()
            }.disabled(chat.pending != nil).frame(minWidth: 120).layoutPriority(1)
                .help("Changing models sends this conversation to the selected provider on your next message.")
            Spacer(minLength: 0)
            ViewThatFits(in: .horizontal) {
                Text(command ? "⌘↩ Send    ↩ New line" : "↩ Send    ⇧↩ New line").fixedSize()
                Color.clear.frame(width: 0, height: 0)
            }
            Button { values = [:]; chat.reset() } label: { Label("New", systemImage: "square.and.pencil") }
                .fixedSize().keyboardShortcut("n").help("New Chat (⌘N)")
            Button {
                chat.hide()
                chat.settings = true
                SettingsRouter.shared.page = .assist
                appDelegate()?.openSettingsWindow()
            } label: { Image(systemName: "gearshape").frame(width: 24, height: 26) }.help("Chat settings")
            Button { chat.hide() } label: { Image(systemName: "xmark").frame(width: 24, height: 26) }.help("Close (Esc)")
        }.buttonStyle(.plain).font(.system(size: 13, weight: .medium)).foregroundStyle(.secondary)
            .padding(.horizontal, 18).frame(minHeight: 32)
            .overlay(alignment: .top) { Divider() }
    }

    private func select(_ item: ChatPreset) {
        values = [:]
        chat.error = ""
        chat.draft = "/" + item.name + " "
        chat.focus = UUID()
    }

    private func submit() {
        let list = matches
        if list.indices.contains(index) { select(list[index]) }
        else if !missingValue { chat.send(custom: values) }
    }

    private func handle(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags
        let key = event.keyCode
        if key == 53 {
            if !matches.isEmpty { dismissed = true }
            else { chat.hide() }
            return true
        }
        if !matches.isEmpty {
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
        view.isAutomaticSpellingCorrectionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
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
