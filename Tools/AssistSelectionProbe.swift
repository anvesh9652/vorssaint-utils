// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import ApplicationServices

// The probe does not start the host clipboard history service.
final class ClipboardHistoryService {
    static let shared = ClipboardHistoryService()
    func ignoreNextChange(upTo: Int) {}
}

@main
struct Probe {
    @MainActor static func main() {
        let app = NSApplication.shared
        let whole = CommandLine.arguments.contains("--whole")
        if CommandLine.arguments.contains("--fixture") {
            app.setActivationPolicy(.regular)
            let menu = NSMenu()
            let root = menu.addItem(withTitle: "Probe", action: nil, keyEquivalent: "")
            root.submenu = NSMenu(title: "Probe")
            let edit = menu.addItem(withTitle: "Edit", action: nil, keyEquivalent: "")
            let commands = NSMenu(title: "Edit")
            commands.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
            commands.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
            commands.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
            edit.submenu = commands
            app.mainMenu = menu
            let win = NSWindow(
                contentRect: NSRect(x: 120, y: 160, width: 410, height: 135), styleMask: [.titled],
                backing: .buffered, defer: false)
            win.title = "Assist • temporary input test"
            let doc = NSTextView(frame: NSRect(x: 15, y: 15, width: 380, height: 100))
            doc.isRichText = false
            doc.allowsUndo = true
            let original = "Alpha   🪴   beta\nGamma  "
            doc.string = original
            win.contentView?.addSubview(doc)
            win.makeKeyAndOrderFront(nil)
            win.makeFirstResponder(doc)
            doc.setSelectedRange(NSRange(location: 8, length: whole ? 0 : 9))
            // Undo only inside our disposable editor.
            Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { timer in
                MainActor.assumeIsolated {
                    guard doc.string == (whole ? "Alpha 🪴 beta\nGamma" : "Alpha   🪴 beta\nGamma  ") else { return }
                    timer.invalidate()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                        guard doc.undoManager?.canUndo == true else { exit(12) }
                        doc.undoManager?.undo()
                        exit(doc.string == original ? 0 : 13)
                    }
                }
            }
            app.activate(ignoringOtherApps: true)
            DispatchQueue.main.asyncAfter(deadline: .now() + 12) { exit(11) }
            app.run()
            return
        }
        guard AXIsProcessTrusted() else {
            print("AX unavailable for probe")
            exit(2)
        }
        app.setActivationPolicy(.accessory)
        Task { @MainActor in
            let child = Process()
            child.executableURL = Bundle.main.executableURL!
            child.arguments = whole ? ["--fixture", "--whole"] : ["--fixture"]
            let result: Int32
            do {
                try child.run()
                let pid = child.processIdentifier
                for _ in 0..<80 {
                    if NSWorkspace.shared.frontmostApplication?.processIdentifier == pid { break }
                    try await Task.sleep(for: .milliseconds(50))
                }
                guard let target = NSRunningApplication(processIdentifier: pid),
                    NSWorkspace.shared.frontmostApplication?.processIdentifier == pid
                else {
                    throw AssistSelectionError.changed
                }
                try await Task.sleep(for: .milliseconds(100))
                let service = AssistSelectionService()
                let panel = NSPanel(
                    contentRect: NSRect(x: 600, y: 160, width: 240, height: 70),
                    styleMask: [.titled, .nonactivatingPanel], backing: .buffered, defer: false)
                panel.title = "Assist • focus test"
                let field = NSTextField(frame: NSRect(x: 10, y: 20, width: 220, height: 26))
                panel.contentView?.addSubview(field)
                panel.orderFrontRegardless()
                panel.makeKey()
                panel.makeFirstResponder(field)
                let started = ProcessInfo.processInfo.systemUptime
                guard let first = try await service.capture(app: target),
                    first.wholeField == whole, first.canPaste,
                    first.text == (whole ? "Alpha   🪴   beta\nGamma  " : "🪴   beta")
                else { throw AssistSelectionError.unsupported }
                print("Selected capture (ms)", (ProcessInfo.processInfo.systemUptime - started) * 1000)
                panel.orderOut(nil)
                let t = ProcessInfo.processInfo.systemUptime
                try await service.paste(AssistSpacing.clean(first.text, keepIndentation: false), into: first)
                print("Selection commit including cleanup (ms)", (ProcessInfo.processInfo.systemUptime - t) * 1000)
                do {
                    try await service.paste("bad", into: first)
                    throw AssistSelectionError.cannotPaste
                } catch AssistSelectionError.changed { print("Stale capture rejected") }
                for _ in 0..<60 {
                    if !child.isRunning { break }
                    try await Task.sleep(for: .milliseconds(50))
                }
                guard !child.isRunning, child.terminationStatus == 0 else {
                    throw AssistSelectionError.cannotPaste
                }
                print("Replacement scope and native Undo verified.")
                print("AX native probe passed")
                result = 0
            } catch {
                print("AX native probe failed", error)
                result = 1
            }
            if child.isRunning { child.terminate() }
            exit(result)
        }
        app.run()
    }
}
