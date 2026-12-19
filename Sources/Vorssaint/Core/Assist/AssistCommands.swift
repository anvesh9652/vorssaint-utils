// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

enum AssistPanelSize {
    static let minimum = CGSize(width: 400, height: 300)
    static let standard = CGSize(width: 488, height: 360)

    static func placed(topLeft: CGPoint, size: CGSize, within area: CGRect) -> CGRect {
        let width = min(size.width, area.width)
        let height = min(size.height, area.height)
        return CGRect(x: max(area.minX, min(topLeft.x, area.maxX - width)),
                      y: max(area.minY, min(topLeft.y - height, area.maxY - height)),
                      width: width, height: height)
    }

    static func restored(_ saved: CGSize, within screen: CGSize) -> CGSize {
        func fit(_ value: CGFloat, _ fallback: CGFloat, _ lower: CGFloat, _ upper: CGFloat) -> CGFloat {
            min(upper, max(lower, value.isFinite && value > 0 ? value : fallback))
        }
        return CGSize(width: fit(saved.width, standard.width, minimum.width, screen.width),
                      height: fit(saved.height, standard.height, minimum.height, screen.height))
    }
}

struct AssistCommand {
    var text = "" { didSet { if oldValue != text { index = 0 } } }
    var selected: AssistAction?
    var index = 0
    var browsing: Bool { selected == nil && text.hasPrefix("/") }

    func matches(_ actions: [AssistAction]) -> [AssistAction] {
        guard browsing else { return [] }
        let terms = Self.words(String(text.dropFirst()))
        guard !terms.isEmpty else { return actions }
        return actions.enumerated().compactMap { position, tool -> (Int, Int, AssistAction)? in
            let words = Self.words(tool.name)
            let name = words.joined()
            let initials = String(words.compactMap(\.first))
            var score = 0
            for term in terms {
                guard let rank = Self.rank(term, name: name, words: words, initials: initials) else { return nil }
                score += rank
            }
            if name == terms.joined() { score += 200 }
            return (score, position, tool)
        }.sorted { $0.0 == $1.0 ? $0.1 < $1.1 : $0.0 > $1.0 }.map { $0.2 }
    }

    private static func words(_ text: String) -> [String] {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: .current)
            .split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    private static func rank(_ query: String, name: String, words: [String], initials: String) -> Int? {
        if words.contains(query) { return 120 }
        if name.hasPrefix(query) { return 110 }
        if words.contains(where: { $0.hasPrefix(query) }) { return 100 }
        if initials == query { return 95 }
        if name.contains(query) { return 85 }
        guard query.count >= 2 && query.count <= 80 else { return nil }
        var cursor = name.startIndex
        var gaps = 0
        for character in query {
            guard let match = name[cursor...].firstIndex(of: character) else {
                guard query.count >= 3 else { return nil }
                return (words + [name]).contains { nearby(query, $0) } ? 45 : nil
            }
            if cursor != name.startIndex { gaps += name.distance(from: cursor, to: match) }
            cursor = name.index(after: match)
        }
        return 75 - min(29, gaps)
    }

    // One insertion, deletion, substitution or adjacent transposition.
    private static func nearby(_ lhs: String, _ rhs: String) -> Bool {
        let a = Array(lhs), b = Array(rhs)
        guard abs(a.count - b.count) <= 1 else { return false }
        let i = zip(a, b).prefix { $0 == $1 }.count
        if i == min(a.count, b.count) { return true }
        if a.count != b.count {
            return a.dropFirst(i + (a.count > b.count ? 1 : 0)) == b.dropFirst(i + (b.count > a.count ? 1 : 0))
        }
        if a.dropFirst(i + 1) == b.dropFirst(i + 1) { return true }
        return i + 1 < a.count && a[i] == b[i + 1] && a[i + 1] == b[i]
            && a.dropFirst(i + 2) == b.dropFirst(i + 2)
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
                if tool.kind == .convert { tool.conversionGuidance = extra }
                else { tool.instruction += "\n\nAdditional guidance for this run:\n" + extra }
            }
            return tool
        }
        return extra.isEmpty ? nil : AssistAction(name: "Custom instruction", instruction: text, freeform: true)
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
