import Foundation

/// The Library's SQLite schema and queries: Documents, Passages (with Anchors and vectors) and an FTS5 keyword index.
final class Store {
    let db: SQLiteDatabase

    struct DocumentRow {
        let id: Int64
        let displayName: String
        let originalPath: String
        let sha256: String
        let kind: DocumentKind
        let fileName: String
        let pageCount: Int?
        let status: DocumentStatus
        let addedAt: Date
        let passageCount: Int
        let error: String?

        func info(in files: URL) -> DocumentInfo {
            DocumentInfo(id: DocumentID(id), displayName: displayName, kind: kind, pageCount: pageCount,
                         passageCount: passageCount, status: status, addedAt: addedAt,
                         originalPath: originalPath, fileURL: files.appending(path: fileName), failureReason: error)
        }
    }

    init(path: String) throws {
        db = try SQLiteDatabase(path: path)
        try db.execute("PRAGMA journal_mode=WAL")
        try db.execute("""
            CREATE TABLE IF NOT EXISTS meta(key TEXT PRIMARY KEY, value TEXT NOT NULL);
            CREATE TABLE IF NOT EXISTS documents(
                id INTEGER PRIMARY KEY,
                display_name TEXT NOT NULL UNIQUE,
                original_path TEXT NOT NULL,
                sha256 TEXT NOT NULL,
                kind TEXT NOT NULL,
                file_name TEXT NOT NULL,
                page_count INTEGER,
                status TEXT NOT NULL,
                added_at REAL NOT NULL,
                error TEXT);
            CREATE INDEX IF NOT EXISTS documents_sha ON documents(sha256);
            CREATE INDEX IF NOT EXISTS documents_path ON documents(original_path);
            CREATE TABLE IF NOT EXISTS passages(
                id INTEGER PRIMARY KEY,
                document_id INTEGER NOT NULL,
                ordinal INTEGER NOT NULL,
                page INTEGER,
                char_start INTEGER NOT NULL,
                char_end INTEGER NOT NULL,
                text TEXT NOT NULL,
                token_count INTEGER NOT NULL,
                vector BLOB NOT NULL);
            CREATE INDEX IF NOT EXISTS passages_document ON passages(document_id, ordinal);
            CREATE VIRTUAL TABLE IF NOT EXISTS passages_fts USING fts5(text, name, tokenize='porter unicode61 remove_diacritics 2');
            """)
    }

    // MARK: Meta

    func meta(_ key: String) throws -> String? {
        try db.query("SELECT value FROM meta WHERE key = ?", [.text(key)]).first?.text(0)
    }

    func setMeta(_ key: String, _ value: String) throws {
        try db.run("INSERT INTO meta(key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value", [.text(key), .text(value)])
    }

    // MARK: Documents

    private static let documentColumns = """
        d.id, d.display_name, d.original_path, d.sha256, d.kind, d.file_name, d.page_count, d.status, d.added_at,
        (SELECT count(*) FROM passages p WHERE p.document_id = d.id),
        d.error
        """

    func documents(where clause: String = "1", _ values: [SQLValue] = []) throws -> [DocumentRow] {
        try db.query("SELECT \(Self.documentColumns) FROM documents d WHERE \(clause) ORDER BY d.display_name", values).map { row in
            DocumentRow(id: row.int(0), displayName: row.text(1), originalPath: row.text(2), sha256: row.text(3),
                        kind: DocumentKind(rawValue: row.text(4)) ?? .text, fileName: row.text(5), pageCount: row.optionalInt(6),
                        status: DocumentStatus(rawValue: row.text(7)) ?? .pending,
                        addedAt: Date(timeIntervalSince1970: row.double(8)), passageCount: Int(row.int(9)),
                        error: row.optionalText(10))
        }
    }

