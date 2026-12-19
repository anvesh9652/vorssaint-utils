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
        lastFailure = ""
        let silent = direct?.replacesSilently == true
        busy = true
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
                if !silent { present() }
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
            return
        }
        busy = false
        message = reason
        if panel == nil { present() }
    }

    func run(_ tool: AssistAction) { run(tool, justCaptured: false) }

    private func run(_ tool: AssistAction, justCaptured: Bool) {
        guard !busy, capture != nil, AppFeature.assist.isAvailable else { return }
        let silent = tool.replacesSilently
        if silent { hidePanel() }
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
                if capture?.canPaste != true { message = AssistSelectionError.cannotPaste.localizedDescription; return }
                if tool.mode == .insertBelow { replace(below: true); return }
                if output == source {
                    if silent { close() } else { message = "No changes needed." }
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
                guard await Permissions.shared.verifyAccessibility() else { throw AssistSelectionError.permission }
                try Task.checkCancellation()
                try await service.paste(output, into: capture)
                guard !Task.isCancelled else { return }
                close()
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
        panel?.orderOut(nil)
        panel?.contentView = nil
        panel = nil
    }

    func close() {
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
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { AssistSession.shared.close() }
}

private struct AssistReview: View {
    @ObservedObject var session: AssistSession
    @ObservedObject private var library = AssistLibrary.shared
    @State private var instruction = ""
    @ObservedObject private var l10n = L10n.shared

    @State private var original = false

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
                Button { settings() } label: { Image(systemName: "gearshape") }
                    .buttonStyle(.plain).foregroundStyle(.secondary).help(l10n.s.menuSettings)
                Button { session.close() } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).foregroundStyle(.secondary).keyboardShortcut(.cancelAction)
                    .help(session.busy ? "Stop" : l10n.s.uninstallerCancel)
            }
            if !session.source.isEmpty {
                preview
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Quick actions").font(.subheadline.weight(.semibold))
                        Spacer()
                        Menu("All tools") {
                            ForEach(library.config.ordered) { tool in
                                Button { session.run(tool) } label: { Label(tool.name, systemImage: tool.symbol) }
                            }
                        }.fixedSize().menuStyle(.borderlessButton)
                    }
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible())], spacing: 9) {
                        ForEach(library.config.ordered.filter(\.pinned).prefix(4)) { tool in
                            AssistQuickAction(tool: tool) { session.run(tool) }
                        }
                    }
                }.disabled(session.busy)
                HStack(spacing: 9) {
                    Image(systemName: "pencil.line").foregroundStyle(.secondary)
                    TextField("Describe a change…", text: $instruction).textFieldStyle(.plain).onSubmit { custom() }
                    Button { custom() } label: {
                        Image(systemName: "arrow.up.circle.fill").font(.title2).foregroundStyle(Color.accentColor)
                    }.buttonStyle(.plain).disabled(instruction.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .accessibilityLabel("Run instruction")
                }.padding(.horizontal, 11).frame(height: 38)
                    .background(.background, in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(.quaternary))
                    .disabled(session.busy)
                Divider()
                footer.frame(height: 26)
            } else {
                Text(session.message).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Button(l10n.s.menuSettings) { settings() }
            }
        }
        .padding(20).frame(width: 492).fixedSize(horizontal: false, vertical: true)
        .onChange(of: session.result.isEmpty) { _, empty in if empty { original = false } }
    }

    private var preview: some View {
        let scope = session.wholeField ? "Entire field" : "Selection"
        let showResult = !session.result.isEmpty && !original
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(showResult ? AssistStrings(l10n.language).preview : scope)
                    .font(.caption.weight(.semibold)).foregroundStyle(showResult ? Color.accentColor : .secondary)
                Spacer()
                if !session.result.isEmpty {
                    Button(original ? "Show result" : "Show original") { original.toggle() }
                        .buttonStyle(.link).font(.caption)
                }
            }.frame(height: 16)
            ScrollView {
                Text(verbatim: showResult ? session.result : session.source)
                    .textSelection(.enabled).lineSpacing(3)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }.frame(height: 77)
        }.padding(12)
            .background((showResult ? Color.accentColor : Color.secondary).opacity(0.075),
                        in: RoundedRectangle(cornerRadius: 11))
    }

    private var footer: some View {
        HStack(spacing: 10) {
            if session.busy { ProgressView().controlSize(.small) }
            if !session.message.isEmpty {
                Text(session.message).font(.caption).lineLimit(2).help(session.message)
            } else {
                let model = library.routeLabel(session.action)
                Text(session.busy ? (session.action?.name ?? "Working…") : model)
                    .lineLimit(1).truncationMode(.middle).font(.caption).foregroundStyle(.secondary).help(model)
            }
            Spacer(minLength: 0)
            if session.busy {
                Button("Stop") { session.close() }
            } else if !session.result.isEmpty {
                Button(l10n.s.menuCopy) { session.copy() }
                Button("Insert below") { session.replace(below: true) }.disabled(!session.canInsert)
                Button(session.wholeField ? "Replace field" : "Replace selection") { session.replace() }
                    .buttonStyle(.borderedProminent).disabled(!session.canReplace)
            }
        }
    }

    private func settings() {
        session.close()
        SettingsRouter.shared.page = .assist
        appDelegate()?.openSettingsWindow()
    }

    private func custom() {
        guard !instruction.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        session.run(AssistAction(name: "Custom instruction", instruction: instruction))
    }
}

private struct AssistQuickAction: View {
    let tool: AssistAction
    let run: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: run) {
            HStack(spacing: 9) {
                Image(systemName: tool.symbol).foregroundStyle(Color.accentColor).frame(width: 18)
                Text(tool.name).lineLimit(1)
                Spacer(minLength: 0)
                if tool.replacesSilently { Image(systemName: "bolt.fill").font(.caption).foregroundStyle(.secondary) }
            }
            .padding(.horizontal, 11).frame(height: 37)
            .background(hovering ? Color.accentColor.opacity(0.12) : Color.secondary.opacity(0.075),
                        in: RoundedRectangle(cornerRadius: 9))
            .contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { hovering = $0 }
            .help(tool.name + " · " + tool.mode.title)
    }
}
