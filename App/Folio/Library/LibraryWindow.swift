import Quire
import SwiftUI
import UniformTypeIdentifiers

/// The Library: every Document with its status, added and removed here.
struct LibraryWindow: View {
    @Environment(AppModel.self) private var app
    @State private var selection = Set<DocumentID>()
    @State private var sortOrder = [KeyPathComparator(\DocumentInfo.displayName)]
    @State private var search = ""
    @State private var isConfirmingRemove = false
    @State private var removeError: String?

    private var rows: [DocumentInfo] {
        let matching = search.isEmpty ? app.documents : app.documents.filter { $0.displayName.localizedCaseInsensitiveContains(search) }
        return matching.sorted(using: sortOrder)
    }

    /// Only what the search shows: a selection can outlive the filter.
    private var visibleSelection: Set<DocumentID> { selection.intersection(rows.map(\.id)) }

    var body: some View {
        @Bindable var app = app
        VStack(spacing: 0) {
            if let progress = app.indexing.progress { ProgressStrip(progress: progress, queued: app.indexing.queued) { app.indexing.stop() } }
            if let report = app.indexing.report { ReportBanner(report: report) { app.indexing.dismissReport() } }
            Table(rows, selection: $selection, sortOrder: $sortOrder) {
                TableColumn("Name", value: \.displayName)
                TableColumn("Kind") { Text($0.kind.rawValue) }
                TableColumn("Pages", value: \.sortPages) { Text($0.pageCount.map(String.init) ?? "") }
                TableColumn("Status") { StatusCell(document: $0, indexing: app.indexing.progress?.name) }
                TableColumn("Added", value: \.addedAt) { Text($0.addedAt, format: .dateTime.day().month().year()) }
            }
            .overlay {
                if app.documents.isEmpty {
                    ContentUnavailableView("Drop files or folders here", systemImage: "books.vertical",
                                           description: Text("Or choose Add Documents… from the File menu."))
                }
            }
            .dropDestination(for: URL.self) { urls, _ in app.add(urls); return true }
        }
        .searchable(text: $search)
        .focusable()
        .onDeleteCommand { if !visibleSelection.isEmpty { isConfirmingRemove = true } }
        .toolbar {
            ToolbarItem { Button("Add", systemImage: "plus") { app.isAdding = true }.disabled(app.indexing.isRunning) }
            ToolbarItem { Button("Remove", systemImage: "minus") { isConfirmingRemove = true }.disabled(visibleSelection.isEmpty) }
        }
        .fileImporter(isPresented: $app.isAdding, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { app.add(urls) }
        }
        .fileDialogConfirmationLabel("Add")
        .confirmationDialog("Remove \(visibleSelection.count) document\(visibleSelection.count == 1 ? "" : "s")?",
                            isPresented: $isConfirmingRemove, titleVisibility: .visible) {
            Button("Remove", role: .destructive) {
                let ids = visibleSelection
                selection.subtract(ids)
                Task { do { try await app.remove(ids) } catch { removeError = error.localizedDescription } }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This deletes Folio’s copies. It can’t be undone.")
        }
        .alert("Folio couldn’t remove a document", isPresented: Binding(get: { removeError != nil }, set: { if !$0 { removeError = nil } })) {
        } message: {
            Text(removeError ?? "")
        }
        .frame(minWidth: 560, minHeight: 320)
    }
}

private extension DocumentInfo {
    var sortPages: Int { pageCount ?? 0 }
}

private struct StatusCell: View {
    let document: DocumentInfo
    let indexing: String?

    var body: some View {
        switch document.status {
        case .indexed: Label("Ready", systemImage: "checkmark.circle")
        case .pending:
            if document.displayName == indexing {
                Label("Indexing", systemImage: "arrow.triangle.2.circlepath")
            } else {
                Label("Waiting", systemImage: "clock")
            }
        case .noText: Label("No text (scan?)", systemImage: "exclamationmark.triangle")
        case .failed:
            Label { Text(document.failureReason ?? "Failed").textSelection(.enabled) } icon: {
                Image(systemName: "xmark.octagon").foregroundStyle(.red)
            }
        }
    }
}

private struct ProgressStrip: View {
    let progress: Indexing.Progress
    let queued: Int
    let stop: () -> Void

    private var eta: String {
        guard let s = progress.secondsLeft else { return "" }
        return s >= 60 ? " · about \((s + 30) / 60) min left" : " · about \(s) s left"
    }

    var body: some View {
        HStack {
            ProgressView(value: Double(progress.index - 1), total: Double(progress.total))
            Text("Indexing \(progress.index) of \(progress.total)\(eta)\(queued > 0 ? " · \(queued) more queued" : "")").monospacedDigit()
            Button("Stop", action: stop)
        }
        .padding(8)
    }
}

private struct ReportBanner: View {
    let report: Indexing.Report
    let dismiss: () -> Void

    private var summary: String {
        var parts = ["\(report.added) added"]
        if !report.duplicates.isEmpty { parts.append("\(report.duplicates.count) already in your Library") }
        if !report.skipped.isEmpty { parts.append("\(report.skipped.count) skipped") }
        if !report.failed.isEmpty { parts.append("\(report.failed.count) failed") }
        if let n = report.overLimit { parts.append("\(n) passages; search is tuned for fewer") }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        VStack(alignment: .leading) {
            HStack {
                Text(summary).textSelection(.enabled)
                Spacer()
                Button("Dismiss", action: dismiss)
            }
            if !(report.skipped.isEmpty && report.duplicates.isEmpty && report.failed.isEmpty) {
                DisclosureGroup("Details") {
                    VStack(alignment: .leading) {
                        ForEach(report.skipped, id: \.self) { Text("\(($0 as NSString).lastPathComponent) skipped") }
                        ForEach(report.duplicates, id: \.self) { Text($0) }
                        ForEach(report.failed, id: \.self) { Text($0) }
                    }
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .padding(8)
        .background(.quaternary)
    }
}
