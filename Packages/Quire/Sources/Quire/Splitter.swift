import Foundation
import NaturalLanguage

/// The text of one PDF page, or of a whole non-PDF Document (`page == nil`).
struct PageText: Sendable, Equatable {
    let page: Int?
    let text: String
}

/// A Passage before storage: its page, its UTF-16 range in that page's text, and its normalised text.
struct DraftPassage: Sendable, Equatable {
    let page: Int?
    let range: Range<Int>
    let text: String
    let tokenCount: Int
}

/// Splits page text into Passages of about `passageTokens` tokens, never more than `maxTokens`, never crossing a page,
/// and never dropping text. Consecutive Passages repeat `overlapSentences` sentences.
struct Splitter: Sendable {
    let passageTokens: Int
    let maxTokens: Int
    let overlapSentences: Int
    let countTokens: @Sendable (String) -> Int

    private struct Segment {
        let range: Range<Int>  // UTF-16 offsets into the page text
        let tokens: Int
    }

    func split(_ pages: [PageText]) -> [DraftPassage] {
        pages.flatMap { page in
            let utf16 = Array(page.text.utf16)
            return pack(segments(of: page.text, utf16: utf16), page: page.page, utf16: utf16)
        }
    }

    /// Joins words hyphenated across a line break, collapses whitespace, and trims.
    static func normalize(_ raw: String) -> String {
        raw.replacingOccurrences(of: #"(\p{L})-[ \t]*\r?\n\s*(\p{Ll})"#, with: "$1$2", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: Segments: contiguous sentence ranges, with over-long sentences split at word boundaries

    private func segments(of text: String, utf16: [UInt16]) -> [Segment] {
        guard !utf16.isEmpty else { return [] }
        let tokenizer = NLTokenizer(unit: .sentence)
        tokenizer.string = text
        var starts = tokenizer.tokens(for: text.startIndex..<text.endIndex).map { $0.lowerBound.utf16Offset(in: text) }
        if starts.first != 0 { starts.insert(0, at: 0) }
        var segments: [Segment] = []
        for (i, start) in starts.enumerated() {
            let end = i + 1 < starts.count ? starts[i + 1] : utf16.count
            guard start < end else { continue }
            segments += boundedSegments(start..<end, utf16: utf16)
        }
        return segments
    }

    /// One segment, or several cut at whitespace so that none exceeds `maxTokens`.
    private func boundedSegments(_ range: Range<Int>, utf16: [UInt16]) -> [Segment] {
        let tokens = countTokens(Self.normalize(string(utf16, range)))
        guard tokens > maxTokens else { return [Segment(range: range, tokens: tokens)] }
        var pieces: [Segment] = []
        var pieceStart = range.lowerBound
        var pieceTokens = 0
        for word in words(in: range, utf16: utf16) {
            let wordTokens = countTokens(string(utf16, word))
            if pieceTokens > 0, pieceTokens + wordTokens > maxTokens {
                pieces.append(Segment(range: pieceStart..<word.lowerBound, tokens: pieceTokens))
                (pieceStart, pieceTokens) = (word.lowerBound, 0)
            }
            pieceTokens += wordTokens
        }
        pieces.append(Segment(range: pieceStart..<range.upperBound, tokens: pieceTokens))
        return pieces
    }

    private func words(in range: Range<Int>, utf16: [UInt16]) -> [Range<Int>] {
        var words: [Range<Int>] = []
        var start: Int?
        for i in range {
            let isSpace = isWhitespace(utf16[i])
            if isSpace, let s = start { words.append(s..<i); start = nil }
            if !isSpace, start == nil { start = i }
        }
        if let s = start { words.append(s..<range.upperBound) }
        return words
    }

    // MARK: Packing segments into Passages

    private func pack(_ segments: [Segment], page: Int?, utf16: [UInt16]) -> [DraftPassage] {
        var passages: [DraftPassage] = []
        var start = 0
        var covered = 0  // the first segment not yet in any Passage
        while covered < segments.count {
            var end = covered + 1  // every Passage takes at least one new segment
            var tokens = segments[start..<end].reduce(0) { $0 + $1.tokens }
            while end < segments.count, tokens + segments[end].tokens <= passageTokens {
                tokens += segments[end].tokens
                end += 1
            }
            if let passage = draft(segments[start].range.lowerBound..<segments[end - 1].range.upperBound, page: page, utf16: utf16) {
                passages.append(passage)
            }
            covered = end
            start = end
            if overlapSentences > 0, end < segments.count {
                let candidate = max(end - overlapSentences, covered - overlapSentences, 0)
                let overlapTokens = segments[candidate..<end].reduce(0) { $0 + $1.tokens }
                if overlapTokens + segments[end].tokens <= maxTokens { start = candidate }
            }
        }
        return passages
    }

    private func draft(_ range: Range<Int>, page: Int?, utf16: [UInt16]) -> DraftPassage? {
        var lower = range.lowerBound
        var upper = range.upperBound
        while lower < upper, isWhitespace(utf16[lower]) { lower += 1 }
        while upper > lower, isWhitespace(utf16[upper - 1]) { upper -= 1 }
        let text = Self.normalize(string(utf16, lower..<upper))
        guard !text.isEmpty else { return nil }
        return DraftPassage(page: page, range: lower..<upper, text: text, tokenCount: countTokens(text))
    }

    private func string(_ utf16: [UInt16], _ range: Range<Int>) -> String {
        String(decoding: utf16[range], as: UTF16.self)
    }

    private func isWhitespace(_ unit: UInt16) -> Bool {
        guard let scalar = Unicode.Scalar(unit) else { return false }
        return scalar.properties.isWhitespace
    }
}
