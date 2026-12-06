import Foundation
import NaturalLanguage

/// The text of one PDF page, or of a whole non-PDF Document (`page == nil`).
struct PageText: Sendable, Equatable {
    let page: Int?
    let text: String
    /// Section headings in `text`, in order. Passages never span one.
    var headings: [Heading] = []
}

/// A section heading: a Markdown `#` line, or an HTML h1–h6.
struct Heading: Sendable, Equatable {
    let range: Range<Int>  // UTF-16 offsets into the page text
    let level: Int
    let title: String
}

/// A Passage before storage: its page, its UTF-16 range in that page's text, and its normalised text.
struct DraftPassage: Sendable, Equatable {
    let page: Int?
    let range: Range<Int>
    let text: String
    let tokenCount: Int
    /// The enclosing headings ("Starter › Feeding"), or nil outside any section.
    var heading: String? = nil
}

/// Splits page text into Passages of about `passageTokens` tokens, never more than `maxTokens`, never crossing a page
/// or a heading, and never dropping text. A Passage past half its target ends at a paragraph break.
/// Consecutive Passages repeat `overlapSentences` sentences.
struct Splitter: Sendable {
    let passageTokens: Int
    let maxTokens: Int
    let overlapSentences: Int
    let countTokens: @Sendable (String) -> Int

    private struct Segment {
        let range: Range<Int>  // UTF-16 offsets into the page text
        let tokens: Int
        var startsParagraph = false
    }

    private struct Section {
        var range: Range<Int>
        var heading: String?
    }

    func split(_ pages: [PageText]) -> [DraftPassage] {
        pages.flatMap { page in
            let utf16 = Array(page.text.utf16)
            let tokenizer = NLTokenizer(unit: .sentence)
            tokenizer.string = page.text
            return sections(of: page, utf16: utf16).flatMap { section in
                pack(segments(in: section.range, of: page.text, tokenizer: tokenizer, utf16: utf16),
                     page: page.page, heading: section.heading, utf16: utf16)
            }
        }
    }

    /// Joins words hyphenated across a line break, collapses whitespace, and trims.
    static func normalize(_ raw: String) -> String {
        raw.replacingOccurrences(of: #"(\p{L})-[ \t]*\r?\n\s*(\p{Ll})"#, with: "$1$2", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: Sections: the page cut at its headings

    /// One section per heading, labelled with its heading path. A heading with no text before the next one
    /// (a chapter title right above a section title) shares that section instead of becoming a Passage of its own.
    private func sections(of page: PageText, utf16: [UInt16]) -> [Section] {
        var sections = [Section(range: 0..<utf16.count, heading: nil)]
        var path: [Heading] = []
        var textSince = 0  // where the current section's own text starts (after its last heading)
        for heading in page.headings where heading.range.lowerBound < utf16.count {
            let lower = heading.range.lowerBound
            path.removeAll { $0.level >= heading.level }
            path.append(heading)
            let title = path.map(\.title).joined(separator: " › ")
            let hasText = textSince < lower && (textSince..<lower).contains { !isWhitespace(utf16[$0]) }
            if hasText {
                sections[sections.count - 1].range = sections[sections.count - 1].range.lowerBound..<lower
                sections.append(Section(range: lower..<utf16.count, heading: title))
            } else {
                sections[sections.count - 1].heading = title
            }
            textSince = max(textSince, min(heading.range.upperBound, utf16.count))
        }
        return sections
    }

    // MARK: Segments: contiguous sentence ranges, with over-long sentences split at word boundaries

    private func segments(in range: Range<Int>, of text: String, tokenizer: NLTokenizer, utf16: [UInt16]) -> [Segment] {
        guard !range.isEmpty else { return [] }
        let bounds = String.Index(utf16Offset: range.lowerBound, in: text)..<String.Index(utf16Offset: range.upperBound, in: text)
        var starts = tokenizer.tokens(for: bounds).map { $0.lowerBound.utf16Offset(in: text) }.filter { range.contains($0) }
        if starts.first != range.lowerBound { starts.insert(range.lowerBound, at: 0) }
        var segments: [Segment] = []
        for (i, start) in starts.enumerated() {
            let end = i + 1 < starts.count ? starts[i + 1] : range.upperBound
            guard start < end else { continue }
            var pieces = boundedSegments(start..<end, utf16: utf16)
            pieces[0].startsParagraph = followsBlankLine(start, utf16: utf16)
            segments += pieces
        }
        return segments
    }

    /// Whether a blank line comes right before `offset`.
    private func followsBlankLine(_ offset: Int, utf16: [UInt16]) -> Bool {
        var newlines = 0
        var i = offset - 1
        while i >= 0, isWhitespace(utf16[i]) {
            if utf16[i] == 0x0A { newlines += 1 }
            i -= 1
        }
        return newlines >= 2 && i >= 0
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

    private func pack(_ segments: [Segment], page: Int?, heading: String?, utf16: [UInt16]) -> [DraftPassage] {
        var passages: [DraftPassage] = []
        var start = 0
        var covered = 0  // the first segment not yet in any Passage
        while covered < segments.count {
            var end = covered + 1  // every Passage takes at least one new segment
            var tokens = segments[start..<end].reduce(0) { $0 + $1.tokens }
            while end < segments.count, tokens + segments[end].tokens <= passageTokens {
                if segments[end].startsParagraph, tokens >= passageTokens / 2 { break }
                tokens += segments[end].tokens
                end += 1
            }
            if let passage = draft(segments[start].range.lowerBound..<segments[end - 1].range.upperBound, page: page, heading: heading, utf16: utf16) {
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

    private func draft(_ range: Range<Int>, page: Int?, heading: String?, utf16: [UInt16]) -> DraftPassage? {
        var lower = range.lowerBound
        var upper = range.upperBound
        while lower < upper, isWhitespace(utf16[lower]) { lower += 1 }
        while upper > lower, isWhitespace(utf16[upper - 1]) { upper -= 1 }
        let text = Self.normalize(string(utf16, lower..<upper))
        guard !text.isEmpty else { return nil }
        return DraftPassage(page: page, range: lower..<upper, text: text, tokenCount: countTokens(text), heading: heading)
    }

    private func string(_ utf16: [UInt16], _ range: Range<Int>) -> String {
        String(decoding: utf16[range], as: UTF16.self)
    }

    private func isWhitespace(_ unit: UInt16) -> Bool {
        guard let scalar = Unicode.Scalar(unit) else { return false }
        return scalar.properties.isWhitespace
    }
}
