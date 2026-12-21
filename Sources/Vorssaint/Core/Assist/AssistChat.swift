// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Anvesh

import Foundation

struct ChatPreset: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var template: String
    var shortcut: String?
    var sendImmediately: Bool?

    var shortcutDraft: String { "/" + command + " " }

    func canSendOnShortcut(streaming: Bool) -> Bool {
        sendImmediately == true && !streaming && fields().allSatisfy { ChatField(rawValue: $0) != nil }
    }

    static let summary = Self(
        id: UUID(uuidString: "BD6600B4-3F22-4D57-B374-A858F9DBE27C")!,
        name: "summarize",
        template: """
        Summarize the selected text in one sentence, then list the key points in concise bullets. \
        Preserve important names, dates and numbers. If there are action items, list them with any \
        stated owners and deadlines. Use only information in the text.

        {selection}
        """
    )

    // Earlier releases assigned random IDs to examples. Only replace the
    // untouched starter set. Preserve edited lists and intentional empty lists.
    private static let original = [
        Self(name: "compare", template: "Compare {{first}} and {{second}} in a table. Include trade-offs."),
        Self(name: "teach", template: "Teach me {{topic}} with a concrete example and a short exercise."),
        Self(name: "plan", template: "Today is {{date}}. Help me plan {{goal}} by {{deadline}}.")
    ]

    static func load(_ data: Data?) -> [Self] {
        guard let data, let stored = try? JSONDecoder().decode([Self].self, from: data) else { return [summary] }
        return stored.elementsEqual(original, by: { $0.name == $1.name && $0.template == $1.template && $0.shortcut == nil })
            ? [summary] : stored
    }

    var command: String {
        var value = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.first == "/" { value.removeFirst() }
        return value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func validationError(in presets: [Self]) -> String? {
        let key = command
        guard key.contains(where: { $0.isLetter || $0.isNumber }),
              !key.contains("/"), !key.contains(where: \.isNewline) else {
            return "Enter a command name, for example summarize."
        }
        if presets.contains(where: { $0.id != id && $0.name.caseInsensitiveCompare(key) == .orderedSame }) {
            return "/\(key) already exists. Choose another name."
        }
        return template.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Enter a prompt to save this preset." : nil
    }

    struct Invocation {
        let preset: ChatPreset
        let extra: String

        var customFields: [String] { preset.fields().filter { ChatField(rawValue: $0) == nil } }

        func expanded(_ values: [String: String]) -> String {
            combining(preset.expand(values))
        }

        func combining(_ prompt: String) -> String {
            return extra.isEmpty ? prompt : prompt + "\n\n" + extra
        }
    }

    static func invocation(_ draft: String, in presets: [Self]) -> Invocation? {
        guard draft.first == "/" else { return nil }
        let body = draft.dropFirst()
        var best: Invocation?
        for preset in presets where preset.name.count > (best?.preset.name.count ?? 0) {
            let prefix = body.prefix(preset.name.count)
            guard String(prefix).caseInsensitiveCompare(preset.name) == .orderedSame else { continue }
            let tail = body.dropFirst(prefix.count)
            guard tail.isEmpty || tail.first?.isWhitespace == true else { continue }
            // Consume only the delimiter. Keep indentation, lists and blank lines intact.
            best = Invocation(preset: preset, extra: String(tail.dropFirst()))
        }
        return best
    }

    static func matches(_ draft: String, in presets: [Self]) -> [Self] {
        if invocation(draft, in: presets) != nil { return [] }
        guard draft.first == "/", !draft.contains("\n") else { return [] }
        let ranked = AssistCommand(text: draft).matches(presets.map { AssistAction(id: $0.id, name: $0.name) })
        return ranked.compactMap { action in presets.first { $0.id == action.id } }
    }

    private var slots: [Range<String.Index>] {
        template.ranges(of: #/\{\{[^{}\n]+\}\}|\{[a-z]+\}/#).filter { range in
            let token = template[range]
            return token.hasPrefix("{{") || ChatField(rawValue: String(token.dropFirst().dropLast())) != nil
        }
    }

    func fields() -> [String] {
        var names = [String]()
        for range in slots {
            let key = template[range].trimmingCharacters(in: CharacterSet(charactersIn: "{}"))
            if !names.contains(key) { names.append(key) }
        }
        return names
    }

    func expand(_ values: [String: String]) -> String {
        var result = ""
        var start = template.startIndex
        for range in slots {
            let key = template[range].trimmingCharacters(in: CharacterSet(charactersIn: "{}"))
            result += template[start..<range.lowerBound] + (values[key] ?? String(template[range]))
            start = range.upperBound
        }
        return result + template[start...]
    }
}

