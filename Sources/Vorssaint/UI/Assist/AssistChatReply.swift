// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Anvesh

import SwiftUI

struct ChatCopy: View {
    let value: String
    let title: String
    var table: [[String]]? = nil
    @State private var copied = false

    static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    var body: some View {
        Button {
            if let table {
                let item = NSPasteboardItem()
                item.setString(ChatBlock.html(table), forType: .html)
                item.setString(ChatBlock.tsv(table), forType: .init("public.utf8-tab-separated-values-text"))
                item.setString(value, forType: .init("net.daringfireball.markdown"))
                item.setString(value, forType: .string)
                NSPasteboard.general.clearContents()
                NSPasteboard.general.writeObjects([item])
            } else { Self.copy(value) }
            copied = true
        } label: {
            Image(systemName: copied ? "checkmark" : "doc.on.doc").font(.system(size: 14)).frame(width: 26, height: 24)
        }.buttonStyle(.plain).help(title).accessibilityLabel(title)
            .task(id: copied) {
                guard copied else { return }
                try? await Task.sleep(for: .seconds(1.3))
                copied = false
            }
    }
}

private struct ChatCommandLabel: View {
    let name: String
    let preview: String?
    @State private var overLabel = false
    @State private var overPreview = false
    @State private var showing = false

    var body: some View {
        Text(verbatim: "/" + name)
            .fontWeight(.medium).foregroundStyle(Color.accentColor)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(Color.accentColor.opacity(0.1), in: RoundedRectangle(cornerRadius: 5))
            .contentShape(Rectangle())
            .onHover { overLabel = $0 }
            .onTapGesture { showing = preview != nil }
            .task(id: (overLabel || overPreview) && preview != nil) {
                let visible = (overLabel || overPreview) && preview != nil
                guard visible != showing else { return }
                do {
                    try await Task.sleep(for: .milliseconds(visible ? 150 : 220))
                    showing = visible
                } catch { return }
            }
            .popover(isPresented: $showing, arrowEdge: .bottom) {
                ScrollView {
                    Text(verbatim: preview ?? "")
                        .font(.system(size: 14)).lineSpacing(3).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(14)
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(width: 390).frame(maxHeight: 280)
                .onHover { overPreview = $0 }
                .onDisappear { overPreview = false }
            }
    }
}

struct ChatReply: View {
    let turn: AssistChat.Exchange
    var streaming = false
    @AppStorage("assist.chat.stats") private var stats = false
    @AppStorage("assist.chat.reasoning") private var reasoning = true

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                if let command = turn.command {
                    ChatCommandLabel(name: command.preset.name, preview: turn.presetText)
                    if !command.extra.isEmpty {
                        Text(verbatim: command.extra).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                } else {
                    Text(verbatim: turn.prompt).foregroundStyle(.secondary).textSelection(.enabled)
                }
            }
            .lineSpacing(3).padding(.leading, 10)
            .overlay(alignment: .leading) {
                Capsule().fill(Color.accentColor.opacity(0.65)).frame(width: 3)
            }
            if !turn.output.tools.isEmpty {
                Label(turn.output.tools.joined(separator: " · "), systemImage: "wrench.and.screwdriver")
                    .font(.system(size: 13)).foregroundStyle(.secondary)
            }
            if reasoning && !turn.output.reasoning.isEmpty {
                DisclosureGroup(streaming && turn.output.answer.isEmpty ? "Thinking…" : "Reasoning") {
                    Text(verbatim: turn.output.reasoning).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                }.font(.system(size: 14)).foregroundStyle(.secondary)
            }
            if streaming && turn.output.answer.isEmpty {
                ProgressView().controlSize(.small)
            } else {
                ChatMarkdown(answer: turn.output.answer).equatable()
                HStack {
                    Spacer(minLength: 0)
                    Text(turn.model).lineLimit(1).truncationMode(.middle).help(turn.model)
                    if stats && !streaming { Text(turn.output.rate).monospacedDigit() }
                    ChatCopy(value: turn.output.answer, title: "Copy full response")
                }.font(.system(size: 13)).foregroundStyle(.secondary)
            }
        }.font(.system(size: 15)).frame(maxWidth: .infinity, alignment: .leading)
    }

}

