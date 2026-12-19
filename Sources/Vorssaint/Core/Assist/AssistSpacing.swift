// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

enum AssistSpacing {
    /// Only plain spaces and tabs are formatting. Preserve hard spaces,
    /// graphemes, blank lines and the document's exact line endings.
    static func clean(_ input: String, keepIndentation: Bool) -> String {
        var output = String()
        output.reserveCapacity(input.utf8.count)
        var atStart = true
        var pending = ""
        for scalar in input.unicodeScalars {
            if scalar == " " || scalar == "\t" {
                if atStart {
                    if keepIndentation { pending.unicodeScalars.append(scalar) }
                } else if pending.isEmpty {
                    pending = " "
                }
                continue
            }
            let newline = CharacterSet.newlines.contains(scalar)
            if !pending.isEmpty {
                if !newline { output.append(pending) }
                pending = ""
            }
            output.unicodeScalars.append(scalar)
            atStart = newline
        }
        return output
    }
}
