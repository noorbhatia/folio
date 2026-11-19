import ArgumentParser
import Foundation
import FolioEngine
import Quire

struct Add: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Copy files or folders into the library and index them.",
        discussion: "Supported: PDF, TXT, Markdown, RTF, Word (.docx/.doc), OpenDocument (.odt), HTML. With no paths, resumes indexing of pending documents."
    )

    @OptionGroup var options: LibraryOptions
    @Argument(help: "Files or folders to add.") var paths: [String] = []

    func run() async throws {
        let library = try options.open()
        let clock = ContinuousClock()
        let start = clock.now
        var (indexed, unsupported, duplicates, failed, passages) = (0, 0, 0, 0, 0)
        for try await event in library.add(paths.map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath) }) {
            switch event {
            case .skipped(let path, let reason):
                unsupported += 1
                if reason == "not found" { Terminal.error("\(path) not found") }
            case .duplicate(let path, let existing):
                duplicates += 1
                Terminal.clearProgress()
                print(Terminal.dim("· \((path as NSString).lastPathComponent) is already in the library as \(existing)"))
            case .queued(let count):
                Terminal.progress("Indexing \(count) document\(count == 1 ? "" : "s")…")
            case .indexing(let name, let index, let total):
                let elapsed = Double((clock.now - start).components.seconds)
                let eta = index > 1 ? " · about \(Int(elapsed / Double(index - 1) * Double(total - index + 1)))s left" : ""
                Terminal.progress("Indexing \(index)/\(total) \(name)\(eta)")
            case .indexed(let document):
                indexed += 1
                passages += document.passageCount
                Terminal.clearProgress()
                let pages = document.pageCount.map { " · \($0) page\($0 == 1 ? "" : "s")" } ?? ""
                if document.status == .noText {
                    print(Terminal.yellow("! \(document.displayName): no text found (a scan?) — skipped"))
                } else {
                    print(Terminal.green("✓ ") + document.displayName + Terminal.dim(" · \(document.passageCount) passages\(pages)"))
                }
            case .failed(let name, let message):
                failed += 1
                Terminal.clearProgress()
                print(Terminal.red("✗ \(name): \(message)"))
            case .overLimit(let total, let limit):
                Terminal.clearProgress()
                print(Terminal.yellow("! The library now holds \(total) passages; search is tuned for up to \(limit)."))
            }
        }
        Terminal.clearProgress()
        var summary = ["\(indexed) indexed (\(passages) passages)"]
        if duplicates > 0 { summary.append("\(duplicates) already present") }
        if unsupported > 0 { summary.append("\(unsupported) skipped") }
        if failed > 0 { summary.append("\(failed) failed") }
        print(summary.joined(separator: " · "))
    }
}

struct List: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "List the documents in the library.")
    @OptionGroup var options: LibraryOptions

    func run() async throws {
        let documents = try await options.open().documents()
        guard !documents.isEmpty else { print("The library is empty. Add documents with `folio add <files or folders>`."); return }
        for d in documents {
            let pages = d.pageCount.map { "\($0)p" } ?? ""
            let status = d.status == .indexed ? "" : Terminal.yellow(" [\(d.status.rawValue)]")
            print("\(d.displayName)\(status)" + Terminal.dim("  \(d.kind.rawValue) \(pages) · \(d.passageCount) passages"))
        }
        print(Terminal.dim("\(documents.count) documents · \(documents.reduce(0) { $0 + $1.passageCount }) passages"))
    }
}

struct Remove: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Remove documents (and the library's copies of them).")
    @OptionGroup var options: LibraryOptions
    @Argument(help: "Document names, or unique prefixes of them.") var names: [String]

    func run() async throws {
        let library = try options.open()
        for id in try await DocumentMatcher.resolve(names, in: library) ?? [] {
            let name = try await library.documents().first { $0.id == id }?.displayName ?? id.description
            try await library.remove(id)
            print("Removed \(name)")
        }
    }
}

struct Search: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Show the passages that best match a query, with every score (no answer is written).")
    @OptionGroup var options: LibraryOptions
    @Argument(help: "What to search for.") var query: String
    @Option(name: .customLong("in"), help: "Limit the search to these documents (repeatable).") var documents: [String] = []
    @Option(name: .shortAndLong, help: "How many results to show.") var k = 10
    @Flag(help: "Skip the re-ranker and show the merged keyword + meaning order.") var noRerank = false

    func run() async throws {
        let library = try options.open()
        let filter = try await DocumentMatcher.resolve(documents, in: library)
        let clock = ContinuousClock()
        let start = clock.now
        let hits = try await library.search(query, in: filter, limit: max(30, k), rerank: !noRerank)
        let elapsed = clock.now - start
        guard !hits.isEmpty else { print("No passages found."); return }
        for (rank, hit) in hits.prefix(k).enumerated() {
            let page = hit.passage.anchor.page.map { " p.\($0)" } ?? ""
            var scores: [String] = []
            if let r = hit.rerankScore { scores.append("rerank \(String(format: "%.2f", r))") }
            scores.append("fused #\(hit.fusedRank)")
            if let k = hit.keywordRank { scores.append("bm25 #\(k)") }
            if let v = hit.vectorScore { scores.append("cos \(String(format: "%.3f", v))") }
            print(Terminal.bold("\(rank + 1). \(hit.passage.documentName)\(page)") + Terminal.dim("  " + scores.joined(separator: " · ")))
            print("   " + Terminal.snippet(hit.passage.text, 220))
        }
        print(Terminal.dim("\(hits.count) candidates in \(elapsed.formatted(.units(allowed: [.milliseconds])))"))
    }
}
