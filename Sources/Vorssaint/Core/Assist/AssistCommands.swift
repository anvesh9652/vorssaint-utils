// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

struct AssistCommand {
    var text = ""
    var selected: AssistAction?
    var index = 0
    var browsing: Bool { selected == nil && text.hasPrefix("/") }

    func matches(_ actions: [AssistAction]) -> [AssistAction] {
        guard browsing else { return [] }
        let terms = text.dropFirst().split(whereSeparator: { $0.isWhitespace }).map(String.init)
        return actions.filter { tool in terms.allSatisfy { tool.name.localizedCaseInsensitiveContains($0) } }
    }

    mutating func move(_ step: Int, count: Int) {
        index = count > 0 ? (index + step + count) % count : 0
    }

    mutating func select(_ tool: AssistAction) {
        self = AssistCommand(selected: tool)
    }

    var action: AssistAction? {
        guard !browsing else { return nil }
        let extra = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if var tool = selected {
            if !extra.isEmpty {
                guard tool.usesModel else { return nil }
                tool.instruction += "\n\nAdditional guidance for this run:\n" + extra
            }
            return tool
        }
        return extra.isEmpty ? nil : AssistAction(name: "Custom instruction", instruction: extra)
    }
}

enum AssistDiff {
    enum Kind { case same, added, removed }
    struct Span {
        let kind: Kind
        var text: String
    }

    // Preserve whitespace and punctuation. Bound the worst-case diff cost on
    // long documents by comparing lines, then entire blocks if necessary.
    static func spans(_ original: String, _ result: String) -> [Span] {
        if original.utf8.elementsEqual(result.utf8) { return [Span(kind: .same, text: original)] }
        func tokens(_ text: String) -> [String] {
            if text.utf8.count < 32_768 {
                let words = text.matches(of: #/[\p{L}\p{M}\p{N}_]+|\s+|./#).map { String($0.output) }
                if words.count <= 1200 { return words }
            }
            let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
            if lines.count > 1200 { return [text] }
            return lines.enumerated().map { String($0.element) + ($0.offset < lines.count - 1 ? "\n" : "") }
        }
        let before = tokens(original), after = tokens(result)
        let changes = after.difference(from: before, by: { $0.utf8.elementsEqual($1.utf8) })
        var removed = Set<Int>(), added = Set<Int>()
        for change in changes {
            switch change {
            case .remove(let index, _, _): removed.insert(index)
            case .insert(let index, _, _): added.insert(index)
            }
        }
        var output: [Span] = []
        func append(_ kind: Kind, _ text: String) {
            if output.last?.kind == kind { output[output.count - 1].text += text }
            else { output.append(Span(kind: kind, text: text)) }
        }
        var i = 0, j = 0
        while i < before.count || j < after.count {
            if removed.contains(i) { append(.removed, before[i]); i += 1 }
            else if added.contains(j) { append(.added, after[j]); j += 1 }
            else { append(.same, after[j]); i += 1; j += 1 }
        }
        return output
    }
}
