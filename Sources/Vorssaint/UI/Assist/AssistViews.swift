// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import SwiftUI

struct AssistSettings: View {
    @ObservedObject private var l10n = L10n.shared
    @AppStorage(DefaultsKey.panelUtilityAssist) private var showInPanel = true

    var body: some View {
        let strings = AssistStrings(l10n.language)
        Form {
            Section {
                HStack(spacing: 14) {
                    Image(systemName: AppFeature.assist.symbolName)
                        .font(.system(size: 31, weight: .medium))
                        .foregroundStyle(.white)
                        .frame(width: 54, height: 54)
                        .background(Color.accentColor.gradient, in: RoundedRectangle(cornerRadius: 13))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("Assist").font(.title2.bold())
                            Text("Phase 3.1").font(.caption.weight(.medium)).foregroundStyle(Color.accentColor)
                                .padding(.horizontal, 7).padding(.vertical, 3)
                                .background(Color.accentColor.opacity(0.1), in: Capsule())
                        }
                        Text(strings.detail).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.vertical, 5)
                Toggle(isOn: $showInPanel) {
                    Label(l10n.s.panelShowItem, systemImage: "wrench.and.screwdriver")
                }
            }
            AssistSelectionSettings()
            Section(strings.tool) {
                AssistEditor(compact: false)
                    .padding(.vertical, 6)
            }
        }
        .formStyle(.grouped)
    }
}

struct AssistPanel: View {
    @ObservedObject private var l10n = L10n.shared
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Button(action: close) {
                    Label("Assist", systemImage: "chevron.left").font(.headline)
                }
                .buttonStyle(.plain)
                .help(l10n.s.utilitiesSection)
                Spacer()
                Text(AssistStrings(l10n.language).tool).foregroundStyle(.secondary)
            }
            AssistEditor(compact: true).panelCard()
        }
    }
}

/// Each surface owns its draft. Only preferences are persisted or shared.
private struct AssistEditor: View {
    let compact: Bool
    @ObservedObject private var l10n = L10n.shared
    @AppStorage(DefaultsKey.assistKeepIndentation) private var keepIndentation = false
    @State private var input = ""
    @State private var copied: Bool?
    @State private var copying = false
    @FocusState private var focused: Bool

    var body: some View {
        let strings = AssistStrings(l10n.language)
        let output = AssistSpacing.clean(input, keepIndentation: keepIndentation)
        VStack(alignment: .leading, spacing: compact ? 9 : 10) {
            HStack {
                Label(strings.input, systemImage: "text.cursor").foregroundStyle(.secondary)
                Spacer()
                if input.isEmpty {
                    Button(strings.sample) { input = "   Relay    Utilities  \n   \(strings.tool)    " }
                        .buttonStyle(.link)
                } else {
                    Button(l10n.s.actionClear) { input = ""; focused = true }
                        .buttonStyle(.link)
                }
            }
            TextEditor(text: $input)
                .focused($focused)
                .font(.body)
                .autocorrectionDisabled()
                .scrollContentBackground(.hidden)
                .padding(6)
                .frame(height: compact ? 88 : 86)
                .background(.background, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8)
                    .stroke(focused ? Color.accentColor : Color.secondary.opacity(0.3),
                            lineWidth: focused ? 2 : 1))
                .accessibilityLabel(strings.input)
            Toggle(strings.indent, isOn: $keepIndentation).toggleStyle(.switch)
                .controlSize(.small)
            Divider()
            HStack {
                Label(strings.preview, systemImage: "eye").foregroundStyle(.secondary)
                if copied == false { Text(strings.failed).foregroundStyle(.red) }
                Spacer()
                Button { copy(output) } label: {
                    Label(copied == true ? l10n.s.urlCleanerCopied : l10n.s.menuCopy,
                          systemImage: copied == true ? "checkmark" : "doc.on.doc")
                }
                .buttonStyle(.borderedProminent)
                .disabled(copying || output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            ScrollView {
                Text(verbatim: output.isEmpty ? "—" : output)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
            }
            .frame(height: compact ? 76 : 78)
            .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
        }
        .onChange(of: input) { copied = nil }
        .onChange(of: keepIndentation) { copied = nil }
        .onDisappear { input = ""; copied = nil }
    }

    private func copy(_ output: String) {
        guard AppFeature.assist.isAvailable else { return }
        copying = true
        GeneralPasteboardAccess.shared.async({
            let board = NSPasteboard.general
            board.clearContents()
            return board.setString(output, forType: .string)
        }, then: { success in
            copying = false
            if AssistSpacing.clean(input, keepIndentation: keepIndentation) == output {
                copied = success
            }
        })
    }
}
