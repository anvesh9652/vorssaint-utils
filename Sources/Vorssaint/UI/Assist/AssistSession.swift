// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import SwiftUI
import ApplicationServices

/// Only the shortcut reads another app. Manual cleanup remains available without a grant.
@MainActor
final class AssistSession: ObservableObject {
    static let shared = AssistSession()
    private let key = QuickToolHotkey(id: 87)
    private let service = AssistSelectionService()
    private var task: Task<Void, Never>?
    private var expiry: Task<Void, Never>?
    private var panel: AssistReviewPanel?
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

    var canReplace: Bool {
        capture?.canPaste == true && source != result && !result.isEmpty && !busy
    }

    private init() {
        key.onPress = { [weak self] in self?.invoke() }
    }

    func sync() {
        let enabled = AppFeature.assist.isAvailable && UserDefaults.standard.bool(forKey: DefaultsKey.assistShortcutEnabled)
        unavailable = !key.sync(enabled: enabled, shortcut: GlobalShortcutRole.assist.savedShortcut,
                                storageKey: DefaultsKey.assistShortcut)
        AssistLibrary.shared.sync()
        if !enabled { close() }
        if !AppFeature.assist.isAvailable { AssistGuide.shared.dismiss() }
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
        guard AXIsProcessTrusted() else {
            needsAccess = true
            message = AssistSelectionError.permission.localizedDescription
            present()
            return
        }
        busy = true
        task = Task {
            do {
                guard let value = try await service.capture(app: app) else { throw AssistSelectionError.empty }
                try Task.checkCancellation()
                capture = value
                wholeField = value.wholeField
                source = value.text
                busy = false
                present()
                if let direct { run(direct) }
                return
            } catch {
                guard !Task.isCancelled else { return }
                message = error.localizedDescription
            }
            busy = false
            present()
        }
    }

    func run(_ tool: AssistAction) {
        guard !busy, capture != nil, AppFeature.assist.isAvailable else { return }
        message = ""
        result = ""
        action = tool
        if tool.selectionOnly && wholeField {
            message = "This tool requires selected text. Highlight a passage and try again."
            return
        }
        busy = true
        let provider = AssistLibrary.shared.config.provider
        task = Task {
            do {
                let output = try await tool.run(input: source, provider: provider,
                    keepIndentation: UserDefaults.standard.bool(forKey: DefaultsKey.assistKeepIndentation)) { value in
                        if !Task.isCancelled { self.result = value }
                    }
                try Task.checkCancellation()
                result = output
                busy = false
                if output.isEmpty { message = "This tool produced no text."; return }
                if tool.mode == .copy { copy(); return }
                if capture?.canPaste != true { message = AssistSelectionError.cannotPaste.localizedDescription; return }
                if tool.mode == .insertBelow { replace(below: true); return }
                if output == source { message = "No changes needed."; return }
                if tool.mode == .replace { replace() }
            } catch {
                guard !Task.isCancelled else { return }
                busy = false
                result = ""
                message = error.localizedDescription
            }
        }
    }

    private func present() {
        let view = NSHostingView(rootView: AssistReview(session: self))
        let window = AssistReviewPanel(contentRect: .zero, styleMask: [.nonactivatingPanel, .titled, .fullSizeContentView],
                                       backing: .buffered, defer: false)
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.level = .floating
        window.hidesOnDeactivate = false
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        window.contentView = view
        window.setContentSize(view.fittingSize)
        guard let screen = NSScreen.withMouse ?? NSScreen.main else { close(); return }
        let rect = screen.visibleFrame
        window.setFrameTopLeftPoint(NSPoint(x: rect.midX - window.frame.width / 2,
                                             y: rect.midY + window.frame.height / 2))
        panel = window
        window.orderFrontRegardless()
        window.makeKey()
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
                try await service.paste(output, into: capture)
                guard !Task.isCancelled else { return }
                close()
            } catch {
                guard !Task.isCancelled else { return }
                self.capture = nil
                busy = false
                message = error.localizedDescription
                expiry?.cancel()
                present()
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

    func close() {
        expiry?.cancel()
        task?.cancel()
        panel?.orderOut(nil)
        panel?.contentView = nil
        panel = nil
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
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { AssistSession.shared.close() }
}

private struct AssistReview: View {
    @ObservedObject var session: AssistSession
    @ObservedObject private var library = AssistLibrary.shared
    @State private var instruction = ""
    @ObservedObject private var l10n = L10n.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Assist", systemImage: AppFeature.assist.symbolName).font(.headline)
                Spacer()
                Text(session.appName).foregroundStyle(.secondary).lineLimit(1)
            }
            if !session.source.isEmpty {
                excerpt(session.source, label: session.wholeField ? "Entire field" : "Selection", color: .secondary)
                AssistChoices(run: session.run)
                    .disabled(session.busy)
                HStack {
                    TextField("Custom instruction…", text: $instruction).onSubmit { custom() }
                    Button { custom() } label: { Image(systemName: "arrow.up.circle.fill") }
                        .disabled(instruction.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .accessibilityLabel("Run instruction")
                }.disabled(session.busy)
                HStack {
                    if session.busy { ProgressView().controlSize(.small) }
                    Text(session.action?.name ?? "Choose a tool")
                    Spacer()
                    Text(library.config.provider?.model ?? "No model connected")
                        .lineLimit(1).foregroundStyle(.secondary)
                }.font(.caption)
                excerpt(session.result, label: AssistStrings(l10n.language).preview, color: .accentColor)
            }
            if !session.message.isEmpty {
                Text(session.message).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Button(session.busy ? "Stop" : l10n.s.uninstallerCancel) { session.close() }.keyboardShortcut(.cancelAction)
                Spacer()
                if session.needsAccess || (session.result.isEmpty && !session.busy) {
                    Button(l10n.s.menuSettings) {
                        session.close()
                        SettingsRouter.shared.page = .assist
                        appDelegate()?.openSettingsWindow()
                    }
                } else if !session.result.isEmpty {
                    Button(l10n.s.menuCopy) { session.copy() }.disabled(session.busy)
                    Button("Insert below") { session.replace(below: true) }.disabled(!session.canInsert)
                    Button(session.wholeField ? "Replace field" : "Replace selection") { session.replace() }
                        .buttonStyle(.borderedProminent).disabled(!session.canReplace)
                }
            }
        }
        .padding(18).frame(width: 462).fixedSize(horizontal: false, vertical: true)
    }

    private func custom() {
        guard !instruction.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        session.run(AssistAction(name: "Custom instruction", instruction: instruction))
    }

    private func excerpt(_ text: String, label: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            ScrollView {
                Text(verbatim: text).frame(maxWidth: .infinity, alignment: .leading).padding(10)
            }
            .frame(height: 90)
            .background(color.opacity(0.1), in: RoundedRectangle(cornerRadius: 9))
        }
    }
}
