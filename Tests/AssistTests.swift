// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

enum AssistTests {
    static func run(_ suite: TestSuite) {
        let cases = [
            ("", "", ""),
            ("  \t ", "", ""),
            ("   One    two\tthree  ", "One two three", "   One two three"),
            ("\tfoo \r\n   \r\n  bar  \r", "foo\r\n\r\nbar\r", "\tfoo\r\n\r\n  bar\r"),
            ("  café\u{a0}☕️  👩🏽‍💻", "café\u{a0}☕️ 👩🏽‍💻", "  café\u{a0}☕️ 👩🏽‍💻"),
            ("a\t b\u{2028}  e\u{301}\n", "a b\u{2028}e\u{301}\n", "a b\u{2028}  e\u{301}\n"),
            ("A" + String(repeating: " ", count: 50000) + "B", "A B", "A B")
        ]
        for (input, plain, indented) in cases {
            for keep in [true, false] {
                let result = AssistSpacing.clean(input, keepIndentation: keep)
                suite.expect(result.utf8.elementsEqual((keep ? indented : plain).utf8), "spacing preserves exact content")
                suite.expect(AssistSpacing.clean(result, keepIndentation: keep) == result, "cleanup is idempotent")
            }
        }
        suite.expect(!AppFeature.assist.installedByDefault, "Assist is optional")
        suite.expect(AppFeature.assist.permissions == [.accessibility] && !AppFeature.assist.monitorsPermissionChanges,
                     "selection access is on demand without background polling")
        suite.expect(Defaults.registeredDefaults[DefaultsKey.assistKeepIndentation] as? Bool == false,
                     "leading spaces are trimmed by default")
        for available in [false, true] {
            for enabled in [false, true] {
                let active = AppFeature.activeFeatures(using: .accessibility,
                    isAvailable: { $0 == .assist && available },
                    boolFor: { $0 == DefaultsKey.assistShortcutEnabled && enabled }, stringFor: { _ in nil })
                suite.expect(active.contains(.assist) == (enabled && available),
                             "Only installed shortcut users need selection access")
            }
        }
        suite.expect(AppFeature.assist.onboardingPermissions.isEmpty, "Do not prompt during onboarding")
        suite.expect(GlobalShortcutRole.assist.feature == .assist &&
                     GlobalShortcutRole.assist.requiredEnableKeys == [DefaultsKey.assistShortcutEnabled],
                     "The recorder and feature share one shortcut gate")
        for language in AppLanguage.allCases {
            let s = AssistStrings(language)
            suite.expect([s.tool, s.detail, s.indent, s.input, s.preview, s.sample, s.failed].allSatisfy { !$0.isEmpty },
                         "Assist strings for \(language)")
        }
    }
}
