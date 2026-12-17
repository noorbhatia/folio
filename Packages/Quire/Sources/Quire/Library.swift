import CoreAI
import CryptoKit
import Foundation

/// A self-contained store of Documents (copied files) and their searchable Passages. Files go in; ranked Passages come out.
public actor Library {
    /// Up to this many Passages, scanning every vector is fast enough; above it, `.automatic` uses the HNSW graph.
    public static let passageLimit = 100_000

    public let directory: URL
    public let configuration: Configuration
    private let store: Store
    private var modelsTask: Task<SearchModels, Error>?
    private var engine: (any VectorEngine)?
    private var engineDataVersion: Int64 = -1

    private var files: URL { directory.appending(path: "files") }

    /// Opens (or creates) the Library in `directory`. If the Passage settings or the search model changed since the
    /// Library was last indexed, every Document becomes pending, and the next `add` re-indexes it.
    public init(directory: URL, configuration: Configuration = .default) throws {
        try FileManager.default.createDirectory(at: directory.appending(path: "files"), withIntermediateDirectories: true)
        let store = try Store(path: directory.appending(path: "library.sqlite").path)
        let embedder = (try? ModelManifest.load(from: ModelResources.directory))?.embedder.version ?? "none"
        let fingerprint = configuration.indexFingerprint + "|" + embedder
        if try store.meta("index") != fingerprint {
            try store.markAllPending()
            try store.setMeta("index", fingerprint)
        }
        self.directory = directory
        self.configuration = configuration
        self.store = store
    }

    // MARK: Documents

    /// Copies files (and the supported files inside folders) into the Library, then indexes every pending Document.
    public nonisolated func add(_ urls: [URL]) -> AsyncThrowingStream<IndexingEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try await self.performAdd(urls) { continuation.yield($0) }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    public func documents() throws -> [DocumentInfo] { try store.documents().map { $0.info(in: files) } }

    /// Removes Documents together, so a big Library's saved graph is written once, not once per Document.
    public func remove(_ ids: some Collection<DocumentID>) throws {
        let documents = try ids.map { id in
            guard let document = try store.document(id: id.rawValue) else { throw QuireError.documentNotFound(id.description) }
            return document
        }
        guard !documents.isEmpty else { return }
        try prepareEngineForWrites()
        defer { saveEngine() }
        for document in documents {
            try store.deleteDocument(document.id)
            try? FileManager.default.removeItem(at: files.appending(path: document.fileName))
            updateEngine(document: document.id)
        }
    }

    /// Every Passage of the given Documents, in document order, for whole-document reads.
    public func passages(of ids: Set<DocumentID>) throws -> [Passage] {
        guard !ids.isEmpty else { return [] }
        let list = ids.map(\.description).joined(separator: ",")
        return try store.passages(where: "p.document_id IN (\(list))", order: "d.display_name, p.ordinal")
    }

    /// About `n` random Passages, spread evenly across Documents.
    public func samplePassages(_ n: Int) throws -> [Passage] {
        let documents = try store.documents(where: "d.status = 'indexed'")
        guard n > 0, !documents.isEmpty else { return [] }
        let perDocument = max(1, (n + documents.count - 1) / documents.count)
        var sample: [Passage] = []
        for document in documents.shuffled() where sample.count < n {
            sample += try store.passages(where: "p.document_id = ?", [.int(document.id)], order: "random()").prefix(min(perDocument, n - sample.count))
        }
        return sample
    }

    public func status() async throws -> Status {
        let models = try await loadedModels()
        let documents = try store.documents()
        let units = ComputeUnitKind.availableKinds.map { String(describing: $0) }.sorted()
        func describe(_ role: String, _ model: BERTModel) -> ModelStatus {
            ModelStatus(role: role, model: model.manifest.hfModel, version: model.manifest.version, availableComputeUnits: units,
                        preferredComputeUnit: model.preferredComputeUnit.map { String(describing: $0) },
                        loadSeconds: Double(model.loadDuration.components.seconds) + Double(model.loadDuration.components.attoseconds) / 1e18)
        }
        return Status(documents: documents.count, passages: try store.passageCount(), passageLimit: Self.passageLimit,
                      pendingDocuments: documents.filter { $0.status == .pending }.count,
                      models: [describe("embedder", models.embedder), describe("reranker", models.reranker)])
    }

    // MARK: Search

    /// Keyword (BM25) and meaning (cosine) search merged with RRF, then re-ranked by the cross-encoder.
    /// - Parameters:
    ///   - filter: limit the search to these Documents.
    ///   - limit: how many candidates each search contributes, and how many are re-ranked.
    ///   - extra: Passages to re-rank alongside the candidates (a follow-up's previous Evidence).
    public func search(_ query: String, in filter: Set<DocumentID>? = nil, limit: Int,
                       include extra: [PassageID] = [], rerank: Bool = true) async throws -> [Hit] {
        let models = try await loadedModels()
        let documents = filter.map { Set($0.map(\.rawValue)) }

        var keywordRanks: [Int64: Int] = [:]
        if let match = Self.matchExpression(for: query, includeNames: configuration.nameWeight > 0) {
            for (rank, id) in try store.keywordSearch(match, nameWeight: configuration.nameWeight, in: documents, limit: limit).enumerated() {
                keywordRanks[id] = rank + 1
            }
        }
        var vectorScores: [Int64: Float] = [:]
        var vectorRanks: [Int64: Int] = [:]
        let queryVector = try await models.embed(query: query)
        // No suspension between fetching the engine and searching it, so a concurrent write can't mutate it mid-search.
        for (rank, hit) in try currentEngine(dimension: models.dimension).top(limit, for: queryVector, in: documents).enumerated() {
            vectorScores[hit.passage] = hit.score
            vectorRanks[hit.passage] = rank + 1
        }

        var ordered = Array(Self.reciprocalRankFusion([keywordRanks, vectorRanks]).prefix(limit))
        for id in extra.map(\.rawValue) where !ordered.contains(id) { ordered.append(id) }
        let passages = try store.passages(ids: ordered)
        var hits = ordered.compactMap { id in passages[id] }.enumerated().map { rank, passage in
            Hit(passage: passage, keywordRank: keywordRanks[passage.id.rawValue], vectorScore: vectorScores[passage.id.rawValue],
                fusedRank: rank + 1, rerankScore: nil)
        }
        guard rerank, !hits.isEmpty else { return hits }

        let scores = try await models.rerank(query: query, passages: hits.map(\.passage.text))
        hits = zip(hits, scores).map { hit, score in
            Hit(passage: hit.passage, keywordRank: hit.keywordRank, vectorScore: hit.vectorScore, fusedRank: hit.fusedRank, rerankScore: score)
        }
        let byRerank = hits.sorted { ($0.rerankScore ?? 0, -$0.fusedRank) > ($1.rerankScore ?? 0, -$1.fusedRank) }
        switch configuration.fusion {
        case .rerankOnly:
            return byRerank
        case .rerankAndRetrieval:
            let rerankRanks = Dictionary(uniqueKeysWithValues: byRerank.enumerated().map { ($1.passage.id.rawValue, $0 + 1) })
            let fusedRanks = Dictionary(uniqueKeysWithValues: hits.map { ($0.passage.id.rawValue, $0.fusedRank) })
            let byID = Dictionary(uniqueKeysWithValues: hits.map { ($0.passage.id.rawValue, $0) })
            return Self.reciprocalRankFusion([rerankRanks, fusedRanks]).compactMap { byID[$0] }
        }
    }

    // MARK: Internals

    private func loadedModels() async throws -> SearchModels {
        if let modelsTask { return try await modelsTask.value }
        let task = Task { try await SearchModels.load(from: ModelResources.directory) }
        modelsTask = task
        do { return try await task.value } catch { modelsTask = nil; throw error }
    }

    // MARK: Vector engine

    /// The vector engine, loaded on first use and again after another process changes the Library. Our own writes
    /// update it in place (`updateEngine`), and don't change `data_version` for this connection.
    private func currentEngine(dimension: Int) throws -> any VectorEngine {
        let version = try store.db.dataVersion()
        if let engine, version == engineDataVersion, engine.dimension == dimension { return engine }
        engine = nil
        let fresh = try loadEngine(dimension: dimension)
        (engine, engineDataVersion) = (fresh, version)
        saveEngine()
        return fresh
    }

    private func loadEngine(dimension: Int) throws -> any VectorEngine {
        guard try usesApproximateEngine() else {
            var exact = ExactIndex(dimension: dimension)
            try store.forEachVector(dimension: dimension) { exact.append(passage: $0, document: $1, vector: $2) }
            return exact
        }
        let file = vectorsFile(version: try store.vectorsVersion())
        if FileManager.default.fileExists(atPath: file.path) {
            if let saved = try? HNSWIndex.load(from: file, dimension: dimension, exactFilterLimit: configuration.exactFilterLimit, passages: store.passageDocuments()) { return saved }
            try? FileManager.default.removeItem(at: file)  // unreadable: let `saveEngine` replace it with the rebuild
        }
        let built = try HNSWIndex(dimension: dimension, exactFilterLimit: configuration.exactFilterLimit)
        try store.forEachVector(dimension: dimension) { try built.append(passage: $0, document: $1, vector: $2) }
        return built
    }

    private func usesApproximateEngine() throws -> Bool {
        switch configuration.vectorIndex {
        case .exact: false
        case .approximate: true
        case .automatic: try store.passageCount() > Self.passageLimit
        }
    }

    /// The approximate engine is saved to disk, so it must see every write to stay loadable: load it before writing.
    /// The exact engine reloads cheaply from SQLite, so it stays unloaded until a search needs it.
    /// Takes the dimension from the stored vectors, so a write never waits on (or fails with) the search models.
    private func prepareEngineForWrites() throws {
        let approximate = try engine.map { $0 is HNSWIndex } ?? usesApproximateEngine()
        if approximate, let dimension = try store.vectorDimension() { _ = try currentEngine(dimension: dimension) }
    }

    /// Mirrors a committed change to one Document's vectors in the loaded engine. If that fails, the engine is
    /// dropped, and the next search reloads it from SQLite.
    private func updateEngine(document: Int64, ids: [Int64] = [], vectors: [[Float]] = []) {
        guard engine != nil else { return }
        do {
            try engine!.remove(document: document)
            for (id, vector) in zip(ids, vectors) { try engine!.append(passage: id, document: document, vector: vector) }
        } catch {
            engine = nil
        }
    }

    /// Saves the approximate engine for the next launch as `vectors-<version>.usearch`, so a file only ever loads
    /// against the Passages it was built from. Skipped when another process wrote since the engine was loaded, since
    /// those writes aren't in memory. Without a file, the next launch rebuilds from SQLite: slower, never wrong.
    private func saveEngine() {
        guard let hnsw = engine as? HNSWIndex else { return }
        do {
            let version = try store.vectorsVersion()
            guard try store.db.dataVersion() == engineDataVersion else { return }
            let file = vectorsFile(version: version)
            guard !FileManager.default.fileExists(atPath: file.path) else { return }
            let temporary = directory.appending(path: "\(file.lastPathComponent).\(UUID().uuidString).tmp")
            defer { try? FileManager.default.removeItem(at: temporary) }
            try hnsw.save(to: temporary)
            guard rename(temporary.path, file.path) == 0 else { return }
            for name in try FileManager.default.contentsOfDirectory(atPath: directory.path)
            where Self.version(ofVectorsFile: name).map({ $0 != version }) == true {
                try? FileManager.default.removeItem(at: directory.appending(path: name))
            }
        } catch {}
    }

    private func vectorsFile(version: String) -> URL { directory.appending(path: "vectors-\(version).usearch") }

    /// The version in a saved engine's name, or in a temporary file's from an unfinished save.
    private static func version(ofVectorsFile name: String) -> Substring? {
        guard name.hasPrefix("vectors-") else { return nil }
        return name.dropFirst("vectors-".count).prefix { $0 != "." }
    }

    private struct Candidate {
        let url: URL
        let displayName: String
        let kind: DocumentKind
    }

    private func performAdd(_ urls: [URL], emit: @Sendable (IndexingEvent) -> Void) async throws {
        defer { saveEngine() }
        for candidate in candidates(from: urls, emit: emit) {
            try Task.checkCancellation()
            do {
                try importFile(candidate, emit: emit)
            } catch {
                emit(.failed(name: candidate.displayName, message: "\(error)"))
            }
        }
        try await indexPending(emit: emit)
    }

    private func candidates(from urls: [URL], emit: @Sendable (IndexingEvent) -> Void) -> [Candidate] {
        var candidates: [Candidate] = []
        for url in urls.map({ $0.standardizedFileURL.resolvingSymlinksInPath() }) {
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
                emit(.skipped(path: url.path, reason: "not found"))
                continue
            }
            guard isDirectory.boolValue else {
                if let kind = Reader.kind(of: url) {
                    candidates.append(Candidate(url: url, displayName: url.lastPathComponent, kind: kind))
                } else {
                    emit(.skipped(path: url.path, reason: "unsupported file type"))
                }
                continue
            }
            let enumerator = FileManager.default.enumerator(
                at: url, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles, .skipsPackageDescendants])
            while let file = (enumerator?.nextObject() as? URL)?.standardizedFileURL.resolvingSymlinksInPath() {
                guard (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
                guard let kind = Reader.kind(of: file) else {
                    emit(.skipped(path: file.path, reason: "unsupported file type"))
                    continue
                }
                let relative = file.path.hasPrefix(url.path + "/") ? String(file.path.dropFirst(url.path.count + 1)) : file.lastPathComponent
                candidates.append(Candidate(url: file, displayName: relative, kind: kind))
            }
        }
        return candidates.sorted { $0.url.path < $1.url.path }
    }

    private func importFile(_ candidate: Candidate, emit: @Sendable (IndexingEvent) -> Void) throws {
        let data = try Data(contentsOf: candidate.url, options: .mappedIfSafe)
        let sha256 = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        if let existing = try store.document(sha256: sha256) {
            emit(.duplicate(path: candidate.url.path, existing: existing.displayName))
            return
        }
        let fileName = sha256 + "." + candidate.url.pathExtension.lowercased()
        let copy = files.appending(path: fileName)
        if !FileManager.default.fileExists(atPath: copy.path) { try FileManager.default.copyItem(at: candidate.url, to: copy) }
        if let previous = try store.document(originalPath: candidate.url.path) {
            // The same file, edited since it was added: replace the stale version rather than keep both.
            try prepareEngineForWrites()
            try store.replaceFile(of: previous.id, sha256: sha256, fileName: fileName, kind: candidate.kind)
            try? FileManager.default.removeItem(at: files.appending(path: previous.fileName))
            updateEngine(document: previous.id)
        } else {
            try store.insertDocument(displayName: try uniqueName(for: candidate), originalPath: candidate.url.path,
                                     sha256: sha256, kind: candidate.kind, fileName: fileName)
        }
    }

    /// The display name, with parent folders added until it's unique ("acme/lease.pdf").
    private func uniqueName(for candidate: Candidate) throws -> String {
        var name = candidate.displayName
        if try !store.displayNameExists(name) { return name }
        let used = candidate.displayName.split(separator: "/").count
        var parents = candidate.url.pathComponents.dropLast(used).filter { $0 != "/" }
        while let parent = parents.popLast() {
            name = parent + "/" + name
            if try !store.displayNameExists(name) { return name }
        }
        var n = 2
        while try store.displayNameExists("\(candidate.displayName) (\(n))") { n += 1 }
        return "\(candidate.displayName) (\(n))"
    }

    private func indexPending(emit: @Sendable (IndexingEvent) -> Void) async throws {
        let pending = try store.documents(where: "d.status = 'pending'")
        guard !pending.isEmpty else { return }
        try prepareEngineForWrites()
        emit(.queued(documents: pending.count))
        let models = try await loadedModels()
        let tokenizer = models.embedder.tokenizer
        let splitter = Splitter(passageTokens: configuration.passageTokens, maxTokens: configuration.maxPassageTokens,
                                overlapSentences: configuration.overlapSentences, countTokens: { tokenizer.count($0) })
        for (offset, document) in pending.enumerated() {
            try Task.checkCancellation()
            emit(.indexing(name: document.displayName, index: offset + 1, of: pending.count))
            do {
                let pages = try await Reader.read(files.appending(path: document.fileName), kind: document.kind)
                let drafts = splitter.split(pages)
                let vectors = try await models.embed(passages: drafts.map { embeddingText($0, in: document.displayName) })
                let ids = try store.db.transaction {
                    let ids = try store.replacePassages(of: document.id, name: document.displayName, drafts: drafts, vectors: vectors)
                    try store.setStatus(of: document.id, drafts.isEmpty ? .noText : .indexed,
                                        pageCount: document.kind == .pdf ? pages.count : nil)
                    return ids
                }
                updateEngine(document: document.id, ids: ids, vectors: vectors)
                if let row = try store.document(id: document.id) { emit(.indexed(row.info(in: files))) }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                try store.setStatus(of: document.id, .failed, pageCount: nil, error: "\(error)")
                emit(.failed(name: document.displayName, message: "\(error)"))
            }
        }
        let total = try store.passageCount()
        if configuration.vectorIndex == .exact, total > Self.passageLimit { emit(.overLimit(passages: total, limit: Self.passageLimit)) }
    }

    private func embeddingText(_ draft: DraftPassage, in document: String) -> String {
        guard configuration.titlePrefix else { return draft.text }
        return [document, draft.page.map { "p.\($0)" }, draft.heading].compactMap { $0 }.joined(separator: " · ") + ": " + draft.text
    }
}
