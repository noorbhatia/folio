import Foundation
import Quire

public enum Mode: String, Codable, Sendable { case quick, deep }

/// One numbered Passage of an Answer's Evidence, with what's needed to show it after the Document is gone.
public struct Citation: Codable, Sendable, Hashable {
    public let number: Int
    public let passageID: PassageID
    public let documentID: DocumentID
    public let documentName: String
    public let anchor: Anchor
    public let text: String

    init(number: Int, passage: Passage) {
        (self.number, self.passageID, self.documentID) = (number, passage.id, passage.documentID)
        (self.documentName, self.anchor, self.text) = (passage.documentName, passage.anchor, passage.text)
    }
}

/// How much a Deep Answer read.
public struct Coverage: Codable, Sendable, Equatable {
    public var passages: Int
    public var documents: Int
    public var batches: Int
    public var totalBatches: Int
    public var refusedBatches: Int
}

/// One Question and its Answer.
public struct Turn: Codable, Sendable, Identifiable {
    public enum Outcome: String, Codable, Sendable {
        case answered, notFound, searchOnly, refused
        /// A Deep read was stopped before it found anything relevant.
        case stopped
    }

    public struct Flags: OptionSet, Codable, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        /// The Answer cites nothing: treat it with caution.
        public static let uncited = Flags(rawValue: 1)
        /// A Deep read stopped early (Ctrl-C); the Answer covers only what was read.
        public static let partial = Flags(rawValue: 2)
        /// Tagged Documents were too long to send whole, so the Answer comes from a search within them.
        public static let searchedWithinTags = Flags(rawValue: 4)
        /// Tagged Documents were sent whole.
        public static let wholeDocument = Flags(rawValue: 8)
    }

    public let id: UUID
    public let date: Date
    public let question: String
    /// The follow-up rewritten to stand alone, when it differs from `question`.
    public let standaloneQuestion: String?
    public let mode: Mode
    public let tags: [DocumentID]
    public let outcome: Outcome
    /// The Answer with only valid Citations, or "" when there is none.
    public let answer: String
    /// Every Passage sent to the model, numbered as the Answer cites them.
    public let evidence: [Citation]
    public let flags: Flags
    public let coverage: Coverage?
    /// Citation numbers the model wrote that pointed at nothing and were removed.
    public let droppedCitations: Int
    public let seconds: Double
    public let firstTokenSeconds: Double?

    /// The Evidence the Answer actually cites.
    public var cited: [Citation] {
        let numbers = Citations.numbers(in: answer)
        return evidence.filter { numbers.contains($0.number) }
    }
}

/// A conversation of Turns in which follow-ups can refer back.
public struct Thread: Codable, Sendable, Identifiable {
    public let id: UUID
    public let created: Date
    public var turns: [Turn]

    public init(id: UUID = UUID(), created: Date = .now, turns: [Turn] = []) {
        (self.id, self.created, self.turns) = (id, created, turns)
    }

    /// The first Question, shortened.
    public var title: String {
        guard let first = turns.first?.question else { return "New thread" }
        return first.count > 60 ? String(first.prefix(59)) + "…" : first
    }

    /// Tags stay in force within a Thread until a Question sets new ones (or clears them).
    public var activeTags: [DocumentID] { turns.last?.tags ?? [] }
}
