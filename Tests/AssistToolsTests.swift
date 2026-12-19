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
            config.provider = AssistProvider(name: "Test", baseURL: "http://localhost:1234/v1", model: "demo")
            try AssistDisk.save(config, to: file)
            let loaded = try AssistDisk.load(file)
            suite.expect(config == loaded, "Tool settings survive relaunch")
            let saved = try String(contentsOf: file, encoding: .utf8)
            suite.expect(!saved.contains("apiKey") && !saved.contains("Bearer "), "Keychain data excluded from tools")
        } catch { suite.expect(false, "Tool round trip failed: \(error)") }
    }
}
