import Foundation
import Quire

/// Deep Answers: read many Passages (or every Passage of the tagged Documents) in batches sized to the model's context,
/// note Findings with Citations (map), then combine them into one Answer (reduce).
extension Answerer {
    static let deepLimit = 150
    /// Untagged Deep reads at most this many batches; how many Passages that is depends on `contextSize`.
    static let deepMaxBatches = 6
    static let mapReserve = 600
    static let reduceReserve = 1000

    func deep(_ request: Request, query: String, earlier: String?, extra: [PassageID], contextSize: Int, emit: Emit) async throws {
        let mapBudget = try await budget(contextSize: contextSize, instructions: Prompts.mapInstructions,
                                         scaffold: Prompts.map(question: query, passages: [], numberedFrom: 1), reserve: Self.mapReserve)
        var hits: [Hit] = []
        let batches: [[Passage]]
        if let tags = request.tags {
            batches = Self.batches(try await library.passages(of: tags), budget: mapBudget)
        } else {
            hits = try await library.search(query, limit: Self.deepLimit, include: extra)
            guard let top = hits.first?.rerankScore, top >= threshold else {
                return notFound(request, query: query, closest: Array(hits.prefix(Self.closestCount)), emit: emit)
            }
            // The most relevant Passages that fit the batch cap, regrouped in document order so batches read coherently.
            var selected: [Passage] = []
            var used = 0
            for hit in hits where (hit.rerankScore ?? -.infinity) >= threshold {
                let cost = Self.estimate(hit.passage)
                guard used + cost <= Self.deepMaxBatches * mapBudget else { break }
                selected.append(hit.passage)
                used += cost
            }
            selected.sort { ($0.documentName, $0.ordinal) < ($1.documentName, $1.ordinal) }
            batches = Array(Self.batches(selected, budget: mapBudget).prefix(Self.deepMaxBatches))
        }
        let evidence = batches.flatMap { $0 }
        guard !evidence.isEmpty else {
            return notFound(request, query: query, closest: Array(hits.prefix(Self.closestCount)), emit: emit)
        }

        // Map: Findings from each batch, cited with global Passage numbers.
        var findings: [String] = []
        var read: [Passage] = []
        var attempted = 0
        var refused = 0
        var first = 1
        for (index, batch) in batches.enumerated() {
            if request.stopReading?.isRequested == true { break }
            emit(.reading(batch: index + 1, of: batches.count, documents: Self.names(in: batch)))
            attempted += 1
            let numbers = first...(first + batch.count - 1)
            first += batch.count
            do {
                let raw = try await model.complete(instructions: Prompts.mapInstructions,
                                             prompt: Prompts.map(question: query, passages: batch, numberedFrom: numbers.lowerBound),
                                             maxTokens: Self.mapReserve)
                findings += Self.findings(in: raw, numbers: numbers)
                read += batch
            } catch is LanguageModelFailure {
                refused += 1
            }
        }
        var flags: Turn.Flags = request.tags == nil ? [] : [.wholeDocument]
        if attempted < batches.count { flags.insert(.partial) }
        let coverage = Coverage(passages: read.count, documents: Set(read.map(\.documentID)).count,
                                batches: attempted, totalBatches: batches.count, refusedBatches: refused)
        guard !findings.isEmpty else {
            if flags.contains(.partial) {  // stopped before anything relevant was read: not the same as Not Found
                emit(.finished(turn(request, query: query, outcome: .stopped, flags: flags, coverage: coverage)))
                return
            }
            return notFound(request, query: query, closest: closest(hits, evidence), flags: flags, coverage: coverage, emit: emit)
        }

        // Reduce: condense the Findings until they fit, then write the Answer (condensing again if it still overflows).
        let reduceBudget = try await budget(contextSize: contextSize, instructions: Prompts.reduceInstructions,
                                            scaffold: Prompts.reduce(question: query, findings: [], earlier: earlier), reserve: Self.reduceReserve)
        var notes = findings
        while try await model.tokenCount(notes.joined(separator: "\n")) > reduceBudget, notes.count > 1 {
            notes = try await condense(notes, question: query, budget: reduceBudget, evidenceCount: evidence.count)
        }
        do {
            var reduced: (raw: String, firstToken: Double?)?
            while reduced == nil {
                do {
                    reduced = try await stream(Prompts.reduce(question: query, findings: notes, earlier: earlier),
                                               instructions: Prompts.reduceInstructions, evidenceCount: evidence.count,
                                               maxTokens: Self.reduceReserve, since: request.start, emit: emit)
                } catch LanguageModelFailure.contextSizeExceeded where notes.count > 1 {
                    notes = try await condense(notes, question: query, budget: reduceBudget, evidenceCount: evidence.count)
                }
            }
            let (raw, firstToken) = reduced!
            if Citations.isNotFound(raw) {
                return notFound(request, query: query, closest: closest(hits, evidence), flags: flags, coverage: coverage, emit: emit)
            }
            let answer = Citations.clean(raw, evidenceCount: evidence.count).trimmingCharacters(in: .whitespacesAndNewlines)
            if Citations.numbers(in: answer).isEmpty { flags.insert(.uncited) }
            emit(.finished(turn(request, query: query, outcome: .answered, answer: answer, evidence: evidence, flags: flags,
                                coverage: coverage, dropped: Citations.invalidCount(raw, evidenceCount: evidence.count),
                                firstToken: firstToken, citedOnly: true)))
        } catch let failure as LanguageModelFailure {
            emit(.refused(reason: failure.description, closest: closest(hits, evidence)))
            emit(.finished(turn(request, query: query, outcome: .refused, flags: flags, coverage: coverage)))
        }
    }

