// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import ApplicationServices
import os

struct AssistCapture {
    let text: String
    let wholeField: Bool
    fileprivate let app: NSRunningApplication
    fileprivate let focus: AssistSelectionFocus

    var canPaste: Bool {
        guard focus.editable, let range = focus.range else { return false }
        return AssistSelectionRules.replacementRange(original: range, value: focus.value,
            input: text, wholeField: wholeField) != nil
    }
}

@MainActor
final class AssistSelectionService {
    private static let accessibilityQueue = DispatchQueue(label: "Vorssaint.Assist.Text", qos: .userInitiated)

    private typealias ClipboardWork<Value> = AssistSelectionWork<(Value, AssistSelectionPasteboard.Restoration?)>
    typealias RestoreHandler = @MainActor (AssistSelectionPasteboard.Restoration) -> Void

    func capture(app: NSRunningApplication, selectionOnly: Bool = false,
                 onRestore: RestoreHandler? = nil) async throws -> AssistCapture? {
        let timing = AssistSelectionTiming.begin("Capture")
        defer { AssistSelectionTiming.end("Capture", timing) }
        let discovery: (AssistSelectionFocus, AssistSelectionRules.CaptureDecision) =
            try await Self.perform(timeout: 3.1) { work in
                let timing = AssistSelectionTiming.begin("Read Accessibility")
                defer { AssistSelectionTiming.end("Read Accessibility", timing) }
                let ax = AssistSelectionAccessibility(app: app, time: 3.0, check: work.check)
                let focus = try ax.discover()
                var decision = AssistSelectionRules.capture(selection: focus.selection, range: focus.range,
                                                            editable: focus.editable, value: focus.value)
                if decision == .noSelection, focus.range == nil {
                    decision = try ax.rangeLessCapture(focus)
                    if case .field = decision {
                        // No range to compare. Confirm that the editor still
                        // reports an empty selection before using the value.
                        let current = try ax.describe(focus.element, rawFocus: focus.rawFocus)
                        guard current.range == nil, current.selection == focus.selection,
                              try ax.rangeLessCapture(current) == decision else { throw AssistSelectionError.changed }
                    }
                }
                if case .selection(let text) = decision {
                    let element = focus.windowScoped ? (focus.selectionSource ?? focus.rawFocus ?? focus.element) : focus.element
                    guard AssistSelectionRules.sameText(
                        ax.selectedText(element, range: ax.range(element), value: focus.value), text
                    ) else {
                        try ax.check()
                        throw AssistSelectionError.changed
                    }
                    if selectionOnly || !focus.editable {
                        decision = .selection(ax.formattedSelection(element, text: text, range: focus.range ?? ax.range(element),
                                                                     value: focus.value))
                    }
                }
                try ax.verify(focus, unchanged: true)
                return (focus, decision)
            }
        try Task.checkCancellation()
        let (focus, decision) = discovery
        switch decision {
        case .selection(let text):
            var result = text
            if (selectionOnly || (!focus.editable && text.contains("•"))), AssistSelectionRules.needsLayoutCopy(text) {
                let copied: String?
                do {
                    copied = try await Self.performOnClipboard(timeout: 1.2, requiresRestore: true, onRestore: onRestore) { work, clipboard in
                        let ax = AssistSelectionAccessibility(app: app, time: 1.15, check: work.check)
                        try ax.verify(focus, unchanged: true)
                        // Optional formatting must not prevent capture if the
                        // current clipboard cannot be safely preserved.
                        do { try clipboard.save(check: ax.check) }
                        catch AssistSelectionError.clipboard { return nil }
                        return try Self.copy(ax, focus: focus, expectedRange: focus.range, work: work, clipboard: clipboard)
                    }
                } catch AssistSelectionError.unsupported, AssistSelectionError.timedOut {
                    copied = nil
                }
                try Task.checkCancellation()
                result = AssistSelectionRules.selectionLayout(text, copied: copied)
            }
            return AssistCapture(text: result, wholeField: false, app: app, focus: focus)
        case .field(let text):
            if selectionOnly { return nil }
            return AssistCapture(text: text, wholeField: true, app: app, focus: focus)
        case .noSelection:
            if focus.range == nil || !focus.editable { throw AssistSelectionError.unsupported }
            return nil
        case .conflictingSelection:
            throw AssistSelectionError.changed
        case .copy:
            // An enabled Copy command can serve a text control that withholds
            // its range. Without a range the result stays read-only.
            guard focus.range?.length != 0 else { throw AssistSelectionError.unsupported }
            return try await Self.performOnClipboard(timeout: 1.6, requiresRestore: true, onRestore: onRestore) { work, clipboard in
                let timing = AssistSelectionTiming.begin("Capture by Copy")
                defer { AssistSelectionTiming.end("Capture by Copy", timing) }
                let ax = AssistSelectionAccessibility(app: app, time: 1.55, check: work.check)
                try ax.verify(focus, unchanged: true)
                guard let text = try Self.copy(ax, focus: focus, expectedRange: focus.range,
                                               work: work, clipboard: clipboard) else {
                    throw AssistSelectionError.unsupported
                }
                return AssistCapture(text: text, wholeField: false, app: app, focus: focus)
            }
        }
    }

