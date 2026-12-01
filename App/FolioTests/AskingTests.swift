import FolioEngine
import Foundation
import Quire
import Testing
@testable import Folio

/// Our Thread, not Foundation's.
private typealias Thread = FolioEngine.Thread

@MainActor
struct AskingTests {
    /// An app over a fresh copy of the indexed fixtures, with its Documents loaded.
    private func fixturesApp(_ model: any LanguageModelPort) async throws -> (AppModel, URL) {
        let home = try await Fixtures.home()
        let app = try AppModel(home: home, model: model)
        await app.refresh()
        return (app, home)
    }

    private func lease(in app: AppModel) throws -> DocumentID {
        try #require(app.documents.first { $0.displayName == "lease.pdf" }).id
    }

    @Test func askingSavesTheFinishedTurn() async throws {
        let (app, home) = try await fixturesApp(ScriptedLanguageModel(reply: "The deposit is $2,400 [1]."))
        defer { try? FileManager.default.removeItem(at: home) }
        app.ask("How much is the security deposit?", tags: [], mode: .quick, in: Thread())
        try await waitUntil { app.asking == nil }
        #expect(try app.store.list().first?.turns.first?.outcome == .answered)
        #expect(app.threads.count == 1)
    }

    @Test func tagsAreSentAsGiven() async throws {
        let (app, home) = try await fixturesApp(ScriptedLanguageModel(reply: "The deposit is $2,400 [1]."))
        defer { try? FileManager.default.removeItem(at: home) }
        let lease = try lease(in: app)
        app.ask("How much is the security deposit?", tags: [lease], mode: .quick, in: Thread())
        try await waitUntil { app.asking == nil }
        let thread = try #require(app.threads.first)
        app.ask("How much is the security deposit?", tags: [], mode: .quick, in: thread)  // [] overrides the Thread's Tags
        try await waitUntil { app.asking == nil }
        #expect(try app.store.list().first?.turns.map(\.tags) == [[lease], []])
    }

    // The Pending tests tag lease.pdf: it's sent whole, so no search keeps Core AI busy once the test ends.

    @Test func onlyOneAnswerRunsAtATime() async throws {
        let (app, home) = try await fixturesApp(PendingLanguageModel())
        defer { try? FileManager.default.removeItem(at: home) }
        let (a, b) = (Thread(), Thread())
        let tags: Set = [try lease(in: app)]
        app.ask("Q?", tags: tags, mode: .quick, in: a)
        app.ask("Q?", tags: tags, mode: .quick, in: b)
        #expect(app.asking?.threadID == a.id)
        _ = app.stop()
    }

    @Test func stopInQuickPutsTheQuestionBack() async throws {
        let (app, home) = try await fixturesApp(PendingLanguageModel())
        defer { try? FileManager.default.removeItem(at: home) }
        app.ask("Q?", tags: [try lease(in: app)], mode: .quick, in: Thread())
        try await waitUntil { if case .searching = app.asking?.state.phase { true } else { false } }
        #expect(app.stop() == "Q?")
        #expect(app.asking == nil)
        #expect(try app.store.list().isEmpty)
    }

    @Test func stopWhileReadingAsksTheReadToStop() async throws {
        let (app, home) = try await fixturesApp(PendingLanguageModel())  // the first batch is never read to the end
        defer { try? FileManager.default.removeItem(at: home) }
        let stop = StopReading()
        app.ask("What fees does the lease list?", tags: [try lease(in: app)], mode: .deep, in: Thread(), stopReading: stop)
        try await waitUntil { app.asking?.state.isReading == true }
        #expect(app.stop() == nil)
        #expect(stop.isRequested)
        #expect(app.asking != nil)  // it goes on to answer from what was read
        app.asking?.task?.cancel()
    }

    @Test func aFailedAnswerStaysUntilTheNextQuestion() async throws {
        struct Boom: Error {}
        let (app, home) = try await fixturesApp(ScriptedLanguageModel { _, _ in throw Boom() })
        defer { try? FileManager.default.removeItem(at: home) }
        let tags: Set = [try lease(in: app)]
        app.ask("Q?", tags: tags, mode: .quick, in: Thread())
        try await waitUntil { app.asking?.state.isDone == true }
        let failed = try #require(app.asking)
        guard case .failed = failed.state.phase else { Issue.record("phase \(failed.state.phase)"); return }
        app.ask("Q?", tags: tags, mode: .quick, in: Thread())
        #expect(app.asking !== failed)
        try await waitUntil { app.asking?.state.isDone == true }
    }

    /// A Deep Answer about lease.pdf in a fresh Thread, stopped while its first batch is read.
    private func stoppedWhileReadingTheFirstBatch(contextSize: Int) async throws -> Turn {
        let stop = StopReading()
        // A fresh Thread makes no rewrite call, so call 0 reads the first batch.
        let model = ScriptedLanguageModel(contextSize: contextSize) { _, index in
            if index == 0 { stop.request(); return "- Fee [1]" }
            return "The lease lists a fee [1]."
        }
        let (app, home) = try await fixturesApp(model)
        defer { try? FileManager.default.removeItem(at: home) }
        app.ask("What fees does the lease list?", tags: [try lease(in: app)], mode: .deep, in: Thread(), stopReading: stop)
        try await waitUntil { app.asking == nil }
        return try #require(try app.store.list().first?.turns.first)
    }

    @Test func stopWhileReadingAnswersFromWhatWasRead() async throws {
        let turn = try await stoppedWhileReadingTheFirstBatch(contextSize: 1200)  // small, so lease.pdf takes several batches
        try #require((turn.coverage?.totalBatches ?? 0) >= 2)
        #expect(turn.outcome == .answered)
        #expect(turn.flags.contains(.partial))
    }

    @Test func stopDuringTheLastBatchStillAnswersInFull() async throws {
        let turn = try await stoppedWhileReadingTheFirstBatch(contextSize: 8192)  // lease.pdf fits one batch
        try #require(turn.coverage?.totalBatches == 1)
        #expect(turn.outcome == .answered)
        #expect(!turn.flags.contains(.partial))
    }
}
