// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Anvesh

import SwiftUI

private final class ChatWindow: AssistFloatingPanel {
    // Keep a transcript highlight across the click back into the editor.
    // Never copy the editor's own draft or touch the general pasteboard.
    var highlight: String?

    override func sendEvent(_ event: NSEvent) {
        super.sendEvent(event)
        guard event.type == .leftMouseUp || event.type == .leftMouseDown || event.type == .keyUp,
              let text = firstResponder as? NSTextView, !text.isEditable else { return }
        let range = text.selectedRange()
        highlight = range.length > 0 ? AssistSelectionRules.substring(text.string, range: range) : nil
    }

    override func cancelOperation(_ sender: Any?) { AssistChat.shared.hide() }
    override func performClose(_ sender: Any?) { AssistChat.shared.hide() }
}

@MainActor
final class AssistChat: ObservableObject {
    static let shared = AssistChat()
    static let standardKey = "control+option+command:16"
    static let shortcutKey = "assist.chat.shortcut"
    static var shortcut: String { UserDefaults.standard.string(forKey: shortcutKey) ?? standardKey }
    static var keyEnabled: Bool { UserDefaults.standard.object(forKey: "assist.chat.enabled") as? Bool ?? true }

    typealias Exchange = ChatExchange

    @Published var settings = false
    @Published var keyFailed = false
    @Published var draft = ""
    @Published var error = ""
    @Published var turns: [Exchange] = []
    @Published var pending: Exchange?
    @Published var web = false
    @Published var focus = UUID()
    @Published var model: AssistModelRef? {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(model), forKey: "assist.chat.model") }
    }
    @Published var presetFailures = Set<UUID>()
    @Published var presets: [ChatPreset] {
        didSet {
            UserDefaults.standard.set(try? JSONEncoder().encode(presets), forKey: "assist.chat.presets")
            AssistLibrary.shared.sync()
        }
    }
    private var task: Task<Void, Never>?
    private var last: Date?
    private var panel: ChatWindow?
    var isKey: Bool { panel?.isKeyWindow == true }
    private var insertion: Task<Void, Never>?

    private func values(for template: ChatPreset, model: String?,
                        onRestore: AssistSelectionService.RestoreHandler? = nil) async throws -> [String: String] {
        let now = Date()
        let origin = NSWorkspace.shared.frontmostApplication
        var values = [String: String]()
        for name in template.fields() {
            guard let field = ChatField(rawValue: name) else { continue }
            switch field {
            case .app: values[name] = origin?.localizedName ?? "Unknown app"
            case .model:
                guard let model else { throw AssistFailure("Choose a model first.") }
                values[name] = model
            case .clipboard:
                values[name] = String((NSPasteboard.general.string(forType: .string) ?? "").prefix(4000))
            case .selection:
                if let highlight = panel?.highlight {
                    values[name] = highlight
                    panel?.highlight = nil
                    continue
                }
                guard let origin, origin.processIdentifier != ProcessInfo.processInfo.processIdentifier else {
                    throw AssistFailure("Highlight text in another app and open Chat with its shortcut.")
                }
                guard await Permissions.shared.verifyAccessibility() else { throw AssistSelectionError.permission }
                let capture = try await AssistSelectionService().capture(app: origin, selectionOnly: true, onRestore: onRestore)
                guard let capture, !capture.wholeField else { throw AssistFailure("Highlight text first. No selection was found.") }
                values[name] = capture.text
            default: values[name] = field.value(at: now)
            }
        }
        return values
    }

    func insert(_ field: ChatField, apply: ((String) -> Void)? = nil) {
        insertion?.cancel()
        error = ""
        insertion = Task {
            do {
                let preset = ChatPreset(name: "", template: field.token)
                let selected = AssistLibrary.shared.config.chatModel(preferred: model)
                let fields = try await values(for: preset, model: selected?.model)
                try Task.checkCancellation()
                guard let value = fields[field.rawValue], !value.isEmpty else {
                    throw AssistFailure("No text available for " + field.token + ".")
                }
                if let apply { apply(value) }
                else { draft += value; focus = UUID() }
            } catch let failure {
                if !Task.isCancelled { error = failure.localizedDescription }
            }
        }
    }

    private init() {
        let defaults = UserDefaults.standard
        model = defaults.data(forKey: "assist.chat.model").flatMap { try? JSONDecoder().decode(AssistModelRef.self, from: $0) }
        presets = ChatPreset.load(defaults.data(forKey: "assist.chat.presets"))
    }

    func toggle() {
        if panel?.isKeyWindow == true { hide() } else { show() }
    }

    func trigger(_ preset: ChatPreset) {
        guard AppFeature.assist.isAvailable, presets.contains(preset) else { return }
        if !isKey { show() }
        guard panel?.isVisible == true else { return }
        insertion?.cancel()
        error = ""
        let hasDraft = !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if !hasDraft { draft = preset.shortcutDraft }
        else if !draft.hasPrefix("/") { draft = preset.shortcutDraft + draft }
        else if ChatPreset.invocation(draft, in: presets)?.preset.id != preset.id {
            error = "Finish or clear the current command before starting another preset."
        }
        focus = UUID()
        if !hasDraft && preset.canSendOnShortcut(streaming: pending != nil) { send() }
    }

    func show() {
        guard AppFeature.assist.isAvailable, let screen = NSScreen.withMouse ?? NSScreen.main else { return }
        let minutes = UserDefaults.standard.object(forKey: "assist.chat.minutes") as? Int ?? 30
        if ChatPolicy.expired(last: last, now: Date(), minutes: minutes) { reset() }
        AssistLibrary.shared.discover()
        let window = ChatWindow(contentRect: .zero, styleMask: [.nonactivatingPanel, .borderless, .resizable],
                                backing: .buffered, defer: false)
        window.title = "Assist Chat"
        window.isReleasedWhenClosed = false
        window.isMovableByWindowBackground = true
        window.backgroundColor = .clear
        window.isOpaque = false
        window.hasShadow = true
        window.level = .floating
        window.hidesOnDeactivate = false
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        let host = NSHostingView(rootView: AssistChatView(chat: self))
        host.sizingOptions = []
        window.contentView = host
        panel?.orderOut(nil)
        panel = window
        window.restore("assist.chat", on: screen, size: CGSize(width: 680, height: 80),
                       minimum: CGSize(width: 490, height: 80), automatic: true)
        window.makeKeyAndOrderFront(nil)
        focus = UUID()
    }

    func fitContent(_ height: CGFloat) -> Bool {
        guard let panel, !panel.inLiveResize else { return false }
        panel.fitContent(height)
        return height + 2 > panel.frame.height
    }
    func resumeFitting() { panel?.resumeFitting() }

    func hide() {
        insertion?.cancel()
        panel?.orderOut(nil)
        panel = nil
    }

    func reset() {
        insertion?.cancel()
        task?.cancel()
        task = nil
        panel?.highlight = nil
        turns = []
        pending = nil
        draft = ""
        last = nil
        web = false
        error = ""
        focus = UUID()
    }

    func stop() {
        task?.cancel()
        task = nil
        if draft.isEmpty, let pending { draft = pending.prompt }
        pending = nil
        if draft.isEmpty { focus = UUID() }
    }

    func send(custom: [String: String] = [:]) {
        let prompt = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty, pending == nil else { return }
        let library = AssistLibrary.shared
        guard let ref = library.config.chatModel(preferred: model) else { error = "Choose a Chat model below."; return }
        insertion?.cancel()
        let command = ChatPreset.invocation(prompt, in: presets)
        if command?.preset.fields().contains("selection") != true { panel?.highlight = nil }
        let search = web ? (command?.extra ?? prompt) : nil
        let originalClipboard = NSPasteboard.general.changeCount
        let stats = UserDefaults.standard.bool(forKey: "assist.chat.stats")
        let exchange = Exchange(prompt: prompt, model: library.config.label(ref), command: command)
        pending = exchange
        last = Date()
        draft = ""
        focus = UUID()
        error = ""
        task = Task {
            do {
                try Task.checkCancellation()
                var clipboard = originalClipboard
                var completed = exchange
                if let command {
                    let automatic = try await values(for: command.preset, model: ref.model) { restoration in
                        clipboard = restoration.advancing(clipboard)
                    }
                    try Task.checkCancellation()
                    let resolved = command.preset.expand(automatic.merging(custom) { original, _ in original })
                    completed.presetText = resolved
                    pending?.presetText = resolved
                }
                let messages = completed.requestMessages(after: turns)
                let results = turns.last { !$0.output.searchLinks.isEmpty }?.output.searchLinks ?? []
                let result = try await library.chat(messages, using: ref, webQuery: search, stats: stats,
                                                    previousResults: results) { output in
                    guard !Task.isCancelled, self.pending?.id == exchange.id, self.pending?.output != output else { return }
                    self.pending?.output = output
                }
                try Task.checkCancellation()
                completed.output = result
                turns.append(completed)
                if UserDefaults.standard.bool(forKey: "assist.chat.autoCopy"), clipboard == NSPasteboard.general.changeCount {
                    ChatCopy.copy(result.answer)
                }
                last = Date()
                web = false
            } catch let failure {
                guard !Task.isCancelled else { return }
                if draft.isEmpty { draft = prompt }
                error = failure.localizedDescription
            }
            pending = nil
            task = nil
        }
    }
}
