// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Anvesh

import Foundation

enum ChatField: String, CaseIterable {
    case datetime, date, time, weekday, timezone, language, app, model, clipboard, selection
    var token: String { "{\(rawValue)}" }

    var detail: String {
        switch self {
        case .app: "Current foreground app"
        case .model: "Selected model"
        case .clipboard: "Clipboard text · up to 4,000 characters"
        case .selection: "Highlighted text only · requires Accessibility"
        default: value(at: Date())
        }
    }

    func value(at date: Date, zone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = zone
        switch self {
        case .datetime: formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        case .date: formatter.dateFormat = "yyyy-MM-dd"
        case .time: formatter.dateFormat = "HH:mm:ss"
        case .weekday: formatter.locale = .current; formatter.dateFormat = "EEEE"
        case .timezone:
            formatter.dateFormat = "XXX"
            return zone.identifier + " (" + formatter.string(from: date) + ")"
        case .language:
            let language = Locale.preferredLanguages.first ?? Locale.current.identifier
            return (Locale.current.localizedString(forIdentifier: language) ?? language) + " (\(language))"
        default: return ""
        }
        return formatter.string(from: date)
    }
}

/// Match a hash at a word boundary, using the UTF-16 caret supplied by AppKit.
struct ChatFieldCompletion: Equatable {
    let range: NSRange
    let fields: [ChatField]

    init?(_ text: String, selection: NSRange) {
        guard selection.length == 0, selection.location <= text.utf16.count,
              let caret = Range(selection, in: text)?.lowerBound else { return nil }
        var start = caret
        while start > text.startIndex {
            let previous = text.index(before: start)
            guard text[previous].isLetter else { break }
            start = previous
        }
        guard start > text.startIndex else { return nil }
        let hash = text.index(before: start)
        guard text[hash] == "#", hash == text.startIndex || text[text.index(before: hash)].isWhitespace else { return nil }
        let query = text[start..<caret].lowercased()
        let matches = ChatField.allCases.filter { query.isEmpty || $0.rawValue.contains(query) }
        guard !matches.isEmpty else { return nil }
        fields = matches.filter { $0.rawValue == query } + matches.filter { $0.rawValue != query }
        range = NSRange(hash..<caret, in: text)
    }
}

enum ChatTool: String, CaseIterable, Codable {
    case web_search, read_link, calculator, convert_units, world_clock
    var key: String { "assist.chat.tool." + rawValue }
    var local: Bool { self != .web_search && self != .read_link }
    static func enabled(_ defaults: UserDefaults = .standard) -> [Self] {
        guard defaults.bool(forKey: "assist.chat.tools") else { return [] }
        return allCases.filter { defaults.object(forKey: $0.key) as? Bool ?? $0.local }
    }

    var title: String {
        switch self {
        case .web_search: "Web Search"
        case .read_link: "Read Links"
        case .calculator: "Calculator"
        case .convert_units: "Unit Conversion"
        case .world_clock: "World Clock"
        }
    }

    var detail: String {
        switch self {
        case .web_search: "Search the web with Exa using short public search terms. Never include private text or credentials."
        case .read_link: "Read public HTTPS pages from search results or links you shared in this chat. Page text goes to the model."
        case .calculator: "Calculate sums, differences, products, quotients and powers."
        case .convert_units: "Convert distance, weight, temperature and duration."
        case .world_clock: "Get the current date and time in a named time zone."
        }
    }

    struct Schema: Encodable {
        struct Parameter: Encodable { let type: String; let description: String }
        struct Parameters: Encodable {
            let type = "object"
            let properties: [String: Parameter]
            let required: [String]
            let additionalProperties = false
            init(properties: [String: Parameter]) {
                self.properties = properties
                required = properties.keys.sorted()
            }
        }
        struct Function: Encodable { let name: String; let description: String; let parameters: Parameters }
        let type = "function"
        let function: Function
    }

    static let pickResult = Schema(function: .init(
        name: "read_link", description: "Read a relevant result when the excerpts lack detail. Select up to two results.",
        parameters: .init(properties: ["result": .init(type: "integer", description: "Result number starting at 1")])))

