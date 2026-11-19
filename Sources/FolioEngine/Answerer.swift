import Foundation
import Quire

public enum AnswerEvent: Sendable {
    case searching
    /// A Deep Answer is reading batch `batch` of `of`.
    case reading(batch: Int, of: Int, documents: [String])
    /// The Answer so far: no incomplete or invalid Citation, and nothing while it could still be NOT_FOUND.
    case text(String)
    case notFound(closest: [Hit])
    /// Apple Intelligence is unavailable, so these are the best Passages without a written Answer.
    case searchOnly(reason: String, hits: [Hit])
    case refused(reason: String, closest: [Hit])
    /// Always the last event, for every outcome.
    case finished(Turn)
}

/// Turns a Question into a cited Answer, using Quire for retrieval and a language model for writing.
public struct Answerer: Sendable {
    public let library: Library
    public let model: any LanguageModelPort
    /// Re-rank score below which a Question is Not Found (see `folio eval`).
    public let threshold: Float

    static let quickLimit = 30
    static let quickMaxPassages = 8
    static let quickReserve = 800

    public init(library: Library, model: any LanguageModelPort, threshold: Float = Library.suggestedNotFoundThreshold) {
        (self.library, self.model, self.threshold) = (library, model, threshold)
    }

    /// Answers `question`, limited to the tagged Documents when there are any, in the context of `thread`.
    public func answer(_ question: String, tags: Set<DocumentID>? = nil, mode: Mode = .quick, thread: Thread = Thread(),
                       stopReading: StopReading? = nil) -> AsyncThrowingStream<AnswerEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try await run(Request(question: question, tags: tags.flatMap { $0.isEmpty ? nil : $0 }, mode: mode,
                                          thread: thread, stopReading: stopReading)) { continuation.yield($0) }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    struct Request {
        let question: String
        let tags: Set<DocumentID>?
        let mode: Mode
        let thread: Thread
        let stopReading: StopReading?
        let start = ContinuousClock.now
    }

    typealias Emit = @Sendable (AnswerEvent) -> Void

    private func run(_ request: Request, emit: Emit) async throws {
        emit(.searching)
        let query = request.question
        let earlier: String? = nil
        let extra: [PassageID] = []

        guard case .available(let contextSize) = await model.availability() else {
            let reason = if case .unavailable(let why) = await model.availability() { why } else { "unavailable" }
            let hits = try await library.search(query, in: request.tags, limit: Self.quickLimit, include: extra)
            emit(.searchOnly(reason: reason, hits: Array(hits.prefix(5))))
            emit(.finished(turn(request, query: query, outcome: .searchOnly)))
            return
        }
        try await quick(request, query: query, earlier: earlier, extra: extra, contextSize: contextSize, emit: emit)
    }

    // MARK: Quick

    private func quick(_ request: Request, query: String, earlier: String?, extra: [PassageID], contextSize: Int, emit: Emit) async throws {
        let budget = try await evidenceBudget(contextSize: contextSize, question: request.question, earlier: earlier, reserve: Self.quickReserve)
        var flags: Turn.Flags = []
        var evidence: [Passage] = []
        var hits: [Hit] = []
        if let tags = request.tags {
            let whole = try await library.passages(of: tags)
            if !whole.isEmpty, whole.reduce(0, { $0 + Self.estimate($1) }) <= budget {
                evidence = whole
                flags.insert(.wholeDocument)
            } else {
                flags.insert(.searchedWithinTags)
            }
        }
        if !flags.contains(.wholeDocument) {
            hits = try await library.search(query, in: request.tags, limit: Self.quickLimit, include: extra)
            guard let top = hits.first?.rerankScore, top >= threshold else {
                emit(.notFound(closest: Array(hits.prefix(3))))
                emit(.finished(turn(request, query: query, outcome: .notFound)))
                return
            }
            var used = 0
            for hit in hits where evidence.count < Self.quickMaxPassages {
                let cost = Self.estimate(hit.passage)
                guard used + cost <= budget else { break }
                evidence.append(hit.passage)
                used += cost
            }
            if evidence.isEmpty { evidence = [hits[0].passage] }
        }
        try await write(request, query: query, evidence: evidence, earlier: earlier, flags: flags, closest: hits,
                        reserve: Self.quickReserve, emit: emit)
    }

    // MARK: Writing the Answer

