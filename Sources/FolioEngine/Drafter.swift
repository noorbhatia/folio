import Foundation
import Quire

/// Drafts a Golden Set from random Passages of a Library, one model call each, for the user to review and edit.
public enum Drafter {
    static let instructions = """
        Write one specific question that the passage below answers. The question must make sense on its own, \
        without seeing the passage, and be answerable from it. Output only the question.
        """

    public static func draft(_ count: Int, from library: Library, model: any LanguageModelPort,
                             progress: @Sendable (Int, Int) -> Void = { _, _ in }) async throws -> GoldenSet {
        var items: [GoldenSet.Item] = []
        let passages = try await library.samplePassages(count)
        for (index, passage) in passages.enumerated() {
            progress(index + 1, passages.count)
            var question = ""
            for try await snapshot in model.stream(instructions: instructions, prompt: passage.text, maxTokens: 80) { question = snapshot }
            question = question.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\"“”")))
            guard !question.isEmpty, !Citations.isNotFound(question) else { continue }
            items.append(GoldenSet.Item(q: question, expect: [.init(doc: passage.documentName, page: passage.anchor.page, quote: quote(passage.text))]))
        }
        for _ in 0..<3 { items.append(GoldenSet.Item(q: "EDIT ME: a question your documents can't answer", notFound: true)) }
        return GoldenSet(items: items)
    }

    /// The Passage's first words: enough to identify the Passage when scoring.
    static func quote(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).prefix(8).joined(separator: " ")
    }
}