    /// Merges Findings in groups that fit half the budget. Always returns fewer lines, so the reduce loop ends.
    private func condense(_ notes: [String], question: String, budget: Int, evidenceCount: Int) async throws -> [String] {
        var groups: [[String]] = [[]]
        var used = 0
        for note in notes {
            let cost = try await model.tokenCount(note) + 1
            if used + cost > budget / 2, !groups[groups.count - 1].isEmpty { groups.append([]); used = 0 }
            groups[groups.count - 1].append(note)
            used += cost
        }
        var merged: [String] = []
        for group in groups {
            let raw = try? await model.complete(instructions: Prompts.condenseInstructions,
                                          prompt: Prompts.condense(question: question, findings: group), maxTokens: Self.mapReserve)
            let lines = raw.map { Self.findings(in: $0, numbers: 1...evidenceCount) } ?? []
            merged += lines.isEmpty || lines.count >= group.count ? Array(group.prefix(max(1, group.count / 2))) : lines
        }
        return merged.count < notes.count ? merged : Array(notes.prefix(max(1, notes.count / 2)))
    }

    /// "- fact [n]" lines, with Citations limited to `numbers`; nothing for NONE.
    static func findings(in raw: String, numbers: ClosedRange<Int>) -> [String] {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.uppercased().hasPrefix("NONE") else { return [] }
        return trimmed.split(separator: "\n").compactMap { line in
            let text = line.trimmingCharacters(in: .whitespaces)
            guard let bullet = text.first, "-•*".contains(bullet) else { return nil }
            let fact = Citations.clean(String(text.dropFirst()), isValid: numbers.contains).trimmingCharacters(in: .whitespaces)
            return fact.isEmpty ? nil : "- " + fact
        }
    }

    /// Packs Passages, in order, into batches whose estimated tokens fit `budget`.
    static func batches(_ passages: [Passage], budget: Int) -> [[Passage]] {
        var batches: [[Passage]] = []
        var current: [Passage] = []
        var used = 0
        for passage in passages {
            let cost = estimate(passage)
            if !current.isEmpty, used + cost > budget {
                batches.append(current)
                (current, used) = ([], 0)
            }
            current.append(passage)
            used += cost
        }
        if !current.isEmpty { batches.append(current) }
        return batches
    }

    static func names(in batch: [Passage]) -> [String] {
        var names: [String] = []
        for passage in batch where !names.contains(passage.documentName) { names.append(passage.documentName) }
        return names
    }
}
