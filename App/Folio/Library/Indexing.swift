import Foundation
import Observation
import Quire

/// One add of Documents to the Library: its progress while it runs, and its report once it ends.
@MainActor @Observable final class Indexing {
    struct Progress: Equatable { var index: Int; var total: Int; var name: String; var secondsLeft: Int? }
    struct Report: Equatable {
        var added = 0
        var duplicates: [String] = []
        var skipped: [String] = []
        var failed: [String] = []
        var overLimit: Int? = nil
    }

    private(set) var progress: Progress?
    private(set) var report: Report?
    private var task: Task<Void, Never>?

    var isRunning: Bool { task != nil }

    /// Adds `urls` (or, with none, resumes pending Documents). Ignored while a run is going.
    func start(_ urls: [URL], in library: Library, then refresh: @escaping @MainActor () async -> Void) {
        guard task == nil else { return }
        report = nil
        task = Task {
            var report = Report()
            let clock = ContinuousClock()
            let start = clock.now
            do {
                for try await event in library.add(urls) {
                    switch event {
                    case .skipped(let path, _): report.skipped.append(path)
                    case .duplicate(let path, _): report.duplicates.append(path)
                    case .queued: break
                    case .indexing(let name, let index, let total):
                        let elapsed = Double((clock.now - start).components.seconds)
                        let left = index > 1 ? Int(elapsed / Double(index - 1) * Double(total - index + 1)) : nil
                        progress = Progress(index: index, total: total, name: name, secondsLeft: left)
                    case .indexed:
                        report.added += 1
                        await refresh()
                    case .failed(let name, let message): report.failed.append("\(name): \(message)")
                    case .overLimit(let passages, _): report.overLimit = passages
                    }
                }
            } catch is CancellationError {
            } catch {
                report.failed.append(error.localizedDescription)
            }
            await refresh()
            guard !Task.isCancelled else { return }  // stop() already ended this run
            self.report = report
            progress = nil
            task = nil
        }
    }

    func stop() {
        task?.cancel()
        task = nil
        progress = nil
    }

    func dismissReport() { report = nil }
}
