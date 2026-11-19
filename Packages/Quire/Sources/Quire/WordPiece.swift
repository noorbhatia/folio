import Foundation

/// BERT-uncased tokenization with exact token-ID parity with Hugging Face's fast tokenizer:
/// BertNormalizer, then BertPreTokenizer, then WordPiece, then [CLS]/[SEP] post-processing.
/// It works on Unicode scalars, as the Rust implementation works on `char`s.
struct WordPiece: Sendable {
    struct Encoding: Equatable, Sendable {
        var ids: [Int32]
        var typeIds: [Int32]
    }

    let cls: Int32
    let sep: Int32
    let unk: Int32
    private let vocabulary: [String: Int32]
    private let maxScalarsPerWord = 100

    init(vocabulary url: URL) throws {
        let text = try String(contentsOf: url, encoding: .utf8)
        var vocabulary: [String: Int32] = [:]
        // HF reads vocab.txt line by line and splits only on "\n".
        for (index, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            let token = line.hasSuffix("\r") ? String(line.dropLast()) : String(line)
            if token.isEmpty, index > 0 { continue }
            vocabulary[token] = Int32(index)
        }
        guard let cls = vocabulary["[CLS]"], let sep = vocabulary["[SEP]"], let unk = vocabulary["[UNK]"] else {
            throw QuireError.invalidModel("vocabulary at \(url.lastPathComponent) lacks [CLS]/[SEP]/[UNK]")
        }
        (self.vocabulary, self.cls, self.sep, self.unk) = (vocabulary, cls, sep, unk)
    }

    /// `[CLS] text [SEP]`, truncated to `maxLength` tokens.
    func encode(_ text: String, maxLength: Int) -> Encoding {
        var ids = tokenIDs(text)
        let room = max(maxLength - 2, 0)
        if ids.count > room { ids.removeLast(ids.count - room) }
        let all = [cls] + ids + [sep]
        return Encoding(ids: all, typeIds: Array(repeating: 0, count: all.count))
    }

    /// `[CLS] a [SEP] b [SEP]`, truncated longest-first to `maxLength` tokens.
    func encode(_ a: String, _ b: String, maxLength: Int) -> Encoding {
        var first = tokenIDs(a)
        var second = tokenIDs(b)
        let room = max(maxLength - 3, 0)
        if first.count + second.count > room {
            // HF's LongestFirst: the shorter side keeps at most half the room; on a tie the second counts as longer.
            let firstIsLonger = first.count > second.count
            let shorterKeeps = min(firstIsLonger ? second.count : first.count, room / 2)
            if firstIsLonger {
                second = Array(second.prefix(shorterKeeps))
                first = Array(first.prefix(room - shorterKeeps))
            } else {
                first = Array(first.prefix(shorterKeeps))
                second = Array(second.prefix(room - shorterKeeps))
            }
        }
        return Encoding(
            ids: [cls] + first + [sep] + second + [sep],
            typeIds: Array(repeating: 0, count: first.count + 2) + Array(repeating: 1, count: second.count + 1)
        )
    }

    /// The number of WordPiece tokens in `text`, without special tokens.
    func count(_ text: String) -> Int { tokenIDs(text).count }

    func tokenIDs(_ text: String) -> [Int32] {
        var ids: [Int32] = []
        for word in Self.preTokenize(Self.normalize(text)) { appendPieces(of: word, to: &ids) }
        return ids
    }

    private func appendPieces(of word: [Unicode.Scalar], to ids: inout [Int32]) {
        guard word.count <= maxScalarsPerWord else { ids.append(unk); return }
        var pieces: [Int32] = []
        var start = 0
        while start < word.count {
            var end = word.count
            var match: Int32?
            while start < end {
                var candidate = String(String.UnicodeScalarView(word[start..<end]))
                if start > 0 { candidate = "##" + candidate }
                if let id = vocabulary[candidate] { match = id; break }
                end -= 1
            }
            guard let id = match else { ids.append(unk); return }  // any unknown piece makes the whole word [UNK]
            pieces.append(id)
            start = end
        }
        ids.append(contentsOf: pieces)
    }

    // MARK: BertNormalizer (clean_text, handle_chinese_chars, strip_accents, lowercase)

    static func normalize(_ text: String) -> String {
        var cleaned = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            if scalar.value == 0 || scalar.value == 0xFFFD || isControl(scalar) { continue }
            if scalar.properties.isWhitespace {
                cleaned.append(" ")
            } else if isChinese(scalar) {
                cleaned.append(" "); cleaned.append(scalar); cleaned.append(" ")
            } else {
                cleaned.append(scalar)
            }
        }
        var stripped = String.UnicodeScalarView()
        for scalar in String(cleaned).decomposedStringWithCanonicalMapping.unicodeScalars
        where scalar.properties.generalCategory != .nonspacingMark {
            stripped.append(scalar)
        }
        return String(stripped).lowercased()
    }

    // MARK: BertPreTokenizer (split on whitespace, isolate punctuation)

    static func preTokenize(_ text: String) -> [[Unicode.Scalar]] {
        var words: [[Unicode.Scalar]] = []
        var current: [Unicode.Scalar] = []
        for scalar in text.unicodeScalars {
            if scalar.properties.isWhitespace {
                if !current.isEmpty { words.append(current); current = [] }
            } else if isPunctuation(scalar) {
                if !current.isEmpty { words.append(current); current = [] }
                words.append([scalar])
            } else {
                current.append(scalar)
            }
        }
        if !current.isEmpty { words.append(current) }
        return words
    }

    private static func isControl(_ scalar: Unicode.Scalar) -> Bool {
        if scalar == "\t" || scalar == "\n" || scalar == "\r" { return false }
        switch scalar.properties.generalCategory {
        case .control, .format, .surrogate, .privateUse, .unassigned: return true
        default: return false
        }
    }

    private static func isPunctuation(_ scalar: Unicode.Scalar) -> Bool {
        let v = scalar.value
        if (33...47).contains(v) || (58...64).contains(v) || (91...96).contains(v) || (123...126).contains(v) { return true }
        switch scalar.properties.generalCategory {
        case .connectorPunctuation, .dashPunctuation, .openPunctuation, .closePunctuation,
             .initialPunctuation, .finalPunctuation, .otherPunctuation: return true
        default: return false
        }
    }

    private static func isChinese(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x4E00...0x9FFF, 0x3400...0x4DBF, 0x20000...0x2A6DF, 0x2A700...0x2B73F,
             0x2B740...0x2B81F, 0x2B920...0x2CEAF, 0xF900...0xFAFF, 0x2F800...0x2FA1F: return true
        default: return false
        }
    }
}
