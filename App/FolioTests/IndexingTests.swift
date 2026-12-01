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
    }
}
