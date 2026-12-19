// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import SwiftUI
import ApplicationServices
import Combine

/// Only the shortcut reads another app. Manual cleanup remains available without a grant.
@MainActor
final class AssistSession: ObservableObject {
    static let shared = AssistSession()
    private let key = QuickToolHotkey(id: 87)
    private let service = AssistSelectionService()
    private var accessObserver: AnyCancellable?
    @Published private(set) var lastFailure = ""
    private var task: Task<Void, Never>?
    private var expiry: Task<Void, Never>?
    private var panel: AssistReviewPanel?
    private let activity = AssistActivity()
    private var capture: AssistCapture?
    @Published private(set) var action: AssistAction?
    @Published private(set) var unavailable = false
    @Published private(set) var busy = false
    @Published private(set) var message = ""
    @Published private(set) var result = ""
    @Published private(set) var wholeField = false
    @Published private(set) var source = ""
    @Published private(set) var appName = ""
    @Published private(set) var needsAccess = false

    var readOnly: Bool { capture != nil && capture?.canPaste != true }

    var canReplace: Bool {
        capture?.canPaste == true && source != result && !result.isEmpty && !busy
    }

    private init() {
        key.onPress = { [weak self] in self?.invoke() }
        accessObserver = Permissions.shared.$accessibility.dropFirst().removeDuplicates().sink { [weak self] granted in
            guard let self else { return }
            if !granted {
                AssistKeyboard.shared.cancel()
                if self.busy || self.capture != nil { self.close() }
            }
            DispatchQueue.main.async { self.sync() }
        }
    }

    func physicalUnavailable(_ value: Bool) { unavailable = value }

    func sync() {
        let enabled = AppFeature.assist.isAvailable && UserDefaults.standard.bool(forKey: DefaultsKey.assistShortcutEnabled)
        let carbon = AssistBinding(raw: AssistLibrary.shared.mainShortcut) == nil
        unavailable = !key.sync(enabled: enabled && carbon && !ShortcutCapture.isCapturing, shortcut: GlobalShortcutRole.assist.savedShortcut,
                                storageKey: DefaultsKey.assistShortcut)
        AssistLibrary.shared.sync()
        if !enabled { close() }
        if !AppFeature.assist.isAvailable {
            AssistGuide.shared.dismiss()
            AssistChat.shared.hide()
            AssistChat.shared.reset()
        }
    }

    func suspend() {
        key.unregister()
        AssistLibrary.shared.suspend()
        close()
        AssistGuide.shared.dismiss()
    }

    func invoke(_ direct: AssistAction? = nil) {
        guard AppFeature.assist.isAvailable, !ShortcutCapture.isCapturing, !busy else { return }
        if panel != nil { close(); if direct == nil { return } }
        guard let app = NSWorkspace.shared.frontmostApplication else { return }
        appName = app.localizedName ?? ""
        lastFailure = ""
        let silent = direct?.replacesSilently == true
        busy = true
        if silent { activity.start() } else { present(waiting: true) }
        task = Task {
            do {
                guard await Permissions.shared.verifyAccessibility() else { throw AssistSelectionError.permission }
                try Task.checkCancellation()
                guard let value = try await service.capture(app: app) else { throw AssistSelectionError.empty }
                try Task.checkCancellation()
                capture = value
                wholeField = value.wholeField
                source = value.text
                busy = false
                if !silent { panel?.makeKey() }
                if let direct { run(direct, justCaptured: true) }
            } catch {
                guard !Task.isCancelled else { return }
                needsAccess = (error as? AssistSelectionError) == .permission
                fail(error.localizedDescription, silent: silent)
            }
        }
    }

    private func fail(_ reason: String, silent: Bool) {
        if silent {
            lastFailure = reason
            close()
            activity.finish("Couldn’t replace · Check Assist", failed: true)
            return
        }
        busy = false
        message = reason
        if panel == nil { present() } else { panel?.makeKey() }
    }

    func run(_ tool: AssistAction) { run(tool, justCaptured: false) }

