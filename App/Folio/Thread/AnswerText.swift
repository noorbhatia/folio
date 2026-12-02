import Foundation

/// Inline Markdown kept, minus any links the model wrote. When `linked`, each number in a `[n]` or `[n, m]` marker links
/// to `citation:<n>`.
func answerText(_ markdown: String, linked: Bool) -> AttributedString {
    var text = (try? AttributedString(markdown: markdown, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
        ?? AttributedString(markdown) // never lose the Answer
    text.link = nil  // only Citations link: anything else would open outside Folio, and look like a Source
    guard linked else { return text }
    let plain = String(text.characters)
    for marker in plain.matches(of: /\[\d+(?:, *\d+)*\]/) {
        for number in plain[marker.range].matches(of: /\d+/) {
            guard let lo = AttributedString.Index(number.range.lowerBound, within: text),
                  let hi = AttributedString.Index(number.range.upperBound, within: text) else { continue }
            text[lo..<hi].link = URL(string: "citation:\(plain[number.range])")
        }
    }
    return text
}

func citationNumber(_ url: URL) -> Int? {
    url.scheme == "citation" ? Int(url.absoluteString.dropFirst("citation:".count)) : nil
}