    func document(sha256: String) throws -> DocumentRow? { try documents(where: "d.sha256 = ?", [.text(sha256)]).first }
    func document(originalPath: String) throws -> DocumentRow? { try documents(where: "d.original_path = ?", [.text(originalPath)]).first }
    func document(id: Int64) throws -> DocumentRow? { try documents(where: "d.id = ?", [.int(id)]).first }

    func displayNameExists(_ name: String) throws -> Bool {
        try !db.query("SELECT 1 FROM documents WHERE display_name = ?", [.text(name)]).isEmpty
    }

    func insertDocument(displayName: String, originalPath: String, sha256: String, kind: DocumentKind, fileName: String) throws {
        try db.run("""
            INSERT INTO documents(display_name, original_path, sha256, kind, file_name, status, added_at)
            VALUES (?, ?, ?, ?, ?, 'pending', ?)
            """, [.text(displayName), .text(originalPath), .text(sha256), .text(kind.rawValue), .text(fileName),
                  .double(Date().timeIntervalSince1970)])
    }

    /// Points a Document at a new copy of its file and clears its stale Passages; indexing rebuilds them.
    func replaceFile(of document: Int64, sha256: String, fileName: String, kind: DocumentKind) throws {
        try db.transaction {
            try deletePassages(of: document)
            try db.run("UPDATE documents SET sha256 = ?, file_name = ?, kind = ?, status = 'pending', page_count = NULL, error = NULL, added_at = ? WHERE id = ?",
                       [.text(sha256), .text(fileName), .text(kind.rawValue), .double(Date().timeIntervalSince1970), .int(document)])
        }
    }

    func setStatus(of document: Int64, _ status: DocumentStatus, pageCount: Int?, error: String? = nil) throws {
        try db.run("UPDATE documents SET status = ?, page_count = ?, error = ? WHERE id = ?",
                   [.text(status.rawValue), .optional(pageCount), error.map { .text($0) } ?? .null, .int(document)])
    }

    /// New Passage settings or a new embedder: every saved vector index is stale too.
    func markAllPending() throws {
        try db.run("UPDATE documents SET status = 'pending'")
        try renewVectorsVersion()
    }

    func deleteDocument(_ document: Int64) throws {
        try db.transaction {
            try deletePassages(of: document)
            try db.run("DELETE FROM documents WHERE id = ?", [.int(document)])
        }
    }

    // MARK: Passages

    /// Replaces a Document's Passages, keyword entries and vectors, and returns the new Passages' ids. Call inside a transaction.
    @discardableResult
    func replacePassages(of document: Int64, name: String, drafts: [DraftPassage], vectors: [[Float]]) throws -> [Int64] {
        try deletePassages(of: document)
        let insert = try db.prepare("""
            INSERT INTO passages(document_id, ordinal, page, char_start, char_end, text, token_count, vector)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?)
            """)
        let keywords = try db.prepare("INSERT INTO passages_fts(rowid, text, name) VALUES (?, ?, ?)")
        var ids: [Int64] = []
        for (ordinal, (draft, vector)) in zip(drafts, vectors).enumerated() {
            try insert.bind([.int(document), .int(Int64(ordinal)), .optional(draft.page),
                             .int(Int64(draft.range.lowerBound)), .int(Int64(draft.range.upperBound)),
                             .text(draft.text), .int(Int64(draft.tokenCount)),
                             .blob(vector.withUnsafeBufferPointer { Data(buffer: $0) })])
            while try insert.step() {}
            ids.append(db.lastInsertRowID)
            try keywords.bind([.int(db.lastInsertRowID), .text(draft.text), .text(name)])
            while try keywords.step() {}
        }
        return ids
    }

    /// Every change to Passages starts here, so it also renews `vectorsVersion`.
    func deletePassages(of document: Int64) throws {
        try db.run("DELETE FROM passages_fts WHERE rowid IN (SELECT id FROM passages WHERE document_id = ?)", [.int(document)])
        try db.run("DELETE FROM passages WHERE document_id = ?", [.int(document)])
        try renewVectorsVersion()
    }

