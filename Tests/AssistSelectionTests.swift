// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit

func runAssistSelectionTests(_ suite: TestSuite) {
    for name in ["Codex Framework.framework", "Electron Framework.framework", "Google Chrome Framework.framework"] {
        suite.expect(AssistSelectionRules.chromiumFramework(name, hasSwiftShader: { false }),
                     "Enable delayed accessibility for " + name)
    }
    suite.expect(AssistSelectionRules.chromiumFramework("Custom.framework", hasSwiftShader: { true }),
                 "Recognize rebranded Chromium frameworks")
    suite.expect(!AssistSelectionRules.chromiumFramework("Sparkle.framework", hasSwiftShader: { false }),
                 "Avoid Chromium retries for native apps")
    let flat = "Fixed and installed.• Preview appears.• Extra text stays separate.All tests passed."
    let layout = "Fixed and installed.\n\n• Preview appears.\n• Extra text stays separate.\n\nAll tests passed."
    suite.expect(AssistSelectionRules.needsLayoutCopy(flat) && !AssistSelectionRules.needsLayoutCopy(layout),
                 "Only flattened lists require layout recovery")
    suite.expect(AssistSelectionRules.selectionLayout(flat, copied: layout) == layout,
                 "Recover intro, list and closing paragraph from Copy")
    suite.expect(AssistSelectionRules.selectionLayout(flat, copied: layout.replacingOccurrences(of: "• ", with: "")) == layout,
                 "Restore list markers omitted by a browser's plain-text Copy")
    let splitList = "Fixed and installed.\n• Preview appears.\n• Extra text stays separate.All tests passed."
    suite.expect(AssistSelectionRules.selectionLayout(flat, copied: nil) == splitList,
                 "Keep explicit bullet boundaries even without Copy")
    suite.expect(AssistSelectionRules.selectionLayout(flat, copied: "Unselected\n" + layout) == splitList,
                 "Never pull unselected words into Chat")
    suite.expect(AssistSelectionRules.selectionLayout("A • B", copied: nil) == "A • B",
                 "Do not guess list structure from a single separator")
    let code = "func f() {\n    print(42)\n}\n"
    suite.expect(AssistSelectionRules.selectionLayout("func f() {print(42)}", copied: code) == code,
                 "Keep indentation and trailing line breaks")
    let paragraphs = "Alpha beta\nGamma"
    let indexed = "Alpha betaGamma"
    suite.expect(AssistSelectionRules.indexedText(paragraphs) { $0 == 15 ? indexed : nil } == indexed,
                 "Chromium paragraph separators can be absent from the indexed text")
    suite.expect(AssistSelectionRules.indexedText(paragraphs) { _ in nil } == paragraphs,
                 "No guessed range when range queries fail")
    suite.expect(AssistSelectionRules.indexedText(paragraphs) { $0 == 15 ? "Other betaGamma" : nil } == paragraphs,
                 "Refuse a different indexed draft")
    let gate = AssistAccessGate()
    let originalGrant = gate.ticket
    gate.beginReset()
    suite.expect(gate.blocked && !gate.observe(true, ticket: gate.ticket), "Reset immediately blocks actions")
    gate.finishReset(success: true)
    suite.expect(!gate.observe(true, ticket: originalGrant), "Reject pre-reset probes")
    let stale = gate.ticket
    suite.expect(!gate.observe(true, ticket: stale), "A stale positive after reset is not a new grant")
    suite.expect(!gate.observe(false, ticket: stale) && gate.blocked, "Revocation stays blocked")
    suite.expect(!gate.observe(true, ticket: stale), "Late positive cannot undo revocation")
    suite.expect(gate.observe(true, ticket: gate.ticket) && !gate.blocked, "Allow a verified regrant")
    suite.expect(!gate.observe(false, ticket: gate.ticket) && gate.blocked, "External denial blocks actions")
    let caret = NSRange(location: 2, length: 0)
    let selected = NSRange(location: 0, length: 5)

    suite.expect(AssistSelectionRules.capture(selection: "hello", range: selected) == .selection("hello"),
                 "Read a selected range")
    suite.expect(AssistSelectionRules.capture(selection: "", range: caret) == .noSelection,
                 "A caret in a read-only field never selects the field")
    suite.expect(AssistSelectionRules.capture(selection: nil, range: nil) == .noSelection,
                 "Never copy from an unknown selection")
    suite.expect(AssistSelectionRules.capture(selection: nil, range: selected) == .copy,
                 "An inaccessible but nonempty range permits a guarded copy")
    suite.expect(AssistSelectionRules.capture(selection: "hello", range: caret) == .conflictingSelection,
                 "Reject conflicting input")
    suite.expect(AssistSelectionRules.capture(selection: "page", range: nil) == .selection("page"),
                 "Read-only web selections can still be previewed")
    let original = "Hi 🪴   a\nB"
    let whole = NSRange(location: 0, length: original.utf16.count)
    let emoji = NSRange(location: 3, length: 2)
    for location in [0, 2, original.utf16.count] {
        let cursor = NSRange(location: location, length: 0)
        suite.expect(AssistSelectionRules.capture(selection: nil, range: cursor, editable: true,
                                                   value: original) == .field(original), "Use the entire editable control")
        suite.expect(AssistSelectionRules.replacementRange(original: cursor, value: original, input: original,
                                                           wholeField: true) == whole, "Replace the whole UTF-16 range")
    }
    suite.expect(AssistSelectionRules.capture(selection: "🪴", range: emoji, editable: true,
                                               value: original) == .selection("🪴"), "Selection always wins")
    suite.expect(AssistSelectionRules.replacementRange(original: emoji, value: original, input: "🪴",
                                                       wholeField: false) == emoji, "Replace only highlighted bytes")
    suite.expect(AssistSelectionRules.replacementRange(original: emoji, value: original, input: original,
                                                       wholeField: true) == nil, "Never expand a selection")
    suite.expect(AssistSelectionRules.replacementRange(original: caret, value: original + "!", input: original,
                                                       wholeField: true) == nil, "Reject stale field contents")
    suite.expect(AssistSelectionRules.capture(selection: nil, range: nil, editable: true,
                                               value: original) == .noSelection, "Unknown is not a caret")
    suite.expect(AssistSelectionRules.capture(selection: nil, range: emoji, editable: true,
                                               value: original) == .copy, "Unreadable selection never widens")
    suite.expect(AssistSelectionRules.capture(selection: "", range: caret, editable: false,
                                               value: original) == .noSelection, "Never read a full static page")
    suite.expect(AssistSelectionRules.capture(selection: "", range: caret, editable: true,
                                               value: "") == .noSelection, "Ignore empty editors")
    func missingRange(_ role: String, _ editable: Bool, _ selection: String?, _ marker: Int?) -> AssistSelectionRules.CaptureDecision {
        AssistSelectionRules.rangeLessCapture(role: role, editable: editable, selection: selection,
                                              value: original, markerLength: marker)
    }
    suite.expect(missingRange("AXTextArea", true, "", nil) == .field(original), "Empty editor selection without a range")
    suite.expect(missingRange("AXGroup", true, nil, 0) == .field(original), "Collapsed web marker identifies a caret")
    suite.expect(missingRange("AXTextField", true, "", 5) == .copy, "A positive marker wins over an empty AX string")
    suite.expect(missingRange("AXTextArea", true, nil, nil) == .copy, "Never widen an unavailable selection")
    suite.expect(missingRange("AXWebArea", false, nil, nil) == .copy, "Allow selected page text via Copy")
    suite.expect(missingRange("AXWebArea", false, "", 0) == .noSelection, "No page capture at a collapsed marker")
    suite.expect(missingRange("AXButton", false, nil, nil) == .noSelection, "No Copy from unrelated controls")
    suite.expect(missingRange("AXTextArea", false, "", nil) == .noSelection, "No whole read-only field")
    suite.expect(!AssistSelectionRules.editable(role: "AXTextArea", reported: nil, valueSettable: false,
                                           rangeSettable: true, editableAncestor: false),
                 "A selection range alone does not make terminal scrollback editable")
    suite.expect(!AssistSelectionRules.editable(role: "AXTextArea", reported: false, valueSettable: true,
                                           rangeSettable: true, editableAncestor: true),
                 "Explicit read-only state defeats inferred editability")
    suite.expect(AssistSelectionRules.editable(role: "AXGroup", reported: nil, valueSettable: false,
                                          rangeSettable: true, editableAncestor: true),
                 "A rich editor identified as its own editable ancestor permits editing")
    suite.expect(AssistSelectionRules.substring("a😀b", range: NSRange(location: 1, length: 2)) == "😀",
                 "AX ranges count Unicode UTF-16 code units")
    suite.expect(AssistSelectionRules.substring("a😀b", range: NSRange(location: 1, length: 1)) == nil,
                 "An invalid surrogate split never creates lossy input")
    suite.expect(!AssistSelectionRules.sameText("é", "e\u{0301}"),
                 "Text equivalence for paste also distinguishes changed UTF-16 representations")
    suite.expect(AssistSelectionRules.sameText("  text\n", "  text\n"),
                 "Whitespace and newlines are preserved exactly")
    suite.expect(AssistSelectionRules.selectedCopyIsOwned(before: 50, after: 51, source: nil, bundleID: nil),
                 "A fresh copy can carry bytes identical to the prior pasteboard")
    suite.expect(!AssistSelectionRules.selectedCopyIsOwned(before: 50, after: 50, source: nil, bundleID: nil),
                 "Reading unchanged pasteboard bytes cannot stand in for Copy")
    suite.expect(!AssistSelectionRules.selectedCopyIsOwned(before: 50, after: 52, source: nil, bundleID: nil),
                 "Multiple writes during Copy are ambiguous")
    suite.expect(!AssistSelectionRules.selectedCopyIsOwned(before: 50, after: 51, source: "other", bundleID: "editor"),
                 "A different pasteboard source is never accepted")

    let children = ["window": ["unfocused", "group"], "group": ["editor"]]
    let found = AssistSelectionRules.focusedDescendant(of: "window", children: { children[$0] ?? [] },
                                                  isFocused: { $0 == "editor" }, continueSearching: { true })
    suite.expect(found == "editor", "A container can resolve its explicitly focused descendant")
    let ambiguous = AssistSelectionRules.focusedDescendant(of: "window", children: { children[$0] ?? [] },
                                                      isFocused: { _ in false }, continueSearching: { true })
    suite.expect(ambiguous == nil, "The first text field is never picked without explicit focus")
    let bounded = AssistSelectionRules.focusedDescendant(of: "window", maxNodes: 3, maxDepth: 2,
        children: { children[$0] ?? [] }, isFocused: { $0 == "editor" }, continueSearching: { true })
    suite.expect(bounded == nil, "Focus discovery obeys the node budget")
    let cancelled = AssistSelectionRules.focusedDescendant(of: "window", children: { children[$0] ?? [] },
        isFocused: { $0 == "editor" }, continueSearching: { false })
    suite.expect(cancelled == nil, "Cancelled focus discovery stops before inspecting the tree")

    testAssistSelectionPasteboard(suite)
}

