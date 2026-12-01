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
    static let rewriteMaxTokens = 120
    /// How many Passages to show alongside Not Found, a refusal or an uncited Answer.
    static let closestCount = 3
    /// Context left unused, against tokenizer surprises.
    static let budgetMargin = 0.95
    /// WordPiece tokens are converted to model tokens pessimistically, plus room for each "[n] name, page p:" header.
    static let estimateFactor = 1.2
    static let headerTokens = 16

    public init(library: Library, model: any LanguageModelPort, threshold: Float = Library.suggestedNotFoundThreshold) {
        (self.library, self.model, self.threshold) = (library, model, threshold)
    }

    /// Starts loading the model so the next Answer begins sooner (call it while the user is typing).
    public func prewarm() { model.prewarm(instructions: Prompts.instructions) }

    /// Answers `question` in the context of `thread`.
    /// - Parameter tags: `nil` keeps the Thread's Tags in force; an empty set searches every Document; otherwise only these.
    public func answer(_ question: String, tags: Set<DocumentID>? = nil, mode: Mode = .quick, thread: Thread = Thread(),
                       stopReading: StopReading? = nil) -> AsyncThrowingStream<AnswerEvent, Error> {
        let effective: Set<DocumentID>? = switch tags {
        case nil: thread.activeTags.isEmpty ? nil : Set(thread.activeTags)
        case let tags?: tags.isEmpty ? nil : tags
        }
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try await run(Request(question: question, tags: effective, mode: mode,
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
        let availability = await model.availability()
        let previous = request.thread.turns.filter { $0.outcome == .answered }.suffix(2)
        var query = request.question
        var earlier: String?
        var extra: [PassageID] = []
        if let last = previous.last {
            earlier = previous.map { "Q: \($0.standaloneQuestion ?? $0.question)\nA: \(Self.shorten($0.answer, to: 600))" }.joined(separator: "\n")
            extra = Array(last.evidence.map(\.passageID).prefix(Self.quickMaxPassages))
            if case .available = availability { query = await standalone(request.question, earlier: earlier ?? "") }
        }

        guard case .available(let contextSize) = availability else {
            let reason = if case .unavailable(let why) = availability { why } else { "unavailable" }
            let hits = try await library.search(query, in: request.tags, limit: Self.quickLimit, include: extra)
            emit(.searchOnly(reason: reason, hits: Array(hits.prefix(5))))
            emit(.finished(turn(request, query: query, outcome: .searchOnly)))
            return
        }
        switch request.mode {
        case .quick: try await quick(request, query: query, earlier: earlier, extra: extra, contextSize: contextSize, emit: emit)
        case .deep: try await deep(request, query: query, earlier: earlier, extra: extra, contextSize: contextSize, emit: emit)
        }
    }

    // MARK: Quick

    private func quick(_ request: Request, query: String, earlier: String?, extra: [PassageID], contextSize: Int, emit: Emit) async throws {
        let budget = try await budget(contextSize: contextSize, instructions: Prompts.instructions,
                                      scaffold: Prompts.scaffold(question: query, earlier: earlier), reserve: Self.quickReserve)
        var flags: Turn.Flags = []
        var evidence: [Passage] = []
        var hits: [Hit] = []
        if let tags = request.tags {
            let whole = try await library.passages(of: tags)
            if try await fitsWhole(whole, question: query, earlier: earlier, budget: budget, contextSize: contextSize) {
                evidence = whole
                flags.insert(.wholeDocument)
            } else {
                flags.insert(.searchedWithinTags)
            }
        }
        if !flags.contains(.wholeDocument) {
            hits = try await library.search(query, in: request.tags, limit: Self.quickLimit, include: extra)
            // Untagged Questions must clear τ. Tagged ones go to the model anyway: the user chose those Documents,
            // and the model can still answer NOT_FOUND.
            guard let top = hits.first?.rerankScore, request.tags != nil || top >= threshold else {
                return notFound(request, query: query, closest: Array(hits.prefix(Self.closestCount)), emit: emit)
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

    /// Whether `passages` fit whole: first by estimate, then by an exact count of the real prompt.
    private func fitsWhole(_ passages: [Passage], question: String, earlier: String?, budget: Int, contextSize: Int) async throws -> Bool {
        guard !passages.isEmpty, passages.reduce(0, { $0 + Self.estimate($1) }) <= budget else { return false }
        let exact = try await model.tokenCount(Prompts.instructions)
            + model.tokenCount(Prompts.answer(question: question, evidence: passages, earlier: earlier))
        return exact + Self.quickReserve <= Int(Double(contextSize) * Self.budgetMargin)
    }

    // MARK: Follow-ups

    /// The follow-up rewritten so it makes sense without the Thread, or unchanged if the model can't help.
    private func standalone(_ question: String, earlier: String) async -> String {
        let rewritten = (try? await model.complete(instructions: Prompts.rewriteInstructions,
                                                    prompt: Prompts.rewrite(question: question, earlier: earlier),
                                                    maxTokens: Self.rewriteMaxTokens))?.trimmingQuotes ?? ""
        return rewritten.isEmpty || Citations.isNotFound(rewritten) ? question : rewritten
    }

    static func shorten(_ text: String, to characters: Int) -> String {
        text.count <= characters ? text : String(text.prefix(characters - 1)) + "…"
    }

    // MARK: Writing the Answer

    /// Streams an Answer from `evidence`, retrying with fewer Passages if the context overflows.
    private func write(_ request: Request, query: String, evidence initial: [Passage], earlier: String?, flags: Turn.Flags,
                       closest hits: [Hit], reserve: Int, coverage: Coverage? = nil, emit: Emit) async throws {
        var evidence = initial
        var flags = flags
        while true {
            let prompt = Prompts.answer(question: query, evidence: evidence, earlier: earlier)
            do {
                let (raw, firstToken) = try await stream(prompt, evidenceCount: evidence.count, maxTokens: reserve, since: request.start, emit: emit)
                if Citations.isNotFound(raw) {
                    return notFound(request, query: query, closest: closest(hits, evidence), flags: flags, coverage: coverage, emit: emit)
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

    func stream(_ prompt: String, instructions: String = Prompts.instructions, evidenceCount: Int, maxTokens: Int,
                since start: ContinuousClock.Instant, emit: Emit) async throws -> (String, Double?) {
        var full = ""
        var shown = ""
        var firstToken: Double?
        for try await snapshot in model.stream(instructions: instructions, prompt: prompt, maxTokens: maxTokens) {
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

    /// Tokens left for Passages: the context minus the instructions, the prompt scaffold, the response reserve and a margin.
    func budget(contextSize: Int, instructions: String, scaffold: String, reserve: Int) async throws -> Int {
        let fixed = try await model.tokenCount(instructions) + model.tokenCount(scaffold)
        return Int(Double(contextSize) * Self.budgetMargin) - fixed - reserve
    }

    /// A deliberate over-estimate of a Passage's tokens in the model's prompt.
    static func estimate(_ passage: Passage) -> Int {
        Int((Double(passage.tokenCount) * estimateFactor).rounded(.up)) + headerTokens
    }

    // MARK: Helpers

    private func isRefusal(_ failure: LanguageModelFailure) -> Bool {
        if case .refusal = failure { true } else { false }
    }

    func closest(_ hits: [Hit], _ evidence: [Passage]) -> [Hit] {
        if !hits.isEmpty { return Array(hits.prefix(Self.closestCount)) }
        return evidence.prefix(Self.closestCount).enumerated().map {
            Hit(passage: $1, keywordRank: nil, vectorScore: nil, fusedRank: $0 + 1, rerankScore: nil)
        }
    }

    /// Ends an Answer as Not Found: the closest Passages, then the Turn.
    func notFound(_ request: Request, query: String, closest: [Hit], flags: Turn.Flags = [], coverage: Coverage? = nil, emit: Emit) {
        emit(.notFound(closest: closest))
        emit(.finished(turn(request, query: query, outcome: .notFound, flags: flags, coverage: coverage)))
    }

    /// - Parameter citedOnly: keep only the Evidence the Answer cites (Deep reads can span hundreds of Passages).
    func turn(_ request: Request, query: String, outcome: Turn.Outcome, answer: String = "", evidence: [Passage] = [],
              flags: Turn.Flags = [], coverage: Coverage? = nil, dropped: Int = 0, firstToken: Double? = nil,
              citedOnly: Bool = false) -> Turn {
        let cited = Set(Citations.numbers(in: answer))
        return Turn(id: UUID(), date: .now, question: request.question,
             standaloneQuestion: query == request.question ? nil : query, mode: request.mode,
             tags: (request.tags ?? []).sorted { $0.rawValue < $1.rawValue }, outcome: outcome, answer: answer,
             evidence: evidence.enumerated().map { Citation(number: $0 + 1, passage: $1) }.filter { !citedOnly || cited.contains($0.number) },
             flags: flags,
             coverage: coverage, droppedCitations: dropped, seconds: Self.seconds(since: request.start), firstTokenSeconds: firstToken)
    }

    static func seconds(since start: ContinuousClock.Instant) -> Double {
        let elapsed = ContinuousClock.now - start
        return Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
    }
}
