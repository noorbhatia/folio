import Foundation
import PDFKit
import Testing
@testable import Quire

enum Fixtures {
    static let docs = Bundle.module.url(forResource: "docs", withExtension: nil, subdirectory: "Fixtures")!

    static func temporaryDirectory() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "quire-tests-\(UUID().uuidString)")
    }

    /// One Library with every fixture document indexed, shared by tests that only read from it.
    static let shared = SharedLibrary()
    static let sharedApproximate = SharedLibrary(configuration: .vectorIndex(.approximate))

    static func shared(_ vectorIndex: Configuration.VectorIndex) -> SharedLibrary {
        vectorIndex == .approximate ? sharedApproximate : shared
    }

    static func events(_ stream: AsyncThrowingStream<IndexingEvent, Error>) async throws -> [IndexingEvent] {
        var events: [IndexingEvent] = []
        for try await event in stream { events.append(event) }
        return events
    }

    static func write(_ text: String, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }
}

extension Configuration {
    static func vectorIndex(_ vectorIndex: VectorIndex) -> Configuration {
        var configuration = Configuration()
        configuration.vectorIndex = vectorIndex
        return configuration
    }
}

actor SharedLibrary {
    let configuration: Configuration
    private var task: Task<Library, Error>?

    init(configuration: Configuration = .default) { self.configuration = configuration }

    func library() async throws -> Library {
        if let task { return try await task.value }
        let task = Task {
            let library = try Library(directory: Fixtures.temporaryDirectory(), configuration: configuration)
            _ = try await Fixtures.events(library.add([Fixtures.docs]))
            return library
        }
        self.task = task
        return try await task.value
    }

    func document(named name: String) async throws -> DocumentInfo {
        try #require(try await library().documents().first { $0.displayName == name })
    }
}

struct LibraryTests {
    @Test func statusReportsBothSearchModels() async throws {
        let status = try await Library(directory: Fixtures.temporaryDirectory()).status()
        #expect(status.models.map(\.role) == ["embedder", "reranker"])
        #expect(status.models[0].model == "BAAI/bge-small-en-v1.5")
        #expect(status.models.allSatisfy { !$0.availableComputeUnits.isEmpty })
        #expect(status.passageLimit == 100_000)
    }

