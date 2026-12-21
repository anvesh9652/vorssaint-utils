// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import SwiftUI
import ApplicationServices

struct AssistSelectionSettings: View {
    @ObservedObject private var permissions = Permissions.shared
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var session = AssistSession.shared
    @State private var confirmingReset = false
    @State private var resetting = false
    @State private var resetFailed = false
    var body: some View {
        Section {
            HStack {
                Label(l10n.s.permissionAccessibility, systemImage: "accessibility")
                Spacer()
                if permissions.accessibilityIsPartial {
                    Button("Selected apps only") { permissions.openAccessibilitySettings() }
                        .help("Allow access to the browser or app you want to use with Assist.")
                } else if permissions.accessibility {
                    Label(l10n.s.permissionGranted, systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                } else {
                    Button(l10n.s.permissionOpenSettings) { AssistGuide.shared.start() }
                        .buttonStyle(.borderedProminent)
                }
            }
            HStack {
                Button("Reset Accessibility…") { confirmingReset = true }
                    .disabled(resetting)
                if resetting { ProgressView().controlSize(.small) }
                if resetFailed {
                    Text("Reset failed. Remove \(AppInfo.name) from Accessibility in System Settings and try again.")
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            .alert("Reset Accessibility for \(AppInfo.name)?", isPresented: $confirmingReset) {
                Button(l10n.s.uninstallerCancel, role: .cancel) {}
                Button("Reset and start over", role: .destructive) {
                    session.close()
                    AssistGuide.shared.dismiss()
                    resetting = true
                    resetFailed = false
                    permissions.startOver(.accessibility) { success in
                        resetting = false
                        resetFailed = !success
                        if success { AssistGuide.shared.start() }
                    }
                }
            } message: {
                Text("All \(AppInfo.name) features that use Accessibility will lose access until you allow it again. Other apps and permissions stay unchanged.")
            }
            if !permissions.accessibility {
                Text("Accessibility gives \(AppInfo.name) broad control of your Mac. Assist uses it to read and replace selected text, or the whole focused field when nothing is selected. Manual cleanup works without it.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if permissions.accessibility {
                Text("Assist can read highlighted text and replace it in editable fields. Chat only reads a selection when you use the selection placeholder or insert selected text.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        } header: {
            Text("Text in other apps")
        }
    }
}

struct AssistShortcutSettings: View {
    @ObservedObject private var session = AssistSession.shared
    @ObservedObject private var permissions = Permissions.shared
    @ObservedObject private var l10n = L10n.shared
    @AppStorage(DefaultsKey.assistShortcutEnabled) private var enabled = false
    @AppStorage(DefaultsKey.assistShortcut) private var binding = GlobalShortcut.assistDefault.storageValue

    var body: some View {
        Section("Shortcuts") {
            if !session.lastFailure.isEmpty {
                Text(session.lastFailure).font(.caption).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Toggle(l10n.s.quickToolShortcutToggle, isOn: $enabled)
                .onChange(of: enabled) { _, _ in session.sync() }
            if enabled {
                HStack {
                    Text("Open Assist")
                    Spacer()
                    AssistRecorder(raw: binding) { raw in
                        try AssistLibrary.shared.validateShortcut(raw, tool: nil)
                        binding = raw
                        UserDefaults.standard.set(raw, forKey: DefaultsKey.assistShortcut)
                        session.sync()
                    }
                    Button("Reset") {
                        let standard = GlobalShortcut.assistDefault.storageValue
                        guard (try? AssistLibrary.shared.validateShortcut(standard, tool: nil)) != nil else {
                            session.physicalUnavailable(true)
                            return
                        }
                        binding = standard
                        UserDefaults.standard.set(binding, forKey: DefaultsKey.assistShortcut)
                        session.sync()
                    }
                }
                Text("Record a combination or tap a left or right modifier up to three times. Single letters override typing in other apps.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if session.unavailable {
                    Text(l10n.s.shortcutUnavailable).foregroundStyle(.orange)
                } else if permissions.accessibility {
                    let shortcut = AssistBinding.label(binding)
                    Text("Press \(shortcut) to use the selection or, with just a cursor, the whole field. Pin tools to show them first in the / menu.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            if enabled && !permissions.accessibility {
                Button("Set up Accessibility…") { AssistGuide.shared.start() }
            }
        }
    }
}

/// A temporary movable instruction card stays beside System Settings. Relay
/// does not inspect the system window, automate clicks or request other grants.
@MainActor
final class AssistGuide {
    static let shared = AssistGuide()
    private var panel: NSPanel?
    private let demand = UUID()
    func start() {
        guard AppFeature.assist.isAvailable else { return }
        PermissionGuideOverlay.shared.dismiss()
        if panel == nil {
            let host = NSHostingView(rootView: AssistGuideCard())
            let window = NSPanel(contentRect: .zero, styleMask: [.nonactivatingPanel, .titled, .fullSizeContentView],
                                 backing: .buffered, defer: false)
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.isMovableByWindowBackground = true
            window.isReleasedWhenClosed = false
            window.level = .floating
            window.hidesOnDeactivate = false
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            window.contentView = host
            window.setContentSize(host.fittingSize)
            if let frame = (NSScreen.withMouse ?? NSScreen.main)?.visibleFrame {
                window.setFrameTopLeftPoint(NSPoint(x: frame.minX + 16, y: frame.maxY - 42))
            }
            panel = window
        }
        Permissions.shared.setActivePermissionSurface(demand, visible: true)
        panel?.orderFrontRegardless()
        Permissions.shared.openAccessibilitySettings()
    }

    func dismiss() {
        guard let panel else { return }
        panel.orderOut(nil)
        panel.contentView = nil
        self.panel = nil
        Permissions.shared.setActivePermissionSurface(demand, visible: false)
    }
}

private struct AssistGuideCard: View {
    @ObservedObject private var permissions = Permissions.shared
    @ObservedObject private var l10n = L10n.shared
    @State private var missing = false
    private let url = Bundle.main.bundleURL

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                    .resizable().frame(width: 30, height: 30)
                Text("\(AppInfo.name) · Assist").font(.headline)
                Spacer()
                Button { AssistGuide.shared.dismiss() } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }.buttonStyle(.plain).accessibilityLabel(l10n.s.uninstallerCancel)
            }
            if permissions.accessibility {
                Label(l10n.s.permissionGranted, systemImage: "checkmark.circle.fill")
                    .font(.title2.weight(.semibold)).foregroundStyle(.green)
                Text("\(AppInfo.name) has access. Return to Assist to set your shortcut and try it in TextEdit.")
                Button("Return to Assist") {
                    AssistGuide.shared.dismiss()
                    SettingsRouter.shared.page = .assist
                    appDelegate()?.openSettingsWindow()
                }.buttonStyle(.borderedProminent)
            } else {
                Text("System Settings → Privacy & Security → Accessibility")
                    .font(.callout).foregroundStyle(.secondary)
                Text(missing ? "Add the running copy" : "Turn on \(AppInfo.name)").font(.title3.bold())
                Text(missing
                     ? "Drag this app into the list. If dragging is unavailable, click +, choose the app below, then click Open."
                     : "Find \(AppInfo.name) in the list and turn on its switch. Authenticate with macOS if asked.")
                HStack {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 40, height: 40)
                    VStack(alignment: .leading) {
                        Text(url.lastPathComponent).fontWeight(.medium)
                        Text(url.deletingLastPathComponent().path).font(.caption).foregroundStyle(.secondary)
                            .lineLimit(2).truncationMode(.middle)
                    }
                    Spacer()
                    Image(systemName: "hand.draw").foregroundStyle(.secondary)
                }
                .padding(10).background(Color.accentColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
                .contentShape(Rectangle())
                .onDrag { NSItemProvider(object: url as NSURL) }
                .help(url.path)
                HStack {
                    Button(missing ? "Back" : "Not listed?") { missing.toggle() }
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                }
                Divider()
                HStack {
                    Text(AssistAccessGate.shared.waitingForReset ? "If access stays on, quit and reopen \(AppInfo.name)." : "Waiting for access…").foregroundStyle(.secondary).font(.caption)
                    Spacer()
                    Button(l10n.s.permissionOpenSettings) { Permissions.shared.openAccessibilitySettings() }
                }
            }
        }
        .padding(18).frame(width: 344, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
    }
}