    var schema: Schema {
        let fields: [String: Schema.Parameter]
        let units = "m, km, cm, mi, ft, in, kg, g, lb, oz, C, F, K, s, min, h"
        switch self {
        case .web_search: fields = ["query": .init(type: "string", description: "Public search terms only")]
        case .read_link: fields = ["url": .init(type: "string", description: "Use #1, #2, etc. for the latest search results, or an exact HTTPS URL supplied by the user. Never guess a URL. Search first if needed.")]
        case .world_clock: fields = ["zone": .init(type: "string", description: "IANA identifier, e.g. Asia/Kolkata")]
        case .calculator:
            fields = ["a": .init(type: "number", description: "Left operand"),
                      "b": .init(type: "number", description: "Right operand"),
                      "operation": .init(type: "string", description: "add, subtract, multiply, divide or power")]
        case .convert_units:
            fields = ["value": .init(type: "number", description: "Quantity"),
                      "from": .init(type: "string", description: units), "to": .init(type: "string", description: units)]
        }
        return .init(function: .init(name: rawValue, description: detail, parameters: .init(properties: fields)))
    }

    struct Arguments: Codable {
        var a: Double?, b: Double?, operation: String?
        var value: Double?, from: String?, to: String?
        var zone: String?, url: String?, query: String?
        var result: Int?
    }

    func arguments(_ raw: String?) throws -> Arguments {
        guard let raw, raw.utf8.count <= 8192,
              let args = try? JSONDecoder().decode(Arguments.self, from: Data(raw.utf8)) else {
            throw AssistFailure("The model sent malformed arguments.")
        }
        return args
    }

    func evaluate(_ args: Arguments, now: Date = Date()) throws -> String {
        let invalid = AssistFailure("Invalid arguments for \(title).")
        switch self {
        case .calculator:
            guard let a = args.a, let b = args.b else { throw invalid }
            let result: Double
            switch args.operation {
            case "add": result = a + b
            case "subtract": result = a - b
            case "multiply": result = a * b
            case "divide": result = a / b
            case "power": result = pow(a,b)
            default: throw invalid
            }
            guard result.isFinite else { throw invalid }
            return String(result)
        case .world_clock:
            guard let name = args.zone, let zone = TimeZone(identifier: name) else { throw invalid }
            return ChatField.datetime.value(at: now, zone: zone) + " " + ChatField.timezone.value(at: now, zone: zone)
        case .convert_units:
            guard let value = args.value, let from = args.from, let to = args.to else { throw invalid }
            func convert<T: Dimension>(_ units: [String: T]) -> Double? {
                guard let start = units[from], let end = units[to] else { return nil }
                return Measurement(value: value, unit: start).converted(to: end).value
            }
            let distance = convert(["m": UnitLength.meters, "km": .kilometers, "cm": .centimeters,
                                    "mi": .miles, "ft": .feet, "in": .inches])
            let mass = convert(["kg": UnitMass.kilograms, "g": .grams, "lb": .pounds, "oz": .ounces])
            let temp = convert(["C": UnitTemperature.celsius, "F": .fahrenheit, "K": .kelvin])
            let time = convert(["s": UnitDuration.seconds, "min": .minutes, "h": .hours])
            guard let result = distance ?? mass ?? temp ?? time, result.isFinite else { throw invalid }
            return String(format: "%.12g", result) + " " + to
        default: throw invalid
        }
    }
}

extension ChatTool.Arguments {
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        func text(_ key: CodingKeys) -> String? {
            (try? container.decode(String.self, forKey: key))?.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        func number(_ key: CodingKeys) -> Double? {
            let value = (try? container.decode(Double.self, forKey: key)) ?? text(key).flatMap(Double.init)
            return value?.isFinite == true ? value : nil
        }
        self.init(a: number(.a), b: number(.b), operation: text(.operation)?.lowercased(),
                  value: number(.value), from: text(.from), to: text(.to),
                  zone: text(.zone), url: text(.url), query: text(.query),
                  result: number(.result).flatMap { Int(exactly: $0) })
    }
}