    @Test func addingAFolderIndexesSupportedFilesAndSkipsTheRest() async throws {
        let library = try Library(directory: Fixtures.temporaryDirectory())
        let events = try await Fixtures.events(library.add([Fixtures.docs]))
        #expect(events.contains { if case .skipped(let path, _) = $0 { path.hasSuffix("notes.xyz") } else { false } })

        let documents = try await library.documents()
        #expect(documents.map(\.displayName) == [
            "handbook.odt", "kyoto-guide.html", "lease.pdf", "photosynthesis.txt", "quarterly-report.docx",
            "scanned.pdf", "sourdough.md", "team-meeting.rtf", "warranty.doc",
        ])
        let scanned = try #require(documents.first { $0.displayName == "scanned.pdf" })
        #expect(scanned.status == .noText)
        for document in documents where document.displayName != "scanned.pdf" {
            #expect(document.status == .indexed, "\(document.displayName) is \(document.status)")
            #expect(document.passageCount > 0, "\(document.displayName) has no passages")
        }
        #expect((documents.first { $0.displayName == "lease.pdf" }?.pageCount ?? 0) >= 2)
    }

    @Test func failedDocumentsKeepTheirReason() async throws {
        let directory = Fixtures.temporaryDirectory()
        let source = directory.appending(path: "src/broken.pdf")
        try Fixtures.write("not a pdf", to: source)
        let library = try Library(directory: directory.appending(path: "lib"))
        _ = try await Fixtures.events(library.add([source]))

        let failed = try #require(try await library.documents().first)
        #expect(failed.status == .failed)
        #expect(failed.failureReason?.contains("unreadable PDF") == true)

        let reopened = try #require(try await Library(directory: directory.appending(path: "lib")).documents().first)
        #expect(reopened.failureReason?.contains("unreadable PDF") == true)
    }

    @Test func addingTheSameFileTwiceIsADuplicate() async throws {
        let library = try Library(directory: Fixtures.temporaryDirectory())
        let lease = Fixtures.docs.appending(path: "lease.pdf")
        _ = try await Fixtures.events(library.add([lease]))
        let events = try await Fixtures.events(library.add([lease]))
        #expect(events == [.duplicate(path: lease.resolvingSymlinksInPath().path, existing: "lease.pdf")])
        #expect(try await library.documents().count == 1)
    }

    @Test(arguments: [Configuration.VectorIndex.exact, .approximate])
    func reAddingAnEditedFileReplacesTheStaleVersion(vectorIndex: Configuration.VectorIndex) async throws {
        let library = try Library(directory: Fixtures.temporaryDirectory(), configuration: .vectorIndex(vectorIndex))
        let file = Fixtures.temporaryDirectory().appending(path: "secret.txt")
        try Fixtures.write("The secret password for the vault is apple orchard.", to: file)
        _ = try await Fixtures.events(library.add([file]))
        try Fixtures.write("The secret password for the vault is banana boat.", to: file)
        _ = try await Fixtures.events(library.add([file]))

        #expect(try await library.documents().map(\.displayName) == ["secret.txt"])
        let texts = try await library.search("secret password for the vault", limit: 10).map(\.passage.text)
        #expect(texts.contains { $0.contains("banana") })
        #expect(!texts.contains { $0.contains("apple") })
    }

    @Test(arguments: [Configuration.VectorIndex.exact, .approximate])
    func searchFindsThePassageThatAnswersTheQuestion(vectorIndex: Configuration.VectorIndex) async throws {
        let library = try await Fixtures.shared(vectorIndex).library()
        let hits = try await library.search("When can the tenant end the lease early?", limit: 30)
        let top = try #require(hits.first)
        #expect(top.passage.documentName == "lease.pdf")
        #expect(top.passage.text.contains("sixty (60) days"))
        #expect(top.passage.anchor.page != nil)
        #expect(top.rerankScore != nil)
        #expect(top.vectorScore != nil)
    }

    @Test(arguments: [Configuration.VectorIndex.exact, .approximate])
    func searchCanBeLimitedToChosenDocuments(vectorIndex: Configuration.VectorIndex) async throws {
        let shared = Fixtures.shared(vectorIndex)
        let handbook = try await shared.document(named: "handbook.odt")
        let hits = try await shared.library().search("how long is the warranty on the battery", in: [handbook.id], limit: 10)
        #expect(!hits.isEmpty)
        #expect(hits.allSatisfy { $0.passage.documentID == handbook.id })
        #expect(hits.contains { $0.vectorScore != nil })
    }

    @Test func anUnrelatedQueryScoresFarBelowARelatedOne() async throws {
        let library = try await Fixtures.shared.library()
        let related = try #require(try await library.search("How long is bulk fermentation for the sourdough?", limit: 30).first?.rerankScore)
        let unrelated = try #require(try await library.search("Who won the football World Cup in 2018?", limit: 30).first?.rerankScore)
        #expect(unrelated < related - 5, "related \(related), unrelated \(unrelated)")
    }

    @Test func extraPassagesAreRerankedAlongsideTheCandidates() async throws {
        let library = try await Fixtures.shared.library()
        let sourdough = try await Fixtures.shared.document(named: "sourdough.md")
        let extra = try #require(try await library.passages(of: [sourdough.id]).first)
        let hits = try await library.search("security deposit amount", limit: 5, include: [extra.id])
        #expect(hits.contains { $0.passage.id == extra.id })
    }

    @Test(arguments: [Configuration.VectorIndex.exact, .approximate])
    func removingADocumentRemovesItFromSearch(vectorIndex: Configuration.VectorIndex) async throws {
        let library = try Library(directory: Fixtures.temporaryDirectory(), configuration: .vectorIndex(vectorIndex))
        _ = try await Fixtures.events(library.add([Fixtures.docs.appending(path: "warranty.doc"), Fixtures.docs.appending(path: "handbook.odt")]))
        let warranty = try #require(try await library.documents().first { $0.displayName == "warranty.doc" })
        try await library.remove([warranty.id])

        #expect(try await library.documents().map(\.displayName) == ["handbook.odt"])
        #expect(!FileManager.default.fileExists(atPath: warranty.fileURL.path))
        let hits = try await library.search("battery warranty water damage", limit: 10)
        #expect(hits.allSatisfy { $0.passage.documentName == "handbook.odt" })
    }

    @Test func displayNamesGainParentFoldersOnAClash() async throws {
        let library = try Library(directory: Fixtures.temporaryDirectory())
        let root = Fixtures.temporaryDirectory()
        try Fixtures.write("Notes about apples.", to: root.appending(path: "a/notes.txt"))
        try Fixtures.write("Notes about pears.", to: root.appending(path: "b/notes.txt"))
        _ = try await Fixtures.events(library.add([root.appending(path: "a")]))
        _ = try await Fixtures.events(library.add([root.appending(path: "b")]))
        #expect(try await library.documents().map(\.displayName).sorted() == ["b/notes.txt", "notes.txt"])
    }

    @Test func changingPassageSettingsReindexesTheLibrary() async throws {
        let directory = Fixtures.temporaryDirectory()
        let lease = Fixtures.docs.appending(path: "lease.pdf")
        var coarse = Configuration()
        coarse.passageTokens = 300
        let before = try Library(directory: directory, configuration: coarse)
        _ = try await Fixtures.events(before.add([lease]))
        let coarseCount = try #require(try await before.documents().first?.passageCount)

        var fine = Configuration()
        fine.passageTokens = 60
        let after = try Library(directory: directory, configuration: fine)
        #expect(try await after.documents().first?.status == .pending)
        _ = try await Fixtures.events(after.add([]))
        let document = try #require(try await after.documents().first)
        #expect(document.status == .indexed)
        #expect(document.passageCount > coarseCount)
    }

    @Test func anchorsPointAtTheExactSourceText() async throws {
        let library = try await Fixtures.shared.library()
        let photosynthesis = try await Fixtures.shared.document(named: "photosynthesis.txt")
        let source = Array(try String(contentsOf: Fixtures.docs.appending(path: "photosynthesis.txt"), encoding: .utf8).utf16)
        for passage in try await library.passages(of: [photosynthesis.id]) {
            let raw = String(decoding: source[passage.anchor.characters], as: UTF16.self)
            #expect(Splitter.normalize(raw) == passage.text)
        }
        let lease = try await Fixtures.shared.document(named: "lease.pdf")
        let pdf = try #require(PDFDocument(url: Fixtures.docs.appending(path: "lease.pdf")))
        for passage in try await library.passages(of: [lease.id]) {
            let page = try #require(passage.anchor.page)
            let pageText = Array((pdf.page(at: page - 1)?.string ?? "").utf16)
            #expect(Splitter.normalize(String(decoding: pageText[passage.anchor.characters], as: UTF16.self)) == passage.text)
        }
    }

    @Test func sourceTextIsWhatAnchorsIndex() async throws {
        let library = try await Fixtures.shared.library()
        for document in try await library.documents() where document.kind != .pdf {
            let text = try #require(try await document.sourceText())
            let utf16 = Array(text.string.utf16)
            for passage in try await library.passages(of: [document.id]) {
                #expect(Passage.normalized(String(decoding: utf16[passage.anchor.characters], as: UTF16.self)) == passage.text)
            }
        }
        let lease = try await Fixtures.shared.document(named: "lease.pdf")
        #expect(try await lease.sourceText() == nil)
    }

    @Test func passagesOfADocumentComeInDocumentOrder() async throws {
        let lease = try await Fixtures.shared.document(named: "lease.pdf")
        let passages = try await Fixtures.shared.library().passages(of: [lease.id])
        #expect(passages.map(\.ordinal) == Array(0..<passages.count))
        #expect(passages.count == lease.passageCount)
    }

    @Test(arguments: [Configuration.VectorIndex.exact, .approximate])
    func aLibraryOpenElsewhereSeesNewlyAddedDocuments(vectorIndex: Configuration.VectorIndex) async throws {
        // A long-running `folio chat` must see documents that `folio add` indexed in another process.
        let directory = Fixtures.temporaryDirectory()
        let reader = try Library(directory: directory, configuration: .vectorIndex(vectorIndex))
        let writer = try Library(directory: directory, configuration: .vectorIndex(vectorIndex))
        #expect(try await reader.search("bulk fermentation", limit: 5).isEmpty)
        _ = try await Fixtures.events(writer.add([Fixtures.docs.appending(path: "sourdough.md")]))
        let hits = try await reader.search("bulk fermentation", limit: 5)
        #expect(hits.first?.passage.documentName == "sourdough.md")
        #expect(hits.first?.vectorScore != nil)
    }

    @Test func anApproximateLibraryReopensFromItsSavedGraph() async throws {
        let directory = Fixtures.temporaryDirectory()
        let first = try Library(directory: directory, configuration: .vectorIndex(.approximate))
        _ = try await Fixtures.events(first.add([Fixtures.docs.appending(path: "lease.pdf"), Fixtures.docs.appending(path: "sourdough.md")]))

        let reopened = try Library(directory: directory, configuration: .vectorIndex(.approximate))
        let top = try #require(try await reopened.search("When can the tenant end the lease early?", limit: 30).first)
        #expect(top.passage.text.contains("sixty (60) days"))
        #expect(top.vectorScore != nil)
        let lease = try #require(try await reopened.documents().first { $0.displayName == "lease.pdf" })
        let within = try await reopened.search("When can the tenant end the lease early?", in: [lease.id], limit: 5)
        #expect(within.allSatisfy { $0.passage.documentID == lease.id })
        #expect(within.first?.vectorScore != nil)
    }

    @Test func aRecreatedLibraryIgnoresTheOldLibrarysGraph() async throws {
        let directory = Fixtures.temporaryDirectory()
        let old = try Library(directory: directory, configuration: .vectorIndex(.approximate))
        _ = try await Fixtures.events(old.add([Fixtures.docs.appending(path: "sourdough.md")]))
        for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(at: directory.appending(path: "library.sqlite\(suffix)")) }
        // The new database reuses Passage ids, and the exact engine saves no graph to replace the old one.
        let recreated = try Library(directory: directory, configuration: .vectorIndex(.exact))
        _ = try await Fixtures.events(recreated.add([Fixtures.docs.appending(path: "lease.pdf")]))

        let query = "When can the tenant end the lease early?"
        let exact = try await recreated.search(query, limit: 30, rerank: false)
        let approximate = try await Library(directory: directory, configuration: .vectorIndex(.approximate)).search(query, limit: 30, rerank: false)
        let exactScores = Dictionary(uniqueKeysWithValues: exact.compactMap { hit in hit.vectorScore.map { (hit.passage.id.rawValue, $0) } })
        let scored = approximate.compactMap { hit in hit.vectorScore.map { (hit.passage.id.rawValue, $0) } }
        #expect(!scored.isEmpty)
        for (id, score) in scored {
            #expect(abs(score - (exactScores[id] ?? -1)) < 0.01, "passage \(id) scored from the deleted library's vectors")
        }
    }

    @Test func anApproximateLibraryNeverServesAStaleGraph() async throws {
        let directory = Fixtures.temporaryDirectory()
        let approximate = try Library(directory: directory, configuration: .vectorIndex(.approximate))
        _ = try await Fixtures.events(approximate.add([Fixtures.docs.appending(path: "sourdough.md")]))
        // Another process adds a document with the exact engine, which saves no graph: the saved one is now stale.
        let exact = try Library(directory: directory, configuration: .vectorIndex(.exact))
        _ = try await Fixtures.events(exact.add([Fixtures.docs.appending(path: "lease.pdf")]))

        for library in [approximate, try Library(directory: directory, configuration: .vectorIndex(.approximate))] {
            let top = try #require(try await library.search("When can the tenant end the lease early?", limit: 30).first)
            #expect(top.passage.documentName == "lease.pdf")
            #expect(top.vectorScore != nil, "the vector engine is missing a Passage another process added")
        }
    }

    @Test func samplePassagesSpreadAcrossDocuments() async throws {
        let sample = try await Fixtures.shared.library().samplePassages(8)
        #expect(sample.count == 8)
        #expect(Set(sample.map(\.documentID)).count >= 4)
    }
}
