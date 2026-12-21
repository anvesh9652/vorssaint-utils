// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import ApplicationServices
import Carbon.HIToolbox

struct AssistSelectionFocus {
    let element: AXUIElement
    let windowScoped: Bool
    // A window-scoped Copy is only useful while its reported focus stays put.
    let rawFocus: AXUIElement?
    let editable: Bool
    let range: NSRange?
    let value: String?
    let selection: String?
    var selectionSource: AXUIElement?
}

/// Every remote AX message uses the time remaining in this operation's
/// budget. Never set a timeout on the process-wide AX system element.
struct AssistSelectionAccessibility {
    let app: NSRunningApplication
    let deadline: TimeInterval
    let checkOperation: () throws -> Void
    private let application: AXUIElement

    init(app: NSRunningApplication, time: TimeInterval, check: @escaping () throws -> Void) {
        self.app = app
        deadline = ProcessInfo.processInfo.systemUptime + time
        checkOperation = check
        application = AXUIElementCreateApplication(app.processIdentifier)
    }

    func check() throws {
        try checkOperation()
        guard ProcessInfo.processInfo.systemUptime < deadline else { throw AssistSelectionError.timedOut }
    }

    func requireFrontmost() throws {
        try check()
        guard !AssistAccessGate.shared.blocked, AXIsProcessTrusted() else { throw AssistSelectionError.permission }
        guard !IsSecureEventInputEnabled() else { throw AssistSelectionError.protected }
        guard !app.isTerminated, app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
              NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier else {
            throw AssistSelectionError.changed
        }
    }

    // Chromium defers enabling its accessibility tree after a request.
    // Keep this slower first-use retry out of the normal native path.
    static func usesChromium(_ app: NSRunningApplication) -> Bool {
        // Teams can load its web runtime outside Contents/Frameworks.
        if ["com.microsoft.teams2", "com.microsoft.teams"].contains(app.bundleIdentifier ?? "") { return true }
        guard let frameworks = app.bundleURL?.appendingPathComponent("Contents/Frameworks") else { return false }
        let names = (try? FileManager.default.contentsOfDirectory(atPath: frameworks.path)) ?? []
        return names.contains { name in
            AssistSelectionRules.chromiumFramework(name) {
                let framework = frameworks.appendingPathComponent(name)
                return ["Libraries", "Versions/Current/Libraries"].contains { folder in
                    FileManager.default.fileExists(atPath: framework
                        .appendingPathComponent(folder + "/libvk_swiftshader.dylib").path)
                }
            }
        }
    }

    private func needsEditor(_ field: AXUIElement?, browser: Bool) -> Bool {
        guard let field else { return true }
        // Chromium can initially report a placeholder instead of the editor.
        guard browser else { return false }
        if let span = range(field), span.length > 0 || (value(field, originalCaret: span)?.isEmpty == false) {
            return false
        }
        if let selected = selectedText(field, range: nil, value: nil) {
            if !selected.isEmpty || value(field)?.isEmpty == false { return false }
        }
        return true
    }