    private func run(_ tool: AssistAction, justCaptured: Bool) {
        guard !busy, capture != nil, AppFeature.assist.isAvailable else { return }
        let silent = tool.replacesSilently
        if silent { hidePanel(); if !justCaptured { activity.start() } }
        message = ""
        result = ""
        action = tool
        if tool.selectionOnly && wholeField {
            fail("This tool requires selected text. Highlight a passage and try again.", silent: silent)
            return
        }
        if silent && capture?.canPaste != true {
            fail(AssistSelectionError.cannotPaste.localizedDescription, silent: true)
            return
        }
        busy = true
        task = Task {
            do {
                guard !AssistAccessGate.shared.blocked, AXIsProcessTrusted() else { throw AssistSelectionError.permission }
                if !justCaptured {
                    guard await Permissions.shared.verifyAccessibility() else { throw AssistSelectionError.permission }
                }
                try Task.checkCancellation()
                let output = try await AssistLibrary.shared.run(tool, input: source,
                    keepIndentation: UserDefaults.standard.bool(forKey: DefaultsKey.assistKeepIndentation)) { value in
                        if !silent && !Task.isCancelled { self.result = value }
                    }
                try Task.checkCancellation()
                guard !AssistAccessGate.shared.blocked, AXIsProcessTrusted() else { throw AssistSelectionError.permission }
                result = output
                busy = false
                if output.isEmpty { fail("This tool produced no text.", silent: silent); return }
                if tool.mode == .copy { copy(); return }
                if readOnly {
                    if tool.mode != .preview { message = "Read-only source. Copy the result instead." }
                    return
                }
                if tool.mode == .insertBelow { replace(below: true); return }
                if output == source {
                    if silent { close(); activity.finish("No changes needed") } else { message = "No changes needed." }
                    return
                }
                if silent { replace() }
            } catch {
                guard !Task.isCancelled else { return }
                result = ""
                fail(error.localizedDescription, silent: silent)
            }
        }
    }

    private func present(waiting: Bool = false) {
        let view = NSHostingView(rootView: AssistReview(session: self))
        view.sizingOptions = []
        let window = AssistReviewPanel(contentRect: .zero, styleMask: [.nonactivatingPanel, .titled, .fullSizeContentView, .resizable],
                                       backing: .buffered, defer: false)
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.level = .floating
        window.hidesOnDeactivate = false
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        window.contentView = view
        guard let screen = NSScreen.withMouse ?? NSScreen.main else { close(); return }
        let rect = screen.visibleFrame
        window.restoreSize(within: rect.size)
        window.setFrameTopLeftPoint(NSPoint(x: rect.midX - window.frame.width / 2,
                                             y: rect.midY + window.frame.height / 2))
        panel = window
        window.orderFrontRegardless()
        // Keep the original app's selection intact until capture finishes.
        if !waiting { window.makeKey() }
        setConversationActive(false)
    }

    func setConversationActive(_ active: Bool) {
        expiry?.cancel()
        guard !active else { return }
        expiry = Task {
            try? await Task.sleep(for: .seconds(90))
            if !Task.isCancelled && !busy { close() }
        }
    }

    var canInsert: Bool { capture?.canPaste == true && !busy && !result.isEmpty }

    func replace(below: Bool = false) {
        guard AppFeature.assist.isAvailable, let capture, (below ? canInsert : canReplace) else { return }
        let output = below ? AssistAction.inserting(result, below: source) : result
        panel?.orderOut(nil)
        busy = true
        task = Task {
            do {
                guard await Permissions.shared.verifyAccessibility() else { throw AssistSelectionError.permission }
                try Task.checkCancellation()
                try await service.paste(output, into: capture)
                guard !Task.isCancelled else { return }
                let immediate = action?.replacesSilently == true
                close()
                if immediate { activity.finish("Replaced") }
            } catch {
                guard !Task.isCancelled else { return }
                self.capture = nil
                hidePanel()
                fail(error.localizedDescription, silent: action?.replacesSilently == true)
            }
        }
    }

