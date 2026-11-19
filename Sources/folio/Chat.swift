import ArgumentParser
import FolioEngine
import Foundation
import Quire

struct Chat: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Chat with your documents: follow-ups understand what came before. Threads are saved.",
        discussion: "Tag documents with @name to limit questions to them; tags stay in force until you tag others or type /all."
    )

    @OptionGroup var options: LibraryOptions
    @Flag(help: "Start in Deep mode.") var deep = false
    @Option(help: "Continue a saved thread: an id (or prefix) from `folio threads`, or `last`.") var resume: String?
    @Option(help: "Not Found threshold τ on the re-rank score.") var threshold = Library.suggestedNotFoundThreshold

    static let help = """
        /deep     read many passages (or whole tagged documents) before answering
        /quick    answer from the best passages (default)
        /all      stop limiting questions to tagged documents
        /sources  show the last answer's sources again
        /new      start a new thread
        /threads  list saved threads
        /exit     quit (or Ctrl-D)
        """

    func run() async throws {
        let library = try options.open()
        let store = ThreadStore(directory: options.home.appending(path: "threads"))
        var thread = try resume.map { try store.load($0) } ?? Thread()
        var mode: Mode = deep ? .deep : .quick
        let model = AppleLanguageModel()
        let answerer = Answerer(library: library, model: model, threshold: threshold)
        let interrupts = Interrupts()

        let documents = try await library.documents()
        var banner = "Folio · \(documents.count) documents · \(mode.rawValue) mode · /help for commands"
        if case .unavailable(let reason) = await model.availability() {
            banner += "\n" + Terminal.yellow("Apple's model is unavailable (\(reason)): answers will be search-only.")
        }
        print(Terminal.dim(banner))
        if let last = thread.turns.last { print(Terminal.dim("Resuming “\(thread.title)” · last: \(last.question)")) }

        var everythingNext = false  // after /all, the next Question searches every Document
        while true {
            let names = everythingNext ? [] : try await names(of: thread.activeTags, in: library)
            let tags = names.isEmpty ? "" : Terminal.cyan(names.map { "@" + $0 }.joined(separator: " ")) + " "
            print("\n" + tags + (mode == .deep ? Terminal.yellow("deep ") : "") + Terminal.bold("› "), terminator: "")
            fflush(stdout)
            answerer.prewarm()
            guard let line = readLine()?.trimmingCharacters(in: .whitespaces) else { print(); return }
            guard !line.isEmpty else { continue }

            switch line.lowercased() {
            case "/exit", "/quit": return
            case "/help": print(Self.help); continue
            case "/deep": mode = .deep; print(Terminal.dim("Deep mode")); continue
            case "/quick": mode = .quick; print(Terminal.dim("Quick mode")); continue
            case "/new": thread = Thread(); print(Terminal.dim("New thread")); continue
            case "/threads": try printThreads(store); continue
            case "/sources":
                if let turn = thread.turns.last(where: { $0.outcome == .answered }) {
                    turn.cited.forEach { print(AnswerPrinter.source($0)) }
                }
                continue
            case "/all": everythingNext = true; print(Terminal.dim("Searching every document")); continue
            default: if line.hasPrefix("/") { print(Terminal.yellow("Unknown command. /help lists them.")); continue }
            }

            let (question, typed) = TagParser.parse(line)
            let tagged: Set<DocumentID>?
            do {
                tagged = typed.isEmpty ? (everythingNext ? [] : nil) : try await DocumentMatcher.resolve(typed, in: library)
            } catch {
                Terminal.error("\(error)")
                continue
            }
            everythingNext = false
            var printer = AnswerPrinter(deepHint: "/deep")
            let stop = interrupts.beginAnswer()
            defer { interrupts.endAnswer() }
            do {
                for try await event in answerer.answer(question.isEmpty ? "Summarize this." : question, tags: tagged, mode: mode,
                                                       thread: thread, stopReading: stop) {
                    printer.handle(event)
                    if case .finished(let turn) = event {
                        thread.turns.append(turn)
                        try store.save(thread)
                    }
                }
            } catch {
                Terminal.error("\(error)")
            }
        }
    }

    private func names(of ids: [DocumentID], in library: Library) async throws -> [String] {
        guard !ids.isEmpty else { return [] }
        let documents = try await library.documents()
        return ids.compactMap { id in documents.first { $0.id == id }?.displayName }
    }

    private func printThreads(_ store: ThreadStore) throws {
        let threads = try store.list()
        if threads.isEmpty { print(Terminal.dim("No saved threads yet.")) }
        for thread in threads.prefix(15) { print(Threads.line(thread)) }
    }
}

struct Threads: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "List saved chat threads (resume one with `folio chat --resume <id>`).")
    @OptionGroup var options: LibraryOptions

    func run() async throws {
        let threads = try ThreadStore(directory: options.home.appending(path: "threads")).list()
        if threads.isEmpty { print("No saved threads yet. Start one with `folio chat`.") }
        for thread in threads { print(Self.line(thread)) }
    }

    static func line(_ thread: Thread) -> String {
        let date = (thread.turns.last?.date ?? thread.created).formatted(date: .abbreviated, time: .shortened)
        return Terminal.cyan(String(thread.id.uuidString.lowercased().prefix(8))) + "  " + thread.title
            + Terminal.dim("  · \(thread.turns.count) turn\(thread.turns.count == 1 ? "" : "s") · \(date)")
    }
}
