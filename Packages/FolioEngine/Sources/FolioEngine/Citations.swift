import Foundation

/// Citation markers like `[2]` or `[1, 3]`: keeping only those that point at Evidence that was actually sent.
enum Citations {
    private static let marker = try! NSRegularExpression(pattern: #"(\s*)\[(\s*\d+\s*(?:,\s*\d+\s*)*)\]"#)
    private static let trailingPartialMarker = try! NSRegularExpression(pattern: #"\[[\d,\s]*$"#)

    /// Keeps only valid numbers (1...evidenceCount) in each marker, and removes markers with none.
    static func clean(_ text: String, evidenceCount: Int) -> String {
        clean(text) { $0 >= 1 && $0 <= evidenceCount }
    }

    /// Keeps only the numbers `isValid` accepts in each marker, and removes markers with none.
    static func clean(_ text: String, isValid: (Int) -> Bool) -> String {
        var result = ""
        var last = text.startIndex
        for match in marker.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            let whole = Range(match.range, in: text)!
            let space = String(text[Range(match.range(at: 1), in: text)!])
            let numbers = text[Range(match.range(at: 2), in: text)!].split(separator: ",")
                .compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
                .filter(isValid)
            result += text[last..<whole.lowerBound]
            var unique: [Int] = []
            for n in numbers where !unique.contains(n) { unique.append(n) }
            if !unique.isEmpty { result += space + "[" + unique.map(String.init).joined(separator: ", ") + "]" }
            last = whole.upperBound
        }
        return result + text[last...]
    }

    /// How many marker numbers `clean` would drop.
    static func invalidCount(_ text: String, evidenceCount: Int) -> Int {
        allNumbers(in: text).filter { $0 < 1 || $0 > evidenceCount }.count
    }

    /// Distinct cited numbers, in order of first appearance.
    static func numbers(in text: String) -> [Int] {
        var seen: [Int] = []
        for n in allNumbers(in: text) where !seen.contains(n) { seen.append(n) }
        return seen
    }

    /// What may be shown while the answer streams: nothing while it could still become NOT_FOUND, and never an
    /// incomplete or invalid marker.
    static func visible(_ text: String, evidenceCount: Int) -> String {
        if couldStillBeNotFound(text) { return "" }
        var shown = text
        if let match = trailingPartialMarker.firstMatch(in: shown, range: NSRange(shown.startIndex..., in: shown)),
           let range = Range(match.range, in: shown) {
            shown.removeSubrange(range)
        }
        return clean(shown, evidenceCount: evidenceCount)
    }

    static func isNotFound(_ text: String) -> Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).uppercased().hasPrefix("NOT_FOUND")
    }

    private static func couldStillBeNotFound(_ text: String) -> Bool {
        let head = text.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return head.isEmpty || "NOT_FOUND".hasPrefix(head) || head.hasPrefix("NOT_FOUND")
    }

    private static func allNumbers(in text: String) -> [Int] {
        marker.matches(in: text, range: NSRange(text.startIndex..., in: text)).flatMap { match in
            text[Range(match.range(at: 2), in: text)!].split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
        }
    }
}
