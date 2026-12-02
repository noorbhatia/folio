import FolioEngine
import Quire
import SwiftUI

/// A saved Turn: the Question, then the Answer with its Sources and flags, or why there's no Answer.
struct TurnView: View {
    let turn: Turn
    /// How it ended, if it was asked in this launch: the passages and reason a Turn doesn't save.
    let ending: AnswerState?
    let onSource: (SourceRef) -> Void

    private var refusal: String? { if case .refused(let reason) = ending?.phase { reason } else { nil } }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(turn.question).font(.headline)
            switch turn.outcome {
            case .answered:
                answer
            case .notFound:
                Text("Not found in your documents.")
                passages("Closest passages")
            case .searchOnly:
                Text("No written answer: the answer model was unavailable.")
                passages("Best passages")
            case .refused:
                Text(refusal ?? "The model declined to answer.")
                passages("Closest passages")
            case .stopped:
                Text("Stopped before anything relevant was read.")
            }
            Text(String(format: "%.1fs", turn.seconds)).font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var answer: some View {
        Text(answerText(turn.answer, linked: true))
            .environment(\.openURL, OpenURLAction { url in
                guard let number = citationNumber(url) else { return .discarded }  // answerText already drops other links
                if let citation = turn.evidence.first(where: { $0.number == number }) { onSource(SourceRef(citation)) }
                return .handled
            })
        if let coverage = turn.coverage {
            Text(Self.line(coverage)).font(.caption).foregroundStyle(.secondary)
        }
        if turn.flags.contains(.partial) {
            Label("Partial answer: reading was stopped early.", systemImage: "exclamationmark.triangle")
        }
        if turn.flags.contains(.uncited) {
            Label("No sources cited: treat with caution.", systemImage: "exclamationmark.triangle")
            sources("Closest passages", Array(turn.evidence.prefix(3)))
        } else {
            sources("Sources", turn.cited)
        }
        if turn.flags.contains(.searchedWithinTags) {
            Text("Tip: that document is too long to read whole in Quick mode; Deep reads all of it.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private func sources(_ title: String, _ citations: [Citation]) -> some View {
        if !citations.isEmpty {
            Text(title).font(.subheadline.bold())
            ForEach(citations, id: \.number) { SourceRow(number: $0.number, ref: SourceRef($0), onSource: onSource) }
        }
    }

    @ViewBuilder private func passages(_ title: String) -> some View {
        if let hits = ending?.passages, !hits.isEmpty {
            Text(title).font(.subheadline.bold())
            ForEach(hits, id: \.passage.id) { SourceRow(number: nil, ref: SourceRef($0.passage), onSource: onSource) }
        }
    }

    /// What a Deep Answer read, worded as the CLI's.
    private static func line(_ coverage: Coverage) -> String {
        var line = "Read \(coverage.passages) passage\(coverage.passages == 1 ? "" : "s") from \(coverage.documents) "
            + "document\(coverage.documents == 1 ? "" : "s")"
        if coverage.totalBatches > 1 { line += " in \(coverage.batches) of \(coverage.totalBatches) batches" }
        if coverage.refusedBatches > 0 {
            line += " · \(coverage.refusedBatches) batch\(coverage.refusedBatches == 1 ? "" : "es") skipped by the model"
        }
        return line
    }
}

/// The Answer being written: the Question, then its progress or the text so far, or why it failed.
struct AskingView: View {
    let asking: Asking
    let retry: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(asking.question).font(.headline)
            switch asking.state.phase {
            case .searching:
                HStack {
                    ProgressView().controlSize(.small)
                    Text("Searching…")
                }
            case .reading(let batch, let of, let documents):
                Text(verbatim: "Reading \(batch) of \(of) · \(documents.joined(separator: ", "))")
                ProgressView(value: Double(batch - 1), total: Double(of))
                    .accessibilityLabel("Reading batch \(batch) of \(of)")
            case .writing:
                Text(answerText(asking.state.text, linked: false))  // links come with the Citations, when it finishes
                    .environment(\.openURL, OpenURLAction { _ in .discarded })
            case .failed(let message):
                Label(message, systemImage: "exclamationmark.triangle")
                Button("Retry", action: retry)
            case .notFound, .searchOnly, .refused, .finished:
                EmptyView()  // .finished follows at once, and the saved Turn shows these
            }
        }
    }
}

/// One Source or passage: a full-width button that shows it in place.
private struct SourceRow: View {
    let number: Int?
    let ref: SourceRef
    let onSource: (SourceRef) -> Void

    var body: some View {
        Button { onSource(ref) } label: {
            HStack(alignment: .firstTextBaseline) {
                Text(number.map { "[\($0)]" } ?? "•").monospacedDigit()
                VStack(alignment: .leading, spacing: 2) {
                    Text(ref.documentName + (ref.anchor.page.map { " · p.\($0)" } ?? ""))
                    Text("“" + ref.text + "”").foregroundStyle(.secondary).lineLimit(2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}
