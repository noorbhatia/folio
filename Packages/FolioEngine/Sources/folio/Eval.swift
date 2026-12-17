import ArgumentParser
import FolioEngine
import Foundation
import Quire

struct Eval: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Measure search (and answer) quality against a Golden Set.",
        discussion: """
            A Golden Set is JSON Lines: {"q": "...", "expect": [{"doc": "lease.pdf", "page": 4, "quote": "60 days"}]} \
            or {"q": "...", "notFound": true}; add "in": ["lease.pdf"] to search only those documents. Runs against your library, or against a throwaway library built from --docs.
            """
    )

    @OptionGroup var options: LibraryOptions
    @Argument(help: "A Golden Set (.jsonl). With --draft, where to write the draft (default: print it).") var golden: String?
    @Option(help: "Draft a Golden Set of this many questions from random passages of your library.") var draft: Int?
    @Flag(help: "Also write answers with the answer model and score them.") var answers = false
    @Option(help: "Write every Question's Answer, Evidence and search candidates to this file as JSON Lines (implies --answers unless --search-only), for the judges in evals/.") var export: String?
    @Flag(help: "With --export: export search results only; don't write answers.") var searchOnly = false
    @Option(help: "Build a throwaway library from this folder instead of using yours.") var docs: String?
    @Option(name: .shortAndLong, help: "Candidates per search.") var k = 30
    @Flag(help: "Skip the re-ranker.") var noRerank = false
    @Option(help: "Not Found threshold τ on the re-rank score.") var threshold = Library.suggestedNotFoundThreshold
    @Option(help: "Experiment (with --docs): target tokens per passage.") var passageTokens: Int?
    @Flag(help: "Experiment (with --docs): embed passages with their document name and page.") var titlePrefix = false
    @Flag(help: "Experiment: fuse the re-ranker's order with the retrieval order.") var fuseRetrieval = false
    @Option(help: "Experiment: BM25 weight of document names (0 = text only).") var nameWeight = 0.0
    @Option(help: "Experiment: the vector search: automatic, exact, or approximate (the HNSW graph).") var vectorIndex = Configuration.VectorIndex.automatic
    @Option(help: "Experiment: with the approximate search, scan exactly when a filter covers at most this many passages.") var exactFilterLimit = Configuration().exactFilterLimit

    func run() async throws {
        if let draft { return try await drafting(draft) }
        if searchOnly, answers { throw ValidationError("--search-only and --answers can't be used together.") }
        if searchOnly, export == nil { throw ValidationError("--search-only only applies with --export.") }
        guard let golden else { throw ValidationError("Give a Golden Set (.jsonl), or --draft <n> to make one.") }
        let set = try GoldenSet(contentsOf: LibraryOptions.url(golden))
        var configuration = Configuration()
        configuration.fusion = fuseRetrieval ? .rerankAndRetrieval : .rerankOnly
        configuration.nameWeight = nameWeight
        configuration.vectorIndex = vectorIndex
        configuration.exactFilterLimit = exactFilterLimit
        if docs == nil, passageTokens != nil || titlePrefix {
            throw ValidationError("--passage-tokens and --title-prefix re-index the library; use them with --docs.")
        }
        if let passageTokens { configuration.passageTokens = passageTokens }
        configuration.titlePrefix = titlePrefix

        let scratch = FileManager.default.temporaryDirectory.appending(path: "folio-eval-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: scratch) }
        let library = try docs == nil ? options.open(configuration) : Library(directory: scratch, configuration: configuration)
        if let docs {
            Terminal.progress("Indexing \(docs)…")
            for try await _ in library.add([LibraryOptions.url(docs)]) {}
            Terminal.clearProgress()
        }
        let retrieval = try await report(set, library)
        let answered = answers || (export != nil && !searchOnly) ? try await answerReport(set, library) : nil
        if let export {
            let settings = EvalExport.Settings(k: k, rerank: !noRerank, threshold: threshold, configuration: configuration)
            let records = EvalExport.records(set, retrieval: retrieval, answers: answered, settings: settings)
            try EvalExport.jsonl(records).write(to: LibraryOptions.url(export), atomically: true, encoding: .utf8)
            print("\nWrote \(records.count) records to \(export).")
        }
    }

    private func report(_ set: GoldenSet, _ library: Library) async throws -> RetrievalReport {
        Terminal.progress("Searching \(set.items.count) questions…")
        let report = try await library.evaluate(set, limit: k, rerank: !noRerank, threshold: threshold)
        Terminal.clearProgress()
        let answerable = report.answerable.count
        print(Terminal.bold("Golden Set") + "  \(set.items.count) questions (\(answerable) answerable, \(set.items.count - answerable) not in the documents)")
        print(Terminal.bold("Search    ") + "  hit@1 \(pct(report.hitAt1)) · hit@5 \(pct(report.hitAt5)) · MRR@10 \(String(format: "%.2f", report.mrrAt10))")
        if !noRerank {
            var line = "  at τ = \(String(format: "%.2f", threshold)): answerable kept \(pct(report.answerableKept))"
            if let recall = report.notFoundRecall { line += " · Not Found recall \(pct(recall))" }
            if let precision = report.notFoundPrecision { line += " · precision \(pct(precision))" }
            if let suggested = report.suggestedThreshold { line += " · suggested τ \(String(format: "%.2f", suggested))" }
            print(Terminal.bold("Not Found ") + line)
        }
        print(Terminal.bold("Latency   ") + "  p50 \(ms(report.latencyP50)) · p95 \(ms(report.latencyP95))")
        let misses = report.answerable.filter { ($0.rank ?? .max) > 5 }
        if !misses.isEmpty { print(Terminal.yellow("\nNot in the top 5 (\(misses.count)):")) }
        for miss in misses {
            let best = miss.hits.first.map { "\($0.passage.documentName)\($0.passage.anchor.page.map { " p.\($0)" } ?? "")" } ?? "nothing"
            print("  ✗ \(miss.item.q)" + Terminal.dim("  rank \(miss.rank.map(String.init) ?? "—") · top hit: \(best)"))
        }
        let refused = report.answerable.filter(\.predictedNotFound)
        if !refused.isEmpty, !noRerank { print(Terminal.yellow("\nAnswerable but below τ (\(refused.count)):")) }
        for r in refused where !noRerank {
            print("  ! \(r.item.q)" + Terminal.dim("  top score \(String(format: "%.2f", r.topScore ?? .nan))"))
        }
        let leaked = report.results.filter { $0.item.isNotFound && !$0.predictedNotFound }
        if !leaked.isEmpty { print(Terminal.yellow("\nNot in the documents, but above τ (\(leaked.count)):")) }
        for r in leaked {
            print("  ! \(r.item.q)" + Terminal.dim("  top score \(String(format: "%.2f", r.topScore ?? .nan))"))
        }
        return report
    }

    private func drafting(_ count: Int) async throws {
        let model = options.answerModel()
        if case .unavailable(let reason) = await model.availability() {
            throw FolioError("Drafting needs the answer model, which is unavailable (\(reason)).")
        }
        let set = try await Drafter.draft(count, from: options.open(), model: model) { Terminal.progress("Drafting \($0)/\($1)…") }
        Terminal.clearProgress()
        if let golden {
            try set.jsonl().write(to: LibraryOptions.url(golden), atomically: true, encoding: .utf8)
            print("Wrote \(set.items.count) questions to \(golden). Check each one, fix or delete bad ones, and replace the EDIT ME lines.")
        } else {
            print(set.jsonl(), terminator: "")
        }
    }

    private func answerReport(_ set: GoldenSet, _ library: Library) async throws -> AnswerReport? {
        let model = options.answerModel()
        if case .unavailable(let reason) = await model.availability() {
            print(Terminal.yellow("\nAnswers skipped: the answer model is unavailable (\(reason))."))
            return nil
        }
        let report = try await Answerer(library: library, model: model, threshold: threshold).evaluate(set) {
            Terminal.progress("Answering \($0)/\($1)…")
        }
        Terminal.clearProgress()
        var line = "answered \(pct(report.answeredRate))"
        if let nf = report.notFoundRate { line += " · Not Found \(pct(nf))" }
        line += " · uncited \(pct(report.uncitedRate)) · citation validity \(pct(report.citationValidity))"
        if let contains = report.containsRate { line += " · contains \(pct(contains))" }
        print(Terminal.bold("\nAnswers   ") + "  " + line)
        let timing = [report.firstTokenP50.map { String(format: "first token p50 %.1fs", $0) },
                      report.totalP50.map { String(format: "total p50 %.1fs", $0) },
                      report.totalP95.map { String(format: "p95 %.1fs", $0) }].compactMap { $0 }
        if !timing.isEmpty { print(Terminal.bold("Latency   ") + "  " + timing.joined(separator: " · ")) }
        return report
    }

    private func pct(_ x: Double) -> String { "\(Int((x * 100).rounded()))%" }
    private func ms(_ d: Duration) -> String { "\(Int(d / .milliseconds(1))) ms" }
}

extension Configuration.VectorIndex: ExpressibleByArgument {}