private func testAssistSelectionPasteboard(_ suite: TestSuite) {
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    let custom = NSPasteboard.PasteboardType("test.vorssaint.assist.custom")
    let first = NSPasteboardItem()
    first.setString("line\n😀", forType: .string)
    first.setData(Data([7, 8, 9]), forType: custom)
    let generated = NSPasteboard.PasteboardType("org.nspasteboard.AutoGeneratedType")
    first.setData(Data(), forType: generated)
    let second = NSPasteboardItem()
    second.setString("file:///tmp/vorssaint-assist-fixture", forType: .fileURL)
    board.clearContents()
    suite.expect(board.writeObjects([first, second]), "The private board accepts both fixture items")

    do {
        let paste = AssistSelectionPasteboard(board: board)
        try paste.save(check: {})
        try paste.write("replacement")
        suite.expect(board.string(forType: .string) == "replacement", "The clipboard carries the paste result")
        suite.expect(board.types?.contains(.init("org.nspasteboard.TransientType")) == true,
                     "Temporary clipboard writes are marked for history suppression")
        suite.expect(paste.restore(), "The clipboard can be restored while Assist owns it")
        let restored = board.pasteboardItems ?? []
        suite.expect(restored.first?.types.contains(generated) == true, "Retain dictation markers on restore")
        suite.expect(restored.count == 2, "Restoration preserves the number and order of native items")
        suite.expect(restored.first?.data(forType: custom) == Data([7, 8, 9]),
                     "Restoration preserves formats outside plain text and text markup")
        suite.expect(restored.first?.string(forType: .string) == "line\n😀",
                     "Restoration preserves raw text including Unicode and newlines")
        suite.expect(restored.last?.string(forType: .fileURL) == "file:///tmp/vorssaint-assist-fixture",
                     "Restoration preserves a real file URL representation")
        suite.expect(paste.ignoredChangeCount == board.changeCount, "History skips the restored change count")

        let newer = AssistSelectionPasteboard(board: board)
        try newer.save(check: {})
        try newer.write("transient")
        board.clearContents()
        board.setString("new user copy", forType: .string)
        suite.expect(newer.restore(), "Losing clipboard ownership is an ordinary completion")
        suite.expect(board.string(forType: .string) == "new user copy",
                     "Restoration never overwrites a newer clipboard owner")
        suite.expect(newer.restoration == nil, "A user copy during capture cannot advance auto-copy")
        suite.expect(newer.ignoredChangeCount != board.changeCount, "History can still observe the user's later copy")

        let copy = AssistSelectionPasteboard(board: board)
        try copy.save(check: {})
        let originalCount = try copy.expectCurrentContents()
        let stale = try copy.acceptCopy(from: nil, after: originalCount)
        suite.expect(stale == nil, "An unchanged board provides no text to the capture flow")
        board.clearContents()
        board.setString("new user copy", forType: .string)
        let fresh = try copy.acceptCopy(from: nil, after: originalCount)
        let contents = try fresh.flatMap(copy.copiedText)
        suite.expect(contents == "new user copy", "A verified fresh copy with identical bytes is accepted")
        suite.expect(copy.restore(), "Selection capture can restore the previous clipboard")
        let expected = copy.restoration?.advancing(originalCount)
        suite.expect(expected == board.changeCount && expected != originalCount,
                     "Auto-copy follows the restore of its original clipboard")
        suite.expect(copy.restoration?.advancing(originalCount - 1) == originalCount - 1,
                     "A copy before the snapshot still blocks auto-copy")
        board.clearContents()
        board.setString("later copy", forType: .string)
        suite.expect(expected != board.changeCount, "A copy after restoration still blocks auto-copy")
    } catch {
        suite.expect(false, "Clipboard transaction threw on a private board: \(error)")
    }

    board.clearContents()
    board.setString("concealed fixture", forType: .string)
    board.setData(Data(), forType: .init("org.nspasteboard.ConcealedType"))
    let concealedCount = board.changeCount
    do {
        try AssistSelectionPasteboard(board: board).save(check: {})
        suite.expect(false, "Concealed pasteboard data must not be captured into a snapshot")
    } catch {
        suite.expect(board.changeCount == concealedCount, "Refusing a protected snapshot leaves the clipboard alone")
    }
}
