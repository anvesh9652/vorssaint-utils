// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import SwiftUI
import Carbon.HIToolbox

/// Only installed for physical Assist shortcuts or while the recorder is visible.
@MainActor
final class AssistKeyboard {
    static let shared = AssistKeyboard()
    typealias Handler = () -> Void
    private var bindings: [AssistBinding: Handler] = [:]
    private var presetBindings: [AssistBinding: Handler] = [:]
    private var activeBindings: [AssistBinding: Handler] {
        AssistChat.shared.isKey ? presetBindings : bindings
    }
    private var port: CFMachPort?
    private var source: CFRunLoopSource?
    private var recorder: ((String?) -> Void)?
    private var recordingTimeout: DispatchWorkItem?
    private var recorded = Set<Int64>()
    private var held = Set<Int64>()
    private var consumed = Set<Int64>()
    private var sequence = AssistTapSequence()
    private var sequenceTimeout: DispatchWorkItem?
    private var sequenceOwner: pid_t?
    private var modifierTap = AssistModifierTap()
    private var fn = false
    private var pending: [CGEvent] = []
    private var pendingKeys = Set<Int64>()
    private var owner: pid_t?
    private var timeout: DispatchWorkItem?
    private static let replay: Int64 = 0x524C594B

    private init() {
        SessionActivity.shared.onChange { active in
            if !active { self.cancel(); self.reset() }
            else { self.recoverIfNeeded() }
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification,
                                                         object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.recoverIfNeeded() }
        }
    }

    func configure(_ next: [AssistBinding: Handler], presets: Set<AssistBinding> = []) -> Bool {
        bindings = next
        presetBindings = next.filter { presets.contains($0.key) }
        if recorder != nil { return true }
        reset()
        if next.isEmpty || !Permissions.shared.accessibility {
            stop()
            return next.isEmpty
        }
        return install()
    }

    func record(_ completion: @escaping (String?) -> Void) -> Bool {
        guard !ShortcutCapture.isCapturing, Permissions.shared.accessibility, install() else { return false }
        reset()
        recorder = completion
        let limit = DispatchWorkItem { self.cancel() }
        recordingTimeout = limit
        DispatchQueue.main.asyncAfter(deadline: .now() + 12, execute: limit)
        ShortcutCapture.begin()
        return true
    }

    func cancel() { finish(nil) }

    private func finish(_ value: String?) {
        guard let complete = recorder else { return }
        recorder = nil
        recordingTimeout?.cancel()
        recordingTimeout = nil
        reset()
        ShortcutCapture.end()
        complete(value)
    }

    private func reset() {
        clearSequence()
        timeout?.cancel()
        pending.removeAll()
        pendingKeys.removeAll()
        recorded.removeAll()
        consumed.removeAll()
        held.removeAll()
        fn = false
        modifierTap = AssistModifierTap()
    }

    private func stop() {
        MainHandledTap.retire(port, source: source)
        port = nil
        source = nil
    }

    private func recoverIfNeeded() {
        guard recorder == nil, !bindings.isEmpty, SessionActivity.shared.isActive,
              Permissions.shared.accessibility else { return }
        if let port, CFMachPortIsValid(port), CGEvent.tapIsEnabled(tap: port) { return }
        reset()
        _ = install()
    }

    private func install() -> Bool {
        if let port, CFMachPortIsValid(port), CGEvent.tapIsEnabled(tap: port) { return true }
        stop()
        guard AXIsProcessTrusted(), !AssistAccessGate.shared.blocked else { return false }
        let types: [CGEventType] = [.flagsChanged, .keyDown, .keyUp, .leftMouseDown, .rightMouseDown, .otherMouseDown]
        let mask = types.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << $1.rawValue) }
        guard let created = MainHandledTap.create(tap: .cgSessionEventTap, place: .headInsertEventTap,
            options: .defaultTap, eventsOfInterest: mask, callback: { proxy, type, event, _ in
                MainActor.assumeIsolated { AssistKeyboard.shared.handle(proxy, type, event) }
            }, userInfo: nil) else { return false }
        port = created
        source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, created, 0)
        MainHandledTap.serve(source)
        CGEvent.tapEnable(tap: created, enable: true)
        return true
    }

    private func handle(_ proxy: CGEventTapProxy?, _ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        let pass = Unmanaged.passUnretained(event)
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            reset()
            if let port, SessionActivity.shared.isActive, Permissions.shared.accessibility {
                CGEvent.tapEnable(tap: port, enable: true)
            }
            if recorder != nil { DispatchQueue.main.async { self.cancel() } }
            return pass
        }
        guard event.getIntegerValueField(.eventSourceUserData) != Self.replay,
              SessionActivity.shared.isActive, !IsSecureEventInputEnabled(),
              !AssistAccessGate.shared.blocked, Permissions.shared.accessibility,
              recorder != nil || !ShortcutCapture.isCapturing else { return pass }
        // A background settings window can retain key status after recording.
        if recorder == nil, let window = NSApp.keyWindow, NSApp.isActive || window is AssistFloatingPanel,
           !AssistChat.shared.isKey || presetBindings.isEmpty {
            if !pending.isEmpty || !consumed.isEmpty { reset() }
            modifierTap.cancel()
            clearSequence()
            return pass
        }
        let code = event.getIntegerValueField(.keyboardEventKeycode)
        if type == .flagsChanged, code == 63 { fn = event.flags.contains(.maskSecondaryFn) }
        let flags = AssistBinding.held(event.flags, fn: fn)
        if type != .keyDown && type != .keyUp { flush(proxy) }
        if type == .flagsChanged && code != 57 {
            if recorder != nil {
                recorded.formUnion(flags)
                if flags.isEmpty && held.isEmpty { commitRecording() }
            } else if let tap = modifierTap.change(flags, at: ProcessInfo.processInfo.systemUptime) {
                acceptTap(tap, recording: false)
            }
            return pass
        }
        modifierTap.cancel()
        if recorder == nil { clearSequence() }
        guard type == .keyDown || type == .keyUp || (type == .flagsChanged && code == 57) else { return pass }
        if recorder != nil {
            guard NSApp.isActive else { DispatchQueue.main.async { self.cancel() }; return pass }
            if type == .keyUp { held.remove(code) }
            else {
                recorded.formUnion(flags)
                recorded.insert(code)
                if type == .keyDown { held.insert(code) }
            }
            if held.isEmpty && flags.isEmpty { commitRecording() }
            return type == .flagsChanged ? pass : nil
        }
        if type == .keyUp {
            flush(proxy)
            return consumed.remove(code) != nil ? nil : pass
        }
        if event.getIntegerValueField(.keyboardEventAutorepeat) != 0 {
            flush(proxy)
            return consumed.contains(code) ? nil : pass
        }
        consumed.remove(code)
        // Never interpret a synthetic or unknown modifier side as an unmodified key.
        let single = AssistBinding(flags.union([code]))
        if !fn && single.generic?.modifiers != GlobalShortcutModifiers(cgFlags: event.flags) {
            flush(proxy)
            return pass
        }
        if !pending.isEmpty && owner != NSWorkspace.shared.frontmostApplication?.processIdentifier {
            flush(proxy)
        }
        let chord = AssistBinding(flags.union(pendingKeys).union([code]))
        if activeBindings[chord] != nil {
            timeout?.cancel()
            consumed.formUnion(pendingKeys)
            pending.removeAll()
            pendingKeys.removeAll()
            if type == .keyDown { consumed.insert(code) }
            trigger(chord)
            return type == .flagsChanged ? pass : nil
        }
        if type == .keyDown && activeBindings.keys.contains(where: {
            $0.flags == flags && chord.keys.isStrictSubset(of: $0.keys)
        }), let copy = event.copy() {
            if pending.isEmpty { owner = NSWorkspace.shared.frontmostApplication?.processIdentifier }
            pending.append(copy)
            pendingKeys.insert(code)
            timeout?.cancel()
            let work = DispatchWorkItem { self.flush(nil) }
            timeout = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.10, execute: work)
            return nil
        }
        flush(proxy)
        if activeBindings[single] != nil {
            if type == .keyDown { consumed.insert(code) }
            trigger(single)
            return type == .flagsChanged ? pass : nil
        }
        return pass
    }

    private func commitRecording() {
        guard !recorded.isEmpty else { return }
        let binding = AssistBinding(recorded)
        recorded.removeAll()
        if binding.keys.isEmpty { acceptTap(binding, recording: true) }
        else {
            clearSequence()
            DispatchQueue.main.async { self.finish(binding.raw) }
        }
    }

    private func clearSequence() {
        sequenceTimeout?.cancel()
        sequenceTimeout = nil
        sequence = AssistTapSequence()
        sequenceOwner = nil
    }

    private func acceptTap(_ tap: AssistBinding, recording: Bool) {
        let target = NSWorkspace.shared.frontmostApplication?.processIdentifier
        if target != sequenceOwner { clearSequence() }
        sequenceOwner = target
        sequenceTimeout?.cancel()
        let next = sequence.append(tap, at: ProcessInfo.processInfo.systemUptime)
        let longer = recording ? next.taps < 3 : activeBindings.keys.contains {
            $0.codes == next.codes && $0.taps > next.taps
        }
        let complete = DispatchWorkItem { [weak self] in
            guard let self, self.sequence.current == next else { return }
            self.clearSequence()
            guard target == NSWorkspace.shared.frontmostApplication?.processIdentifier,
                  !IsSecureEventInputEnabled(), !AssistAccessGate.shared.blocked else { return }
            if recording {
                if self.held.isEmpty && self.recorded.isEmpty { self.finish(next.raw) }
            } else { self.trigger(next) }
        }
        sequenceTimeout = complete
        if longer { DispatchQueue.main.asyncAfter(deadline: .now() + AssistTapSequence.interval, execute: complete) }
        else if recording { DispatchQueue.main.async(execute: complete) }
        else { complete.perform() }
    }

    private func trigger(_ binding: AssistBinding) {
        guard let action = activeBindings[binding] else { return }
        let target = NSWorkspace.shared.frontmostApplication?.processIdentifier
        DispatchQueue.main.async {
            guard target == NSWorkspace.shared.frontmostApplication?.processIdentifier,
                  self.bindings[binding] != nil, !ShortcutCapture.isCapturing else { return }
            action()
        }
    }

    // Only explicit multi-key bindings defer their prefix. Return unmatched keys
    // to the same app, in order, and never across a secure-input transition.
    private func flush(_ proxy: CGEventTapProxy?) {
        guard !pending.isEmpty else { return }
        timeout?.cancel()
        defer { pending.removeAll(); pendingKeys.removeAll() }
        guard let owner, owner == NSWorkspace.shared.frontmostApplication?.processIdentifier,
              !IsSecureEventInputEnabled(), !AssistAccessGate.shared.blocked else { return }
        for event in pending {
            if let proxy { _ = MainHandledTap.post(event, through: proxy) }
            else {
                event.setIntegerValueField(.eventSourceUserData, value: Self.replay)
                event.postToPid(owner)
            }
        }
    }
}

struct AssistRecorder: View {
    let raw: String?
    let apply: (String) throws -> Void
    @State private var recording = false
    @State private var issue = ""

    var body: some View {
        VStack(alignment: .trailing, spacing: 4) {
            Button(recording ? "Cancel recording" : raw.map(AssistBinding.label) ?? "Record") {
                if recording { AssistKeyboard.shared.cancel(); return }
                issue = ""
                recording = AssistKeyboard.shared.record { value in
                    recording = false
                    guard let value else { return }
                    do { try apply(value) } catch { issue = error.localizedDescription }
                }
                if !recording { issue = "Allow Accessibility to record a shortcut." }
            }.help("Press the keys together, then release. Click to cancel.")
            if recording { Text("Press keys or tap a modifier 1–3 times").font(.caption).foregroundStyle(.secondary) }
            if !issue.isEmpty { Text(issue).font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            if recording { AssistKeyboard.shared.cancel() }
        }
        .onDisappear { if recording { AssistKeyboard.shared.cancel() } }
    }
}