// Streaming updates should not parse completed turns or rebuild unchanged
// inline Markdown, code and tables on each token.
private struct ChatMarkdown: View, Equatable {
    let answer: String

    var body: some View {
        let blocks = ChatBlock.parse(answer)
        VStack(alignment: .leading, spacing: 5) {
            ForEach(blocks.indices, id: \.self) { i in
                ChatMarkdownBlock(block: blocks[i]).equatable()
            }
        }.transaction { $0.animation = nil }
    }
}

private struct ChatMarkdownBlock: View, Equatable {
    let block: ChatBlock

    private static let links = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)

    private func inline(_ value: String) -> Text {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        var text = (try? AttributedString(markdown: value, options: options)) ?? AttributedString(value)
        let plain = String(text.characters)
        if plain.contains("://"), let links = Self.links {
            for match in links.matches(in: plain, range: NSRange(plain.startIndex..., in: plain)) {
                guard let url = match.url, ["http", "https"].contains(url.scheme),
                      let range = Range(match.range, in: text), text[range].link == nil else { continue }
                text[range].link = url
            }
        }
        return Text(text)
    }

    @ViewBuilder var body: some View {
        switch block {
        case .gap:
            Color.clear.frame(height: 2)
        case .divider:
            Divider().padding(.vertical, 4)
        case .quote(let value):
            inline(value).foregroundStyle(.secondary).textSelection(.enabled)
                .padding(.leading, 10).lineSpacing(3)
                .overlay(alignment: .leading) { Capsule().fill(.secondary.opacity(0.5)).frame(width: 3) }
        case let .item(marker, value, depth):
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Text(verbatim: marker).monospacedDigit().foregroundStyle(.secondary)
                inline(value).textSelection(.enabled).lineSpacing(3)
            }.padding(.leading, CGFloat(depth) * 14)
        case .line(let value):
            let heading = value.prefix(while: { $0 == "#" })
            if (1...6).contains(heading.count) && value.dropFirst(heading.count).first == " " {
                inline(String(value.dropFirst(heading.count + 1))).font(.system(size: heading.count == 1 ? 17 : 16, weight: .semibold))
                    .textSelection(.enabled)
            } else {
                inline(value).textSelection(.enabled).lineSpacing(3)
            }
        case let .code(language, code):
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(language.isEmpty ? "Code" : language).lineLimit(1)
                    Spacer()
                    ChatCopy(value: code, title: "Copy code")
                }.font(.system(size: 13)).foregroundStyle(.secondary)
                ScrollView(.horizontal) {
                    Text(verbatim: code).font(.system(size: 15, design: .monospaced)).textSelection(.enabled).fixedSize()
                }
            }.padding(10).background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 9))
        case .table(let rows):
            VStack(spacing: 4) {
                HStack {
                    Text("Table")
                    Spacer()
                    ChatCopy(value: ChatBlock.markdown(rows), title: "Copy table", table: rows)
                }.font(.system(size: 13)).foregroundStyle(.secondary)
                ScrollView(.horizontal) {
                    Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 1) {
                        ForEach(rows.indices, id: \.self) { i in
                            GridRow {
                                ForEach(rows[i].indices, id: \.self) { j in
                                    inline(rows[i][j]).fontWeight(i == 0 ? .semibold : .regular)
                                        .textSelection(.enabled).padding(9).frame(maxWidth: 300, alignment: .leading)
                                }
                            }.background(Color.primary.opacity(i == 0 ? 0.10 : 0.04))
                        }
                    }
                }
            }
        }
    }
}