/// Keep the command, additional text and resolved preset separate. Model context uses
/// the original expansion, even if the selection or preset changes later.
struct ChatExchange: Identifiable {
    let id = UUID()
    let prompt: String
    let model: String
    var command: ChatPreset.Invocation?
    var presetText: String?
    var expanded: String? {
        guard let presetText else { return nil }
        return command?.combining(presetText) ?? presetText
    }
    var output = ChatOutput()

    private var userMessage: AssistMessage {
        AssistMessage(role: "user", content: expanded ?? prompt)
    }

    func requestMessages(after history: [Self]) -> [AssistMessage] {
        var messages: [AssistMessage] = []
        messages.reserveCapacity(history.count * 2 + 1)
        for turn in history {
            messages.append(turn.userMessage)
            messages.append(AssistMessage(role: "assistant", content: turn.output.answer))
        }
        messages.append(userMessage)
        return messages
    }
}

struct ChatScrollPosition: Equatable {
    let offset: CGFloat
    let remaining: CGFloat

    func followsLatest(after previous: Self?, following: Bool) -> Bool {
        if remaining <= 3 { return true }
        // Growing content increases the distance to the end. Only movement
        // toward the beginning should interrupt a queued scroll to the end.
        if let previous, offset < previous.offset { return false }
        return following
    }
}

enum ChatPolicy {
    static func expired(last: Date?, now: Date, minutes: Int) -> Bool {
        guard let last, minutes > 0 else { return false }
        return now.timeIntervalSince(last) >= Double(minutes) * 60
    }

    static func sends(command: Bool, shift: Bool, commandRequired: Bool) -> Bool {
        !shift && command == commandRequired
    }
}

struct ChatOutput: Equatable {
    var tools = [String]()
    var searchLinks = [URL]()
    var answer = ""
    var reasoning = ""
    var tokens: Int?
    var seconds: Double = 0
    var rate: String {
        let count = tokens ?? max(1, (answer + reasoning).utf8.count / 4)
        return (tokens == nil ? "≈" : "") + String(format: "%.1f tok/s", locale: Locale.current, Double(count) / max(0.01, seconds))
    }

    static func split(_ raw: String, reasoning: String) -> Self {
        var output = Self(answer: raw, reasoning: reasoning)
        let start = raw.drop(while: \.isWhitespace)
        for tag in ["think", "thinking"] {
            let open = "<\(tag)>"
            if open.hasPrefix(start) { output.answer = ""; return output }
            guard start.hasPrefix(open) else { continue }
            let close = "</\(tag)>"
            let parts = start.dropFirst(open.count).components(separatedBy: close)
            var thought = parts[0]
            if parts.count == 1, let start = thought.lastIndex(of: "<"),
               close.hasPrefix(thought[start...]) { thought.removeSubrange(start...) }
            output.reasoning += thought
            output.answer = parts.dropFirst().joined(separator: close).trimmingCharacters(in: .newlines)
            break
        }
        return output
    }
}

enum ChatBlock: Equatable {
    case line(String)
    case gap
    case divider
    case quote(String)
    case item(marker: String, text: String, depth: Int)
    case code(String, String)
    case table([[String]])