    func discover() throws -> AssistSelectionFocus {
        guard !AssistAccessGate.shared.blocked, AXIsProcessTrusted() else { throw AssistSelectionError.permission }
        try requireFrontmost()
        var raw = focusedElement()
        try checkProtected(raw)
        var field = control(from: raw)
        if let selection = try containerSelection(raw, field: field) { return selection }
        let browser = (field.map { range($0) == nil || value($0)?.isEmpty != false } ?? true) && Self.usesChromium(app)
        if needsEditor(field, browser: browser) {
            _ = set(application, "AXManualAccessibility", kCFBooleanTrue)
            if browser { _ = set(application, "AXEnhancedUserInterface", kCFBooleanTrue) }
            let start = ProcessInfo.processInfo.systemUptime
            // An Electron editor may publish a zero-length range before it
            // populates the value. Stop waiting as soon as either becomes usable.
            let pendingTree = field.flatMap { range($0) } == nil
            let retryUntil = min(deadline, start + (browser ? (pendingTree ? 2.55 : 1.1) : 0.22))
            while needsEditor(field, browser: browser), ProcessInfo.processInfo.systemUptime < retryUntil {
                try requireFrontmost()
                Thread.sleep(forTimeInterval: ProcessInfo.processInfo.systemUptime - start < 0.2 ? 0.015 : 0.075)
                raw = focusedElement()
                try checkProtected(raw)
                field = control(from: raw)
                if let selection = try containerSelection(raw, field: field) { return selection }
            }
        }
        if field == nil, let root = raw ?? element(application, kAXFocusedWindowAttribute) {
            field = focusedDescendant(of: root)
        }
        if let field {
            return try describe(field, rawFocus: raw)
        }
        try requireFrontmost()
        guard !IsSecureEventInputEnabled() else { throw AssistSelectionError.protected }
        guard let window = element(application, kAXFocusedWindowAttribute) else {
            try check()
            throw AssistSelectionError.unsupported
        }
        // Browser pages may grant a selection through text markers on their
        // focused web area, while withholding an editable field.
        let selection = raw.flatMap { selectedText($0, range: range($0), value: nil) }
        return AssistSelectionFocus(element: window, windowScoped: true, rawFocus: raw,
                                editable: false, range: nil, value: nil, selection: selection)
    }

    // Browsers often focus a link or a text leaf while publishing the
    // selection only on the enclosing document. Never copy its whole value.
    private func containerSelection(_ raw: AXUIElement?, field: AXUIElement?) throws -> AssistSelectionFocus? {
        if field == nil, let direct = try readOnlySelection(raw) { return direct }
        guard let raw, field == nil || sameElement(field, raw),
              let role = attribute(raw, kAXRoleAttribute) as? String,
              ["AXStaticText", "AXLink", "AXGroup", "AXParagraph", "AXHeading"].contains(role) else { return nil }
        let until = min(deadline, ProcessInfo.processInfo.systemUptime + 0.10)
        var node = raw
        for _ in 0..<16 {
            guard ProcessInfo.processInfo.systemUptime < until else { break }
            let state = values(node, [kAXRoleAttribute, kAXIsEditableAttribute, "AXEditable", "AXEditableAncestor"])
            guard let role = state[kAXRoleAttribute] as? String,
                  ![kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole, kAXWindowRole, kAXApplicationRole].contains(role),
                  state[kAXIsEditableAttribute] as? Bool != true, state["AXEditable"] as? Bool != true,
                  Self.asElement(state["AXEditableAncestor"]) == nil else { break }
            try checkProtected(node)
            if role == "AXWebArea" {
                return try readOnlySelection(node, reportedFocus: raw)
            }
            guard let parent = element(node, kAXParentAttribute) else { break }
            node = parent
        }
        return nil
    }

    // A viewer, web area or other focused container can expose a selection
    // without ever exposing an editor. Never use the container as a paste target.
    private func readOnlySelection(_ raw: AXUIElement?, reportedFocus: AXUIElement? = nil) throws -> AssistSelectionFocus? {
        guard let raw else { return nil }
        let span = range(raw)
        guard let text = selectedText(raw, range: span, value: nil), !text.isEmpty else { return nil }
        if let ranges = attribute(raw, kAXSelectedTextRangesAttribute) as? [AXValue], ranges.count > 1 {
            throw AssistSelectionError.multipleSelections
        }
        guard let window = element(application, kAXFocusedWindowAttribute) else { return nil }
        return AssistSelectionFocus(element: window, windowScoped: true, rawFocus: reportedFocus ?? raw,
                                    editable: false, range: nil, value: nil, selection: text, selectionSource: raw)
    }