    func copy() {
        guard !busy, !result.isEmpty else { return }
        let text = result
        busy = true
        let currentPanel = panel
        GeneralPasteboardAccess.shared.async({
            NSPasteboard.general.clearContents()
            return NSPasteboard.general.setString(text, forType: .string)
        }, then: { success in
            guard self.panel === currentPanel else { return }
            if success { self.close() }
            else {
                self.busy = false
                self.message = AssistStrings(L10n.shared.language).failed
            }
        })
    }

    private func hidePanel() {
        expiry?.cancel()
        panel?.rememberSize()
        panel?.orderOut(nil)
        panel?.contentView = nil
        panel = nil
    }

    func close() {
        activity.dismiss()
        task?.cancel()
        hidePanel()
        capture = nil
        action = nil
        busy = false
        needsAccess = false
        wholeField = false
        source = ""
        result = ""
        message = ""
    }
}

private final class AssistReviewPanel: NSPanel {
    private let sizeKey = "assist.reviewSize"
    private var lastSize = CGSize.zero

    func restoreSize(within screen: CGSize) {
        let stored = UserDefaults.standard.string(forKey: sizeKey).map(NSSizeFromString) ?? .zero
        lastSize = AssistPanelSize.restored(stored, within: screen)
        contentMinSize = CGSize(width: min(screen.width, AssistPanelSize.minimum.width),
                                height: min(screen.height, AssistPanelSize.minimum.height))
        setContentSize(lastSize)
        NotificationCenter.default.addObserver(self, selector: #selector(rememberSize),
                                               name: NSWindow.didEndLiveResizeNotification, object: self)
    }

    @objc func rememberSize() {
        guard let size = contentView?.bounds.size, size != lastSize, size.width > 0, size.height > 0 else { return }
        UserDefaults.standard.set(NSStringFromSize(size), forKey: sizeKey)
        lastSize = size
    }

    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { AssistSession.shared.close() }
}

private struct AssistReview: View {
    @ObservedObject var session: AssistSession
    @ObservedObject private var library = AssistLibrary.shared
    @State private var command = AssistCommand()
    @AppStorage("assist.showDiff") private var diff = false
    @ObservedObject private var l10n = L10n.shared

