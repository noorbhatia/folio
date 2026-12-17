import Foundation

public struct DocumentID: Hashable, Sendable, Codable, CustomStringConvertible {
    public let rawValue: Int64
    public init(_ rawValue: Int64) { self.rawValue = rawValue }
    public var description: String { String(rawValue) }
}

public struct PassageID: Hashable, Sendable, Codable, CustomStringConvertible {
    public let rawValue: Int64
    public init(_ rawValue: Int64) { self.rawValue = rawValue }
    public var description: String { String(rawValue) }
}

public enum DocumentKind: String, Sendable, Codable, CaseIterable {
    case pdf, text, markdown, rtf, word, openDocument, html
}

public enum DocumentStatus: String, Sendable, Codable {
    /// Copied in, waiting to be indexed (or re-indexed after a settings or model change).
    case pending
    case indexed
    /// A PDF with no text layer, most likely a scan.
    case noText
    case failed
}

public struct DocumentInfo: Sendable, Identifiable, Hashable {
    public let id: DocumentID
    public let displayName: String
    public let kind: DocumentKind
    public let pageCount: Int?
    public let passageCount: Int
    public let status: DocumentStatus
    public let addedAt: Date
    public let originalPath: String
    /// The Library's own copy of the file.
    public let fileURL: URL
    /// Why indexing failed, when `status` is `.failed`.
    public let failureReason: String?

    public init(id: DocumentID, displayName: String, kind: DocumentKind, pageCount: Int?, passageCount: Int,
                status: DocumentStatus, addedAt: Date, originalPath: String, fileURL: URL,
                failureReason: String? = nil) {
        (self.id, self.displayName, self.kind, self.pageCount, self.passageCount) = (id, displayName, kind, pageCount, passageCount)
        (self.status, self.addedAt, self.originalPath, self.fileURL) = (status, addedAt, originalPath, fileURL)
        self.failureReason = failureReason
    }
}

/// A short, contiguous span of one Document's text that never crosses a PDF page.
public struct Passage: Sendable, Identifiable, Hashable {
    public let id: PassageID
    public let documentID: DocumentID
    public let documentName: String
    /// Position within its Document, counting from 0 across pages.
    public let ordinal: Int
    /// Whitespace-normalised text (what was embedded, keyword-indexed and shown).
    public let text: String
    public let anchor: Anchor
    /// WordPiece tokens in `text`.
    public let tokenCount: Int

    public init(id: PassageID, documentID: DocumentID, documentName: String, ordinal: Int, text: String, anchor: Anchor, tokenCount: Int) {
        (self.id, self.documentID, self.documentName, self.ordinal) = (id, documentID, documentName, ordinal)
        (self.text, self.anchor, self.tokenCount) = (text, anchor, tokenCount)
    }
}

/// A Passage returned by a search, with every score that ranked it.
public struct Hit: Sendable, Hashable {
    public let passage: Passage
    /// 1-based rank in the keyword (BM25) list, if it appeared there.
    public let keywordRank: Int?
    /// Cosine similarity to the query, if it appeared in the meaning list.
    public let vectorScore: Float?
    /// 1-based rank after merging both lists with RRF.
    public let fusedRank: Int
    /// The cross-encoder's relevance logit, when re-ranking ran. Higher is more relevant.
    public let rerankScore: Float?

    public init(passage: Passage, keywordRank: Int?, vectorScore: Float?, fusedRank: Int, rerankScore: Float?) {
        (self.passage, self.keywordRank, self.vectorScore, self.fusedRank, self.rerankScore) = (passage, keywordRank, vectorScore, fusedRank, rerankScore)
    }
}

public enum IndexingEvent: Sendable, Equatable {
    case skipped(path: String, reason: String)
    case duplicate(path: String, existing: String)
    case queued(documents: Int)
    case indexing(name: String, index: Int, of: Int)
    case indexed(DocumentInfo)
    case failed(name: String, message: String)
    case overLimit(passages: Int, limit: Int)
}

public struct Configuration: Sendable, Codable, Equatable {
    /// Target WordPiece tokens per Passage.
    public var passageTokens = 200
    /// Hard ceiling; longer sentences are split by words.
    public var maxPassageTokens = 350
    /// Sentences repeated at the start of the next Passage.
    public var overlapSentences = 1
    /// Embed "<document> · p.<page> · <heading path>: <text>" instead of the bare text (cheap contextual retrieval).
    public var titlePrefix = false
    public var fusion = Fusion.rerankOnly
    /// BM25 weight of the document-name column; 0 searches passage text only.
    public var nameWeight = 0.0
    /// The vector search: `.automatic` scans every vector up to `Library.passageLimit` Passages, then walks an
    /// approximate HNSW graph. Changing it never re-indexes.
    public var vectorIndex = VectorIndex.automatic
    /// With the approximate engine, a search restricted to Documents holding at most this many Passages scans them
    /// exactly instead of walking the graph. Changing it never re-indexes.
    public var exactFilterLimit = 20_000

    public enum Fusion: String, Sendable, Codable { case rerankOnly, rerankAndRetrieval }
    public enum VectorIndex: String, Sendable, Codable, CaseIterable { case automatic, exact, approximate }

    public static let `default` = Configuration()
    public init() {}

    /// Settings that change Passages or their vectors; a change re-indexes the Library.
    var indexFingerprint: String { "\(passageTokens)/\(maxPassageTokens)/\(overlapSentences)/\(titlePrefix)" }
}

public struct Status: Sendable {
    public let documents: Int
    public let passages: Int
    public let passageLimit: Int
    public let pendingDocuments: Int
    public let models: [ModelStatus]
}

public struct ModelStatus: Sendable {
    public let role: String
    public let model: String
    public let version: String
    public let availableComputeUnits: [String]
    public let preferredComputeUnit: String?
    public let loadSeconds: Double
}

extension DocumentInfo {
    /// The formatted text that `Anchor.characters` index into (UTF-16 offsets of `.string`), or nil for a PDF (use PDFKit's page text).
    public func sourceText() async throws -> NSAttributedString? {
        kind == .pdf ? nil : try await Reader.attributed(fileURL, kind: kind)
    }
}

extension Passage {
    /// Quire's whitespace normalisation, to compare a range of the source text with a Passage's `text` or a saved quote.
    public static func normalized(_ raw: String) -> String { Splitter.normalize(raw) }
}