    /// Streams an Answer from `evidence`, retrying with fewer Passages if the context overflows.
    private func write(_ request: Request, query: String, evidence initial: [Passage], earlier: String?, flags: Turn.Flags,
                       closest hits: [Hit], reserve: Int, coverage: Coverage? = nil, emit: Emit) async throws {
        var evidence = initial
        var flags = flags
        while true {
            let prompt = Prompts.answer(question: request.question, evidence: evidence, earlier: earlier)
            do {
                let (raw, firstToken) = try await stream(prompt, evidenceCount: evidence.count, maxTokens: reserve, since: request.start, emit: emit)
                if Citations.isNotFound(raw) {
                    emit(.notFound(closest: closest(hits, evidence)))
                    emit(.finished(turn(request, query: query, outcome: .notFound, evidence: evidence, flags: flags, coverage: coverage)))
                    return
                }
                let answer = Citations.clean(raw, evidenceCount: evidence.count).trimmingCharacters(in: .whitespacesAndNewlines)
                if Citations.numbers(in: answer).isEmpty { flags.insert(.uncited) }
                emit(.finished(turn(request, query: query, outcome: .answered, answer: answer, evidence: evidence, flags: flags,
                                    coverage: coverage, dropped: Citations.invalidCount(raw, evidenceCount: evidence.count),
                                    firstToken: firstToken)))
                return
            } catch LanguageModelFailure.contextSizeExceeded where evidence.count > 1 {
                evidence.removeLast(max(1, evidence.count / 4))
                if flags.contains(.wholeDocument) { flags.remove(.wholeDocument); flags.insert(.searchedWithinTags) }
            } catch let failure as LanguageModelFailure where failure == .guardrail || isRefusal(failure) {
                emit(.refused(reason: failure.description, closest: closest(hits, evidence)))
                emit(.finished(turn(request, query: query, outcome: .refused, evidence: evidence, flags: flags, coverage: coverage)))
                return
            }
        }
    }

    private func stream(_ prompt: String, evidenceCount: Int, maxTokens: Int, since start: ContinuousClock.Instant,
                        emit: Emit) async throws -> (String, Double?) {
        var full = ""
        var shown = ""
        var firstToken: Double?
        for try await snapshot in model.stream(instructions: Prompts.instructions, prompt: prompt, maxTokens: maxTokens) {
            full = snapshot
            if firstToken == nil, !snapshot.isEmpty { firstToken = Self.seconds(since: start) }
            let visible = Citations.visible(full, evidenceCount: evidenceCount)
            if visible != shown {
                shown = visible
                emit(.text(visible))
            }
        }
        return (full, firstToken)
    }

    // MARK: Budget

    /// Tokens left for Evidence: the context minus instructions, the prompt scaffold, the response reserve and a 5% margin.
    func evidenceBudget(contextSize: Int, question: String, earlier: String?, reserve: Int) async throws -> Int {
        let fixed = try await model.tokenCount(Prompts.instructions)
            + model.tokenCount(Prompts.scaffold(question: question, earlier: earlier))
        return Int(Double(contextSize) * 0.95) - fixed - reserve
    }

    /// WordPiece tokens × 1.2 plus the "[n] name, page p:" header: a deliberate over-estimate of the model's tokens.
    static func estimate(_ passage: Passage) -> Int {
        Int((Double(passage.tokenCount) * 1.2).rounded(.up)) + 16
    }

    // MARK: Helpers

    private func isRefusal(_ failure: LanguageModelFailure) -> Bool {
        if case .refusal = failure { true } else { false }
    }

    private func closest(_ hits: [Hit], _ evidence: [Passage]) -> [Hit] {
        if !hits.isEmpty { return Array(hits.prefix(3)) }
        return evidence.prefix(3).enumerated().map { Hit(passage: $1, keywordRank: nil, vectorScore: nil, fusedRank: $0 + 1, rerankScore: nil) }
    }

    func turn(_ request: Request, query: String, outcome: Turn.Outcome, answer: String = "", evidence: [Passage] = [],
              flags: Turn.Flags = [], coverage: Coverage? = nil, dropped: Int = 0, firstToken: Double? = nil) -> Turn {
        Turn(id: UUID(), date: .now, question: request.question,
             standaloneQuestion: query == request.question ? nil : query, mode: request.mode,
             tags: (request.tags ?? []).sorted { $0.rawValue < $1.rawValue }, outcome: outcome, answer: answer,
             evidence: evidence.enumerated().map { Citation(number: $0 + 1, passage: $1) }, flags: flags,
             coverage: coverage, droppedCitations: dropped, seconds: Self.seconds(since: request.start), firstTokenSeconds: firstToken)
    }

    static func seconds(since start: ContinuousClock.Instant) -> Double {
        let elapsed = ContinuousClock.now - start
        return Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
    }
}
