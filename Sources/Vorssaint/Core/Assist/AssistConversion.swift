// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// Local JSON and conservative block YAML conversion. Never falls back to a model.
enum AssistConversion {
    static func convert(_ source: String, target: String) async -> String? {
        local(source, target: target)
    }

    static func local(_ source: String, target: String) -> String? {
        guard ["json", "yaml", "csv"].contains(target.lowercased()) else { return nil }
        let object: Any
        if let value = try? JSONSerialization.jsonObject(with: Data(source.utf8)) {
            object = value
        } else {
            var parser = BlockParser(source)
            if let value = parser.parse() { object = value }
            else if let rows = csvRows(source) { object = rows }
            else { return nil }
        }
        if target.lowercased() == "csv" { return csv(object) }
        if target.lowercased() == "yaml" { return yaml(object, depth: 0).map { $0 + "\n" } }
        return json(object, pretty: true).map { $0 + "\n" }
    }

    static func validated(_ raw: String, target: String) -> String? {
        var body = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let fence = String(repeating: "\u{60}", count: 3)
        if body.hasPrefix(fence), body.hasSuffix(fence), let newline = body.firstIndex(where: \.isNewline) {
            body = String(body[body.index(after: newline)...].dropLast(3)).trimmingCharacters(in: .newlines)
        }
        switch target.lowercased() {
        case "json":
            guard let value = try? JSONSerialization.jsonObject(with: Data(body.utf8)) else { return nil }
            return json(value, pretty: true)
        case "csv": return csvRows(body) == nil ? nil : body
        case "yaml":
            var parser = BlockParser(body)
            return parser.parse() == nil ? nil : body
        default: return nil
        }
    }

    private static func csvRows(_ source: String) -> [[String: String]]? {
        guard source.contains(",") else { return nil }
        var rows: [[String]] = [], row: [String] = [], field = ""
        var quoted = false, closed = false
        for char in source {
            if quoted {
                if char == "\"" { quoted = false; closed = true }
                else { field.append(char) }
            } else if char == "," || char.isNewline {
                row.append(field)
                field = ""
                closed = false
                if char.isNewline {
                    if row != [""] { rows.append(row) }
                    row = []
                }
            } else if char == "\"" && (field.isEmpty || closed) {
                if closed { field.append("\"") }
                quoted = true
                closed = false
            } else if closed || char == "\"" { return nil }
            else { field.append(char) }
        }
        guard !quoted else { return nil }
        if !row.isEmpty || !field.isEmpty { rows.append(row + [field]) }
        guard let header = rows.first, header.count > 1, rows.count > 1,
              !header.contains(""), Set(header).count == header.count,
              rows.allSatisfy({ $0.count == header.count }) else { return nil }
        return rows.dropFirst().map { Dictionary(uniqueKeysWithValues: zip(header, $0)) }
    }

    private static func csv(_ object: Any) -> String? {
        let rows: [[String: Any]]
        if let array = object as? [[String: Any]] { rows = array }
        else if let map = object as? [String: Any] { rows = [map] }
        else { return nil }
        let keys = Set(rows.flatMap { $0.keys }).sorted()
        guard !keys.isEmpty else { return nil }
        func quote(_ text: String) -> String {
            if !text.contains(where: { $0.isNewline || $0 == "\"" || $0 == "," }) { return text }
            return "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        var lines = [keys.map(quote).joined(separator: ",")]
        for row in rows {
            let fields = keys.map { key -> String in
                guard let value = row[key], !(value is NSNull) else { return "" }
                return quote(value as? String ?? json(value) ?? "")
            }
            lines.append(fields.joined(separator: ","))
        }
        return lines.joined(separator: "\r\n") + "\r\n"
    }

    private static func json(_ value: Any, pretty: Bool = false) -> String? {
        let options: JSONSerialization.WritingOptions = pretty ? [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes] : [.fragmentsAllowed, .withoutEscapingSlashes]
        guard let data = try? JSONSerialization.data(withJSONObject: value, options: options) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static func yaml(_ value: Any, depth: Int) -> String? {
        guard depth < 64 else { return nil }
        let indent = String(repeating: "  ", count: depth)
        let pairs: [(String, Any)]
        if let map = value as? [String: Any], !map.isEmpty {
            pairs = map.keys.sorted().map { ((json($0) ?? "") + ":", map[$0]!) }
        } else if let items = value as? [Any], !items.isEmpty {
            pairs = items.map { ("-", $0) }
        } else { return json(value) }
        var lines: [String] = []
        for (prefix, item) in pairs {
            guard let rendered = yaml(item, depth: depth + 1) else { return nil }
            lines.append(indent + prefix + (rendered.hasPrefix(" ") ? "\n" : " ") + rendered)
        }
        return lines.joined(separator: "\n")
    }

    private struct BlockParser {
        let lines: [(Int, String)]
        var index = 0

        init(_ source: String) {
            var parsed: [(Int, String)] = []
            for line in source.split(whereSeparator: \.isNewline) {
                let width = line.prefix(while: { $0 == " " }).count
                let token = String(line.dropFirst(width))
                if token.isEmpty || token.hasPrefix("#") { continue }
                if token.hasPrefix("- "), token.contains(": "), !token.dropFirst(2).hasPrefix("\"") {
                    parsed.append((width, "-"))
                    parsed.append((width + 2, String(token.dropFirst(2))))
                } else { parsed.append((width, token)) }
            }
            lines = parsed
        }

        mutating func parse() -> Any? {
            guard let first = lines.first, let value = block(at: first.0, depth: 0), index == lines.count else { return nil }
            return value
        }

        mutating func block(at width: Int, depth: Int) -> Any? {
            guard depth < 64 else { return nil }
            var items: [Any] = []
            var map: [String: Any] = [:]
            while index < lines.count, lines[index].0 == width {
                let line = lines[index].1
                guard !line.contains("\t") else { return nil }
                index += 1
                let key: String?
                let raw: String
                if line == "-" || line.hasPrefix("- ") {
                    guard map.isEmpty else { return nil }
                    raw = String(line.dropFirst())
                    key = nil
                } else {
                    guard items.isEmpty, let colon = line.firstIndex(of: ":") else { return nil }
                    raw = String(line[line.index(after: colon)...])
                    guard raw.isEmpty || raw.hasPrefix(" "),
                          let name = scalar(String(line[..<colon])) as? String,
                          !name.isEmpty, map[name] == nil else { return nil }
                    key = name
                }
                let text = raw.trimmingCharacters(in: .whitespaces)
                let value: Any?
                if text.isEmpty {
                    guard index < lines.count, lines[index].0 > width else { return nil }
                    value = block(at: lines[index].0, depth: depth + 1)
                } else {
                    value = scalar(text)
                }
                guard let value else { return nil }
                if let key { map[key] = value } else { items.append(value) }
            }
            if !items.isEmpty { return items }
            return map
        }

        private func scalar(_ text: String) -> Any? {
            if let value = try? JSONSerialization.jsonObject(with: Data(text.utf8), options: .fragmentsAllowed) {
                return value
            }
            guard let first = text.first, first.isLetter,
                  !text.contains("#"), !text.contains(": "), !text.hasSuffix(":"),
                  !["true", "false", "null"].contains(text.lowercased()) else { return nil }
            return text
        }
    }
}