    /// Re-read the original app's focus. Never switch to or refocus a field
    /// that the user has since left.
    func verify(_ focus: AssistSelectionFocus, unchanged: Bool) throws {
        try requireFrontmost()
        let raw = focusedElement()
        try checkProtected(raw)
        if focus.windowScoped {
            guard !IsSecureEventInputEnabled() else { throw AssistSelectionError.protected }
            guard sameElement(raw, focus.rawFocus),
                  sameElement(element(application, kAXFocusedWindowAttribute), focus.element) else {
                try check()
                throw AssistSelectionError.changed
            }
        } else {
            var current = control(from: raw)
            if current == nil, let root = raw ?? element(application, kAXFocusedWindowAttribute) {
                // If the app reports a container again, resolve its focused
                // child again, without trusting a previously focused flag.
                current = focusedDescendant(of: root)
            }
            guard sameElement(current, focus.element) else {
                try check()
                throw AssistSelectionError.changed
            }
            try checkProtected(current)
            if unchanged {
                guard range(focus.element) == focus.range,
                      AssistSelectionRules.sameText(value(focus.element, originalCaret: focus.editable ? focus.range : nil), focus.value) else {
                    try check()
                    throw AssistSelectionError.changed
                }
            }
        }
        try requireFrontmost()
    }

    func describe(_ field: AXUIElement, rawFocus: AXUIElement?) throws -> AssistSelectionFocus {
        try checkProtected(field)
        let attributes = values(field, [
            kAXRoleAttribute, kAXSelectedTextRangesAttribute, kAXSelectedTextRangeAttribute,
            kAXValueAttribute, kAXSelectedTextAttribute, kAXIsEditableAttribute,
            "AXEditable", "AXEditableAncestor",
        ])
        if let ranges = attributes[kAXSelectedTextRangesAttribute] as? [AXValue], ranges.count > 1 {
            throw AssistSelectionError.multipleSelections
        }
        let role = attributes[kAXRoleAttribute] as? String ?? ""
        let reportedEditable = attributes[kAXIsEditableAttribute] as? Bool
            ?? attributes["AXEditable"] as? Bool
        let range = Self.range(attributes[kAXSelectedTextRangeAttribute])
            ?? Self.singleRange(attributes[kAXSelectedTextRangesAttribute])
        let editable = AssistSelectionRules.editable(
            role: role, reported: reportedEditable,
            valueSettable: reportedEditable == nil && (isSettable(field, kAXValueAttribute)
                || isSettable(field, kAXSelectedTextAttribute)),
            rangeSettable: reportedEditable == nil && isSettable(field, kAXSelectedTextRangeAttribute),
            editableAncestor: sameElement(Self.asElement(attributes["AXEditableAncestor"]), field))
        let value = fieldText(attributes[kAXValueAttribute] as? String, field: field,
                              caret: editable ? range : nil)
        let selection = selection(on: field, range: range, value: value,
                                  direct: attributes[kAXSelectedTextAttribute] as? String)
        try check()
        return AssistSelectionFocus(element: field, windowScoped: false, rawFocus: rawFocus,
                                editable: editable, range: range, value: value, selection: selection)
    }

    func rangeLessCapture(_ focus: AssistSelectionFocus) throws -> AssistSelectionRules.CaptureDecision {
        guard let field = focus.windowScoped ? focus.rawFocus : focus.element,
              let role = attribute(field, kAXRoleAttribute) as? String else { return .noSelection }
        try checkProtected(field)
        if let ranges = attribute(field, kAXSelectedTextRangesAttribute) as? [AXValue], ranges.count > 1 {
            throw AssistSelectionError.multipleSelections
        }
        let length = attribute(field, "AXSelectedTextMarkerRange").flatMap {
            parameterized(field, "AXLengthForTextMarkerRange", $0) as? Int
        }
        return AssistSelectionRules.rangeLessCapture(role: role, editable: focus.editable,
            selection: focus.selection, value: focus.value, markerLength: length)
    }

    func range(_ field: AXUIElement) -> NSRange? {
        Self.range(attribute(field, kAXSelectedTextRangeAttribute))
            ?? Self.singleRange(attribute(field, kAXSelectedTextRangesAttribute))
    }

    private static func singleRange(_ raw: CFTypeRef?) -> NSRange? {
        guard let ranges = raw as? [CFTypeRef], ranges.count == 1 else { return nil }
        return range(ranges.first)
    }

