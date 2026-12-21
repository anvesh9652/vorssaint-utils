// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import SwiftUI

@MainActor
final class AssistLibrary: ObservableObject {
    static let shared = AssistLibrary()
    @Published private(set) var config: AssistConfiguration
    @Published private(set) var conflicts = Set<UUID>()
    @Published var problem = ""
    private var loaded = true
    private var keys: [QuickToolHotkey] = []

    private init() {
        do { config = try AssistDisk.load() }
        catch {
            config = AssistConfiguration()
            loaded = false
            problem = "Could not load your tools. The original file is untouched."
        }
    }

    private func save(_ next: AssistConfiguration) throws {
        guard loaded else { throw AssistFailure(problem) }
        try AssistDisk.save(next)
        config = next
        sync()
    }

    @Published private(set) var models: [UUID: [String]] = [:]
    @Published private(set) var issues: [UUID: String] = [:]
    @Published private(set) var loading: [UUID: Task<Void, Never>] = [:]
    private var checked: [UUID: Date] = [:]

    func connect(_ provider: AssistProvider, key: String, clear: Bool) throws {
        var saved = provider
        saved.name = saved.name.trimmingCharacters(in: .whitespacesAndNewlines)
        saved.baseURL = saved.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        saved.model = ""
        try AssistClient.validate(saved, requireModel: false)
        guard !config.providers.contains(where: {
            $0.id != saved.id && $0.name.localizedCaseInsensitiveCompare(saved.name) == .orderedSame
        }) else { throw AssistFailure("Give each provider a distinct name.") }
        var next = config
        let old = config.provider(saved.id)
        let token = key.trimmingCharacters(in: .whitespacesAndNewlines)
        // Rotate only the Keychain account. Tool references keep their stable provider ID.
        let rotate = clear || !token.isEmpty || old?.baseURL != saved.baseURL
        if rotate {
            saved.credentialID = UUID()
            if !clear && !token.isEmpty { try AssistClient.setKey(token, for: saved.keyID) }
        }
        if let index = next.providers.firstIndex(where: { $0.id == saved.id }) {
            next.providers[index] = saved
        } else { next.providers.append(saved) }
        do { try save(next) }
        catch {
            if rotate { try? AssistClient.setKey(nil, for: saved.keyID) }
            throw error
        }
        invalidate(saved.id)
        refresh(saved.id)
        if rotate, let old { try AssistClient.setKey(nil, for: old.keyID) }
    }

    func disconnect(_ id: UUID) throws {
        guard let old = config.provider(id) else { return }
        var next = config
        next.providers.removeAll { $0.id == id }
        next.disabledProviders.remove(id)
        if next.defaultModel?.providerID == id { next.defaultModel = nil }
        for index in next.actions.indices where next.actions[index].modelOverride?.providerID == id {
            next.actions[index].modelOverride = nil
        }
        try save(next)
        invalidate(id)
        try AssistClient.setKey(nil, for: old.keyID)
    }

    func enable(_ id: UUID, _ enabled: Bool) throws {
        var next = config
        if enabled { next.disabledProviders.remove(id) } else { next.disabledProviders.insert(id) }
        try save(next)
        invalidate(id)
        if enabled { refresh(id) }
    }

    func setDefault(_ model: AssistModelRef) throws {
        guard config.resolve(model, in: models) != nil else { throw AssistFailure("Model unavailable.") }
        var next = config
        next.defaultModel = model
        try save(next)
    }

    private func invalidate(_ id: UUID) {
        loading.removeValue(forKey: id)?.cancel()
        checked[id] = nil
        models[id] = nil
        issues[id] = nil
    }

    func discover(force: Bool = false) {
        for profile in config.providers { refresh(profile.id, force: force) }
    }

