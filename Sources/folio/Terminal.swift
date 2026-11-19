import Foundation

/// Minimal terminal styling: colour only on a TTY, and never when NO_COLOR is set.
enum Terminal {
    static let isInteractive = isatty(STDOUT_FILENO) != 0
    static let useColor = isInteractive && ProcessInfo.processInfo.environment["NO_COLOR"] == nil
    nonisolated(unsafe) private static var progressShown = false

    static func bold(_ s: String) -> String { style(s, "1") }
    static func dim(_ s: String) -> String { style(s, "2") }
    static func cyan(_ s: String) -> String { style(s, "36") }
    static func green(_ s: String) -> String { style(s, "32") }
    static func yellow(_ s: String) -> String { style(s, "33") }
    static func red(_ s: String) -> String { style(s, "31") }

    private static func style(_ s: String, _ code: String) -> String { useColor ? "\u{1B}[\(code)m\(s)\u{1B}[0m" : s }

    /// A single self-overwriting status line on stderr.
    static func progress(_ line: String) {
        guard isatty(STDERR_FILENO) != 0 else { return }
        FileHandle.standardError.write(Data("\r\u{1B}[2K\(line)".utf8))
        progressShown = true
    }

    static func clearProgress() {
        guard progressShown else { return }
        FileHandle.standardError.write(Data("\r\u{1B}[2K".utf8))
        progressShown = false
    }

    static func error(_ message: String) {
        clearProgress()
        FileHandle.standardError.write(Data((red("error: ") + message + "\n").utf8))
    }

    static func excerpt(_ text: String, _ length: Int = 160) -> String {
        text.count <= length ? text : String(text.prefix(length - 1)) + "…"
    }
}
