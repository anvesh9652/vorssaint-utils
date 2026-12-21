// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

enum AssistToolsTests {
    static func run(_ suite: TestSuite) {
        let screen = CGSize(width: 1200, height: 800)
        let size = CGSize(width: 733, height: 512)
        suite.expect(AssistPanelSize.restored(.zero, within: screen) == AssistPanelSize.standard, "Initial popup size")
        suite.expect(AssistPanelSize.restored(size, within: screen) == size, "Remember both dimensions")
        suite.expect(AssistPanelSize.restored(screen, within: size) == size, "Fit a smaller display")
        suite.expect(AssistPanelSize.restored(CGSize(width: 1, height: 1), within: screen) == AssistPanelSize.minimum,
                     "Maintain usable panel controls")
        chatTests(suite)
        let area = CGRect(x: -1200, y: 30, width: 1200, height: 800)
        let anchor = CGPoint(x: -1150, y: 745)
        let moved = AssistPanelSize.placed(topLeft: anchor, size: size, within: area)
        suite.expect(moved.minX == anchor.x && moved.maxY == anchor.y && moved.size == size,
                     "Restore the chosen top edge and size on a secondary display")
        let clamped = AssistPanelSize.placed(topLeft: anchor, size: size, within: CGRect(origin: .zero, size: screen))
        suite.expect(clamped.minX == 0 && clamped.maxY == anchor.y, "Recover a panel after disconnecting a monitor")
        let expanded = AssistPanelSize.placed(topLeft: CGPoint(x: -40, y: 100), size: size, within: area)
        suite.expect(expanded.maxX == area.maxX && expanded.minY == area.minY, "Expansion stays on screen")
        suite.expect(AssistPanelSize.placed(topLeft: .zero, size: CGSize(width: 2048, height: 1200), within: area) == area,
                     "Clamp both dimensions when moving to a smaller screen")
        bindingTests(suite)
        commandTests(suite)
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
        let records = "- name: Alpha\n  note: Hello, team\n- name: Beta\n  note: Hi"
        let csv = AssistConversion.local(records, target: "csv")
        suite.expect(csv == "name,note\r\nAlpha,\"Hello, team\"\r\nBeta,Hi\r\n", "YAML records become quoted CSV")
        suite.expect(AssistConversion.local(csv ?? "", target: "json")?.contains("Hello, team") == true,
                     "Quoted CSV input converts to JSON")
        suite.expect(AssistConversion.validated("not JSON", target: "json") == nil, "Reject invalid fallback")
        suite.expect(AssistConversion.local("x,x\n1,2", target: "json") == nil, "Reject duplicate CSV headings")
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let file = folder.appendingPathComponent("tools.json")
        defer { try? FileManager.default.removeItem(at: folder) }
        do {
            let source = folder.appendingPathComponent("sample.txt")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try "Read only 👋".write(to: source, atomically: true, encoding: .utf8)
            let attachment = try AssistDocument.load(source)
            let history = [AssistMessage(role: "user", content: "Earlier"), AssistMessage(role: "assistant", content: "Answer")]
            let followUp = try AssistConversation.messages(history: history, question: "Why?", context: attachment.text)
            suite.expect(followUp.map(\.content).suffix(3) == ["Earlier","Answer","Why?"], "Follow-up retains prior turns")
            suite.expect(followUp[1].content.hasSuffix("Read only 👋"), "Explicit file context included")
            let detached = try AssistConversation.messages(history: [], question: "Hello", context: nil)
            suite.expect(detached.count == 2 && detached.last?.content == "Hello", "New chat drops old context")
            try Data([0,1,2]).write(to: source)
            suite.expect((try? AssistDocument.load(source)) == nil, "Reject binary attachments")
            let memory = folder.appendingPathComponent("answers.json")
            let answers = (0...12).map { AssistMemory(question: "why?", answer: String($0), favorite: $0 == 12) }
            let recent = try AssistMemory.store(answers, recent: true, to: memory)
            suite.expect(recent.count == 11 && recent.first?.favorite == true, "Keep favorites plus ten recent answers")
            _ = try AssistMemory.store(recent, recent: false, to: memory)
            let retained = try AssistMemory.load(memory)
            suite.expect(retained == [answers[12]], "Disabling history removes only non-favorites")
            let word = AssistMemory(question: "Explain break the ice", answer: "Start a conversation.",
                                    favorite: true, term: "break the ice")
            let savedNotes = try AssistMemory.store([word] + retained, recent: false, to: memory)
            let loadedNotes = try AssistMemory.load(memory)
            suite.expect(savedNotes == loadedNotes && loadedNotes.last?.term == nil, "Ordinary answers coexist with vocabulary")
            suite.expect(word.matches("  BREAK  the ice ") && !word.matches("ice"), "Exact normalized phrase lookup")
            suite.expect(!answers[12].matches("why?"), "Regular questions never satisfy vocabulary lookup")
            let resumed = try AssistConversation.messages(history: word.turns, question: "Examples?", context: nil)
            suite.expect(resumed.dropFirst().map(\.content) == [word.question, word.answer, "Examples?"],
                         "Continue only the chosen exchange without any previous attachment")
            let cleared = try AssistMemory.store([], recent: false, to: memory)
            suite.expect(cleared.isEmpty, "A private session retains no automatic entries")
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
            if let index = config.actions.firstIndex(where: { $0.kind == .convert }) {
                config.actions[index].fallbackToModel = true
            }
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
            suite.expect(config.chatModel(preferred: override) == override, "Chat honors an active selection")
            config.disabledProviders.insert(second.id)
            suite.expect(config.chatModel(preferred: override) == fallback, "Chat displays and uses the active default")
            var offline = config
            offline.disabledProviders.insert(first.id)
            suite.expect(offline.chatModel(preferred: override) == nil, "Chat requires an active provider")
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

    private static func commandTests(_ suite: TestSuite) {
        var sequence = AssistTapSequence()
        let right = AssistBinding([54])
        let left = AssistBinding([55])
        let twice = AssistBinding([54], taps: 2)
        let thrice = AssistBinding([54], taps: 3)
        suite.expect(sequence.append(right, at: 0) == right, "Preserve single taps")
        suite.expect(sequence.append(right, at: 0.2) == twice, "Double right Command")
        suite.expect(sequence.append(right, at: 0.4) == thrice, "Triple right Command")
        suite.expect(sequence.append(left, at: 0.5) == left, "Changing sides restarts tap sequence")
        suite.expect(sequence.append(left, at: 1.2) == left, "Slow taps remain single")
        suite.expect(AssistBinding(raw: thrice.raw) == thrice && !AssistBinding.overlaps(twice.raw, thrice.raw),
                     "Repeated bindings can coexist")
        suite.expect(AssistBinding(raw: "physical:54*4") == nil, "Reject unsupported tap counts")
        let tools = AssistConfiguration().ordered
        var command = AssistCommand(text: "Make it a/b")
        suite.expect(!command.browsing && command.action?.instruction == command.text, "Keep inline slashes literal")
        command.text = " /polish"
        suite.expect(!command.browsing, "Only the first character triggers search")
        command.text = "/"
        suite.expect(command.matches(tools) == tools && command.action == nil, "Slash lists all tools without running")
        command.move(-1, count: tools.count)
        suite.expect(command.index == tools.count - 1, "Navigate backwards with wraparound")
        command.move(1, count: tools.count)
        suite.expect(command.index == 0, "Navigate forwards with wraparound")
        for (query, expected) in [("plsh", "Polish writing"), ("polsih", "Polish writing"),
                                  ("csV", "Convert to CSV"), ("jsn", "Convert to JSON"),
                                  ("yaml conv", "Convert to YAML"), ("ctj", "Convert to JSON"),
                                  ("smrz", "Summarize"), ("prfssnl", "Professional")] {
            command.index = 9
            command.text = "/" + query
            suite.expect(command.index == 0 && command.matches(tools).first?.name == expected,
                         "Reset selection and rank fuzzy query " + query)
        }
        command.text = "/zzzzzz"
        suite.expect(command.matches(tools).isEmpty && command.action == nil, "No unrelated action for missing query")
        let free = AssistCommand(text: "What does this mean?").action
        suite.expect(free?.freeform == true && free?.instruction == "What does this mean?", "Freeform is separate")
        command.text = "/pOLish"
        let list = command.matches(tools)
        suite.expect(list.count == 1 && list.first?.name == "Polish writing", "Match action names case-insensitively")
        if let tool = list.first {
            command.select(tool)
            command.text = "Keep it short"
            suite.expect(command.action?.id == tool.id && command.action?.instruction.hasSuffix(command.text) == true
                         && command.selected == tool, "Extra instructions apply only to this run")
        }
        for (before, after) in [("Hi Alex", "Hello Alex!"), ("👨‍👩‍👧  a\r\nb", "👋 a\nb"),
                                ("", "new"), ("gone", ""), ("abc", "abc"),
                                ("café", "cafe\u{301}"), ("hello" + String(repeating: " A", count: 1300), "hello")] {
            let spans = AssistDiff.spans(before, after)
            let old = spans.filter { $0.kind != .added }.map(\.text).joined()
            let new = spans.filter { $0.kind != .removed }.map(\.text).joined()
            suite.expect(old.utf8.elementsEqual(before.utf8) && new.utf8.elementsEqual(after.utf8),
                         "Both versions can be recovered exactly from the diff")
        }
    }

    private static func chatTests(_ suite: TestSuite) {
        let now = Date()
        suite.expect(!ChatPolicy.expired(last: now, now: now.addingTimeInterval(899), minutes: 15), "Resume chat")
        suite.expect(ChatPolicy.expired(last: now, now: now.addingTimeInterval(900), minutes: 15), "Expire at interval")
        suite.expect(!ChatPolicy.expired(last: now, now: now.addingTimeInterval(90000), minutes: 0), "Never expires")
        suite.expect(ChatPolicy.sends(command: true, shift: false, commandRequired: true), "Command Return sends")
        suite.expect(!ChatPolicy.sends(command: false, shift: true, commandRequired: false), "Shift Return adds line")
        let bottom = ChatScrollPosition(offset: 210, remaining: 0)
        let streamed = ChatScrollPosition(offset: 210, remaining: 40)
        let earlier = ChatScrollPosition(offset: 125, remaining: 125)
        suite.expect(streamed.followsLatest(after: bottom, following: true), "New tokens keep following the bottom")
        suite.expect(!earlier.followsLatest(after: streamed, following: true), "Scrolling up pauses following")
        suite.expect(!streamed.followsLatest(after: earlier, following: false), "Scrolling part way down stays paused")
        suite.expect(bottom.followsLatest(after: earlier, following: false), "Returning to the bottom resumes following")
        let starter = ChatPreset.load(nil)
        suite.expect(starter == [.summary] && ChatPreset.summary.fields() == ["selection"],
                     "Chat starts with one selection summary")
        suite.expect(ChatPreset.load(Data("[]".utf8)).isEmpty, "Deleting the last preset survives reopening")
        var custom = ChatPreset(name: " /digest ", template: "Summarize\n{selection}")
        suite.expect(custom.command == "digest" && custom.validationError(in: starter) == nil,
                     "Pasted slash commands and multiline prompts are accepted")
        custom.name = custom.command
        suite.expect(custom.shortcutDraft == "/digest " && !custom.canSendOnShortcut(streaming: false),
                     "Shortcuts default to a reviewable command")
        custom.shortcut = "physical:54*3"
        custom.sendImmediately = true
        suite.expect(custom.canSendOnShortcut(streaming: false) && !custom.canSendOnShortcut(streaming: true),
                     "Only auto-send when the chat is ready")
        var needsInput = custom
        needsInput.template += " for {{audience}}"
        suite.expect(!needsInput.canSendOnShortcut(streaming: false), "Required custom fields wait for input")
        let savedPresets = ChatPreset.load(try? JSONEncoder().encode([custom]))
        suite.expect(savedPresets == [custom] && ChatPreset.matches("/dig", in: savedPresets) == [custom]
                     && custom.validationError(in: savedPresets) == nil, "Saved presets reopen, match and remain editable")
        custom.name = "SUMMARIZE"
        suite.expect(custom.validationError(in: starter) != nil, "Duplicate commands ignore case")
        custom.name = ""
        suite.expect(custom.validationError(in: starter) != nil, "Missing command name explains disabled save")
        custom.name = "digest"
        custom.template = "  \n"
        suite.expect(custom.validationError(in: starter) != nil, "Blank prompt cannot be saved")
        let lines = "First\n\n• One\n• Two"
        let summary = ChatPreset.invocation("/summarize ", in: starter)
        suite.expect(summary?.expanded(["selection": lines]).hasSuffix(lines) == true
                     && summary?.customFields.isEmpty == true, "Selection expands without a preview form")
        suite.expect(ChatPreset.matches("/summarize ", in: starter).isEmpty
                     && ChatPreset.matches("/summarize extra", in: starter).isEmpty, "Committed preset stays out of autocomplete")
        let more = ChatPreset.invocation("/SUMMARIZE in French\n  Keep bullets", in: starter)
        suite.expect(more?.expanded(["selection": lines]).hasSuffix(lines + "\n\nin French\n  Keep bullets") == true,
                     "Optional context follows the expanded preset and retains indentation")
        let typed = "/summarize in three bullet points"
        let invocation = ChatPreset.invocation(typed, in: starter)
        let resolved = ChatPreset.summary.expand(["selection": lines])
        let exchange = ChatExchange(prompt: typed, model: "test", command: invocation, presetText: resolved)
        suite.expect(exchange.command?.extra == "in three bullet points" && exchange.presetText == resolved
                     && exchange.presetText?.contains("three bullet points") == false,
                     "Hover preview excludes the separately displayed user request")
        suite.expect(exchange.requestMessages(after: []).first?.content == resolved + "\n\nin three bullet points",
                     "The model receives both parts once without changing the preset")
        suite.expect(ChatPreset.invocation("/summarize", in: starter)?.extra == ""
                     && ChatPreset.invocation("/summarized", in: starter) == nil
                     && ChatPreset.invocation("see /summarize", in: starter) == nil, "Exact leading commands only")
        suite.expect(AssistSelectionRules.preservingLines("First• One• Two", from: lines) == lines
                     && AssistSelectionRules.preservingLines("First", from: lines) == "First",
                     "Restore paragraph breaks without including unselected words")
        let preset = ChatPreset(name: "compare", template: "{{a}} + {{b}} + {{a}}")
        suite.expect(preset.fields() == ["a", "b"], "Distinct fields in order")
        suite.expect(preset.expand(["a":"{{b}}","b":"💡"]) == "{{b}} + 💡 + {{b}}", "No recursive substitutions")
        suite.expect(ChatPreset.matches("/cmpr", in: [preset]) == [preset], "Fuzzy chat command")
        suite.expect(ChatPreset.matches("hi /", in: [preset]).isEmpty, "Only leading slash opens commands")
        let context = ChatPreset(name: "test", template: "{date} {{selection}} {selection} {unknown} {{input}}")
        suite.expect(context.fields() == ["date", "selection", "input"], "Recognize both placeholder formats")
        suite.expect(context.expand(["date":"today","selection":"{date}","input":"go"]) == "today {date} {date} {unknown} go",
                     "Pasted content stays literal and unsupported single braces are preserved")
        func completion(_ value: String) -> ChatFieldCompletion? {
            ChatFieldCompletion(value, selection: NSRange(location: value.utf16.count, length: 0))
        }
        suite.expect(completion("#")?.fields == ChatField.allCases, "Hash offers preset fields")
        suite.expect(completion("Use #DATE")?.fields.first == .date, "Exact field first")
        let prefix = "🍎 #SeL"
        let middle = ChatFieldCompletion(prefix + " here", selection: NSRange(location: prefix.utf16.count, length: 0))
        suite.expect(middle?.fields == [.selection] && middle?.range == NSRange(location: 3, length: 4), "Replace just the hash query")
        suite.expect(["C#", "https://a/#app", "# heading", "#unknown"].allSatisfy { completion($0) == nil }, "Ignore literal hashes")
        suite.expect(ChatOutput.split("<think>notes</thi", reasoning: "").reasoning == "notes", "Hide partial closing tag")
        suite.expect(ChatBlock.parse("1. Plan\n  - [x] Done\n\n> Note\n---") == [
            .item(marker: "1.", text: "Plan", depth: 0), .item(marker: "☑", text: "Done", depth: 1),
            .gap, .quote("Note"), .divider], "Nested tasks, paragraph breaks and quotes")
        suite.expect(ChatBlock.parse("~~~ swift\n  test()") == [.code("swift", "  test()")], "Open streaming fence")
        suite.expect(ChatBlock.parse("~~~ swift\n  test()\n~~~~\nEnd") == [.code("swift", "  test()"), .line("End")], "Longer fence")
        suite.expect(ChatField.allCases.count == 10 && ChatTool.allCases.count == 5, "Chat context and tool catalog")
        let defaults = UserDefaults(suiteName: "vorss.tests.assist-chat-tools")!
        suite.expect(ChatTool.enabled(defaults).isEmpty, "No tool requests by default")
        defaults.set(true, forKey: "assist.chat.tools")
        suite.expect(ChatTool.enabled(defaults).allSatisfy(\.local), "External tools require separate opt-in")
        defaults.removeObject(forKey: "assist.chat.tools")
        suite.expect((try? ChatTool.calculator.evaluate(.init(a: 5, b: 3, operation: "power"))) == "125.0", "Calculate powers")
        suite.expect((try? ChatTool.calculator.evaluate(.init(a: 1, b: 0, operation: "divide"))) == nil, "Reject division by zero")
        suite.expect((try? ChatTool.convert_units.evaluate(.init(value: 1, from: "km", to: "m"))) == "1000 m", "Convert distance")
        suite.expect((try? ChatTool.convert_units.evaluate(.init(value: 1, from: "kg", to: "m"))) == nil, "Reject incompatible units")
        let clock = try? ChatTool.world_clock.evaluate(.init(zone: "Asia/Kolkata"), now: Date(timeIntervalSince1970: 0))
        suite.expect(clock?.hasPrefix("1970-01-01 05:30:00") == true, "Time zone offset")
        let url = "https://example.org/guide"
        suite.expect(ChatLinks.allowed(url, prompt: "Read \(url)") != nil, "Allow explicit HTTPS page")
        suite.expect(ChatLinks.allowed(url, prompt: "Read \(url)/other") == nil, "Reject partial URLs")
        suite.expect(!ChatLinks.publicIP("169.254.169.254") && !ChatLinks.publicIP("127.0.0.1")
                     && !ChatLinks.publicIP("192.168.1.1") && ChatLinks.publicIP("93.184.216.34"), "Only public IPv4")
        suite.expect(!ChatLinks.plain("<script>secret</script>hello").contains("secret"), "Strip scripts")
        var calls = [Int: ChatCall]()
        try? ChatCall.merge([.init(index: 0, id: "id", function: .init(name: "calculator",arguments: "{")),
                             .init(index: 0, function: .init(arguments: "}"))], into: &calls)
        suite.expect(calls[0]?.function?.arguments == "{}" && calls[0]?.id == "id", "Reassemble streaming tool calls")
        let result = ChatOutput.split("<think>notes</think>\nAnswer", reasoning: "")
        suite.expect(result.reasoning == "notes" && result.answer == "Answer", "Separate reasoning from reply")
        suite.expect(ChatOutput.split("<thi", reasoning: "").answer.isEmpty, "Partial thinking tag")
        let delta = try? parseSSEEvent(Data(#"data: {"choices":[{"delta":{"reasoning_content":"notes"}}]}"#.utf8))
        suite.expect(delta?.reasoning == "notes" && delta?.content == nil, "Provider reasoning delta")
        let usage = try? parseSSEEvent(Data(#"data: {"choices":[],"usage":{"completion_tokens":12}}"#.utf8))
        suite.expect(usage?.tokens == 12, "Usage event after finish")
        let rows = [["A","B"],["x|y","2"]]
        let blocks = ChatBlock.parse("Hello\n```swift\n  hello()\n```\n| A | B |\n|---|:--:|\n|x\\|y|2|")
        suite.expect(blocks == [.line("Hello"), .code("swift","  hello()"), .table(rows)], "Preserve code and tables")
        suite.expect(ChatBlock.parse(ChatBlock.markdown(rows)) == [.table(rows)], "Markdown paste preserves escaped pipes")
        let html = ChatBlock.html([["A", "B"], ["<script>alert(1)</script>", "A & B"]])
        suite.expect(html.contains("<th>A</th>") && html.contains("<td>A &amp; B</td>") && !html.contains("<script>"),
                     "Rich paste uses inert table cells with headers")
        suite.expect(ChatBlock.tsv(rows) == "A\tB\nx|y\t2", "Spreadsheet paste")
    }
}
