// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import SwiftUI

struct AssistComposer: View {
    @ObservedObject private var library = AssistLibrary.shared
    @Binding var command: AssistCommand
    let focusOnOpen: Bool
    let run: (AssistAction) -> Void
    @State private var focus = UUID()

    var body: some View {
        HStack(spacing: 8) {
            if let tool = command.selected {
                Button {
                    command = AssistCommand()
                    focus = UUID()
                } label: {
                    HStack(spacing: 5) {
                        Text(tool.name).lineLimit(1).fontWeight(.medium).frame(maxWidth: 148, alignment: .leading)
                        Image(systemName: "xmark").font(.caption2)
                    }.padding(.horizontal, 8).frame(height: 25)
                        .background(Color.accentColor.opacity(0.14), in: RoundedRectangle(cornerRadius: 6))
                }.buttonStyle(.plain).layoutPriority(2).help("Remove " + tool.name)
            } else {
                Button {
                    command.text = command.browsing ? "" : "/" + command.text
                    focus = UUID()
                } label: {
                    Image(systemName: command.browsing ? "magnifyingglass" : "command")
                        .font(.system(size: 12, weight: .medium))
                        .frame(width: 23, height: 23).background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 5))
                }.buttonStyle(.plain).help("Browse actions")
            }
            AssistInput(text: $command.text, focus: focus, autoFocus: focusOnOpen,
                placeholder: command.selected == nil ? "Describe a change or type /" :
                    (command.selected?.usesModel == true ? "Add instructions…" : "Return to run"),
                navigation: navigate, submit: submit)
                .frame(minWidth: 65, maxWidth: .infinity).layoutPriority(1)
            Button(action: submit) {
                Image(systemName: command.browsing ? "return" : "arrow.up.circle.fill").font(.title2)
            }.buttonStyle(.plain).foregroundStyle(Color.accentColor)
                .disabled(command.browsing ? matches.isEmpty : command.action == nil)
                .accessibilityLabel(command.browsing ? "Select action" : "Run action")
        }.padding(.horizontal, 10).frame(height: 44)
            .background(.background, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.accentColor.opacity(0.32)))
            .onChange(of: library.config.actions) { _, actions in
                if let selected = command.selected { command.selected = actions.first { $0.id == selected.id } }
            }
            .onChange(of: command.selected?.id) { _, _ in focus = UUID() }
    }

    private var matches: [AssistAction] { command.matches(library.config.ordered) }

    private func navigate(_ key: Selector) -> Bool {
        if key == #selector(NSResponder.deleteBackward(_:)), command.text.isEmpty, command.selected != nil {
            command = AssistCommand()
            return true
        }
        guard command.browsing else { return false }
        switch key {
        case #selector(NSResponder.moveUp(_:)):
            command.move(-1, count: matches.count)
        case #selector(NSResponder.moveDown(_:)): command.move(1, count: matches.count)
        case #selector(NSResponder.cancelOperation(_:)): command = AssistCommand()
        default: return false
        }
        return true
    }

    private func submit() {
        if command.browsing {
            let list = matches
            if list.indices.contains(command.index) { command.select(list[command.index]) }
        } else {
            var current = command
            if let selected = current.selected {
                guard let latest = library.config.actions.first(where: { $0.id == selected.id }) else {
                    command = AssistCommand()
                    return
                }
                current.selected = latest
            }
            guard let tool = current.action else { return }
            command = AssistCommand()
            run(tool)
        }
    }
}

struct AssistMatches: View {
    @Binding var command: AssistCommand
    @ObservedObject private var library = AssistLibrary.shared

    var body: some View {
        let items = command.matches(library.config.ordered)
        ScrollViewReader { scroll in
            ScrollView {
                VStack(spacing: 3) {
                    if items.isEmpty { Text("No matching actions").foregroundStyle(.secondary).padding() }
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, tool in
                        Button { command.select(tool) } label: {
                            HStack(spacing: 9) {
                                Image(systemName: tool.symbol).foregroundStyle(Color.accentColor).frame(width: 18)
                                Text(tool.name).lineLimit(1)
                                Spacer()
                                Text(tool.usesModel ? "AI" : "Local").font(.caption).foregroundStyle(.secondary)
                                if index == command.index { Image(systemName: "return").font(.caption) }
                            }.padding(.horizontal, 10).frame(height: 32)
                                .background(Color.accentColor.opacity(index == command.index ? 0.14 : 0),
                                            in: RoundedRectangle(cornerRadius: 8))
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain).id(tool.id).help(tool.detail)
                    }
                }
            }.onChange(of: command.index) { _, i in
                if items.indices.contains(i) { scroll.scrollTo(items[i].id) }
            }.onChange(of: command.text) { _, _ in
                if let first = items.first { scroll.scrollTo(first.id, anchor: .top) }
            }
        }
    }
}