    func paste(_ text: String, into capture: AssistCapture) async throws {
        let timing = AssistSelectionTiming.begin("Paste")
        defer { AssistSelectionTiming.end("Paste", timing) }
        guard capture.canPaste else { throw AssistSelectionError.cannotPaste }
        try await Self.performOnClipboard(timeout: 2, requiresRestore: false) { work, clipboard in
            let timing = AssistSelectionTiming.begin("Paste Transaction")
            defer { AssistSelectionTiming.end("Paste Transaction", timing) }
            try Self.pasteResult(text, capture: capture, work: work, clipboard: clipboard)
        }
    }

    nonisolated private static func pasteResult(
        _ text: String, capture: AssistCapture, work: ClipboardWork<Void>, clipboard: AssistSelectionPasteboard
    ) throws {
        let focus = capture.focus
        let ax = AssistSelectionAccessibility(app: capture.app, time: 1.85, check: work.check)
        try ax.verify(focus, unchanged: true)
        let current = try ax.describe(focus.element, rawFocus: focus.rawFocus)
        guard current.editable, let original = focus.range, current.range == original else {
            throw AssistSelectionError.cannotPaste
        }
        try clipboard.save(check: ax.check)

        guard var prepared = AssistSelectionRules.replacementRange(original: original, value: current.value,
                input: capture.text, wholeField: capture.wholeField) else { throw AssistSelectionError.changed }
        let expected = capture.wholeField ? ax.indexedText(capture.text, field: focus.element) : capture.text
        if capture.wholeField { prepared.length = expected.utf16.count }
        var restoreCaret = false
        defer {
            if restoreCaret {
                let cleanup = AssistSelectionAccessibility(app: capture.app, time: 0.18, check: {})
                if (try? verify(cleanup, focus: focus, range: prepared)) != nil {
                    _ = cleanup.setRange(original, on: focus.element)
                }
            }
        }
        if capture.wholeField {
            try ax.verify(focus, unchanged: true)
            try work.beginMutation()
            restoreCaret = true
            // Change the range only in the original control, and only after
            // explicit confirmation. Never target the containing window.
            guard ax.setRange(prepared, on: focus.element) else { throw AssistSelectionError.cannotPaste }
            let until = ProcessInfo.processInfo.systemUptime + 0.18
            while ax.range(focus.element) == original && ProcessInfo.processInfo.systemUptime < until {
                try ax.requireFrontmost()
                Thread.sleep(forTimeInterval: 0.006)
            }
            try verify(ax, focus: focus, range: prepared)
        }
        let selectionWasReadThroughAX = try verifySelectedText(expected, range: prepared,
            ax: ax, focus: focus, work: work, clipboard: clipboard)
        try verify(ax, focus: focus, range: prepared)
        try work.beginMutation()
        try clipboard.write(text)
        // AppKit can cache Paste availability when we first query the Edit menu.
        // Resolve it only once the replacement is available on the pasteboard.
        guard let paste = ax.menuCommand("v"), ax.isEnabled(paste) else {
            try ax.check()
            throw AssistSelectionError.cannotPaste
        }
        try verify(ax, focus: focus, range: prepared)
        if current.value == nil, selectionWasReadThroughAX {
            let selected = ax.selectedText(focus.element, range: prepared, value: nil)
            guard AssistSelectionRules.sameText(selected, capture.text) else {
                try ax.check()
                throw AssistSelectionError.changed
            }
        }
        _ = try clipboard.expectCurrentContents()
        try ax.requireFrontmost()
        guard ax.press(paste) else {
            try ax.check()
            throw AssistSelectionError.cannotPaste
        }
        restoreCaret = false
        // A successful menu dispatch may return before its recipient reads the
        // board. Keep this short grace period on the clipboard lane, then
        // restore even if cancellation arrived after the dispatch committed.
        Thread.sleep(forTimeInterval: 0.12)
    }