    @State private var original = false
    @State private var asking = false

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack(spacing: 9) {
                Image(systemName: AppFeature.assist.symbolName).foregroundStyle(Color.accentColor)
                Text("Assist").font(.headline)
                if !session.appName.isEmpty {
                    Text("·").foregroundStyle(.tertiary)
                    Text(session.appName).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Button("Chat") { session.close(); AssistChat.shared.show() }.disabled(session.busy)
                Button(asking ? "Edit" : "Ask") { asking.toggle() }.disabled(session.busy)
                Button { settings() } label: { Image(systemName: "gearshape") }
                    .buttonStyle(.plain).foregroundStyle(.secondary).help(l10n.s.menuSettings)
                Button { session.close() } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).foregroundStyle(.secondary).keyboardShortcut(.cancelAction)
                    .help(session.busy ? "Stop" : l10n.s.uninstallerCancel)
            }
            if session.busy && session.source.isEmpty {
                ProgressView("Reading selection…").controlSize(.small)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if asking {
                AssistAsk(source: session.source).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if !session.source.isEmpty {
                AssistComposer(command: $command, focusOnOpen: true, run: session.run)
                    .disabled(session.busy)
                Group {
                    if command.browsing {
                        AssistMatches(command: $command)
                    } else { preview }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
                Divider()
                footer.frame(height: 26)
            } else {
                Text(session.message).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Button(l10n.s.menuSettings) { settings() }
            }
        }
        .padding(20).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onChange(of: asking) { _, active in session.setConversationActive(active) }
        .onChange(of: session.result.isEmpty) { _, empty in if empty { original = false } }
    }

    private var preview: some View {
        let scope = session.wholeField ? "Entire field" : (session.readOnly ? "Read-only selection" : "Selection")
        let showResult = !session.result.isEmpty && !original
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(showResult ? AssistStrings(l10n.language).preview : scope)
                    .font(.caption.weight(.semibold)).foregroundStyle(showResult ? Color.accentColor : .secondary)
                Spacer()
                if !session.result.isEmpty {
                    Toggle("Diff", isOn: $diff).toggleStyle(.button).controlSize(.small)
                        .disabled(session.busy).onChange(of: diff) { _, enabled in if enabled { original = false } }
                    Button(original ? "Show result" : "Show original") { original.toggle() }
                        .buttonStyle(.link).font(.caption)
                }
            }.frame(height: 16)
            ScrollView {
                AssistComparedText(source: session.source, result: showResult ? session.result : session.source,
                                   enabled: diff && showResult && !session.busy)
            }.frame(maxHeight: .infinity)
        }.padding(12)
            .background((showResult ? Color.accentColor : Color.secondary).opacity(0.075),
                        in: RoundedRectangle(cornerRadius: 11))
    }

    private var footer: some View {
        HStack(spacing: 10) {
            if command.browsing {
                Text("↑ ↓  or  ⌃P ⌃N   Navigate").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Text("↩  Select").font(.caption.weight(.medium))
            } else {
                if session.busy { ProgressView().controlSize(.small) }
                if command.selected?.usesModel == false && !command.text.isEmpty {
                    Text("Local actions run without extra instructions.").font(.caption).foregroundStyle(.secondary)
                } else if !session.message.isEmpty {
                    Text(session.message).font(.caption).lineLimit(2).help(session.message)
                } else {
                    let model = library.routeLabel(command.selected ?? session.action)
                    Text(session.busy ? (session.action?.name ?? "Working…") : model)
                        .lineLimit(1).truncationMode(.middle).font(.caption).foregroundStyle(.secondary).help(model)
                }
                Spacer(minLength: 0)
                if session.busy {
                    Button("Stop") { session.close() }
                } else if !session.result.isEmpty {
                    Button(l10n.s.menuCopy) { session.copy() }
                    if !session.readOnly {
                        Button("Insert below") { session.replace(below: true) }.disabled(!session.canInsert)
                        Button(session.wholeField ? "Replace field" : "Replace selection") { session.replace() }
                            .buttonStyle(.borderedProminent).disabled(!session.canReplace)
                    }
                }
            }
        }
    }

    private func settings() {
        session.close()
        SettingsRouter.shared.page = .assist
        appDelegate()?.openSettingsWindow()
    }
}

/// Short, click-through status near the bottom edge of the current screen.
/// No captured text, window activation or first-responder changes.
@MainActor
private final class AssistActivity {
    private var panel: NSPanel?
    private var timer: Task<Void, Never>?

    func start() {
        timer?.cancel()
        show("Working…", symbol: nil)
    }

    func finish(_ title: String, failed: Bool = false) {
        timer?.cancel()
        show(title, symbol: failed ? "exclamationmark.circle" : "checkmark.circle")
        timer = Task {
            try? await Task.sleep(for: .milliseconds(failed ? 2200 : 850))
            if !Task.isCancelled { dismiss() }
        }
    }

    private func show(_ title: String, symbol: String?) {
        guard let screen = NSScreen.withMouse ?? NSScreen.main else { return }
        let panel = self.panel ?? NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                         backing: .buffered, defer: false)
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        let content = NSHostingView(rootView: HStack(spacing: 9) {
            if let symbol { Image(systemName: symbol) }
            else { ProgressView().controlSize(.small) }
            Text(title).font(.callout.weight(.medium))
        }.padding(.horizontal, 16).padding(.vertical, 10).background(.regularMaterial, in: Capsule()))
        panel.contentView = content
        panel.setContentSize(content.fittingSize)
        panel.setFrameOrigin(NSPoint(x: screen.visibleFrame.midX - panel.frame.width / 2,
                                     y: screen.visibleFrame.minY + 24))
        self.panel = panel
        panel.orderFrontRegardless()
    }

    func dismiss() {
        timer?.cancel()
        timer = nil
        panel?.orderOut(nil)
        panel = nil
    }
}