    private func refresh(_ id: UUID, force: Bool = false) {
        guard config.active(id), let profile = config.provider(id), loading[id] == nil else { return }
        if !force, let last = checked[id], Date().timeIntervalSince(last) < (issues[id] == nil ? 300 : 30) { return }
        issues[id] = nil
        models[id] = nil
        loading[id] = Task {
            do {
                let list = try await AssistClient.models(profile)
                guard !Task.isCancelled else { return }
                models[id] = list
                if list.isEmpty { issues[id] = "No models returned" }
            } catch {
                guard !Task.isCancelled else { return }
                if let failure = error as? AssistProviderError, failure.denied {
                    issues[id] = "Access denied. Check the API key."
                } else { issues[id] = error.localizedDescription }
            }
            checked[id] = Date()
            loading[id] = nil
        }
    }

    func routeLabel(_ tool: AssistAction?) -> String {
        guard let tool else { return config.label(config.defaultModel) }
        guard tool.usesModel else { return "Local" }
        if let ref = tool.modelOverride, config.active(ref.providerID), checked[ref.providerID] == nil {
            return config.label(ref)
        }
        if let route = config.route(for: tool, in: models) { return route.name + " · " + route.model }
        return config.label(config.defaultModel)
    }

    /// Settings examples, panel actions and shortcuts use the same routing policy.
    func run(_ tool: AssistAction, input: String, keepIndentation: Bool,
             update: @escaping @MainActor (String) -> Void) async throws -> String {
        if tool.kind == .convert, tool.conversionGuidance == nil, let value = await AssistConversion.convert(input, target: tool.target) {
            try Task.checkCancellation()
            return value
        }
        if !tool.usesModel {
            return try await tool.run(input: input, provider: nil, keepIndentation: keepIndentation, update: update)
        }
        try Task.checkCancellation()
        let fallback = config.defaultModel
        var attempted = Set<AssistModelRef>()
        for ref in [tool.modelOverride, fallback].compactMap({ $0 }) {
            guard attempted.insert(ref).inserted, config.active(ref.providerID) else { continue }
            try Task.checkCancellation()
            refresh(ref.providerID)
            await loading[ref.providerID]?.value
            try Task.checkCancellation()
            guard let profile = config.resolve(ref, in: models) else { continue }
            do {
                return try await tool.run(input: input, provider: profile, keepIndentation: keepIndentation, update: update)
            } catch let error as AssistProviderError {
                try Task.checkCancellation()
                guard config.provider(profile.id)?.keyID == profile.keyID, config.active(profile.id) else { throw error }
                // Only explicit pre-generation rejection can retry. Never replay a partial response.
                if error.denied {
                    invalidate(profile.id)
                    issues[profile.id] = "Access denied. Check the API key."
                    checked[profile.id] = Date()
                } else if error == .httpStatus(404) {
                    models[profile.id]?.removeAll { $0 == ref.model }
                } else { throw error }
                if ref == fallback { throw error }
            }
        }
        throw AssistFailure("No available model. Check active providers and the default in Assist → Models.")
    }

    func ask(_ messages: [AssistMessage], using ref: AssistModelRef,
             update: @escaping @MainActor (String) -> Void) async throws -> String {
        refresh(ref.providerID)
        await loading[ref.providerID]?.value
        try Task.checkCancellation()
        guard config.defaultModel == ref, let provider = config.resolve(ref, in: models) else {
            throw AssistFailure("Choose an available default model in Assist settings.")
        }
        do {
            return try await AssistClient.complete(provider, messages: messages, onUpdate: update)
        } catch let error as AssistProviderError {
            if error.denied, config.provider(ref.providerID)?.keyID == provider.keyID {
                invalidate(ref.providerID)
                issues[ref.providerID] = "Access denied. Check the API key."
                checked[ref.providerID] = Date()
            }
            throw error
        }
    }

