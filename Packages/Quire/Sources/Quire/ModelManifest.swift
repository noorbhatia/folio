import Foundation

/// `models.json`, written by scripts/convert_models.py next to the converted models.
struct ModelManifest: Decodable, Sendable {
    struct Function: Decodable, Sendable {
        let name: String
        let batch: Int
        let length: Int
    }

    struct Model: Decodable, Sendable {
        let hfModel: String
        let version: String
        let asset: String
        let vocab: String
        let inputs: [String]
        let output: String
        let functions: [Function]
        let dimension: Int?
        let queryPrefix: String?
    }

    let embedder: Model
    let reranker: Model

    static func load(from directory: URL) throws -> ModelManifest {
        let url = directory.appending(path: "models.json")
        guard FileManager.default.fileExists(atPath: url.path) else { throw QuireError.modelsMissing(directory.path) }
        return try JSONDecoder().decode(ModelManifest.self, from: Data(contentsOf: url))
    }
}
