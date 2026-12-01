import Foundation

/// Saves Threads as `<id>.json`, one file per Thread.
public struct ThreadStore: Sendable {
    public let directory: URL

    public init(directory: URL) { self.directory = directory }

    public func save(_ thread: Thread) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(thread).write(to: file(thread.id), options: .atomic)
    }

    /// A missing Thread is a no-op.
    public func delete(_ id: UUID) throws {
        guard FileManager.default.fileExists(atPath: file(id).path) else { return }
        try FileManager.default.removeItem(at: file(id))
    }

    /// Newest first (by the last Turn).
    public func list() throws -> [Thread] {
        guard FileManager.default.fileExists(atPath: directory.path) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }
            .compactMap { try? decoder.decode(Thread.self, from: Data(contentsOf: $0)) }
            .sorted { ($0.turns.last?.date ?? $0.created) > ($1.turns.last?.date ?? $1.created) }
    }

    /// `"last"`, or a Thread id or a unique prefix of one.
    public func load(_ reference: String) throws -> Thread {
        let threads = try list()
        if reference == "last", let last = threads.first { return last }
        let matches = threads.filter { $0.id.uuidString.lowercased().hasPrefix(reference.lowercased()) }
        guard matches.count == 1 else {
            throw CocoaError(.fileNoSuchFile, userInfo: [NSLocalizedDescriptionKey:
                matches.isEmpty ? "No thread matches “\(reference)”. See `folio threads`." : "“\(reference)” matches several threads."])
        }
        return matches[0]
    }

    private func file(_ id: UUID) -> URL { directory.appending(path: "\(id.uuidString.lowercased()).json") }
}