    nonisolated private static func verifySelectedText<Value>(
        _ expected: String, range: NSRange, ax: AssistSelectionAccessibility, focus: AssistSelectionFocus,
        work: AssistSelectionWork<Value>, clipboard: AssistSelectionPasteboard
    ) throws -> Bool {
        let fromAX = ax.selectedText(focus.element, range: range, value: focus.value)
        let actual = try fromAX ?? copy(ax, focus: focus, expectedRange: range, work: work, clipboard: clipboard)
        guard AssistSelectionRules.sameText(actual, expected) else {
            try ax.check()
            throw AssistSelectionError.changed
        }
        return fromAX != nil
    }

    nonisolated private static func copy<Value>(
        _ ax: AssistSelectionAccessibility, focus: AssistSelectionFocus, expectedRange: NSRange?,
        work: AssistSelectionWork<Value>, clipboard: AssistSelectionPasteboard
    ) throws -> String? {
        guard let copy = ax.menuCommand("c") else {
            try ax.check()
            if focus.windowScoped || (expectedRange?.length ?? 0) > 0 { throw AssistSelectionError.unsupported }
            return nil
        }
        guard ax.isEnabled(copy) else {
            try ax.check()
            return nil
        }
        try clipboard.save(check: ax.check)
        try verify(ax, focus: focus, range: expectedRange)
        try work.beginMutation()
        let before = try clipboard.expectCurrentContents()
        let dispatched = ax.press(copy)
        let until = ProcessInfo.processInfo.systemUptime + 0.35
        // After dispatch, give the app time to publish its copy even if the
        // user cancels. The transaction must reclaim and restore that write.
        repeat {
            if let count = try clipboard.acceptCopy(from: ax.app.bundleIdentifier, after: before) {
                try ax.check()
                try verify(ax, focus: focus, range: expectedRange)
                let text = try clipboard.copiedText(at: count)
                try ax.requireFrontmost()
                return text?.isEmpty == false ? text : nil
            }
            Thread.sleep(forTimeInterval: 0.008)
        } while ProcessInfo.processInfo.systemUptime < until
        try ax.check()
        if !dispatched { return nil }
        throw AssistSelectionError.unsupported
    }

    nonisolated private static func verify(_ ax: AssistSelectionAccessibility, focus: AssistSelectionFocus,
                                           range: NSRange?) throws {
        try ax.verify(focus, unchanged: false)
        guard focus.windowScoped || (ax.range(focus.element) == range
            && AssistSelectionRules.sameText(ax.value(focus.element, originalCaret: focus.editable ? focus.range : nil), focus.value)) else {
            try ax.check()
            throw AssistSelectionError.changed
        }
        try ax.requireFrontmost()
    }

