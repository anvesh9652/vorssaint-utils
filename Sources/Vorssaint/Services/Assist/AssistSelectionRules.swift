// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// A successful reset must be followed by a negative observation before
/// accepting another positive result. Discard probes begun before revocation.
final class AssistAccessGate: @unchecked Sendable {
    static let shared = AssistAccessGate()
    private let lock = NSLock()
    private var generation = 0
    private var resetting = false
    private var awaitingDenial = false
    private var denied = false

    var ticket: Int { lock.withLock { generation } }
    var blocked: Bool { lock.withLock { resetting || awaitingDenial || denied } }
    var waitingForReset: Bool { lock.withLock { awaitingDenial } }

    func beginReset() {
        lock.withLock {
            generation += 1
            resetting = true
        }
    }

    func finishReset(success: Bool) {
        lock.withLock {
            generation += 1
            resetting = false
            if success { awaitingDenial = true }
        }
    }

    @discardableResult
    func observe(_ granted: Bool, ticket: Int) -> Bool {
        lock.withLock {
            guard !resetting, ticket == generation else { return false }
            if !granted {
                if !denied || awaitingDenial { generation += 1 }
                awaitingDenial = false
                denied = true
            } else if !awaitingDenial {
                denied = false
            }
            return !denied && !awaitingDenial
        }
    }
}

enum AssistSelectionRules {
    static func chromiumFramework(_ name: String, hasSwiftShader: () -> Bool) -> Bool {
        guard name.hasSuffix(".framework") else { return false }
        if name.hasSuffix(" Framework.framework"),
           ["Electron", "Codex", "Chrome", "Chromium", "Brave", "Edge", "Arc", "Vivaldi", "Opera"]
            .contains(where: name.contains) { return true }
        // Embedded Chromium distributions often rebrand the engine framework.
        return hasSwiftShader()
    }

    enum CaptureDecision: Equatable {
        case selection(String)
        case field(String)
        case noSelection
        case copy
        case conflictingSelection
    }

    // Some web views flatten block boundaries in AXSelectedText. Never pull
    // additional words into a preset when recovering the original line breaks.
    static func preservingLines(_ text: String, from candidate: String?) -> String {
        guard let candidate, candidate != text,
              candidate.filter(\.isNewline).count > text.filter(\.isNewline).count,
              candidate.filter({ !$0.isWhitespace }) == text.filter({ !$0.isWhitespace }) else { return text }
        return candidate
    }

