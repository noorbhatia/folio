import Foundation
import Testing
@testable import Folio

struct AnswerTextTests {
    @Test func linksEachCitedNumber() {
        let t = answerText("Rent is due monthly [1, 3]. Late fees apply [2].", linked: true)
        let links = t.runs.compactMap { r in r.link.map { (String(t.characters[r.range]), $0.absoluteString) } }
        #expect(links.map(\.0) == ["1", "3", "2"])
        #expect(links.map(\.1) == ["citation:1", "citation:3", "citation:2"])
    }

    @Test func streamingTextHasNoLinks() {
        let s = "Rent [1, 3] is due."
        let t = answerText(s, linked: false)
        #expect(t.runs.allSatisfy { $0.link == nil })
        #expect(String(t.characters) == s)
    }

    @Test func keepsInlineMarkdown() {
        let t = answerText("**Fees** apply [2]", linked: true)
        #expect(t.runs.contains { String(t.characters[$0.range]) == "Fees" && $0.inlinePresentationIntent == .stronglyEmphasized })
        #expect(t.runs.contains { $0.link?.absoluteString == "citation:2" })
    }

    @Test func readsCitationURLs() {
        #expect(citationNumber(URL(string: "citation:3")!) == 3)
        #expect(citationNumber(URL(string: "https://x.com")!) == nil)
    }
}