    // Some editors expose a character count and AXStringForRange without AXValue.
    // Only request the entire string for a confirmed caret, with a bounded read.
    private func textForCaret(_ field: AXUIElement, range: NSRange?) -> String? {
        guard let range, range.length == 0,
              let count = attribute(field, kAXNumberOfCharactersAttribute) as? Int,
              count > 0, count <= 1_000_000, range.location <= count else { return nil }
        var span = CFRange(location: 0, length: count)
        guard let parameter = AXValueCreate(.cfRange, &span) else { return nil }
        let plain = parameterized(field, kAXStringForRangeParameterizedAttribute, parameter) as? String
        let text = plain ?? (parameterized(field, kAXAttributedStringForRangeParameterizedAttribute, parameter) as? NSAttributedString)?.string
        guard let text, text.utf16.count == count else { return nil }
        return text
    }

    private func fieldText(_ value: String?, field: AXUIElement, caret: NSRange?) -> String? {
        if let value, !value.isEmpty { return value }
        return textForCaret(field, range: caret) ?? value
    }

    func value(_ field: AXUIElement, originalCaret: NSRange? = nil) -> String? {
        fieldText(attribute(field, kAXValueAttribute) as? String, field: field, caret: originalCaret)
    }

    func indexedText(_ visible: String, field: AXUIElement) -> String {
        AssistSelectionRules.indexedText(visible) { length in
            var span = CFRange(location: 0, length: length)
            guard let parameter = AXValueCreate(.cfRange, &span) else { return nil }
            return parameterized(field, kAXStringForRangeParameterizedAttribute, parameter) as? String
        }
    }

    func formattedSelection(_ field: AXUIElement, text: String, range: NSRange?, value: String?) -> String {
        var result = text
        if let range, range.length > 0 {
            if let value {
                result = AssistSelectionRules.preservingLines(result, from: AssistSelectionRules.substring(value, range: range))
            }
            var span = CFRange(location: range.location, length: range.length)
            if let parameter = AXValueCreate(.cfRange, &span),
               let rich = parameterized(field, kAXAttributedStringForRangeParameterizedAttribute, parameter) as? NSAttributedString {
                result = AssistSelectionRules.preservingLines(result, from: rich.string)
            }
        }
        if let marker = attribute(field, "AXSelectedTextMarkerRange"),
           let rich = parameterized(field, "AXAttributedStringForTextMarkerRange", marker) as? NSAttributedString {
            result = AssistSelectionRules.preservingLines(result, from: rich.string)
        }
        return result
    }

    func selectedText(_ field: AXUIElement, range: NSRange?, value: String?) -> String? {
        selection(on: field, range: range, value: value,
                  direct: attribute(field, kAXSelectedTextAttribute) as? String)
    }

    private func selection(on field: AXUIElement, range: NSRange?, value: String?,
                           direct: String?) -> String? {
        if let direct, !direct.isEmpty { return direct }
        if let range, range.length > 0 {
            var cfRange = CFRange(location: range.location, length: range.length)
            if let parameter = AXValueCreate(.cfRange, &cfRange),
               let selected = parameterized(field, kAXStringForRangeParameterizedAttribute, parameter) as? String,
               !selected.isEmpty {
                return selected
            }
            if let value, let selected = AssistSelectionRules.substring(value, range: range), !selected.isEmpty {
                return selected
            }
        }
        if range == nil || attribute(field, kAXRoleAttribute) as? String == "AXWebArea",
           let marker = attribute(field, "AXSelectedTextMarkerRange") {
            if let text = parameterized(field, "AXStringForTextMarkerRange", marker) as? String, !text.isEmpty {
                return text
            }
            if let rich = parameterized(field, "AXAttributedStringForTextMarkerRange", marker) as? NSAttributedString,
               rich.length > 0 { return rich.string }
        }
        return range?.length == 0 || range == nil ? direct : nil
    }