    func chat(_ messages: [AssistMessage], using ref: AssistModelRef, webQuery: String?, stats: Bool,
              previousResults: [URL],
              update: @escaping @MainActor (ChatOutput) -> Void) async throws -> ChatOutput {
        refresh(ref.providerID)
        await loading[ref.providerID]?.value
        try Task.checkCancellation()
        guard let provider = config.resolve(ref, in: models) else {
            throw AssistFailure("Chat model unavailable. Choose another active model.")
        }
        do {
            return try await AssistClient.chat(provider, messages: messages, webQuery: webQuery, stats: stats,
                                               tools: ChatTool.enabled(), previousResults: previousResults, update: update)
        } catch let error as AssistProviderError {
            if error.denied && config.provider(ref.providerID)?.keyID == provider.keyID {
                invalidate(ref.providerID)
                issues[ref.providerID] = "Access denied. Check the API key."
                checked[ref.providerID] = Date()
            }
            throw error
        }
    }

    var mainShortcut: String {
        UserDefaults.standard.string(forKey: DefaultsKey.assistShortcut) ?? GlobalShortcut.assistDefault.storageValue
    }

    func validateShortcut(_ raw: String, tool: UUID?, chat: Bool = false, preset: UUID? = nil) throws {
        if let other = AssistChat.shared.presets.first(where: { item in
            item.id != preset && (item.shortcut.map { AssistBinding.overlaps(raw, $0) } ?? false)
        }) { throw AssistFailure("Already used by /" + other.name + ".") }
        if !chat && AssistChat.keyEnabled && AssistBinding.overlaps(AssistChat.shortcut, raw)
            && !config.actions.contains(where: { $0.id == tool && $0.shortcut == raw }) {
            throw AssistFailure("This shortcut opens Chat.")
        }
        if (chat || preset != nil) && AssistBinding.overlaps(mainShortcut, raw) {
            throw AssistFailure("This shortcut opens Assist.")
        }
        if tool != nil && AssistBinding.overlaps(mainShortcut, raw) {
            throw AssistFailure("This shortcut opens Assist.")
        }
        if let other = config.actions.first(where: { item in
            item.id != tool && (item.shortcut.map { AssistBinding.overlaps(raw, $0) } ?? false)
        }) { throw AssistFailure("Already used by " + other.name + ".") }
        let physical = AssistBinding(raw: raw)
        if let value = physical?.generic ?? GlobalShortcut(storageValue: raw),
           value.conflictsWithSystemShortcut(for: nil) || GlobalShortcutRole.conflict(for: value, excluding: .assist) != nil {
            throw AssistFailure("This shortcut is already in use by macOS or another feature.")
        }
    }

    func setShortcut(_ shortcut: String?, for id: UUID) throws {
        // A new tool has no runnable definition until its first save.
        guard let index = config.actions.firstIndex(where: { $0.id == id }) else { return }
        if let shortcut { try validateShortcut(shortcut, tool: id) }
        var next = config
        next.actions[index].shortcut = shortcut
        try save(next)
    }

    func setFallback(_ enabled: Bool, for id: UUID) throws {
        var next = config
        guard let index = next.actions.firstIndex(where: { $0.id == id && $0.kind == .convert }) else { return }
        next.actions[index].fallbackToModel = enabled
        try save(next)
    }

    func store(_ tool: AssistAction) throws {
        var next = config
        var tool = tool
        tool.name = tool.name.trimmingCharacters(in: .whitespacesAndNewlines)
        try next.upsert(tool)
        if let raw = tool.shortcut { try validateShortcut(raw, tool: tool.id) }
        try save(next)
    }

    func remove(_ tool: AssistAction) throws {
        var next = config
        next.actions.removeAll { $0.id == tool.id }
        try save(next)
    }

    private func releaseHotkeys() {
        keys.forEach { $0.unregister() }
        keys.removeAll()
    }

    func suspend() {
        releaseHotkeys()
        _ = AssistKeyboard.shared.configure([:])
    }