    static func needsLayoutCopy(_ text: String) -> Bool {
        if text.contains("•") && text.range(of: #"\S[ \t]*•[ \t]+"#, options: .regularExpression) != nil { return true }
        return !text.contains(where: \.isNewline) && text.utf8.count >= 64
    }

    /// Chromium can put list markers in AXSelectedText but omit them from
    /// plain Copy. Reinsert only markers anchored at matching line starts.
    static func selectionLayout(_ text: String, copied: String?) -> String {
        if let copied, copied.contains(where: \.isNewline) {
            let restored = preservingLines(text, from: copied)
            if restored != text { return restored }
            if text.contains("•"), !copied.contains("•") {
                var remaining = text.filter { !$0.isWhitespace }[...]
                var lines = [String]()
                for row in copied.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
                    let content = row.filter { !$0.isWhitespace }
                    let bullet = !content.isEmpty && remaining.first == "•"
                    if bullet { remaining.removeFirst() }
                    guard remaining.hasPrefix(content) else { break }
                    remaining = remaining.dropFirst(content.count)
                    lines.append((bullet ? "• " : "") + row)
                }
                if remaining.isEmpty {
                    let rebuilt = preservingLines(text, from: lines.joined(separator: "\n"))
                    if rebuilt != text { return rebuilt }
                }
            }
        }
        // If Copy was unavailable, split a flattened list only at explicit
        // repeated markers. Never infer paragraph boundaries from punctuation.
        guard text.filter({ $0 == "•" }).count >= 2 else { return text }
        return text.replacingOccurrences(of: #"(?<=\S)[ \t]*(?=•[ \t]+)"#, with: "\n", options: .regularExpression)
    }

    // With no numeric range, only a positive signal from the editor
    // distinguishes an empty selection from an unavailable selection.
    static func rangeLessCapture(role: String, editable: Bool, selection: String?,
                                 value: String?, markerLength: Int?) -> CaptureDecision {
        let editor = ["AXTextArea", "AXTextField", "AXComboBox"].contains(role)
            || (role == "AXGroup" && editable)
        guard editor || ["AXWebArea", "AXStaticText", "AXParagraph"].contains(role) else { return .noSelection }
        if let markerLength, markerLength > 0 { return .copy }
        if selection == "" || markerLength == 0 {
            guard editor, editable, let value, !value.isEmpty else { return .noSelection }
            return .field(value)
        }
        // No proof of a caret. A successful Copy may supply selected text,
        // but a failed Copy must never be widened to the entire value.
        return .copy
    }

    static func capture(selection: String?, range: NSRange?, editable: Bool = false, value: String? = nil) -> CaptureDecision {
        if let selection, !selection.isEmpty {
            return range?.length == 0 ? .conflictingSelection : .selection(selection)
        }
        // Missing range metadata is not proof of a caret. Never widen an
        // unreadable selection, or issue a blind Select All in an unknown app.
        guard let range else { return .noSelection }
        if range.length > 0 { return .copy }
        guard editable, let value, !value.isEmpty,
              substring(value, range: range) != nil else { return .noSelection }
        return .field(value)
    }

    // Chromium can expose paragraph breaks in AXValue but omit them from
    // AXStringForRange. Accept only a proven full span, never a guessed prefix.
    static func indexedText(_ visible: String, read: (Int) -> String?) -> String {
        guard visible.contains("\n"), visible.utf16.count <= 1_000_000 else { return visible }
        let length = visible.utf16.count
        if read(length) != nil { return visible }
        let flat = visible.replacingOccurrences(of: "\n", with: "")
        guard !flat.isEmpty else { return visible }
        var low = flat.utf16.count, high = length - 1
        while low < high {
            let middle = (low + high + 1) / 2
            if read(middle) == nil { high = middle - 1 } else { low = middle }
        }
        guard let span = read(low), span.utf16.count == low,
              sameText(span.replacingOccurrences(of: "\n", with: ""), flat),
              read(low + 1) == nil else { return visible }
        return span
    }

    static func replacementRange(original: NSRange, value: String?, input: String,
                                 wholeField: Bool) -> NSRange? {
        if wholeField {
            guard original.length == 0, !input.isEmpty, sameText(value, input) else { return nil }
            return NSRange(location: 0, length: input.utf16.count)
        }
        guard original.length > 0 else { return nil }
        if let value, !sameText(substring(value, range: original), input) { return nil }
        return original
    }

    static func editable(role: String, reported: Bool?, valueSettable: Bool,
                         rangeSettable: Bool, editableAncestor: Bool) -> Bool {
        if let reported { return reported }
        if editableAncestor && rangeSettable { return true }
        guard ["AXTextField", "AXTextArea", "AXComboBox"].contains(role) else { return false }
        return valueSettable || (role == "AXTextField" && rangeSettable)
    }

    static func substring(_ value: String, range: NSRange) -> String? {
        // AX uses UTF-16. Foundation can repair a raw split surrogate when
        // bridging the substring to Swift, which would change the input.
        let text = value as NSString
        guard range.location >= 0, range.location <= text.length,
              range.length >= 0, range.length <= text.length - range.location else { return nil }
        let end = range.location + range.length
        let lowSurrogates: ClosedRange<unichar> = 0xDC00...0xDFFF
        guard range.location == text.length || !lowSurrogates.contains(text.character(at: range.location)),
              end == text.length || !lowSurrogates.contains(text.character(at: end)) else { return nil }
        return text.substring(with: range)
    }

    static func sameText(_ left: String?, _ right: String?) -> Bool {
        switch (left, right) {
        case (nil, nil): return true
        case (var left?, var right?):
            return left.withUTF8 { leftBytes in
                right.withUTF8 { rightBytes in
                    guard leftBytes.count == rightBytes.count else { return false }
                    guard let leftStart = leftBytes.baseAddress, let rightStart = rightBytes.baseAddress else {
                        return leftBytes.isEmpty
                    }
                    return memcmp(leftStart, rightStart, leftBytes.count) == 0
                }
            }
        default: return false
        }
    }

    static func selectedCopyIsOwned(before: Int, after: Int, source: String?, bundleID: String?) -> Bool {
        guard after > before, after - before == 1 else { return false }
        if let source, let bundleID { return source == bundleID }
        return true
    }

    static func focusedDescendant<Element>(
        of root: Element, maxNodes: Int = 128, maxDepth: Int = 10,
        children: (Element) -> [Element], isFocused: (Element) -> Bool,
        continueSearching: () -> Bool
    ) -> Element? {
        var pending = [(root, 0)]
        var next = 0
        while next < pending.count, next < maxNodes, continueSearching() {
            let (element, depth) = pending[next]
            next += 1
            if isFocused(element) { return element }
            if depth < maxDepth {
                pending.append(contentsOf: children(element).prefix(maxNodes - pending.count)
                    .map { ($0, depth + 1) })
            }
        }
        return nil
    }
}

enum AssistSelectionError: LocalizedError {
    case permission
    case changed
    case protected
    case multipleSelections
    case unsupported
    case empty
    case clipboard
    case timedOut
    case cannotPaste

    var errorDescription: String? {
        switch self {
        case .permission:
            return "Allow this app in System Settings → Privacy & Security → Accessibility to use Assist."
        case .changed:
            return "The active app, text field, or selection changed. Run the action again on the intended text."
        case .protected:
            return "Assist cannot read protected text."
        case .multipleSelections:
            return "Select one contiguous range and try again."
        case .unsupported:
            return "The app did not expose the text. Select it explicitly or enter it manually."
        case .empty:
            return "No editable text found. Click inside a text field or select text and try again."
        case .clipboard:
            return "Assist could not preserve or verify the clipboard. Try again or copy the text manually."
        case .timedOut:
            return "The target app or clipboard did not respond in time. Try again."
        case .cannotPaste:
            return "Assist could not verify that this field can be replaced safely. Copy the result to paste it manually."
        }
    }
}
