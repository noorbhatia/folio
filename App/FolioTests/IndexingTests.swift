import Foundation
import Testing
@testable import Folio

@MainActor
struct IndexingTests {
    private func freshApp() throws -> (AppModel, URL) {
        let home = FileManager.default.temporaryDirectory.appending(path: "folio-app-indexing-\(UUID().uuidString)")
        return (try AppModel(home: home, model: ScriptedLanguageModel(reply: "x")), home)
    }

    @Test func addingTheFixturesReportsWhatHappened() async throws {
        let (app, home) = try freshApp()
        defer { try? FileManager.default.removeItem(at: home) }
        app.add([Fixtures.docs])
        try await waitUntil { !app.indexing.isRunning }
        let report = try #require(app.indexing.report)
        #expect(report.added == 9)
        #expect(report.skipped.count == 1)
        #expect(report.skipped.first?.hasSuffix("notes.xyz") == true)
        #expect(report.duplicates.isEmpty)
        #expect(report.failed.isEmpty)
        #expect(app.documents.first { $0.displayName == "scanned.pdf" }?.status == .noText)
    }

    @Test func addingAgainReportsDuplicates() async throws {
        let (app, home) = try freshApp()
        defer { try? FileManager.default.removeItem(at: home) }
        app.add([Fixtures.docs])
        try await waitUntil { !app.indexing.isRunning }
        app.add([Fixtures.docs])
        try await waitUntil { !app.indexing.isRunning }
        let report = try #require(app.indexing.report)
        #expect(report.added == 0)
        #expect(report.duplicates.count == 9)
    }

    @Test func stoppingEndsTheRun() async throws {
        let (app, home) = try freshApp()
        defer { try? FileManager.default.removeItem(at: home) }
        app.add([Fixtures.docs])
        app.indexing.stop()
        #expect(!app.indexing.isRunning)
        #expect(app.indexing.progress == nil)
        try await Task.sleep(for: .milliseconds(500))
        #expect(app.indexing.report == nil)
        #expect(!app.indexing.isRunning)
    }

    @Test func secondsLeftExtrapolatesFromFinishedDocuments() {
        #expect(Indexing.secondsLeft(elapsed: .seconds(5), index: 1, total: 10) == nil)
        #expect(Indexing.secondsLeft(elapsed: .seconds(10), index: 3, total: 10) == 40)  // 5 s each, 8 to go
        #expect(Indexing.secondsLeft(elapsed: .milliseconds(1500), index: 2, total: 3) == 3)  // 2 to go at 1.5 s, rounded
    }

    @Test func removingADocumentDropsItFromTheList() async throws {
        let home = try await Fixtures.home()
        defer { try? FileManager.default.removeItem(at: home) }
        let app = try AppModel(home: home, model: ScriptedLanguageModel(reply: "x"))
        await app.refresh()
        let doomed = try #require(app.documents.first)
        let count = app.documents.count
        try await app.remove([doomed.id])
        #expect(app.documents.count == count - 1)
        #expect(!app.documents.contains { $0.id == doomed.id })
    }

    @Test func resumingWithNothingPendingStartsNoRun() async throws {
        let home = try await Fixtures.home()
        defer { try? FileManager.default.removeItem(at: home) }
        let app = try AppModel(home: home, model: ScriptedLanguageModel(reply: "x"))
        await app.resumePending()
        #expect(!app.documents.isEmpty)
        #expect(!app.indexing.isRunning)
    }

    @Test func addsDuringARunQueueBehindIt() async throws {
        let (app, home) = try freshApp()
        defer { try? FileManager.default.removeItem(at: home) }
        let folder = home.appending(path: "second")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try "A second document about otters.".write(to: folder.appending(path: "otters.txt"), atomically: true, encoding: .utf8)
        app.add([Fixtures.docs])
        app.add([folder])
        #expect(app.indexing.queued == 1)
        try await waitUntil { !app.indexing.isRunning }
        #expect(app.documents.count == 10)
        #expect(app.documents.contains { $0.displayName == "otters.txt" })
        #expect(app.indexing.queued == 0)
    }
}
