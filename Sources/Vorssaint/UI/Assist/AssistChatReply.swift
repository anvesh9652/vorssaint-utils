// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Anvesh

import SwiftUI

struct ChatCopy: View {
    let value: String
    let title: String
    @State private var copied = false

    static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    var body: some View {
        Button {
            Self.copy(value)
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

struct ChatReply: View {
    let turn: AssistChat.Exchange
    var streaming = false
    @AppStorage("assist.chat.stats") private var stats = false
    @AppStorage("assist.chat.reasoning") private var reasoning = true

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(verbatim: turn.commandLabel ?? turn.prompt)
                .foregroundStyle(.secondary).textSelection(.enabled).lineSpacing(3)
                .padding(.leading, 10)
                .overlay(alignment: .leading) {
                    Capsule().fill(Color.accentColor.opacity(0.65)).frame(width: 3)
                }
                .help(Text(verbatim: turn.expanded ?? ""))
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
                ForEach(Array(ChatBlock.parse(turn.output.answer).enumerated()), id: \.offset) { _, block in
                    render(block)
                }
                if turn.output.searchVerified == false {
                    Text("No web citations returned. Search could not be verified.").font(.system(size: 13)).foregroundStyle(.orange)
                }
                HStack {
                    Spacer(minLength: 0)
                    Text(turn.model).lineLimit(1).truncationMode(.middle).help(turn.model)
                    if stats && !streaming { Text(turn.output.rate).monospacedDigit() }
                    ChatCopy(value: turn.output.answer, title: "Copy full response")
                }.font(.system(size: 13)).foregroundStyle(.secondary)
            }
        }.font(.system(size: 15)).frame(maxWidth: .infinity, alignment: .leading)
    }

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

    @ViewBuilder private func render(_ block: ChatBlock) -> some View {
        switch block {
        case .line(let value):
            let heading = value.prefix(while: { $0 == "#" })
            if !heading.isEmpty && value.dropFirst(heading.count).first == " " {
                inline(String(value.dropFirst(heading.count + 1))).font(.system(size: heading.count == 1 ? 17 : 16, weight: .semibold))
                    .textSelection(.enabled)
            } else if value.hasPrefix("- ") || value.hasPrefix("* ") {
                HStack(alignment: .firstTextBaseline) { Text("•"); inline(String(value.dropFirst(2))).textSelection(.enabled) }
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
                    ChatCopy(value: ChatBlock.tsv(rows), title: "Copy table for a spreadsheet")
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
