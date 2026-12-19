// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Carbon.HIToolbox
import CoreGraphics
import Foundation

/// Physical bindings are opt-in. Existing Carbon bindings still accept either hand.
struct AssistBinding: Hashable {
    let codes: Set<Int64>
    let taps: Int

    // Device-dependent bits from IOKit/hidsystem/IOLLEvent.h.
    private static let sides: [(Int64, UInt64, GlobalShortcutModifiers, String)] = [
        (59, 0x01, .control, "Left ⌃"), (62, 0x2000, .control, "Right ⌃"),
        (58, 0x20, .option, "Left ⌥"), (61, 0x40, .option, "Right ⌥"),
        (56, 0x02, .shift, "Left ⇧"), (60, 0x04, .shift, "Right ⇧"),
        (55, 0x08, .command, "Left ⌘"), (54, 0x10, .command, "Right ⌘")
    ]
    static let modifiers = Set(sides.map { $0.0 } + [63])
    static func held(_ flags: CGEventFlags, fn: Bool) -> Set<Int64> {
        var result = Set(sides.compactMap { flags.rawValue & $0.1 != 0 ? $0.0 : nil })
        if fn { result.insert(63) }
        return result
    }

    init(_ keys: Set<Int64>, taps: Int = 1) { codes = keys; self.taps = taps }

    init?(raw: String) {
        guard raw.hasPrefix("physical:") else { return nil }
        let tokens = raw.dropFirst(9).split(separator: "*", omittingEmptySubsequences: false)
        guard tokens.count == 1 || tokens.count == 2 else { return nil }
        let count = tokens.count == 1 ? 1 : Int(tokens[1]) ?? 0
        let parts = tokens[0].split(separator: "+", omittingEmptySubsequences: false)
        let keys = Set(parts.compactMap { Int64($0) })
        guard !keys.isEmpty, keys.count == parts.count, keys.allSatisfy({ (0...127).contains($0) }) else { return nil }
        guard count == 1 || ((2...3).contains(count) && keys.isSubset(of: Self.modifiers)) else { return nil }
        taps = count
        codes = keys
    }

    var raw: String { "physical:" + codes.sorted().map(String.init).joined(separator: "+") + (taps > 1 ? "*"+String(taps) : "") }
    var keys: Set<Int64> { codes.subtracting(Self.modifiers) }
    var flags: Set<Int64> { codes.intersection(Self.modifiers) }
    var generic: GlobalShortcut? {
        guard keys.count == 1, let key = keys.first, !codes.contains(63) else { return nil }
        var mods: GlobalShortcutModifiers = []
        for side in Self.sides where codes.contains(side.0) { mods.insert(side.2) }
        return GlobalShortcut(keyCode: key, modifiers: mods)
    }

    var title: String {
        var labels = Self.sides.filter { codes.contains($0.0) }.map { $0.3 }
        if codes.contains(63) { labels.append("Fn") }
        for key in keys.sorted() {
            labels.append(key == 57 ? "Caps Lock" : GlobalShortcut(keyCode: key, modifiers: []).displayString)
        }
        return labels.joined(separator: " + ") + (taps > 1 ? " × " + String(taps) : "")
    }

    static func label(_ raw: String) -> String {
        AssistBinding(raw: raw)?.title ?? GlobalShortcut(storageValue: raw)?.displayString ?? "Record"
    }

    static func overlaps(_ lhs: String, _ rhs: String) -> Bool {
        let a = AssistBinding(raw: lhs), b = AssistBinding(raw: rhs)
        if let a, let b {
            if a.flags != b.flags { return false }
            if a.keys.isEmpty || b.keys.isEmpty { return a == b }
            return a.keys.isSubset(of: b.keys) || b.keys.isSubset(of: a.keys)
        }
        let first = a?.generic ?? GlobalShortcut(storageValue: lhs)
        let second = b?.generic ?? GlobalShortcut(storageValue: rhs)
        return first != nil && first == second
    }
}

/// Modifier taps fire on release only if no key or mouse action used the hold.
struct AssistModifierTap {
    private var peak = Set<Int64>()
    private var used = false
    private var start: TimeInterval = 0

    mutating func cancel() { used = true }
    mutating func change(_ held: Set<Int64>, at time: TimeInterval) -> AssistBinding? {
        if held.isEmpty {
            defer { self = Self() }
            guard !used, !peak.isEmpty, time - start <= 0.65 else { return nil }
            return AssistBinding(peak)
        }
        if peak.isEmpty { start = time; used = false }
        if peak.isSubset(of: held) { peak = held }
        else if !held.isSubset(of: peak) { used = true }
        return nil
    }
}

/// Only delay a shorter binding when the same keys have a longer binding.
struct AssistTapSequence {
    static let interval: TimeInterval = 0.42
    private(set) var current: AssistBinding?
    private var last: TimeInterval = 0

    mutating func append(_ tap: AssistBinding, at time: TimeInterval) -> AssistBinding {
        let repeated = current?.codes == tap.codes && time - last <= Self.interval
        let count = repeated ? min(3, (current?.taps ?? 0) + 1) : 1
        let next = AssistBinding(tap.codes, taps: count)
        current = next
        last = time
        return next
    }
}
