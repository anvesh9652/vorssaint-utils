// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// Local JSON and conservative block YAML conversion. Never falls back to a model.
enum AssistConversion {
    static func convert(_ source: String, target: String) async -> String? {
        local(source, target: target)
    }

    static func local(_ source: String, target: String) -> String? {
        guard ["json", "yaml"].contains(target.lowercased()) else { return nil }
        let object: Any
        if let value = try? JSONSerialization.jsonObject(with: Data(source.utf8)) {
            object = value
        } else {
            var parser = BlockParser(source)
            guard let value = parser.parse() else { return nil }
            object = value
        }
        if target.lowercased() == "yaml" { return yaml(object, depth: 0).map { $0 + "\n" } }
        return json(object, pretty: true).map { $0 + "\n" }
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
            lines = source.split(whereSeparator: \.isNewline).compactMap { line in
                let width = line.prefix(while: { $0 == " " }).count
                let token = String(line.dropFirst(width))
                return token.isEmpty || token.hasPrefix("#") ? nil : (width, token)
            }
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
