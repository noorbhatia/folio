import FolioEngine
import Foundation
import Observation
import Quire

/// The Answer that's running, or that failed. The app runs one at a time, because one model is loaded.
@MainActor @Observable final class Asking {
    let threadID: UUID
    let question: String
    /// What it was asked with (empty means every Document), for Retry.
    let tags: Set<DocumentID>
    let mode: Mode
    private(set) var state = AnswerState()
    let stopReading: StopReading
    /// Streams the Answer into `state`. Cancelling it ends the Answer without saving anything.
    @ObservationIgnored var task: Task<Void, Never>?

    init(threadID: UUID, question: String, tags: Set<DocumentID>, mode: Mode, stopReading: StopReading) {
        (self.threadID, self.question, self.tags, self.mode, self.stopReading) = (threadID, question, tags, mode, stopReading)
    }

    func apply(_ event: AnswerEvent) { state.apply(event) }
    func fail(_ error: Error) { state.fail(error) }
}
