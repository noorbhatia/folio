import FolioEngine
import Quire

/// A Passage to show in place: one an Answer cites, or a Closest or Best passage.
struct SourceRef: Hashable {
    let documentID: DocumentID
    let documentName: String
    let anchor: Anchor
    let text: String

    init(_ citation: Citation) {
        (self.documentID, self.documentName, self.anchor, self.text) =
            (citation.documentID, citation.documentName, citation.anchor, citation.text)
    }

    init(_ passage: Passage) {
        (self.documentID, self.documentName, self.anchor, self.text) =
            (passage.documentID, passage.documentName, passage.anchor, passage.text)
    }
}
