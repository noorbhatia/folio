import FolioEngine
import Foundation
import Quire

/// What a Turn shows while its Answer runs, reduced from the engine's events.
struct AnswerState {
    enum Phase {
        case searching
        case reading(batch: Int, of: Int, documents: [String])
        case writing
        case notFound
        case searchOnly(reason: String)
        case refused(reason: String)
        case finished(Turn)
        case failed(String)
    }

    private(set) var phase: Phase = .searching
    private(set) var text = ""
    private(set) var passages: [Hit] = []

    mutating func apply(_ event: AnswerEvent) {
        switch event {
        case .searching: phase = .searching
        case .reading(let batch, let of, let documents): phase = .reading(batch: batch, of: of, documents: documents)
        case .text(let t): text = t; phase = .writing
        case .notFound(let closest): passages = closest; phase = .notFound
        case .searchOnly(let reason, let hits): passages = hits; phase = .searchOnly(reason: reason)
        case .refused(let reason, let closest): passages = closest; phase = .refused(reason: reason)
        case .finished(let turn): phase = .finished(turn)
        }
    }

    mutating func fail(_ error: Error) { phase = .failed(error.localizedDescription) }

    var isReading: Bool { if case .reading = phase { true } else { false } }
    var isWriting: Bool { if case .writing = phase { true } else { false } }
    var isDone: Bool {
        switch phase {
        case .notFound, .searchOnly, .refused, .finished, .failed: true
        default: false
        }
    }
}

enum StopAction: Equatable {
    case requestStopReading, cancel, none

    init(state: AnswerState, mode: Mode) {
        if state.isDone { self = .none }
        else if state.isReading { self = .requestStopReading }
        else if state.isWriting && mode == .deep { self = .none }
        else { self = .cancel }
    }
}
