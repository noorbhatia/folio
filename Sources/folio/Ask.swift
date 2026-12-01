import ArgumentParser
import FolioEngine
import Foundation
import Quire

struct Ask: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Ask one question. Tag documents with @name (or @\"name with spaces\") to limit it to them.",
        discussion: "Quick (default) answers from the best passages; --deep reads many more, or every passage of tagged documents."
    )

    @OptionGroup var options: LibraryOptions
    @Argument(help: "Your question.") var question: [String]
    @Flag(help: "Read many passages (or whole tagged documents) before answering.") var deep = false
    @Option(help: "Not Found threshold τ on the re-rank score.") var threshold = Library.suggestedNotFoundThreshold

    func run() async throws {
        let (text, names) = TagParser.parse(question.joined(separator: " "))
        guard !text.isEmpty || !names.isEmpty else { throw ValidationError("Ask a question, e.g. folio ask \"when does the lease end?\"") }
        let library = try options.open()
        let tags = try await DocumentMatcher.resolve(names, in: library)
        let interrupts = Interrupts()
        var printer = AnswerPrinter(deepHint: "--deep")
        let answerer = Answerer(library: library, model: options.answerModel(), threshold: threshold)
        let stop = interrupts.beginAnswer()
        for try await event in answerer.answer(text.isEmpty ? "Summarize this." : text, tags: tags, mode: deep ? .deep : .quick,
                                              stopReading: stop) {
            printer.handle(event)
        }
    }
}