    func sync() {
        releaseHotkeys()
        var failed = Set<UUID>()
        guard AppFeature.assist.isAvailable, !ShortcutCapture.isCapturing else {
            _ = AssistKeyboard.shared.configure([:])
            conflicts = []
            return
        }
        var physical: [AssistBinding: AssistKeyboard.Handler] = [:]
        var physicalTools = Set<UUID>()
        let chat = AssistChat.shared
        chat.keyFailed = false
        var chatPhysical = false
        if AssistChat.keyEnabled {
            let raw = AssistChat.shortcut
            if (try? validateShortcut(raw, tool: nil, chat: true)) == nil {
                chat.keyFailed = true
            } else if let binding = AssistBinding(raw: raw) {
                physical[binding] = { chat.toggle() }
                chatPhysical = true
            } else if let shortcut = GlobalShortcut(storageValue: raw) {
                let key = QuickToolHotkey(id: 29998)
                key.onPress = { chat.toggle() }
                if key.sync(enabled: true, shortcut: shortcut, storageKey: AssistChat.shortcutKey) {
                    keys.append(key)
                } else { chat.keyFailed = true }
            }
        }
        var presetKeys = Set<AssistBinding>()
        var presetFailures = Set<UUID>()
        for preset in chat.presets {
            guard let raw = preset.shortcut else { continue }
            guard let binding = AssistBinding(raw: raw),
                  (try? validateShortcut(raw, tool: nil, preset: preset.id)) != nil else {
                presetFailures.insert(preset.id)
                continue
            }
            physical[binding] = { chat.trigger(preset) }
            presetKeys.insert(binding)
        }
        func installBindings() -> Bool {
            let installed = AssistKeyboard.shared.configure(physical, presets: presetKeys)
            if !installed {
                presetFailures.formUnion(chat.presets.filter { $0.shortcut != nil }.map(\.id))
                if chatPhysical { chat.keyFailed = true }
            }
            chat.presetFailures = presetFailures
            return installed
        }
        guard UserDefaults.standard.bool(forKey: DefaultsKey.assistShortcutEnabled) else {
            _ = installBindings()
            conflicts = []
            return
        }
        if let main = AssistBinding(raw: mainShortcut) {
            physical[main] = { AssistSession.shared.invoke() }
        }
        for action in config.actions {
            guard let raw = action.shortcut else { continue }
            if let binding = AssistBinding(raw: raw) {
                guard (try? validateShortcut(raw, tool: action.id)) != nil else { failed.insert(action.id); continue }
                physical[binding] = { AssistSession.shared.invoke(action) }
                physicalTools.insert(action.id)
                continue
            }
            guard let shortcut = GlobalShortcut(storageValue: raw) else { failed.insert(action.id); continue }
            let key = QuickToolHotkey(id: 30000 + UInt32(keys.count))
            key.onPress = { AssistSession.shared.invoke(action) }
            if AssistBinding.overlaps(mainShortcut, raw) || GlobalShortcutRole.conflict(for: shortcut, excluding: .assist) != nil ||
                shortcut.conflictsWithSystemShortcut(for: nil) ||
                !key.sync(enabled: true, shortcut: shortcut, storageKey: "assist.tool." + action.id.uuidString) {
                key.unregister()
                failed.insert(action.id)
            } else { keys.append(key) }
        }
        let installed = installBindings()
        if !installed { failed.formUnion(physicalTools) }
        if AssistBinding(raw: mainShortcut) != nil { AssistSession.shared.physicalUnavailable(!installed) }
        conflicts = failed
    }
}

extension AssistMode {
    var title: String {
        switch self {
        case .preview: return "Review first"
        case .copy: return "Copy"
        case .replace: return "Replace immediately"
        case .insertBelow: return "Insert below"
        }
    }
}

extension AssistKind {
    var title: String {
        switch self {
        case .transform: return "AI instruction"
        case .regex: return "Regex builder · AI"
        case .fixed: return "Fixed text"
        case .convert: return "Format conversion"
        case .spacing: return "Clean up spacing"
        }
    }
}
