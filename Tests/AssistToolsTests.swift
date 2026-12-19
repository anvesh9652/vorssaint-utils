// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

enum AssistToolsTests {
    static func run(_ suite: TestSuite) {
        var config = AssistConfiguration()
        let a = AssistAction(name: "Meeting title", instruction: "Extract a title.", pinned: true, shortcut: "control+option:5")
        do { try config.upsert(a) } catch { suite.expect(false, "Failed to save a valid tool") }
        suite.expect(config.ordered.first == a, "New pins are immediately reachable in the four visible slots")
        suite.expect(config.ordered.prefix(5).contains(a), "A pinned custom tool appears before ordinary tools")
        var other = a
        other.id = UUID()
        suite.expect((try? config.check(other)) == nil, "Reject duplicate names")
        other.name = "Other"
        suite.expect((try? config.check(other)) == nil, "Reject duplicate shortcut")
        other.shortcut = nil
        suite.expect((try? config.check(other)) != nil, "Valid new tool")
        other.instruction = " "
        suite.expect((try? config.check(other)) == nil, "No blank instructions")
        suite.expect(AssistAction.inserting("C", below: "A\r\nB") == "A\r\nB\r\nC", "Preserve CRLF")
        suite.expect(AssistAction.inserting("C", below: "A\n") == "A\nC", "Use existing newline")
        suite.expect(AssistAction.inserting("C", below: "") == "C", "Empty input")
        suite.expect(config.actions.filter { $0.kind == .convert || $0.kind == .fixed || $0.kind == .spacing }
                     .allSatisfy { !$0.usesModel }, "Local tools never call a provider")
        let regex = config.actions.first { $0.kind == .regex }!
        suite.expect(regex.prompt.contains("javascript") && !regex.prompt.contains("{"), "Regex flavor is bound")
        let json = #"{"name":"X","flags":[true,2,null]}"#
        let yaml = AssistConversion.local(json, target: "yaml") ?? ""
        suite.expect(AssistConversion.local(yaml, target: "json") == AssistConversion.local(json, target: "json"),
                     "Conversion round trip")
        suite.expect(AssistConversion.local("a: &secret value\nb: *secret", target: "json") == nil, "Refuse unknown YAML")
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let file = folder.appendingPathComponent("tools.json")
        defer { try? FileManager.default.removeItem(at: folder) }
        do {
            let first = AssistProvider(name: "Test", baseURL: "http://localhost:1234/v1", model: "demo")
            let legacy = try JSONEncoder().encode(["provider": first])
            var object = try JSONSerialization.jsonObject(with: legacy) as! [String: Any]
            object["actions"] = []
            let migrated = try JSONDecoder().decode(AssistConfiguration.self, from: JSONSerialization.data(withJSONObject: object))
            let fallback = AssistModelRef(providerID: first.id, model: "demo")
            suite.expect(migrated.defaultModel == fallback && migrated.providers.first?.keyID == first.id,
                         "Legacy migration keeps the default and Keychain identity")
            let second = AssistProvider(name: "Work", baseURL: "https://example.com/v1")
            config.providers = [first, second]
            config.defaultModel = fallback
            var tool = a
            let override = AssistModelRef(providerID: second.id, model: "demo")
            let lists = [first.id: ["demo"], second.id: ["demo", "other"]]
            suite.expect(config.route(for: tool, in: lists)?.id == first.id, "Unassigned tools inherit default")
            tool.modelOverride = override
            try config.upsert(tool)
            suite.expect(config.route(for: tool, in: lists)?.id == second.id, "Provider disambiguates identical IDs")
            suite.expect(config.choices(in: lists, search: "woRK de") == [override], "Search provider and model together")
            suite.expect(config.route(for: tool, in: [first.id: ["demo"], second.id: ["other"]])?.id == first.id,
                         "Removed model falls back")
            suite.expect(config.route(for: tool, in: [first.id: ["demo"]])?.id == first.id, "Failed discovery falls back")
            config.disabledProviders.insert(second.id)
            suite.expect(config.choices(in: lists) == [fallback], "Disabled providers stay hidden even with cached models")
            suite.expect(config.route(for: tool, in: lists)?.id == first.id, "Inactive override falls back")
            suite.expect(config.route(for: tool, in: [second.id: ["demo"]]) == nil, "No implicit alternative to default")
            suite.expect(config.route(for: AssistAction(kind: .spacing), in: lists) == nil, "Local tools stay local")
            suite.expect(AssistProviderError.httpStatus(401).denied && AssistProviderError.httpStatus(403).denied &&
                         !AssistProviderError.httpStatus(500).denied, "Only access failures invalidate credentials")
            try AssistDisk.save(config, to: file)
            let loaded = try AssistDisk.load(file)
            suite.expect(config == loaded, "Tool settings survive relaunch")
            let saved = try String(contentsOf: file, encoding: .utf8)
            suite.expect(!saved.contains("apiKey") && !saved.contains("Bearer "), "Keychain data excluded from tools")
        } catch { suite.expect(false, "Tool round trip failed: \(error)") }
    }
}