    func setRange(_ range: NSRange, on element: AXUIElement) -> Bool {
        var raw = CFRange(location: range.location, length: range.length)
        guard let value = AXValueCreate(.cfRange, &raw) else { return false }
        return set(element, kAXSelectedTextRangeAttribute, value)
    }

    func menuCommand(_ character: String) -> AXUIElement? {
        guard let bar = element(application, kAXMenuBarAttribute) else { return nil }
        var pending = [(bar, 0)]
        var next = 0
        let maxNodes = 320
        while next < pending.count, next < maxNodes, (try? check()) != nil {
            let (item, depth) = pending[next]
            next += 1
            let keys = depth >= 2
                ? values(item, [kAXMenuItemCmdCharAttribute, kAXMenuItemCmdModifiersAttribute, kAXChildrenAttribute])
                : values(item, [kAXChildrenAttribute])
            if (keys[kAXMenuItemCmdCharAttribute] as? String)?.lowercased() == character,
               keys[kAXMenuItemCmdModifiersAttribute] as? Int == 0 { return item }
            if depth < 5 {
                let children = keys[kAXChildrenAttribute] as? [AXUIElement] ?? []
                pending.append(contentsOf: children.prefix(maxNodes - pending.count).map { ($0, depth + 1) })
            }
        }
        return nil
    }

    func isEnabled(_ command: AXUIElement) -> Bool {
        attribute(command, kAXEnabledAttribute) as? Bool == true
    }

    func press(_ command: AXUIElement) -> Bool {
        limit(command) && AXUIElementPerformAction(command, kAXPressAction as CFString) == .success
    }

    private func focusedElement() -> AXUIElement? {
        let raw = element(application, kAXFocusedUIElementAttribute)
        if let raw, let role = attribute(raw, kAXRoleAttribute) as? String,
           ![kAXWindowRole, kAXApplicationRole].contains(role) { return raw }
        guard let window = element(application, kAXFocusedWindowAttribute) else { return raw }
        return element(window, kAXFocusedUIElementAttribute) ?? raw
    }

    private func control(from raw: AXUIElement?) -> AXUIElement? {
        guard let raw else { return nil }
        let state = values(raw, [kAXRoleAttribute, "AXEditableAncestor", kAXIsEditableAttribute, "AXEditable"])
        if let editor = Self.asElement(state["AXEditableAncestor"]), isOwned(editor),
           isSettable(editor, kAXSelectedTextRangeAttribute) || attribute(editor, kAXIsEditableAttribute) as? Bool == true
            || attribute(editor, "AXEditable") as? Bool == true {
            return editor
        }
        if (state[kAXIsEditableAttribute] as? Bool ?? state["AXEditable"] as? Bool) == true,
           state[kAXRoleAttribute] as? String == "AXGroup" || isSettable(raw, kAXSelectedTextRangeAttribute) { return raw }
        // A browser may put focus on a text leaf or a formatting run.
        // Climb only within this process and stop at the web document.
        if let role = state[kAXRoleAttribute] as? String,
           ["AXStaticText", "AXGroup", "AXLink", "AXParagraph"].contains(role) {
            var node = raw
            for _ in 0..<8 {
                guard let parent = element(node, kAXParentAttribute),
                      let parentRole = attribute(parent, kAXRoleAttribute) as? String,
                      !["AXWebArea", kAXWindowRole, kAXApplicationRole].contains(parentRole) else { break }
                if [kAXTextAreaRole, kAXTextFieldRole, kAXComboBoxRole].contains(parentRole),
                   isSettable(parent, kAXSelectedTextRangeAttribute) { return parent }
                node = parent
            }
        }
        guard let role = state[kAXRoleAttribute] as? String,
              !["AXGroup", "AXWebArea", kAXWindowRole, kAXApplicationRole].contains(role) else { return nil }
        return raw
    }

