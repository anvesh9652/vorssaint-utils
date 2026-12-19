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

    func connect(_ provider: AssistProvider, key: String, clear: Bool) throws {
        try AssistClient.validate(provider)
        var next = config
        var saved = provider
        let old = config.provider
        // A new endpoint never inherits a token. Commit its new Keychain
        // entry before replacing the old profile, then retire the old key.
        let rotate = clear || !key.isEmpty || old?.baseURL != saved.baseURL
        if rotate {
            saved.id = UUID()
            if !clear && !key.isEmpty { try AssistClient.setKey(key, for: saved.id) }
        } else if let old { saved.id = old.id }
        next.provider = saved
        do { try save(next) }
        catch {
            if rotate { try? AssistClient.setKey(nil, for: saved.id) }
            throw error
        }
        if rotate, let old { try AssistClient.setKey(nil, for: old.id) }
    }

    func disconnect() throws {
        guard let old = config.provider else { return }
        var next = config
        next.provider = nil
        try AssistClient.setKey(nil, for: old.id)
        try save(next)
    }

    func store(_ tool: AssistAction) throws {
        var next = config
        var tool = tool
        tool.name = tool.name.trimmingCharacters(in: .whitespacesAndNewlines)
        try next.upsert(tool)
        if let raw = tool.shortcut, let value = GlobalShortcut(storageValue: raw),
           value.conflictsWithSystemShortcut(for: nil) || GlobalShortcutRole.conflict(for: value, excluding: nil) != nil {
            throw AssistFailure("This shortcut is already in use by macOS or another feature.")
        }
        try save(next)
    }

    func remove(_ tool: AssistAction) throws {
        var next = config
        next.actions.removeAll { $0.id == tool.id }
        try save(next)
    }

    func suspend() {
        keys.forEach { $0.unregister() }
        keys.removeAll()
    }

    func sync() {
        suspend()
        var failed = Set<UUID>()
        guard AppFeature.assist.isAvailable, !ShortcutCapture.isCapturing,
              UserDefaults.standard.bool(forKey: DefaultsKey.assistShortcutEnabled) else {
            conflicts = []
            return
        }
        for action in config.actions {
            guard let raw = action.shortcut, let shortcut = GlobalShortcut(storageValue: raw) else { continue }
            let key = QuickToolHotkey(id: 30000 + UInt32(keys.count))
            key.onPress = { AssistSession.shared.invoke(action) }
            if GlobalShortcutRole.conflict(for: shortcut, excluding: nil) != nil ||
                shortcut.conflictsWithSystemShortcut(for: nil) ||
                !key.sync(enabled: true, shortcut: shortcut, storageKey: "assist.tool." + action.id.uuidString) {
                key.unregister()
                failed.insert(action.id)
            } else { keys.append(key) }
        }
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