    private static func performOnClipboard<Value>(
        timeout: TimeInterval, requiresRestore: Bool, onRestore: RestoreHandler? = nil,
        _ body: @escaping (ClipboardWork<Value>, AssistSelectionPasteboard) throws -> Value
    ) async throws -> Value {
        let (value, restoration): (Value, AssistSelectionPasteboard.Restoration?) = try await perform(timeout: timeout, clipboard: true) { work in
            let clipboard = AssistSelectionPasteboard(board: .general)
            let result = Result { try body(work, clipboard) }
            let restored = clipboard.restore()
            if let count = clipboard.ignoredChangeCount {
                // Queued in order with all other history poll deliveries before
                // releasing the shared lane to the next reader.
                DispatchQueue.main.async { ClipboardHistoryService.shared.ignoreNextChange(upTo: count) }
            }
            // A dispatched Paste is final. A capture must fail if returning the
            // preserved clipboard failed after its temporary Copy.
            if !restored && requiresRestore { throw AssistSelectionError.clipboard }
            return (try result.get(), clipboard.restoration)
        }
        if let restoration { onRestore?(restoration) }
        return value
    }

    private static func perform<Value>(
        timeout: TimeInterval, clipboard: Bool = false,
        _ body: @escaping (AssistSelectionWork<Value>) throws -> Value
    ) async throws -> Value {
        let work = AssistSelectionWork<Value>()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                work.install(continuation)
                let timer = DispatchWorkItem { work.stop(AssistSelectionError.timedOut) }
                DispatchQueue.main.asyncAfter(deadline: .now() + timeout, execute: timer)
                let run = {
                    let result = Result {
                        try work.check()
                        return try body(work)
                    }
                    DispatchQueue.main.async {
                        timer.cancel()
                        work.finish(result)
                    }
                }
                if clipboard {
                    GeneralPasteboardAccess.shared.async(run)
                } else {
                    accessibilityQueue.async(execute: DispatchWorkItem(block: run))
                }
            }
        } onCancel: {
            work.stop(CancellationError())
        }
    }
}

/// Delivers cancellation or a deadline immediately while queued or reading a
/// potentially promised snapshot. Once a mutation starts, the worker owns
/// completion and returns only after restoring the clipboard and selection.
private final class AssistSelectionWork<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Value, Error>?
    private var stopped: Error?
    private var mutating = false

    func install(_ continuation: CheckedContinuation<Value, Error>) {
        let failure = lock.withLock {
            if stopped == nil { self.continuation = continuation }
            return stopped
        }
        if let failure { continuation.resume(throwing: failure) }
    }

    func check() throws {
        if let failure = lock.withLock({ stopped }) { throw failure }
    }

    func beginMutation() throws {
        try lock.withLock {
            if let stopped { throw stopped }
            mutating = true
        }
    }

    func stop(_ error: Error) {
        let callback: CheckedContinuation<Value, Error>? = lock.withLock {
            stopped = stopped ?? error
            return mutating ? nil : takeContinuation()
        }
        callback?.resume(throwing: error)
    }

    func finish(_ result: Result<Value, Error>) {
        let callback = lock.withLock { takeContinuation() }
        callback?.resume(with: result)
    }

    private func takeContinuation() -> CheckedContinuation<Value, Error>? {
        defer { continuation = nil }
        return continuation
    }
}

private enum AssistSelectionTiming {
    private static let signposter = OSSignposter(subsystem: Bundle.main.bundleIdentifier ?? "vorssaint",
                                                 category: "AssistSelection")

    static func begin(_ name: StaticString) -> OSSignpostIntervalState? {
        guard signposter.isEnabled else { return nil }
        return signposter.beginInterval(name, id: signposter.makeSignpostID())
    }

    static func end(_ name: StaticString, _ state: OSSignpostIntervalState?) {
        if let state { signposter.endInterval(name, state) }
    }
}
