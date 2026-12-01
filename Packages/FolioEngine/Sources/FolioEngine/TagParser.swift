/// Splits @-tags out of a Question: `@lease` or `@"Q3 report.pdf"`.
public enum TagParser {
    public static func parse(_ text: String) -> (question: String, names: [String]) {
        var names: [String] = []
        var words: [Substring] = []
        var rest = Substring(text)
        while let at = rest.firstIndex(of: "@") {
            let before = rest[..<at]
            guard before.isEmpty || before.last!.isWhitespace else {  // an email address, not a tag
                words.append(rest[...at]); rest = rest[rest.index(after: at)...]; continue
            }
            words.append(before)
            var cursor = rest.index(after: at)
            if cursor < rest.endIndex, rest[cursor] == "\"", let close = rest[rest.index(after: cursor)...].firstIndex(of: "\"") {
                names.append(String(rest[rest.index(after: cursor)..<close]))
                cursor = rest.index(after: close)
            } else {
                let end = rest[cursor...].firstIndex(where: \.isWhitespace) ?? rest.endIndex
                let name = rest[cursor..<end].trimmingCharacters(in: CharacterSet(charactersIn: ",;:?!"))
                if !name.isEmpty { names.append(name) }
                cursor = end
            }
            rest = rest[cursor...]
        }
        words.append(rest)
        let question = words.joined().split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return (question, names)
    }
}

import Foundation
