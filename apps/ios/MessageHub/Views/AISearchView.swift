import SwiftUI

/// Under the word search when the hub's AI features are on: messages that match by meaning, and Ask AI, an answer
/// from your messages with [1] [2] citations that open the messages they came from. The same as the web app's
/// AiSearch (apps/web/src/components/AiSearch.tsx) and the desktop app's.
struct AISearchSection: View {
    @Environment(AppModel.self) private var app
    let query: String
    var onOpen: (String, Int64?) -> Void

    @State private var hits: [MeaningHit] = []
    @State private var searched = ""
    @State private var searchError: String?
    @State private var answer: AIAnswer?
    @State private var answeredFor = ""
    @State private var asking = false
    @State private var askError: String?

    init(query: String, onOpen: @escaping (String, Int64?) -> Void) {
        self.query = query
        self.onOpen = onOpen
    }

    var body: some View {
        Section {
            if let askError, answeredFor == query { Text(askError).font(.footnote).foregroundStyle(.red) }
            if let answer, answeredFor == query { AnswerCard(answer: answer, onOpen: onOpen) }
            if searched != query {
                Label("Searching by meaning", systemImage: "sparkle.magnifyingglass").font(.footnote).foregroundStyle(.secondary)
            } else if let searchError {
                Text(searchError).font(.footnote).foregroundStyle(.secondary)
            } else if hits.isEmpty {
                Text("Nothing close in meaning yet. Messages are indexed in the background.")
                    .font(.footnote).foregroundStyle(.secondary)
            } else {
                ForEach(hits.prefix(8)) { h in
                    Button { onOpen(h.tid, h.messageId) } label: { MeaningRow(hit: h) }.buttonStyle(.plain)
                }
            }
        } header: {
            HStack {
                Text("By meaning")
                Spacer()
                Button { ask() } label: {
                    if asking { ProgressView().controlSize(.small) } else { Label("Ask AI", systemImage: "sparkles") }
                }
                .font(.footnote.weight(.semibold))
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .disabled(asking)
                .accessibilityIdentifier("askAI")
                .textCase(nil)
            }
        }
        // Wait for a pause in typing, so every keystroke doesn't become a request.
        .task(id: query) {
            try? await Task.sleep(nanoseconds: 600_000_000)
            guard !Task.isCancelled else { return }
            do {
                let found = try await app.aiSearch(query)
                guard !Task.isCancelled else { return }
                hits = found
                searchError = nil
            } catch {
                guard !Task.isCancelled else { return }
                hits = []
                searchError = error.localizedDescription
            }
            searched = query
        }
    }

    private func ask() {
        let q = query
        asking = true
        askError = nil
        Task {
            defer { asking = false }
            do {
                let a = try await app.aiAsk(q)
                answer = a
                answeredFor = q
            } catch {
                askError = error.localizedDescription
                answeredFor = q
                answer = nil
            }
        }
    }
}

private struct MeaningRow: View {
    @Environment(AppModel.self) private var app
    let hit: MeaningHit
    var number: Int? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text((number.map { "[\($0)] " } ?? "") + ((hit.threadTitle ?? "").isEmpty ? "Conversation" : hit.threadTitle!))
                    .font(.subheadline.weight(.semibold)).lineLimit(1)
                Spacer()
                Text(Fmt.listTime(Fmt.parse(hit.firstSentAt), now: app.now)).font(.footnote).foregroundStyle(.secondary)
            }
            Text(hit.snippet).font(.subheadline).foregroundStyle(.secondary).lineLimit(3)
        }
        .contentShape(Rectangle())
    }
}

/// The answer, with its [1] [2] citations as links to the messages they came from.
private struct AnswerCard: View {
    let answer: AIAnswer
    var onOpen: (String, Int64?) -> Void
    @State private var showSources = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(cited)
                .font(.body)
                .textSelection(.enabled)
                .environment(\.openURL, OpenURLAction { url in
                    guard url.scheme == "mhcite", let n = Int(url.host ?? ""),
                          let s = answer.sources.first(where: { $0.n == n }) else { return .systemAction }
                    onOpen(s.tid, s.messageId)
                    return .handled
                })
            if !answer.sources.isEmpty {
                DisclosureGroup(isExpanded: $showSources) {
                    ForEach(answer.sources) { s in
                        Button { onOpen(s.tid, s.messageId) } label: { MeaningRow(hit: s, number: s.n) }.buttonStyle(.plain)
                    }
                } label: {
                    let n = answer.sources.count
                    Text("From \(n) conversation\(n == 1 ? "" : "s")").font(.footnote)
                }
            }
            Text("AI answer" + (answer.model.map { " (\($0.split(separator: "/").last.map(String.init) ?? $0))" } ?? "")
                 + ". Check the messages before relying on it.")
                .font(.caption2).foregroundStyle(.secondary)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 14).fill(Color.accentColor.opacity(0.08)))
        .accessibilityIdentifier("aiAnswer")
    }

    /// The answer text with each [n] that has a source turned into a tappable link.
    private var cited: AttributedString {
        var out = AttributedString()
        let text = answer.answer
        let re = try! NSRegularExpression(pattern: #"\[(\d+)\]"#)
        let ns = text as NSString
        var last = 0
        for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            out += AttributedString(ns.substring(with: NSRange(location: last, length: m.range.location - last)))
            let n = Int(ns.substring(with: m.range(at: 1))) ?? 0
            var part = AttributedString(ns.substring(with: m.range))
            if answer.sources.contains(where: { $0.n == n }), let u = URL(string: "mhcite://\(n)") {
                part.link = u
                part.font = .body.weight(.semibold)
            }
            out += part
            last = m.range.location + m.range.length
        }
        out += AttributedString(ns.substring(from: last))
        return out
    }
}