    static func parse(_ text: String) -> [Self] {
        var blocks = [Self]()
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        func cells(_ line: String) -> [String] {
            var row = line.trimmingCharacters(in: .whitespaces)
            if row.first == "|" { row.removeFirst() }
            if row.last == "|" && !row.hasSuffix("\\|") { row.removeLast() }
            var values = [""]
            for c in row {
                if c == "|" {
                    if values[values.count - 1].last == "\\" { values[values.count - 1].removeLast() }
                    else { values.append(""); continue }
                }
                values[values.count - 1].append(c)
            }
            return values.map { $0.trimmingCharacters(in: .whitespaces) }
        }
        var i = 0
        while i < lines.count {
            let source = lines[i]
            let line = source.trimmingCharacters(in: .whitespaces)
            i += 1
            if line.isEmpty { continue }
            if i > 1, !blocks.isEmpty, lines[i - 2].trimmingCharacters(in: .whitespaces).isEmpty {
                blocks.append(.gap)
            }
            if line.hasPrefix("~~~") || line.hasPrefix("```") {
                let fence = String(line.prefix(while: { $0 == line.first }))
                let start = i
                while i < lines.count {
                    let candidate = lines[i].trimmingCharacters(in: .whitespaces)
                    if candidate.hasPrefix(fence), candidate.allSatisfy({ $0 == fence.first }) { break }
                    i += 1
                }
                let language = line.dropFirst(fence.count).trimmingCharacters(in: .whitespaces)
                blocks.append(.code(language, lines[start..<i].joined(separator: "\n")))
                i += 1
            } else if line.contains("|"), i < lines.count, lines[i].contains("|"),
                      cells(lines[i]).count == cells(line).count,
                      cells(lines[i]).allSatisfy({ cell in
                          let dashes = cell.trimmingCharacters(in: CharacterSet(charactersIn: ":"))
                          return !dashes.isEmpty && dashes.allSatisfy { $0 == "-" }
                      }) {
                var rows = [cells(line)]
                i += 1
                while i < lines.count, lines[i].contains("|") {
                    let next = lines[i].trimmingCharacters(in: .whitespaces)
                    guard !next.hasPrefix("```"), !next.hasPrefix("~~~") else { break }
                    rows.append(cells(lines[i]))
                    i += 1
                }
                blocks.append(.table(rows))
            } else if line.count >= 3, let first = line.first, "-*_".contains(first), line.allSatisfy({ $0 == first }) {
                blocks.append(.divider)
            } else if line == ">" || line.hasPrefix("> ") {
                blocks.append(.quote(String(line.dropFirst(2))))
            } else if let match = line.firstMatch(of: #/^([-*+] |[0-9]{1,9}[.)] )(.+)/#) {
                let prefix = match.1.dropLast()
                var marker = prefix.count == 1 ? "•" : String(prefix)
                var body = String(match.2)
                if body.hasPrefix("[ ] ") || body.lowercased().hasPrefix("[x] ") {
                    marker = body.hasPrefix("[ ] ") ? "☐" : "☑"
                    body.removeFirst(4)
                }
                let indent = source.prefix(while: { $0.isWhitespace }).reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
                blocks.append(.item(marker: marker, text: body, depth: min(5, indent / 2)))
            } else { blocks.append(.line(line)) }
        }
        return blocks
    }

    static func markdown(_ rows: [[String]]) -> String {
        guard let header = rows.first, !header.isEmpty else { return "" }
        var lines = rows.map { row in
            "| " + row.map { $0.replacingOccurrences(of: "|", with: "\\|") }.joined(separator: " | ") + " |"
        }
        lines.insert("| " + Array(repeating: "---", count: header.count).joined(separator: " | ") + " |", at: 1)
        return lines.joined(separator: "\n")
    }

    static func html(_ rows: [[String]]) -> String {
        var html = "<meta charset=\"utf-8\"><table border=\"1\" cellspacing=\"0\" cellpadding=\"5\">"
        for (index, row) in rows.enumerated() {
            let tag = index == 0 ? "th" : "td"
            html += "<tr>"
            for cell in row {
                let plain = (try? AttributedString(markdown: cell, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
                    .map { String($0.characters) } ?? cell
                let safe = plain.replacingOccurrences(of: "&", with: "&amp;")
                    .replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
                html += "<\(tag)>\(safe)</\(tag)>"
            }
            html += "</tr>"
        }
        return html + "</table>"
    }

    static func tsv(_ rows: [[String]]) -> String {
        rows.map { $0.map { $0.replacingOccurrences(of: "\t", with: " ") }.joined(separator: "\t") }.joined(separator: "\n")
    }
}
