// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

enum AssistToolsTests {
    static func run(_ suite: TestSuite) {
        bindingTests(suite)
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

    private static func bindingTests(_ suite: TestSuite) {
        let left = AssistBinding([55, 0])
        let right = AssistBinding([54, 0])
        suite.expect(!AssistBinding.overlaps(left.raw, right.raw), "Opposite command keys stay distinct")
        suite.expect(AssistBinding.overlaps(right.raw, "command:0"), "Legacy shortcuts accept either hand")
        suite.expect(AssistBinding.overlaps("physical:0+1", "physical:1"), "Reject ambiguous chord prefixes")
        suite.expect(AssistBinding(raw: "physical:0+0") == nil && AssistBinding(raw: "physical:128") == nil,
                     "Reject broken key data")
        for code in 0...127 {
            let binding = AssistBinding([Int64(code)])
            suite.expect(AssistBinding(raw: binding.raw) == binding, "Single physical key round trip")
        }
        for (mask, code) in [(1,59), (8192,62), (2,56), (4,60), (8,55), (16,54), (32,58), (64,61)] {
            suite.expect(AssistBinding.held(.init(rawValue: UInt64(mask)), fn: false) == [Int64(code)],
                         "Decode modifier side from hardware flags")
        }
        var tap = AssistModifierTap()
        _ = tap.change([54], at: 1)
        _ = tap.change([54, 55], at: 1.1)
        _ = tap.change([55], at: 1.2)
        suite.expect(tap.change([], at: 1.3) == AssistBinding([54,55]), "Both sides form one chord")
        _ = tap.change([56], at: 2)
        tap.cancel()
        suite.expect(tap.change([], at: 2.2) == nil, "Typing or clicking cancels a modifier tap")
        _ = tap.change([61], at: 3)
        suite.expect(tap.change([], at: 4) == nil, "Long holds do not fire taps")
        _ = tap.change([61], at: 5)
        suite.expect(tap.change([], at: 5.2) == AssistBinding([61]), "Right Option alone")
    }
}
