import Foundation
import Testing
@testable import Quire

/// The Splitter's invariants. Tests count tokens as whitespace-separated words, so the expected values are easy to check by hand.
struct SplitterTests {
    static let words: @Sendable (String) -> Int = { $0.split(whereSeparator: \.isWhitespace).count }

    func splitter(target: Int = 12, max: Int = 20, overlap: Int = 1) -> Splitter {
        Splitter(passageTokens: target, maxTokens: max, overlapSentences: overlap, countTokens: Self.words)
    }

    static let essay = """
    The lease begins on the first of March. Rent is due on the first day of each month.
    Either party may terminate this agreement with sixty days' written notice. The tenant forfeits the deposit if the lease ends before month twelve.

    Pets are allowed with prior approval. Smoking is not permitted anywhere on the premises. The landlord handles major repairs within ten business days.
    """

    func utf16(_ s: String, _ range: Range<Int>) -> String {
        let u = Array(s.utf16)
        return String(decoding: u[range], as: UTF16.self)
    }

    @Test func neverDropsText() {
        let passages = splitter().split([PageText(page: nil, text: Self.essay)])
        var covered = Set<Int>()
        for p in passages { covered.formUnion(p.range) }
        for (offset, unit) in Self.essay.utf16.enumerated() where !Character(Unicode.Scalar(unit) ?? " ").isWhitespace {
            #expect(covered.contains(offset), "character at \(offset) was dropped")
        }
    }

    @Test func keepsEveryPassageUnderTheCeiling() {
        let runOn = (1...400).map { "word\($0)" }.joined(separator: " ")  // one 400-word "sentence"
        let passages = splitter(target: 12, max: 20).split([PageText(page: nil, text: Self.essay + " " + runOn)])
        #expect(!passages.isEmpty)
        for p in passages { #expect(p.tokenCount <= 20, "passage has \(p.tokenCount) tokens") }
    }

    @Test func neverCrossesAPage() {
        let pages = [PageText(page: 1, text: "First page sentence one. First page sentence two."),
                     PageText(page: 2, text: "Second page sentence one. Second page sentence two.")]
        let passages = splitter(target: 100, max: 200).split(pages)
        #expect(passages.map(\.page) == [1, 2])
        #expect(passages[0].text == "First page sentence one. First page sentence two.")
        #expect(passages[1].text == "Second page sentence one. Second page sentence two.")
    }

    @Test func anchorsRoundTripToTheSourceText() {
        let passages = splitter().split([PageText(page: nil, text: Self.essay)])
        for p in passages {
            #expect(p.range.lowerBound >= 0 && p.range.upperBound <= Self.essay.utf16.count)
            #expect(Splitter.normalize(utf16(Self.essay, p.range)) == p.text)
        }
    }

    @Test func joinsWordsHyphenatedAcrossLineBreaks() {
        let passages = splitter(target: 100, max: 200).split([PageText(page: 3, text: "Either party may termi-\nnate the lease.")])
        #expect(passages.map(\.text) == ["Either party may terminate the lease."])
    }

    @Test func aOneLineDocumentStillBecomesAPassage() {
        let passages = splitter().split([PageText(page: nil, text: "Hi.")])
        #expect(passages.map(\.text) == ["Hi."])
    }

    @Test func blankPagesProduceNoPassages() {
        #expect(splitter().split([PageText(page: 1, text: "  \n\t ")]).isEmpty)
    }

    @Test func overlapRepeatsTheLastSentenceOfThePreviousPassage() {
        let text = "Alpha beta gamma delta. Epsilon zeta eta theta. Iota kappa lambda mu. Nu xi omicron pi."
        let passages = splitter(target: 8, max: 20, overlap: 1).split([PageText(page: nil, text: text)])
        #expect(passages.count >= 2)
        #expect(passages[1].text.hasPrefix("Epsilon zeta eta theta."))
    }
}
