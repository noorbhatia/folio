import Foundation
import Quire
import Testing
@testable import FolioEngine

struct DocumentMatcherTests {
    static func document(_ id: Int64, _ name: String) -> DocumentInfo {
        DocumentInfo(id: DocumentID(id), displayName: name, kind: .pdf, pageCount: 1, passageCount: 1, status: .indexed,
                     addedAt: .now, originalPath: "/x/\(name)", fileURL: URL(fileURLWithPath: "/x/\(name)"))
    }

    let documents = [document(1, "lease.pdf"), document(2, "acme/lease-2024.pdf"), document(3, "Q3 report.docx")]

    @Test func exactNamesWin() {
        #expect(DocumentMatcher.match("lease.pdf", in: documents) == .found(documents[0]))
    }

    @Test func aUniquePrefixOfTheFileNameIsEnough() {
        #expect(DocumentMatcher.match("q3", in: documents) == .found(documents[2]))
    }

    @Test func anAmbiguousPrefixListsTheCandidates() {
        #expect(DocumentMatcher.match("lease", in: documents) == .ambiguous("lease", ["lease.pdf", "acme/lease-2024.pdf"]))
    }

    @Test func noMatchIsReported() {
        #expect(DocumentMatcher.match("contract", in: documents) == .none("contract"))
    }
}
