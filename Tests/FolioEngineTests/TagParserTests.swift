import Testing
@testable import FolioEngine

struct TagParserTests {
    @Test func splitsTagsOutOfTheQuestion() {
        let parsed = TagParser.parse("@lease when can I end it early?")
        #expect(parsed.question == "when can I end it early?")
        #expect(parsed.names == ["lease"])
    }

    @Test func quotedTagsMayContainSpaces() {
        let parsed = TagParser.parse("compare @\"Q3 report.docx\" and @handbook, please")
        #expect(parsed.names == ["Q3 report.docx", "handbook"])
        #expect(parsed.question == "compare and please")
    }

    @Test func emailAddressesAreNotTags() {
        let parsed = TagParser.parse("who is john@example.com?")
        #expect(parsed.names.isEmpty)
        #expect(parsed.question == "who is john@example.com?")
    }
}