    private func focusedDescendant(of root: AXUIElement) -> AXUIElement? {
        let until = min(deadline, ProcessInfo.processInfo.systemUptime + 0.12)
        let candidate = AssistSelectionRules.focusedDescendant(of: root,
            children: { attribute($0, kAXChildrenAttribute) as? [AXUIElement] ?? [] },
            isFocused: {
                guard attribute($0, kAXFocusedAttribute) as? Bool == true else { return false }
                let role = attribute($0, kAXRoleAttribute) as? String
                return [kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole].contains(role ?? "")
                    || (role == "AXGroup" && control(from: $0) != nil)
            },
            continueSearching: { ProcessInfo.processInfo.systemUptime < until && (try? check()) != nil })
        return control(from: candidate)
    }

    private func checkProtected(_ field: AXUIElement?) throws {
        guard let field else { return }
        let state = values(field, [kAXSubroleAttribute, "AXProtectedContent"])
        if (state[kAXSubroleAttribute] as? String) == "AXSecureTextField"
            || (state["AXProtectedContent"] as? Bool) == true {
            throw AssistSelectionError.protected
        }
        try check()
    }

    private func limit(_ element: AXUIElement) -> Bool {
        guard (try? checkOperation()) != nil else { return false }
        let left = deadline - ProcessInfo.processInfo.systemUptime
        guard left > 0 else { return false }
        return AXUIElementSetMessagingTimeout(element, Float(min(left, 0.14))) == .success
    }

    private func values(_ element: AXUIElement, _ names: [String]) -> [String: CFTypeRef] {
        guard limit(element) else { return [:] }
        var raw: CFArray?
        if AXUIElementCopyMultipleAttributeValues(element, names as CFArray, [], &raw) == .success,
           let values = raw as? [CFTypeRef], values.count == names.count {
            return Dictionary(uniqueKeysWithValues: zip(names, values))
        }
        return names.reduce(into: [:]) { $0[$1] = attribute(element, $1) }
    }

    private func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        guard limit(element) else { return nil }
        var raw: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &raw) == .success ? raw : nil
    }

    private func parameterized(_ element: AXUIElement, _ name: String,
                               _ parameter: CFTypeRef) -> CFTypeRef? {
        guard limit(element) else { return nil }
        var raw: CFTypeRef?
        return AXUIElementCopyParameterizedAttributeValue(element, name as CFString, parameter, &raw)
            == .success ? raw : nil
    }

    private func set(_ element: AXUIElement, _ name: String, _ value: CFTypeRef) -> Bool {
        limit(element) && AXUIElementSetAttributeValue(element, name as CFString, value) == .success
    }

    private func isSettable(_ element: AXUIElement, _ name: String) -> Bool {
        guard limit(element) else { return false }
        var writable = DarwinBoolean(false)
        return AXUIElementIsAttributeSettable(element, name as CFString, &writable)
            == .success && writable.boolValue
    }

    private func element(_ parent: AXUIElement, _ name: String) -> AXUIElement? {
        guard let element = Self.asElement(attribute(parent, name)), isOwned(element) else { return nil }
        return element
    }

    private func isOwned(_ element: AXUIElement) -> Bool {
        var owner: pid_t = 0
        return AXUIElementGetPid(element, &owner) == .success && owner == app.processIdentifier
    }

    private static func asElement(_ raw: CFTypeRef?) -> AXUIElement? {
        guard let raw, CFGetTypeID(raw) == AXUIElementGetTypeID() else { return nil }
        return (raw as! AXUIElement)
    }

    private func sameElement(_ left: AXUIElement?, _ right: AXUIElement?) -> Bool {
        switch (left, right) {
        case (nil, nil): return true
        case let (left?, right?): return CFEqual(left, right)
        default: return false
        }
    }

    private static func range(_ raw: CFTypeRef?) -> NSRange? {
        guard let raw, CFGetTypeID(raw) == AXValueGetTypeID() else { return nil }
        var result = CFRange()
        guard AXValueGetValue(raw as! AXValue, .cfRange, &result), result.location >= 0, result.location != NSNotFound,
              result.length >= 0, result.length <= Int.max - result.location else { return nil }
        return NSRange(location: result.location, length: result.length)
    }
}