/// Use AppKit's text commands so arrow keys and the standard Control-P/N
/// bindings navigate results without a global keyboard monitor.
private struct AssistInput: NSViewRepresentable {
    @Binding var text: String
    let focus: UUID
    let autoFocus: Bool
    let placeholder: String
    let navigation: (Selector) -> Bool
    let submit: () -> Void
    @Environment(\.isEnabled) private var enabled

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField()
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.delegate = context.coordinator
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setAccessibilityLabel("Describe a change or search actions")
        return field
    }
    func updateNSView(_ field: NSTextField, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        field.placeholderString = placeholder
        if field.stringValue != text { field.stringValue = text }
        field.isEnabled = enabled
        if enabled && coordinator.focus != focus {
            coordinator.focus = focus
            // The nonactivating panel can reset its first responder while it
            // becomes key. Repeat the initial request once after that transition.
            let initial = autoFocus && field.window?.isKeyWindow != true
            let request = { [weak field] in
                guard let field, field.isEnabled, let window = field.window, window.isKeyWindow else { return }
                if initial && window.firstResponder is NSTextView { return }
                window.makeFirstResponder(field)
                field.currentEditor()?.selectedRange = NSRange(location: field.stringValue.utf16.count, length: 0)
            }
            DispatchQueue.main.async { request() }
            if autoFocus { DispatchQueue.main.asyncAfter(deadline: .now() + 0.10) {
                if field.window?.firstResponder is NSWindow { request() }
            } }
        }
    }
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: AssistInput
        var focus: UUID?
        init(_ parent: AssistInput) {
            self.parent = parent
            focus = parent.autoFocus ? nil : parent.focus
        }
        func controlTextDidBeginEditing(_ notification: Notification) {
            guard let field = notification.object as? NSTextField,
                  let editor = field.currentEditor() as? NSTextView else { return }
            editor.isAutomaticSpellingCorrectionEnabled = false
            editor.isAutomaticTextReplacementEnabled = false
        }
        func controlTextDidChange(_ notification: Notification) {
            if let field = notification.object as? NSTextField {
                parent.text = (field.currentEditor() as? NSTextView)?.string ?? field.stringValue
            }
        }
        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard !textView.hasMarkedText() else { return false }
            if parent.text != textView.string { parent.text = textView.string }
            if selector == #selector(NSResponder.insertNewline(_:)) { parent.submit(); return true }
            return parent.navigation(selector)
        }
    }
}

struct AssistComparedText: View {
    let source: String
    let result: String
    let enabled: Bool
    @State private var formatted: AttributedString?

    var body: some View {
        Group {
            if enabled, let formatted { Text(formatted) }
            else { Text(verbatim: result) }
        }.textSelection(.enabled).lineSpacing(3)
            .frame(maxWidth: .infinity, alignment: .leading)
            .task(id: enabled ? [source, result] : []) {
                formatted = nil
                guard enabled else { return }
                let before = source, after = result
                let spans = await Task.detached(priority: .userInitiated) { AssistDiff.spans(before, after) }.value
                guard !Task.isCancelled else { return }
                var text = AttributedString()
                var previous: AssistDiff.Kind?
                for span in spans {
                    if previous == .removed && span.kind == .added {
                        text.append(AttributedString(" "))
                    }
                    previous = span.kind
                    var part = AttributedString(span.text)
                    switch span.kind {
                    case .removed:
                        part.strikethroughStyle = .single
                        part.backgroundColor = Color.red.opacity(0.19)
                    case .added:
                        part.underlineStyle = .single
                        part.backgroundColor = Color.green.opacity(0.22)
                    case .same: break
                    }
                    text.append(part)
                }
                formatted = text
            }
    }
}
