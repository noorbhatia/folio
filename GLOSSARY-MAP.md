# Glossary Map

## Contexts

- [Quire](./Packages/Quire/GLOSSARY.md) (retrieval): turns files into searchable Passages and finds the ones that answer a query.
- [Folio](./GLOSSARY.md) (answering): turns Questions into cited Answers, using Quire.

## Relationships

- **Folio → Quire**: Folio passes a Question's Tags to Quire as a Document filter. Quire returns Hits and Passages with Anchors and scores.
- **Shared types**: Folio refers to Quire's Document, Passage, Anchor and Hit by their Quire identities. It never redefines them.
