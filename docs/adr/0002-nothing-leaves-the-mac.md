# Nothing leaves the Mac

There are no cloud models (including Private Cloud Compute) and no telemetry. There are no network calls in our code or in our dependencies: Quire has no dependencies, and Folio depends only on swift-argument-parser. The models are bundled, not downloaded. We wrote our own WordPiece tokenizer because swift-transformers pulls in a Hugging Face download client. A run with networking denied by `sandbox-exec` must still work.

Amended by ADR 0005: Folio now depends on AnyLanguageModel, mlx-swift-lm, swift-transformers and swift-huggingface, which contain network-capable code. Folio never calls it, models load from a local folder only, and `make local-only` proves it.

Checked 2026-12-01: `NSAttributedString`'s HTML import made no requests for remote `<img>` or stylesheet URLs (local-server probe).
