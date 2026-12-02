import CoreAI
import Foundation

/// Core AI has deadlocked and stalled under overlapping inference, and actors are reentrant, so one FIFO gate
/// admits a single inference call per process.
private actor InferenceGate {
    private var busy = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func acquire() async {
        if !busy { busy = true; return }
        await withCheckedContinuation { waiters.append($0) }  // release() hands the gate over; busy stays true
    }

    func release() {
        if waiters.isEmpty { busy = false } else { waiters.removeFirst().resume() }
    }
}

private let inferenceGate = InferenceGate()

/// A converted BERT-family model on Core AI. Each function has a fixed (batch, length) shape;
/// rows are sorted by length and packed into the smallest function that fits.
struct BERTModel: Sendable {
    let manifest: ModelManifest.Model
    let tokenizer: WordPiece
    let preferredComputeUnit: ComputeUnitKind?
    let loadDuration: Duration
    private let functions: [(spec: ModelManifest.Function, function: InferenceFunction)]

    /// The longest input any function accepts. Encode rows with this as their `maxLength`.
    var maxLength: Int { functions.map(\.spec.length).max() ?? 0 }

    static func load(_ manifest: ModelManifest.Model, from directory: URL) async throws -> BERTModel {
        let tokenizer = try WordPiece(vocabulary: directory.appending(path: manifest.vocab))
        let preferred: ComputeUnitKind? = ComputeUnitKind.availableKinds.contains(.neuralEngine) ? .neuralEngine : nil
        let options = preferred.map { SpecializationOptions(preferredComputeUnitKind: $0) } ?? .default
        let clock = ContinuousClock()
        let start = clock.now
        let model = try await AIModel(contentsOf: directory.appending(path: manifest.asset), options: options)
        var functions: [(ModelManifest.Function, InferenceFunction)] = []
        for spec in manifest.functions {
            guard let function = try model.loadFunction(named: spec.name) else {
                throw QuireError.invalidModel("\(manifest.asset) has no function \(spec.name)")
            }
            functions.append((spec, function))
        }
        return BERTModel(
            manifest: manifest, tokenizer: tokenizer, preferredComputeUnit: preferred,
            loadDuration: clock.now - start, functions: functions
        )
    }

    /// One output row per input row, in input order.
    func run(_ rows: [WordPiece.Encoding]) async throws -> [[Float]] {
        await inferenceGate.acquire()
        do {
            let results = try await runBatches(rows)
            await inferenceGate.release()
            return results
        } catch {
            await inferenceGate.release()
            throw error
        }
    }

    private func runBatches(_ rows: [WordPiece.Encoding]) async throws -> [[Float]] {
        var results = [[Float]](repeating: [], count: rows.count)
        let order = rows.indices.sorted { rows[$0].ids.count < rows[$1].ids.count }
        let maxBatch = functions.map(\.spec.batch).max() ?? 1
        var next = 0
        while next < order.count {
            let batch = Array(order[next..<min(next + maxBatch, order.count)])
            let longest = rows[batch.last!].ids.count
            let (spec, function) = try pick(rows: batch.count, length: longest)
            let outputs = try await run(function, spec: spec, rows: batch.map { rows[$0] })
            for (row, index) in batch.enumerated() { results[index] = outputs[row] }
            next += batch.count
        }
        return results
    }

    private func pick(rows: Int, length: Int) throws -> (ModelManifest.Function, InferenceFunction) {
        let fitting = functions.filter { $0.spec.batch >= rows && $0.spec.length >= length }
        guard let best = fitting.min(by: { ($0.spec.batch * $0.spec.length) < ($1.spec.batch * $1.spec.length) }) else {
            throw QuireError.invalidModel("no \(manifest.asset) function fits \(rows) rows of \(length) tokens")
        }
        return best
    }

    private func run(_ function: InferenceFunction, spec: ModelManifest.Function, rows: [WordPiece.Encoding]) async throws -> [[Float]] {
        let (batch, length) = (spec.batch, spec.length)
        var ids = [Int32](repeating: 0, count: batch * length)
        var mask = [Int32](repeating: 0, count: batch * length)
        var types = [Int32](repeating: 0, count: batch * length)
        for (row, encoding) in rows.enumerated() {
            for (column, id) in encoding.ids.enumerated() {
                ids[row * length + column] = id
                mask[row * length + column] = 1
                types[row * length + column] = encoding.typeIds[column]
            }
        }
        for row in rows.count..<batch {  // padding rows attend to [CLS] only, so attention never sees an all-masked row
            ids[row * length] = tokenizer.cls
            mask[row * length] = 1
        }
        var inputs: [String: NDArray] = [
            "input_ids": NDArray(scalars: ids, shape: [batch, length]),
            "attention_mask": NDArray(scalars: mask, shape: [batch, length]),
        ]
        if manifest.inputs.contains("token_type_ids") {
            inputs["token_type_ids"] = NDArray(scalars: types, shape: [batch, length])
        }
        var outputs = try await function.run(inputs: inputs)
        guard let array = outputs.remove(manifest.output)?.ndArray else {
            throw QuireError.invalidModel("\(manifest.asset) produced no \(manifest.output) array")
        }
        let width = array.shape.count > 1 ? array.shape[1] : 1
        let view = array.view(as: Float.self)
        guard let elements = view.contiguousElements else {
            throw QuireError.invalidModel("\(manifest.asset) output is not contiguous")
        }
        return (0..<rows.count).map { row in (0..<width).map { elements[row * width + $0] } }
    }
}

/// Quire's two search models: the embedder (meaning) and the cross-encoder re-ranker.
struct SearchModels: Sendable {
    let embedder: BERTModel
    let reranker: BERTModel
    let queryPrefix: String

    var dimension: Int { embedder.manifest.dimension ?? 0 }

    static func load(from directory: URL) async throws -> SearchModels {
        let manifest = try ModelManifest.load(from: directory)
        async let embedder = BERTModel.load(manifest.embedder, from: directory)
        async let reranker = BERTModel.load(manifest.reranker, from: directory)
        return try await SearchModels(embedder: embedder, reranker: reranker, queryPrefix: manifest.embedder.queryPrefix ?? "")
    }

    func embed(passages texts: [String]) async throws -> [[Float]] {
        try await embedder.run(texts.map { embedder.tokenizer.encode($0, maxLength: embedder.maxLength) })
    }

    func embed(query: String) async throws -> [Float] {
        try await embedder.run([embedder.tokenizer.encode(queryPrefix + query, maxLength: embedder.maxLength)])[0]
    }

    /// Cross-encoder relevance logits, one per passage.
    func rerank(query: String, passages: [String]) async throws -> [Float] {
        try await reranker.run(passages.map { reranker.tokenizer.encode(query, $0, maxLength: reranker.maxLength) }).map { $0[0] }
    }
}
