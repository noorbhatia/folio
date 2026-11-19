# Quire

Quire is a retrieval kit: documents go in, and ranked Passages with exact Anchors come out. Everything runs on the device.

## Language

**Library**:
A self-contained store of Documents (copied files) and their searchable Passages.
_Avoid_: corpus, knowledge base, index, vault

**Document**:
One file added to a Library, identified by its content and by where it came from.
_Avoid_: file, doc

**Passage**:
A short, contiguous span of one Document's text that never crosses a PDF page.
_Avoid_: chunk, snippet, node, piece

**Anchor**:
The exact location of a Passage in its Document: a page plus a character range for PDFs, or a character range otherwise.
_Avoid_: offset, position

**Indexing**:
Preparing a Document so that its Passages can be found.

**Hit**:
A Passage returned by a search, together with its relevance scores.
_Avoid_: result, match

**Document filter**:
The set of Documents a search is limited to.

**Golden Set**:
Questions paired with where their answers live, used to measure retrieval.
_Avoid_: benchmark, test set
