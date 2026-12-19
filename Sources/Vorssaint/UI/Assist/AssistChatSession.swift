// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Anvesh

import SwiftUI

private final class ChatWindow: AssistFloatingPanel {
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

    struct Exchange: Identifiable {
        let id = UUID()
        let prompt: String
        let model: String
        let commandLabel: String?
        var expanded: String?
        var output = ChatOutput()
        var messages: [AssistMessage] {
            [AssistMessage(role: "user", content: expanded ?? prompt), AssistMessage(role: "assistant", content: output.answer)]
        }
    }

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
    @Published var presets: [ChatPreset] {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(presets), forKey: "assist.chat.presets") }
    }
    private var task: Task<Void, Never>?
    private var last: Date?
    private var panel: ChatWindow?
    private var origin: NSRunningApplication?
    private var insertion: Task<Void, Never>?

    func values(for template: ChatPreset, model: String?) async throws -> [String: String] {
        let now = Date()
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
                guard let origin, origin.processIdentifier != ProcessInfo.processInfo.processIdentifier else {
                    throw AssistFailure("Highlight text in another app and open Chat with its shortcut.")
                }
                guard await Permissions.shared.verifyAccessibility() else { throw AssistSelectionError.permission }
                let capture = try await AssistSelectionService().capture(app: origin, selectionOnly: true)
                guard let capture, !capture.wholeField else { throw AssistFailure("Highlight text first. No selection was found.") }
                values[name] = capture.text
            default: values[name] = field.value(at: now)
            }
        }
        return values
    }

    func insert(_ field: ChatField) {
        insertion?.cancel()
        error = ""
        insertion = Task {
            do {
                let preset = ChatPreset(name: "", template: field.token)
                let selected = model ?? AssistLibrary.shared.config.defaultModel
                let fields = try await values(for: preset, model: selected?.model)
                try Task.checkCancellation()
                guard pending == nil else { return }
                draft += fields[field.rawValue] ?? ""
                focus = UUID()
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

    func show() {
        guard AppFeature.assist.isAvailable, let screen = NSScreen.withMouse ?? NSScreen.main else { return }
        let minutes = UserDefaults.standard.object(forKey: "assist.chat.minutes") as? Int ?? 30
        if ChatPolicy.expired(last: last, now: Date(), minutes: minutes) { reset() }
        origin = NSWorkspace.shared.frontmostApplication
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
        if let pending { draft = pending.prompt }
        pending = nil
        focus = UUID()
    }

    func send(custom: [String: String] = [:]) {
        let prompt = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty, pending == nil else { return }
        let library = AssistLibrary.shared
        guard let ref = model ?? library.config.defaultModel else { error = "Choose a Chat model below."; return }
        insertion?.cancel()
        let command = ChatPreset.invocation(prompt, in: presets)
        let search = web
        let clipboard = NSPasteboard.general.changeCount
        let stats = UserDefaults.standard.bool(forKey: "assist.chat.stats")
        let exchange = Exchange(prompt: prompt, model: library.config.label(ref), commandLabel: command.map { "/" + $0.preset.name })
        pending = exchange
        last = Date()
        draft = ""
        error = ""
        task = Task {
            do {
                try Task.checkCancellation()
                var completed = exchange
                if let command {
                    let automatic = try await values(for: command.preset, model: ref.model)
                    try Task.checkCancellation()
                    let expanded = command.expanded(automatic.merging(custom) { original, _ in original })
                    completed.expanded = expanded
                    pending?.expanded = expanded
                }
                let messages = turns.flatMap(\.messages) + [AssistMessage(role: "user", content: completed.expanded ?? prompt)]
                let result = try await library.chat(messages, using: ref, web: search, stats: stats) { output in
                    guard !Task.isCancelled, self.pending?.id == exchange.id else { return }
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
                draft = prompt
                error = failure.localizedDescription + (search ? " Web requires a search-capable provider." : "")
            }
            pending = nil
            task = nil
            focus = UUID()
        }
    }
}
