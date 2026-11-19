import Foundation
import FolioEngine
import Quire

/// Renders an Answer as it streams: coloured Citations, then Sources, warnings and tips.
struct AnswerPrinter {
    /// How the user can ask for a Deep Answer here ("--deep" or "/deep").
    let deepHint: String
    private var shown = ""

    init(deepHint: String) { self.deepHint = deepHint }

    mutating func handle(_ event: AnswerEvent) {
        switch event {
        case .searching:
            Terminal.progress(Terminal.dim("Searching…"))
        case .reading(let batch, let total, let documents):
            Terminal.progress(Terminal.dim("Reading \(batch)/\(total) · \(documents.joined(separator: ", ")) (Ctrl-C to stop and answer)"))
        case .text(let text):
            Terminal.clearProgress()
            emit(text)
        case .notFound(let closest):
            Terminal.clearProgress()
            print(Terminal.yellow("Not found in your documents."))
            printClosest(closest, heading: "Closest passages")
        case .searchOnly(let reason, let hits):
            Terminal.clearProgress()
            print(Terminal.yellow("Apple's on-device model is unavailable (\(reason)), so here are the best passages without a written answer."))
            print(Terminal.dim(Self.availabilityHint(reason)))
            printClosest(hits, heading: "Best passages")
        case .refused(let reason, let closest):
            Terminal.clearProgress()
            print(Terminal.yellow(reason))
            printClosest(closest, heading: "Closest passages")
        case .finished(let turn):
            Terminal.clearProgress()
            if turn.outcome == .stopped { print(Terminal.yellow("Stopped before anything relevant was read.")) }
            guard turn.outcome == .answered else { return }
            emit(turn.answer)
            print("\n")
            finish(turn)
        }
    }

    private mutating func emit(_ text: String) {
        if text.hasPrefix(shown) {
            print(Self.colour(String(text.dropFirst(shown.count))), terminator: "")
        } else {
            print("\n" + Self.colour(text), terminator: "")
        }
        shown = text
        fflush(stdout)
    }

    private func finish(_ turn: Turn) {
        if let coverage = turn.coverage {
            var line = "Read \(coverage.passages) passages from \(coverage.documents) document\(coverage.documents == 1 ? "" : "s")"
            if coverage.totalBatches > 1 { line += " in \(coverage.batches) of \(coverage.totalBatches) batches" }
            if coverage.refusedBatches > 0 { line += " · \(coverage.refusedBatches) batch\(coverage.refusedBatches == 1 ? "" : "es") skipped by the model" }
            print(Terminal.dim(line))
        }
        if turn.flags.contains(.partial) { print(Terminal.yellow("Partial answer: reading was stopped early.")) }
        if turn.flags.contains(.uncited) {
            print(Terminal.yellow("⚠ No sources cited: treat with caution."))
            printClosest(turn.evidence.prefix(3).map { $0 }, heading: "Closest passages")
        } else {
            print(Terminal.bold("Sources"))
            for citation in turn.cited { print(Self.source(citation)) }
        }
        if turn.flags.contains(.searchedWithinTags) {
            print(Terminal.dim("Tip: that document is too long to read whole in Quick mode; \(deepHint) reads all of it."))
        }
        print(Terminal.dim(String(format: "%.1fs", turn.seconds)))
    }

    private func printClosest(_ hits: [Hit], heading: String) {
        guard !hits.isEmpty else { return }
        print(Terminal.bold(heading))
        for hit in hits { print(Self.passage(hit.passage)) }
    }

    private func printClosest(_ citations: [Citation], heading: String) {
        guard !citations.isEmpty else { return }
        print(Terminal.bold(heading))
        for citation in citations { print(Self.source(citation)) }
    }

    static func availabilityHint(_ reason: String) -> String {
        switch reason {
        case "appleIntelligenceNotEnabled": "To get answers, turn on Apple Intelligence in System Settings › Apple Intelligence & Siri."
        case "deviceNotEligible": "This Mac doesn't support Apple Intelligence, so Folio can search but not write answers."
        default: "Apple Intelligence is on, but its model isn't ready yet (it may still be downloading). Try again later."
        }
    }

    static func source(_ citation: Citation) -> String {
        Terminal.cyan("[\(citation.number)]") + " " + location(citation.documentName, citation.anchor)
            + Terminal.dim(" — “\(Terminal.excerpt(citation.text, 140))”")
    }

    static func passage(_ passage: Passage) -> String {
        "• " + location(passage.documentName, passage.anchor) + Terminal.dim(" — “\(Terminal.excerpt(passage.text, 140))”")
    }

    static func location(_ name: String, _ anchor: Anchor) -> String {
        name + (anchor.page.map { " · p.\($0)" } ?? "")
    }

    static func colour(_ text: String) -> String {
        guard Terminal.useColor else { return text }
        return text.replacingOccurrences(of: #"\[[\d, ]+\]"#, with: "\u{1B}[36m$0\u{1B}[0m", options: .regularExpression)
    }
}

/// Ctrl-C. While an Answer is being written, the first press stops a Deep read early (the Findings so far are still
/// answered); otherwise, or on a second press, Folio quits. Handled off the main thread, which `readLine` blocks.
final class Interrupts: @unchecked Sendable {
    private let source: any DispatchSourceSignal
    private let lock = NSLock()
    private var presses = 0
    private var answering = false
    private var stop = StopReading()

    init() {
        signal(SIGINT, SIG_IGN)
        source = DispatchSource.makeSignalSource(signal: SIGINT, queue: .global(qos: .userInteractive))
        source.setEventHandler { [unowned self] in handle() }
        source.resume()
    }

    /// Call before each Answer; pass the result to `Answerer.answer(stopReading:)`.
    func beginAnswer() -> StopReading {
        lock.withLock {
            (presses, answering, stop) = (0, true, StopReading())
            return stop
        }
    }

    func endAnswer() { lock.withLock { (presses, answering) = (0, false) } }

    private func handle() {
        let (count, busy, stop) = lock.withLock { presses += 1; return (presses, answering, self.stop) }
        if busy, count == 1 {
            stop.request()
            FileHandle.standardError.write(Data("\n(stopping: answering from what's been read so far; Ctrl-C again to quit)\n".utf8))
        } else {
            Terminal.clearProgress()
            FileHandle.standardError.write(Data("\n".utf8))
            exit(130)
        }
    }
}
