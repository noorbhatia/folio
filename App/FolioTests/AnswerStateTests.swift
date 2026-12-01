import FolioEngine
import Foundation
import Quire
import Testing
@testable import Folio

struct AnswerStateTests {
    private func hit(_ n: Int64) -> Hit {
        let p = Passage(id: PassageID(n), documentID: DocumentID(1), documentName: "d", ordinal: 0, text: "t", anchor: .text(characters: 0..<1), tokenCount: 1)
        return Hit(passage: p, keywordRank: 1, vectorScore: nil, fusedRank: 1, rerankScore: nil)
    }

    private func state(_ events: [AnswerEvent]) -> AnswerState {
        var s = AnswerState()
        events.forEach { s.apply($0) }
        return s
    }

    @Test func followsADeepRead() {
        let s = state([.searching, .reading(batch: 1, of: 3, documents: ["a"]), .reading(batch: 2, of: 3, documents: ["b"]), .text("A"), .text("A [1]")])
        guard case .writing = s.phase else { Issue.record("phase \(s.phase)"); return }
        #expect(s.text == "A [1]")
    }

    @Test func keepsClosestPassagesForNotFound() {
        let hits = [hit(1), hit(2)]
        let s = state([.notFound(closest: hits)])
        guard case .notFound = s.phase else { Issue.record("phase \(s.phase)"); return }
        #expect(s.passages == hits)
    }

    @Test func searchOnlyCarriesItsReason() {
        let s = state([.searchOnly(reason: "off", hits: [hit(1)])])
        guard case .searchOnly(let r) = s.phase else { Issue.record("phase \(s.phase)"); return }
        #expect(r == "off")
        #expect(s.passages.count == 1)
    }

    struct Boom: LocalizedError { var errorDescription: String? { "boom" } }

    @Test func failingEndsTheAnswer() {
        var s = AnswerState()
        s.fail(Boom())
        guard case .failed(let m) = s.phase else { Issue.record("phase \(s.phase)"); return }
        #expect(m == "boom")
        #expect(s.isDone)
    }

    @Test func stopActions() {
        #expect(StopAction(state: state([.reading(batch: 1, of: 2, documents: [])]), mode: .deep) == .requestStopReading)
        #expect(StopAction(state: state([.text("a")]), mode: .deep) == .none)
        #expect(StopAction(state: state([.text("a")]), mode: .quick) == .cancel)
        #expect(StopAction(state: state([.searching]), mode: .quick) == .cancel)
        #expect(StopAction(state: state([.notFound(closest: [])]), mode: .deep) == .none)
    }
}
