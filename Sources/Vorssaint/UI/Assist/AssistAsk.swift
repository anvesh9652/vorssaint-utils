// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import SwiftUI
import UniformTypeIdentifiers

/// Context is attached explicitly and never written back to the source.
struct AssistAsk: View {
    let source: String
    @ObservedObject private var library = AssistLibrary.shared
    @State private var question = ""
    @State private var history: [AssistMessage] = []
    @State private var partial = ""
    @State private var document: AssistDocument?
    @State private var operation: Task<Void, Never>?
    @State private var error = ""
    @State private var importing = false
    @State private var reference = false
    @State private var saved = false
    @State private var search = ""
    @State private var entries: [AssistMemory] = []
    @AppStorage("assist.keepRecentAnswers") private var recent = false

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                if saved {
                    TextField("Search saved answers", text: $search)
                } else {
                    Menu {
                        if !source.isEmpty {
                            Button("Attach current text") { attach(AssistDocument(name: "Current text", text: source)) }
                        }
                        Button("Choose text or PDF…") { importing = true }
                    } label: { Label("Attach", systemImage: "paperclip") }.fixedSize().disabled(operation != nil)
                    if let document {
                        Button(document.name) { reference.toggle() }.lineLimit(1).buttonStyle(.link)
                        Button { attach(nil) } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.plain).help("Remove context and clear related turns")
                    }
                    Spacer()
                    Button("New") { attach(nil); question = "" }.disabled(operation != nil)
                }
                Button(saved ? "Back" : "Saved") { saved.toggle() }.disabled(operation != nil)
            }
            if saved { savedList }
            else {
                ScrollViewReader { scroll in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 10) {
                            if reference, let document {
                                Text("\(document.text.utf16.count) characters · Read only").font(.caption).foregroundStyle(.secondary)
                                Text(verbatim: document.text).textSelection(.enabled)
                            } else if history.isEmpty && operation == nil {
                                Text(document == nil ? "Ask a question or drop a text file or PDF." : "Ask about the attached text.")
                                    .font(.headline)
                                Text("Only attached content and this conversation go to the model when you send.")
                                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                            } else {
                                ForEach(history) { turn in
                                    Text(turn.role == "user" ? "You" : "Assist").font(.caption.bold()).foregroundStyle(.secondary)
                                    Text(verbatim: turn.content).textSelection(.enabled)
                                }
                                if !partial.isEmpty { Text(verbatim: partial).textSelection(.enabled) }
                            }
                            Color.clear.frame(height: 1).id("end")
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(10)
                    }.background(Color.secondary.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
                        .onChange(of: partial) { _, _ in if !reference { scroll.scrollTo("end") } }
                        .onChange(of: history.count) { _, _ in scroll.scrollTo("end") }
                }
                if document != nil && operation == nil {
                    HStack {
                        Button("Summarize") { send("Summarize the key points.") }
                        Button("Next steps") { send("Extract explicit action items, owners and deadlines.") }
                        Button("Explain") { send("Explain this in simple language with an example.") }
                    }.controlSize(.small)
                }
                HStack {
                    TextField("Ask or follow up…", text: $question).onSubmit { send(question) }.disabled(operation != nil)
                    if operation != nil {
                        ProgressView().controlSize(.small)
                        Button("Stop") { stop() }
                    } else {
                        Button { send(question) } label: { Image(systemName: "arrow.up.circle.fill") }
                            .accessibilityLabel("Send question").disabled(question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
                HStack {
                    Text(library.config.label(library.config.defaultModel)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    Spacer()
                    if history.count >= 2, operation == nil {
                        Button("Save answer") { remember(favorite: true) }.buttonStyle(.link)
                    }
                }
            }
            if !error.isEmpty { Text(error).font(.caption).foregroundStyle(.orange).lineLimit(2).help(error) }
        }
        .onAppear { do { entries = try AssistMemory.load() } catch let failure { error = failure.localizedDescription } }
        .onDisappear { stop() }
        .onChange(of: library.config.defaultModel) { _, _ in attach(nil) }
        .dropDestination(for: URL.self) { urls, _ in
            guard urls.count == 1, let url = urls.first, url.isFileURL else { return false }
            load(url)
            return true
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.text, .pdf, .json, .commaSeparatedText]) { result in
            switch result {
            case .success(let url): load(url)
            case .failure(let failure): error = failure.localizedDescription
            }
        }
    }

    private var savedList: some View {
        VStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    if entries.isEmpty { Text("No saved answers").foregroundStyle(.secondary) }
                    ForEach(entries.filter { search.isEmpty || ($0.question + " " + $0.answer).localizedCaseInsensitiveContains(search) }) { entry in
                        HStack {
                            Button { update(entries.map { $0.id == entry.id ? $0.toggled : $0 }) } label: {
                                Image(systemName: entry.favorite ? "star.fill" : "star")
                            }.accessibilityLabel("Toggle favorite")
                            Text(entry.question).lineLimit(2).fontWeight(.medium)
                            Spacer()
                            Button("Reuse") { question = entry.answer; saved = false }
                            Button { update(entries.filter { $0.id != entry.id }) } label: {
                                Image(systemName: "trash")
                            }.accessibilityLabel("Delete saved answer")
                        }.buttonStyle(.plain)
                        Text(verbatim: entry.answer).textSelection(.enabled)
                        Divider()
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                Toggle("Keep last 10 answers", isOn: $recent)
                    .onChange(of: recent) { _, enabled in if !enabled { update(entries.filter(\.favorite)) } }
                Spacer()
                Button("Clear recent") { update(entries.filter(\.favorite)) }
            }.controlSize(.small)
            Text("Saved locally on this Mac. Turning history off clears non-favorites.").font(.caption).foregroundStyle(.secondary)
        }
    }

    private func remember(favorite: Bool) {
        guard history.count >= 2 else { return }
        let item = AssistMemory(question: history[history.count - 2].content, answer: history[history.count - 1].content,
                                favorite: favorite)
        if !favorite && entries.contains(where: { $0.favorite && $0.question == item.question && $0.answer == item.answer }) { return }
        update([item] + entries.filter { $0.question != item.question || $0.answer != item.answer })
    }

    private func update(_ values: [AssistMemory]) {
        do { entries = try AssistMemory.store(values, recent: recent) }
        catch let failure { error = failure.localizedDescription }
    }

    private func stop() {
        operation?.cancel()
        operation = nil
        partial = ""
    }

    private func attach(_ item: AssistDocument?) {
        stop()
        document = item
        reference = item != nil
        history = []
        saved = false
        error = ""
    }

    private func load(_ url: URL) {
        stop()
        error = ""
        operation = Task {
            do {
                let reader = Task.detached(priority: .userInitiated) { try AssistDocument.load(url) }
                let file = try await withTaskCancellationHandler(operation: { try await reader.value },
                                                                onCancel: { reader.cancel() })
                if !Task.isCancelled { attach(file) }
            } catch let failure {
                if !Task.isCancelled { error = failure.localizedDescription; operation = nil }
            }
        }
    }

    private func send(_ prompt: String) {
        guard operation == nil else { return }
        guard let model = library.config.defaultModel else { error = "Choose a default model in Assist settings."; return }
        error = ""
        reference = false
        operation = Task {
            do {
                let messages = try AssistConversation.messages(history: history, question: prompt, context: document?.text)
                let reply = try await library.ask(messages, using: model) { text in
                    if !Task.isCancelled { partial = text }
                }
                try Task.checkCancellation()
                history.append(AssistMessage(role: "user", content: prompt))
                history.append(AssistMessage(role: "assistant", content: reply))
                if recent { remember(favorite: false) }
                if question == prompt { question = "" }
            } catch let failure { if !Task.isCancelled { error = failure.localizedDescription } }
            if !Task.isCancelled { operation = nil; partial = "" }
        }
    }
}
