import FolioEngine
import Foundation
import Quire
import Testing
@testable import Folio

struct TagResolutionTests {
    private func document(_ id: Int64, _ name: String) -> DocumentInfo {
        let url = URL(fileURLWithPath: "/tmp/\(name)")
        return DocumentInfo(id: DocumentID(id), displayName: name, kind: .pdf, pageCount: 1, passageCount: 1, status: .indexed,
                            addedAt: .now, originalPath: url.path, fileURL: url)
    }

    @Test func resolvesQuotedAndAmbiguousNames() {
        let documents = [document(1, "Q3 report.pdf"), document(2, "Q3 summary.md")]
        let names = TagParser.parse("Summarize @\"Q3 report.pdf\"").names
        #expect(TagResolution.resolve(names, in: documents) == .success([DocumentID(1)]))
        #expect(TagResolution.resolve(["Q3"], in: documents) == .failure(.ambiguous("Q3", ["Q3 report.pdf", "Q3 summary.md"])))
        #expect(TagResolution.resolve(["nope"], in: documents) == .failure(.none("nope")))
    }

    @Test func problemsUseTheCLIWording() {
        #expect(TagProblem.none("x").message == "No document matches “x”.")
        #expect(TagProblem.ambiguous("x", ["a", "b"]).message == "“x” matches several documents: a, b. Type more of the name.")
    }

    @Test func dropsTagsOfRemovedDocuments() {
        let live = TagResolution.live([DocumentID(1), DocumentID(9)], in: [document(1, "a.pdf")])
        #expect(live.kept == [DocumentID(1)])
        #expect(live.dropped == 1)
    }
}
