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
    /// Adds asked for during a run; they run, in order, once it ends.
    private(set) var queued = 0
    private var queue: [URL] = []

    /// Seconds left, from the time spent on the Documents before this one; nil until there is one.
    nonisolated static func secondsLeft(elapsed: Duration, index: Int, total: Int) -> Int? {
        guard index > 1 else { return nil }
        let seconds = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
        return Int((seconds / Double(index - 1) * Double(total - index + 1)).rounded())
    }

    /// Adds `urls` (or, with none, resumes pending Documents). During a run, `urls` wait their turn.
    func start(_ urls: [URL], in library: Library, then refresh: @escaping @MainActor () async -> Void) {
        guard task == nil else { queue += urls; queued = queue.count; return }
        report = nil
        task = Task {
            var report = Report()
            var batch = urls
            let clock = ContinuousClock()
            while true {
                let start = clock.now
                do {
                    for try await event in library.add(batch) {
                        switch event {
                        case .skipped(let path, _): report.skipped.append(path)
                        case .duplicate(let path, let existing):
                            report.duplicates.append("\((path as NSString).lastPathComponent) is already in your Library as \(existing)")
                        case .queued: break
                        case .indexing(let name, let index, let total):
                            let left = Self.secondsLeft(elapsed: clock.now - start, index: index, total: total)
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
                guard !queue.isEmpty else { break }
                batch = queue
                queue = []
                queued = 0
            }
            self.report = report
            progress = nil
            task = nil
        }
    }

    func stop() {
        task?.cancel()
        task = nil
        progress = nil
        queue = []
        queued = 0
    }

    func dismissReport() { report = nil }
}
