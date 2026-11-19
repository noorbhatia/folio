# Swift for the engine and the CLI

FoundationModels, Core AI, PDFKit, `NSAttributedString`, Accelerate and SQLite are all Swift-first. The future Mac app reuses Quire and FolioEngine unchanged, and the CLI ships as one fast binary with no runtime to install. Python is limited to dev-time tooling: converting models with `coreai-torch`, and optionally analysing eval results with Apple's `apple-fm-sdk`. The cost is a little hand-written terminal UI.