    /// A token renewed with every change to Passages, in the same transaction, so a saved vector index can tell
    /// whether it is current. Random rather than a counter, so a restored or recreated database never matches an old file.
    func vectorsVersion() throws -> String { try meta("vectors_version") ?? "none" }

    private func renewVectorsVersion() throws {
        try db.run("""
            INSERT INTO meta(key, value) VALUES ('vectors_version', lower(hex(randomblob(8))))
            ON CONFLICT(key) DO UPDATE SET value = excluded.value
            """)
    }

    /// The dimension of the stored vectors (Float32), or nil with no Passages.
    func vectorDimension() throws -> Int? {
        try db.query("SELECT length(vector) / 4 FROM passages WHERE vector IS NOT NULL LIMIT 1").first.map { Int($0.int(0)) }
    }

    func passageCount() throws -> Int { Int(try db.query("SELECT count(*) FROM passages").first?.int(0) ?? 0) }

    func passages(where clause: String, _ values: [SQLValue] = [], order: String = "p.id") throws -> [Passage] {
        try db.query("""
            SELECT p.id, p.document_id, d.display_name, p.ordinal, p.page, p.char_start, p.char_end, p.text, p.token_count
            FROM passages p JOIN documents d ON d.id = p.document_id WHERE \(clause) ORDER BY \(order)
            """, values).map { row in
            let range = Int(row.int(5))..<Int(row.int(6))
            return Passage(id: PassageID(row.int(0)), documentID: DocumentID(row.int(1)), documentName: row.text(2),
                           ordinal: Int(row.int(3)), text: row.text(7),
                           anchor: row.optionalInt(4).map { .pdf(page: $0, characters: range) } ?? .text(characters: range),
                           tokenCount: Int(row.int(8)))
        }
    }

    func passages(ids: [Int64]) throws -> [Int64: Passage] {
        guard !ids.isEmpty else { return [:] }
        let list = ids.map(String.init).joined(separator: ",")
        return Dictionary(uniqueKeysWithValues: try passages(where: "p.id IN (\(list))").map { ($0.id.rawValue, $0) })
    }

    /// Passage ids ranked by BM25 for an FTS5 `match` expression.
    func keywordSearch(_ match: String, nameWeight: Double, in documents: Set<Int64>?, limit: Int) throws -> [Int64] {
        var sql = "SELECT f.rowid FROM passages_fts f"
        if let documents {
            sql += " JOIN passages p ON p.id = f.rowid WHERE passages_fts MATCH ? AND p.document_id IN (\(documents.map(String.init).joined(separator: ",")))"
        } else {
            sql += " WHERE passages_fts MATCH ?"
        }
        sql += " ORDER BY bm25(passages_fts, 1.0, \(nameWeight)) LIMIT ?"
        return try db.query(sql, [.text(match), .int(Int64(limit))]).map { $0.int(0) }
    }

    /// Feeds every Passage vector with `dimension` dimensions to `body`, in id order, without holding them all.
    func forEachVector(dimension: Int, _ body: (_ passage: Int64, _ document: Int64, _ vector: [Float]) throws -> Void) throws {
        let statement = try db.prepare("SELECT id, document_id, vector FROM passages ORDER BY id")
        try statement.bind([])
        while try statement.step() {
            let row = statement.row()
            let vector = (row.blob(2) ?? Data()).withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
            if vector.count == dimension { try body(row.int(0), row.int(1), vector) }
        }
    }

    /// Every Passage's Document, read from the (document_id, ordinal) index rather than the much larger table.
    func passageDocuments() throws -> [(id: Int64, document: Int64)] {
        let statement = try db.prepare("SELECT id, document_id FROM passages ORDER BY document_id, ordinal")
        try statement.bind([])
        var pairs: [(id: Int64, document: Int64)] = []
        while try statement.step() {
            let row = statement.row()
            pairs.append((row.int(0), row.int(1)))
        }
        return pairs
    }
}
