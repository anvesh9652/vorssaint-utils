// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Anvesh

import Foundation

/// Optional sibling of the host settings dictionary. Never register the envelope
/// as a preference or let an imported file choose arbitrary defaults keys.
enum AssistBackup {
    static let key = "io.github.anvesh9652.assist"
    static let legacyKeys: Set<String> = [
        DefaultsKey.panelUtilityAssist, DefaultsKey.assistShortcut, DefaultsKey.assistShortcutEnabled,
        DefaultsKey.assistKeepIndentation, AppFeature.assist.availabilityKey
    ]
    private static let flags = [
        "assist.chat.enabled", "assist.chat.command", "assist.chat.stats", "assist.chat.autoCopy",
        "assist.chat.tools", "assist.chat.reasoning", "assist.showDiff"
    ] + ChatTool.allCases.map(\.key)
    private static let keys = flags + [
        "assist.chat.shortcut", "assist.chat.minutes", "assist.chat.model", "assist.chat.presets"
    ]
    private static let invalid = AssistFailure("Unsupported or invalid Assist backup.")

    static func path(_ defaults: UserDefaults, _ override: URL?) -> URL? {
        override ?? (defaults === UserDefaults.standard ? AssistDisk.url : nil)
    }

    private static func configuration(_ data: Data) throws -> AssistConfiguration {
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              json["conversionRevision"] == nil || json["conversionRevision"] as? Int == 1 else { throw invalid }
        let config = try JSONDecoder().decode(AssistConfiguration.self, from: data)
        guard Set(config.actions.map(\.id)).count == config.actions.count else { throw invalid }
        for provider in config.providers { try AssistClient.validate(provider, requireModel: false) }
        return config
    }

    private static func local(_ url: URL) throws -> AssistConfiguration {
        guard FileManager.default.fileExists(atPath: url.path) else { return AssistConfiguration() }
        return try configuration(Data(contentsOf: url))
    }

    private static func checked(_ preferences: [String: Any]) throws -> [String: Any] {
        let values = preferences.filter { keys.contains($0.key) }
        for (name, value) in values {
            switch name {
            case "assist.chat.minutes":
                guard CFGetTypeID(value as CFTypeRef) != CFBooleanGetTypeID(),
                      let minutes = value as? Int, [0, 15, 30, 60].contains(minutes) else { throw invalid }
            case "assist.chat.shortcut":
                guard let raw = value as? String,
                      AssistBinding(raw: raw) != nil || GlobalShortcut(storageValue: raw) != nil else { throw invalid }
            case "assist.chat.model":
                guard let data = value as? Data else { throw invalid }
                _ = try JSONDecoder().decode(AssistModelRef?.self, from: data)
            case "assist.chat.presets":
                guard let data = value as? Data else { throw invalid }
                let presets = try JSONDecoder().decode([ChatPreset].self, from: data)
                guard Set(presets.map(\.id)).count == presets.count,
                      presets.compactMap(\.shortcut).allSatisfy({ AssistBinding(raw: $0) != nil }) else { throw invalid }
            default:
                guard CFGetTypeID(value as CFTypeRef) == CFBooleanGetTypeID() else { throw invalid }
            }
        }
        return values
    }

    static func snapshot(_ defaults: UserDefaults, at url: URL) throws -> [String: Any] {
        var config = try local(url)
        for i in config.providers.indices { config.providers[i].credentialID = nil }
        let prefs = keys.reduce(into: [String: Any]()) { $0[$1] = defaults.object(forKey: $1) }
        return ["version": 1, "configuration": try JSONEncoder().encode(config),
                "preferences": try checked(prefs)]
    }

    private struct Snapshot {
        var config: AssistConfiguration
        let preferences: [String: Any]
    }

    static func importing(_ payload: [String: Any], into host: [String: Any]) -> [String: Any]? {
        guard let section = payload[key] else { return host }
        guard !host.isEmpty else { return nil }
        var settings = host
        guard let block = section as? [String: Any], let version = block["version"],
              CFGetTypeID(version as CFTypeRef) != CFBooleanGetTypeID(), version as? Int == 1,
              let data = block["configuration"] as? Data, let config = try? configuration(data),
              let prefs = block["preferences"] as? [String: Any], let values = try? checked(prefs) else {
            settings = host.filter { !legacyKeys.contains($0.key) }
            settings[key] = false
            return settings
        }
        settings[key] = Snapshot(config: config, preferences: values)
        return settings
    }

    static func restore(_ incoming: [String: Any], in defaults: UserDefaults, url: URL?) -> [String: Any] {
        var host = incoming
        guard var snapshot = host.removeValue(forKey: key) as? Snapshot,
              let path = path(defaults, url) else { return host }
        do {
            let current = try local(path)
            for i in snapshot.config.providers.indices {
                let provider = snapshot.config.providers[i]
                // Never bind a foreign endpoint to a local Keychain entry, even
                // if the imported provider claims an existing UUID.
                if let previous = current.provider(provider.id), previous.baseURL == provider.baseURL {
                    snapshot.config.providers[i].credentialID = previous.credentialID
                } else {
                    snapshot.config.providers[i].credentialID = UUID()
                }
            }
            if current != snapshot.config { try AssistDisk.save(snapshot.config, to: path) }
            for name in keys {
                let value = snapshot.preferences[name]
                if defaults.object(forKey: name) as? NSObject != value as? NSObject {
                    defaults.set(value, forKey: name)
                }
            }
            return host
        } catch {
            NSLog("Assist settings could not be restored. Local Assist preferences were kept.")
            return host.filter { !legacyKeys.contains($0.key) }
        }
    }
}
