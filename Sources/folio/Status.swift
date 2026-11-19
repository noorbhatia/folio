import ArgumentParser
import FolioEngine
import Foundation
import Quire

struct Status: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Show the on-device models and the library.")
    @OptionGroup var options: LibraryOptions

    func run() async throws {
        let model = AppleLanguageModel()
        switch await model.availability() {
        case .available(let contextSize):
            print("Apple model    available · \(model.variantDescription) · context \(contextSize) tokens")
        case .unavailable(let reason):
            print("Apple model    " + Terminal.yellow("unavailable (\(reason))") + Terminal.dim(" · search still works; answers need Apple Intelligence"))
        }
        let status = try await options.open().status()
        for m in status.models {
            let preferred = m.preferredComputeUnit.map { "prefers \($0)" } ?? "default placement"
            print("\(m.role.padding(toLength: 15, withPad: " ", startingAt: 0))\(m.model) · \(preferred) · available: \(m.availableComputeUnits.joined(separator: ", ")) · loaded in \(String(format: "%.2f", m.loadSeconds))s")
        }
        print("Library        \(options.home.appending(path: "library").path)")
        print("               \(status.documents) documents · \(status.passages) of \(status.passageLimit) passages" + (status.pendingDocuments > 0 ? Terminal.yellow(" · \(status.pendingDocuments) pending (run `folio add`)") : ""))
    }
}
