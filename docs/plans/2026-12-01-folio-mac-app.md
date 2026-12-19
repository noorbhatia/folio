> Historical: the implementation plan the Mac app was built from (December 2026). It references specs and ADRs that were later folded into the README and code.

# Folio Mac App Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** a macOS app that drives the existing Quire and FolioEngine, with answers written by an open MLX model.
- Threads live in the sidebar.
- The Library has its own window.
- Answers are cited, and each citation can be checked in place.

**Architecture:**
- **Phase A** wires an open MLX model in as a new `LanguageModelPort` adapter, through AnyLanguageModel (the approved MLX plan). It also moves Folio's build to `xcodebuild`.
- **Phase B** makes three small additive engine changes.
- **Phase C** builds a standard Xcode app (`App/Folio.xcodeproj`) linking the local packages.
  - It is SwiftUI first. Its logic lives in small `@MainActor @Observable` models and pure functions, tested with Swift Testing against a real Quire Library on the fixtures plus a scripted model.

**Tech Stack:** Swift 6.4, SwiftUI, PDFKit, AppKit (two views only), Swift Testing, AnyLanguageModel 1.4.1 (MLX trait), mlx-swift-lm, swift-transformers, Xcode 27.1.

**Spec:** `docs/superpowers/specs/2026-12-01-folio-mac-app-design.md`. Phase A also implements the approved MLX plan, whose steps are copied into Tasks 1–4.

## Global Constraints
- **Platform:**
  - macOS 27.0 minimum, Apple silicon.
  - Swift 6.4 toolchain, Swift 6 language mode, Xcode 27.1 (`xcodebuild`, always with `-skipMacroValidation`).
- **Privacy (ADR 0002):**
  - No networking APIs (`URLSession`, `import Network`, `NWConnection`, `socket(`, `URLRequest`) in `Packages/FolioEngine/Sources/`, `Packages/Quire/Sources/` or `App/`.
  - Models are downloaded only by `make model`, never at runtime.
- **Answer model:**
  - `mlx-community/Qwen3-4B-Instruct-2507-4bit` at revision `50d427756c6b1b2fe0c0a10f67fbda1fc8e82c1b`, with a context budget of 8192 tokens.
  - `GenerationOptions(temperature: 0.3, maximumResponseTokens:)`, and a fresh session per call (ADR 0001).
  - With no model folder, `AppleLanguageModel()` is used, unchanged.
- **Data folder:** `~/Library/Application Support/Folio`, overridable with `FOLIO_HOME`. It holds `library/`, `threads/` and `model/` (model folder overridable with `FOLIO_MODEL`), shared by the CLI and the app.
- **Engine changes:** only those in Tasks 1–7.
- **App:**
  - `App/Folio.xcodeproj` with targets `Folio` and `FolioTests`, sources in `App/Folio/` and `App/FolioTests/`.
  - Bundle id `local.folio.Folio`, deployment target 27.0, no App Sandbox, Sign to Run Locally.
  - SwiftUI first. AppKit only for `PDFView` and a read-only `NSTextView`.
  - Every interaction uses the SwiftUI action named in the spec's table.
  - The app declares `typealias Thread = FolioEngine.Thread`, as `Sources/folio/Folio.swift:62` does.
- **UI words** follow `GLOSSARY.md`: Thread, Tag, Source, Library, Document, Answer, Question, Not Found, Quick, Deep. Never "chat", "session", "filter" or "chunk".
- **Tests** use Swift Testing (`import Testing`, `@Test`, `#expect`, `#require`), like the existing suites.
- **Commands:**
  - Quire: `swift test --package-path Packages/Quire`.
  - Folio: `cd Packages/FolioEngine && xcodebuild test -scheme FolioEngine-Package -destination 'platform=macOS' -skipMacroValidation -derivedDataPath ../../.build/xcode -parallel-testing-enabled NO`.
  - App: `xcodebuild test -project App/Folio.xcodeproj -scheme Folio -destination 'platform=macOS' -skipMacroValidation -derivedDataPath .build/app`.
  - Single test: append `-only-testing:<Target>/<Suite>`.
- **Commits** end with `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`. Stage files by name. Never `git add -A`, because `.claude/` and `.superpowers/` stay untracked.

## Review Focus
1. **A Thread whose tagged Document was removed** must not answer a misleading "Not found". Its Tag is dropped, with a note (Task 11, `dropsTagsOfRemovedDocuments`).
2. **Multi-number markers like `[1, 3]`**, and markers next to punctuation, link every number (Task 10, `linksEachCitedNumber`).
3. **A Document re-added with new content** after an Answer shows "changed", never a highlight on the wrong text (Task 13, `aChangedDocumentIsReportedNotHighlighted`).
4. **Stop pressed during the last Deep batch** still gives the full Answer, not a Partial one (Task 11, `stopDuringTheLastBatchStillAnswersInFull`).
5. **Typed Tags with spaces and ambiguous prefixes** (`@"Q3 report.pdf"`, `@Q3`) resolve or explain themselves (Task 11, `resolvesQuotedAndAmbiguousNames`).

---

## Phase A: open answer model (the approved MLX plan)

### Task 1: Spike: AnyLanguageModel with the MLX trait builds under xcodebuild

**Files:**
- Modify: `Package.swift`
- Create: `Sources/FolioEngine/OpenLanguageModel.swift` (one spike line, replaced in Task 2)

**Interfaces:**
- Produces: `FolioEngine` can `import AnyLanguageModel` and `import Tokenizers`. Folio builds and tests with `xcodebuild`.

- [ ] **Step 1: Add the dependencies.** In `Package.swift`, add:
  - `.package(url: "https://github.com/huggingface/AnyLanguageModel", from: "1.4.1", traits: ["MLX"])`
  - `.package(url: "https://github.com/ml-explore/mlx-swift-lm", .upToNextMinor(from: "3.32.3"))`
  - `.package(url: "https://github.com/huggingface/swift-transformers", from: "1.0.0")`

  The last two are added directly because ALM's README recommends it, to work around a SwiftPM trait bug. If that README names other URLs or product wiring, follow it.

  Make `FolioEngine` depend on the products `AnyLanguageModel` and `Tokenizers`.
- [ ] **Step 2: Add the spike line.** In `OpenLanguageModel.swift`: `import AnyLanguageModel` and `let _mlxTraitCheck: Any.Type = MLXLanguageModel.self`. It compiles only if the trait is on.
- [ ] **Step 3: Build.** Run `xcodebuild build -scheme folio -destination 'platform=macOS' -skipMacroValidation -derivedDataPath .build/xcode`. Expect `** BUILD SUCCEEDED **`.
- [ ] **Step 4: Check MLX's shaders.** Run `find .build/xcode/Build/Products -name '*.metallib'`. Expect at least one path.
- [ ] **Step 5: Stop if either check fails.** If Step 3 fails on `MLXLanguageModel` (the trait was ignored), or Step 4 finds nothing, stop and report BLOCKED with the output. Don't work around it.
- [ ] **Step 6: Run the existing tests.** Run the Folio test command. Expect the existing FolioEngine tests to pass and the 3 live tests to be skipped.
- [ ] **Step 7: Commit:** `build: add AnyLanguageModel (MLX trait); build and test Folio with xcodebuild`.

### Task 2: `OpenLanguageModel`, `answerModel(directory:)` and `make model`

**Files:**
- Modify: `Sources/FolioEngine/OpenLanguageModel.swift`, `Sources/FolioEngine/LanguageModelPort.swift` (adapter list in the doc comment), `Makefile`
- Test: `Tests/FolioEngineTests/OpenLanguageModelTests.swift`

**Interfaces:**
- Produces:
  - `public struct OpenLanguageModel: LanguageModelPort`
  - `public init(directory: URL)`
  - `public func answerModel(directory: URL) -> any LanguageModelPort`

- [ ] **Step 1: Add the `model` target to the Makefile.**
  - It runs `uvx --from huggingface_hub hf download mlx-community/Qwen3-4B-Instruct-2507-4bit --revision 50d427756c6b1b2fe0c0a10f67fbda1fc8e82c1b --local-dir "$(FOLIO_HOME)/model"`.
  - `FOLIO_HOME ?= $(HOME)/Library/Application Support/Folio`. Quote the path, because it contains a space.
  - Run `make model`, and expect `config.json` and `tokenizer.json` in the folder.
- [ ] **Step 2: Write the tests.**
  - A suite gated on a model folder, `@Suite(.enabled(if: OpenLanguageModelTests.folder != nil, "no MLX model folder; run make model"))`. `folder` is `$FOLIO_MODEL`, else `<home>/model`, but only if it contains `config.json`. It holds:
    - `countsTokensLikeTheReferenceTokenizer`: `#expect(try await model.tokenCount("Folio answers questions about your documents.") == N)`.
      - Get N from: `uv run --with tokenizers python -c "from tokenizers import Tokenizer; print(len(Tokenizer.from_file('<folder>/tokenizer.json').encode('Folio answers questions about your documents.', add_special_tokens=False).ids))"`.
      - Put the command in a comment above the literal.
    - `streamsCumulativeText`: stream with instructions "Reply in one short sentence.", prompt "Say hello.", maxTokens 32. Each snapshot has the previous one as a prefix, and the last is not empty.
  - An ungated suite with `fallsBackToAppleWithoutAModelFolder`: `#expect(answerModel(directory: <empty temp dir>) is AppleLanguageModel)`.
- [ ] **Step 3: Run the tests and confirm they fail.** Run with `-only-testing:FolioEngineTests/OpenLanguageModelTests`. Expect a compile failure: `OpenLanguageModel` doesn't exist yet.
- [ ] **Step 4: Implement.**
  - **Loading:** one `MLXLanguageModel(modelId: <folder name>, directory:)`, loaded lazily and shared across calls. The struct is a value type, so hold it in a `Sendable` reference box.
  - **Tokenizer:** loaded with swift-transformers `AutoTokenizer.from(modelFolder:)` on the first count. Count with `encode(text:addSpecialTokens: false)`.
  - **Each `stream` call:** a fresh `LanguageModelSession(model:instructions:)` and `GenerationOptions(temperature: 0.3, maximumResponseTokens: maxTokens)`. Yield cumulative text.
  - **`availability()`:** `.available(contextSize: 8192)` when `config.json` exists, otherwise `.unavailable(reason: "noModelFolder")`.
  - **Errors:** a load failure becomes `LanguageModelFailure.unavailable(…)`, and anything else becomes `.other(…)`.
  - **`prewarm`:** goes through a session.
  - **`answerModel`:** `OpenLanguageModel` when `directory/config.json` exists, else `AppleLanguageModel()`.
- [ ] **Step 5: Run the tests and confirm they pass.** Run the same command. Expect a pass.
- [ ] **Step 6: Commit:** `feat: open answer model through AnyLanguageModel + MLX`.

### Task 3: The CLI uses the answer model, and builds, tests and installs with xcodebuild

**Files:**
- Modify:
  - `Sources/folio/Folio.swift` (`LibraryOptions`)
  - `Sources/folio/Ask.swift:24`, `Sources/folio/Chat.swift:32,39`, `Sources/folio/Eval.swift:18,87-89,102-104`
  - `Sources/folio/Status.swift`, `Sources/folio/AnswerPrinter.swift:28,88-93`
  - `Tests/FolioEngineTests/LiveModelTests.swift`, `Makefile`

**Interfaces:**
- Consumes: `answerModel(directory:)` (Task 2).
- Produces:
  - `LibraryOptions.model: String?` (`--model <folder>`)
  - `LibraryOptions.modelDirectory: URL`: `--model`, else `$FOLIO_MODEL`, else `<home>/model`
  - `LibraryOptions.answerModel() -> any LanguageModelPort`

- [ ] **Step 1: Gate the live tests on the answer model.** Change `LiveModelTests` so it runs when a model folder exists (the same rule as Task 2) or Apple's model is available, and builds its `Answerer` with `answerModel(directory:)`. Run the Folio tests with `-only-testing:FolioEngineTests/LiveModelTests`, and expect the 3 tests to run and pass on the MLX model.
- [ ] **Step 2: Switch every call site.** Replace `AppleLanguageModel()` in `Ask.swift`, `Chat.swift`, `Eval.swift` (both sites) and `Status.swift` with `options.answerModel()`.
- [ ] **Step 3: Update the wording.**
  - Messages say "answer model" instead of "Apple's model".
  - `Status` prints `Answer model   <folder name> · MLX · context 8192 tokens` for the open model, or Apple's existing line otherwise.
  - In `AnswerPrinter.availabilityHint`, the `modelNotReady` / default case says: "No answer model yet: run `make model`, or pass --model <folder>."
- [ ] **Step 4: Move the Makefile to xcodebuild.**
  - `build`: `xcodebuild build -scheme folio -configuration Release -destination 'platform=macOS' -skipMacroValidation -derivedDataPath .build/xcode`.
  - `test`: `swift test --package-path Packages/Quire`, then the Folio test command.
  - `install`: copy `folio` and every `*.bundle` from `.build/xcode/Build/Products/Release/` into `$(PREFIX)`.
  - `local-only`: build with xcodebuild (Debug), then run the sandboxed `add` and `ask` with `FOLIO_MODEL="$(FOLIO_HOME)/model"`.
- [ ] **Step 5: Verify.**
  - `make build`, then `.build/xcode/Build/Products/Release/folio status`. Expect the `Answer model   Qwen3-4B-Instruct-2507-4bit · MLX · context 8192 tokens` line.
  - `make test`. Expect all suites to pass.
- [ ] **Step 6: Commit:** `feat(cli): answer with the open MLX model; build with xcodebuild`.

### Task 4: MLX docs and live verification

**Files:**
- Create:
  - `docs/adr/0005-open-answer-model-through-anylanguagemodel-mlx.md`
  - `docs/research/2026-11-29-local-inference-engines.md`: the text of `.superpowers/sdd/2026-12-01-folio-mac-app/inference-engines-survey-2026-11-29.md`, verbatim
- Modify:
  - `README.md`
  - `GLOSSARY.md`
  - `docs/research/2026-11-19-on-device-rag.md` (append)
  - `docs/superpowers/specs/2026-11-19-folio-design.md`: a note pointing to ADR 0005, the "Apple's built-in model writes every Answer" wording, and the tuning log

- [ ] **Step 1: Write ADR 0005.**
  - The decision: ALM with MLX, with Apple's model as the fallback.
  - Consequence: Folio builds and tests with `xcodebuild` (Metal shaders).
  - Considered: llama.cpp, which builds with SwiftPM, and coreai-models, which needs an export step.
  - Downloads happen only at `make` time.
- [ ] **Step 2: Update the README.**
  - Requirements, `make model`, `--model` / `FOLIO_MODEL`.
  - `make build` and `make test` replace `swift build` and `swift test`.
  - The privacy note.
- [ ] **Step 3: Update the glossary.** Add to `GLOSSARY.md`: **Answer model**: the language model that writes Answers. That's the open MLX model when its folder is installed, otherwise Apple's on-device model.
- [ ] **Step 4: Append to the research note.** Add the model-availability findings (Apple's model reported `modelNotReady` from 2026-11-19, and `fm models`) and the ALM/MLX findings from the MLX plan's context.
- [ ] **Step 5: Live run.** Use a throwaway `FOLIO_HOME` (`mktemp -d`) and `FOLIO_MODEL` set to the real model folder, so the user's own Library is never touched.
  - `folio add Packages/Quire/Tests/QuireTests/Fixtures/docs`.
  - `folio ask "How much is the security deposit?"`: expect a streamed Answer containing "2,400", with Sources.
  - `folio ask --deep "@lease summarize the fees"`: expect progress and then a Coverage line.
  - `folio eval Packages/Quire/Tests/QuireTests/Fixtures/golden.jsonl --docs Packages/Quire/Tests/QuireTests/Fixtures/docs --answers`: add its answer metrics as a row in the spec's tuning log.
  - `make local-only`: expect "OK".
  - `make install`, then `~/.local/bin/folio status`: expect the answer model line.
- [ ] **Step 6: Commit:** `docs: ADR 0005, README, glossary and tuning log for the open answer model`.

## Phase B: engine additions

### Task 5: `ThreadStore.delete` and `DocumentInfo.failureReason`

**Files:**
- Modify: `Sources/FolioEngine/ThreadStore.swift`, `Tests/FolioEngineTests/ThreadTests.swift`
- Modify: `Packages/Quire/Sources/Quire/Types.swift` (`DocumentInfo`), `Packages/Quire/Sources/Quire/Store.swift` (`DocumentRow`, the documents query)
- Test: `Packages/Quire/Tests/QuireTests/LibraryTests.swift`

**Interfaces:**
- Produces:
  - `ThreadStore.delete(_ id: UUID) throws`. A missing id is a no-op.
  - `DocumentInfo.failureReason: String?`. The init gains a last parameter, `failureReason: String? = nil`.

- [ ] **Step 1: Write the failing tests.**
  - `deletingAThreadRemovesItFromTheList`: save threads A and B, then `delete(A.id)`. Expect `list().map(\.id) == [B.id]`. Then `delete(A.id)` again, and expect it not to throw.
  - `failedDocumentsKeepTheirReason`: write the bytes `"not a pdf"` to `broken.pdf` in a temp folder and add it. Expect the Document's `status == .failed` and `failureReason` to contain "unreadable PDF". Then open a new `Library` on the same directory, and expect the reason to be still there.
- [ ] **Step 2: Run the tests and confirm they fail.**
  - `swift test --package-path Packages/Quire --filter failedDocumentsKeepTheirReason`.
  - The Folio command with `-only-testing:FolioEngineTests/ThreadTests`.
  - Expect compile failures.
- [ ] **Step 3: Implement.** `delete` removes `<id>.json`. `DocumentRow` gains `error: String?`, read from the `error` column that `setStatus` already writes, and `info(in:)` passes it on.
- [ ] **Step 4: Run the tests and confirm they pass.** Run both suites in full. Expect a pass.
- [ ] **Step 5: Commit:** `feat(engine): delete Threads; keep a failed Document's reason`.

### Task 6: Quire: the text Anchors index into

**Files:**
- Modify: `Packages/Quire/Sources/Quire/Reader.swift`, `Packages/Quire/Sources/Quire/Types.swift`
- Test: `Packages/Quire/Tests/QuireTests/LibraryTests.swift`

**Interfaces:**
- Produces:
  - `extension DocumentInfo { public func sourceText() async throws -> NSAttributedString? }`.
    - It returns `nil` for `.pdf` (use PDFKit's page text).
    - Otherwise it reads the Library copy (`fileURL`) with exactly the importer indexing uses, formatting kept, so `.string`'s UTF-16 offsets are what `Anchor.characters` index.
  - `extension Passage { public static func normalized(_ raw: String) -> String }`, which returns `Splitter.normalize(raw)`.

- [ ] **Step 1: Write the failing test** `sourceTextIsWhatAnchorsIndex`. Using the shared fixture library:
  - For every Document whose kind isn't `.pdf`: `let text = try #require(try await document.sourceText())`.
  - For each of its Passages: `#expect(Passage.normalized(String(decoding: Array(text.string.utf16)[passage.anchor.characters], as: UTF16.self)) == passage.text)`.
  - And `#expect(try await lease.sourceText() == nil)`.
- [ ] **Step 2: Run it and confirm it fails.** `swift test --package-path Packages/Quire --filter sourceTextIsWhatAnchorsIndex`. Expect a compile failure.
- [ ] **Step 3: Implement.**
  - `Reader`'s importer returns `NSAttributedString`. `read` keeps using `.string`, and `sourceText()` uses the attributed string. Plain text and Markdown come back as `NSAttributedString(string:)`.
  - HTML still imports on the main actor.
- [ ] **Step 4: Run the whole Quire suite.** Expect a pass.
- [ ] **Step 5: Commit:** `feat(quire): expose the text Anchors index into, for showing a Passage in place`.

### Task 7: Does the HTML importer touch the network?

**Files:**
- Modify: `docs/adr/0002-nothing-leaves-the-mac.md`, to record the result
- If needed: `Packages/Quire/Sources/Quire/Reader.swift`, plus a test in `LibraryTests.swift`

- [ ] **Step 1: Set up a probe.**
  - `W=$(mktemp -d)`.
  - Serve `$W/www` with `python3 -m http.server 8765 --bind 127.0.0.1 --directory "$W/www" > "$W/server.log" 2>&1 &`.
  - Write `$W/remote.html` containing `<p>Remote probe.</p><img src="http://127.0.0.1:8765/probe.png"><link rel="stylesheet" href="http://127.0.0.1:8765/probe.css">`.
- [ ] **Step 2: Index the probe.** Run `FOLIO_HOME="$W/home" .build/xcode/Build/Products/Debug/folio add "$W/remote.html"`, building Debug first if needed. Indexing and `sourceText()` share one importer, so one probe covers both.
- [ ] **Step 3: Check and clean up.** Run `grep -c 'GET /probe' "$W/server.log"`, then stop the server.
- [ ] **Step 4a: If the count is 0,** append one line to ADR 0002: "Checked 2026-12-01: `NSAttributedString`'s HTML import made no requests for remote `<img>` or stylesheet URLs (local-server probe)."
- [ ] **Step 4b: If the count is above 0:**
  - Add `static func withoutRemoteURLs(_ html: String) -> String` to `Reader`. It removes `src`/`href` attributes whose value starts with `http:` or `https:`. Apply it before the HTML import.
  - Add a failing-then-passing test `htmlImportDropsRemoteURLs` for that function.
  - Re-run the probe and expect 0.
  - Record the fix in ADR 0002.
- [ ] **Step 5: Commit:** `docs: verify HTML import stays local` (or `fix(quire): strip remote URLs before HTML import`).

## Phase C: the app

### Task 8: App skeleton: Xcode project, `AppModel`, and MLX inside the app

**Files:**
- Create:
  - `App/Folio.xcodeproj/project.pbxproj`
  - `App/Folio.xcodeproj/xcshareddata/xcschemes/Folio.xcscheme`
  - `App/Folio/FolioApp.swift`, `App/Folio/AppModel.swift`
  - `App/FolioTests/TestSupport.swift`, `App/FolioTests/AppModelTests.swift`
- Modify: `Makefile` (`app` target; `test` also runs the app tests), `.gitignore` (add `*.xcworkspace/xcuserdata/`)

**Interfaces:**
- Consumes: `answerModel(directory:)` (Task 2).
- Produces:
```swift
typealias Thread = FolioEngine.Thread

@MainActor @Observable final class AppModel {
    let home: URL
    let library: Library            // home/library
    let store: ThreadStore          // home/threads
    let answerer: Answerer
    private(set) var documents: [DocumentInfo]
    private(set) var threads: [Thread]
    private(set) var availability: ModelAvailability?
    init(home: URL, model: any LanguageModelPort) throws
    static func live() throws -> AppModel  // home: $FOLIO_HOME or Application Support/Folio; model: answerModel(directory: $FOLIO_MODEL or home/model)
    func refresh() async                    // reloads documents, threads and availability
}
```
- `TestSupport.swift` provides:
  - `ScriptedLanguageModel`, copied from `Tests/FolioEngineTests/TestSupport.swift`.
  - `PendingLanguageModel`: available, and its stream never yields or finishes until cancelled.
  - `Fixtures.docs`: `Packages/Quire/Tests/QuireTests/Fixtures/docs`, resolved from `#filePath`.
  - `Fixtures.home() async throws -> URL`: a fresh temp home whose `library/` is a copy of a fixtures Library indexed once per test process.
  - `waitUntil(_ condition: @MainActor () -> Bool, timeout: Duration = .seconds(30)) async throws`.

- [ ] **Step 1: Create the Xcode project.** Write `project.pbxproj` by hand:
  - `objectVersion = 77`, with file-system-synchronized root groups for `Folio` and `FolioTests`.
  - App target `Folio`. Unit-test target `FolioTests`, hosted by `Folio.app` (`TEST_HOST`, `BUNDLE_LOADER`).
  - `XCLocalSwiftPackageReference` entries `..` and `../Packages/Quire`, with products `FolioEngine` and `Quire`.
  - Build settings: `MACOSX_DEPLOYMENT_TARGET = 27.0`, `SWIFT_VERSION = 6.0`, `PRODUCT_BUNDLE_IDENTIFIER = local.folio.Folio` (tests: `local.folio.FolioTests`), `GENERATE_INFOPLIST_FILE = YES`, `CODE_SIGN_IDENTITY = "-"`, `ENABLE_APP_SANDBOX = NO`.
  - A shared scheme `Folio` that builds `Folio`, tests `FolioTests` and launches `Folio`.
  - Check: `xcodebuild -list -project App/Folio.xcodeproj` lists both targets and the scheme.
- [ ] **Step 2: Write the failing tests.**
  - `opensTheSharedHome`: `AppModel(home: temp, model: ScriptedLanguageModel(reply: "x"))`. Expect `temp/library/library.sqlite` to exist and `documents`, `threads` to be empty after `refresh()`.
  - `openModelRunsInsideTheApp`: gated like Task 2's suite. `answerModel(directory: folder)` reports `.available(contextSize: 8192)`, and a 16-token stream ends non-empty. The test bundle is hosted in `Folio.app`, so this proves MLX's metallib loads there.
- [ ] **Step 3: Run and confirm they fail.** Run the app test command. Expect a compile failure: no `AppModel`.
- [ ] **Step 4: Implement `AppModel`.**
  - `FolioApp` has `@State private var model = Result { try AppModel.live() }`. On failure, both windows show a `ContentUnavailableView` with the error.
  - Scenes:
    - `WindowGroup` with a placeholder `NavigationSplitView`. The sidebar is empty. The detail shows `ContentUnavailableView("Add documents to start", …)` with an "Open Library" button (`openWindow(id: "library")`).
    - `Window("Library", id: "library")` with a placeholder, plus `.keyboardShortcut("l", modifiers: [.command, .shift])`.
  - `.commands { SidebarCommands(); InspectorCommands() }`.
  - `.environment(model)`.
- [ ] **Step 5: Run and confirm they pass.** Run the app tests. Then run `find .build/app/Build/Products -path '*Folio.app*' -name '*.metallib'`, and expect a path.
- [ ] **Step 6: Update the Makefile.** `app` builds the scheme into `.build/app`, and `test` runs the app tests last.
- [ ] **Step 7: Commit:** `feat(app): Xcode project, AppModel, MLX running inside Folio.app`.

### Task 9: The Library window

**Files:**
- Create: `App/Folio/Library/Indexing.swift`, `App/Folio/Library/LibraryWindow.swift`
- Modify: `App/Folio/AppModel.swift`, `App/Folio/FolioApp.swift` (File › Add Documents… ⌘O)
- Test: `App/FolioTests/IndexingTests.swift`

**Interfaces:**
- Consumes: `AppModel` (Task 8), `DocumentInfo.failureReason` (Task 5).
- Produces:
```swift
@MainActor @Observable final class Indexing {
    struct Progress: Equatable { var index: Int; var total: Int; var name: String; var secondsLeft: Int? }
    struct Report: Equatable { var added = 0; var duplicates: [String] = []; var skipped: [String] = []; var failed: [String] = []; var overLimit: Int? = nil }
    private(set) var progress: Progress?   // nil when idle
    private(set) var report: Report?       // the last finished add, until dismissed
    var isRunning: Bool { get }
    func start(_ urls: [URL], in library: Library, then refresh: @escaping @MainActor () async -> Void)
    func stop()
    func dismissReport()
}
extension AppModel {
    var indexing: Indexing { get }                    // a stored property
    var isAdding: Bool { get set }                    // presents the add dialog
    func add(_ urls: [URL])
    func remove(_ ids: Set<DocumentID>) async throws
}
```

- [ ] **Step 1: Write the failing tests**, on a fresh temp home without the shared copy.
  - `addingTheFixturesReportsWhatHappened`: start an add of `Fixtures.docs` and wait until `!isRunning`.
    - Expect `report.added == 9`: every supported file, including the scan.
    - Expect `report.skipped.count == 1`, ending in `notes.xyz`.
    - Expect `duplicates` and `failed` to be empty.
    - Expect `documents` to contain `scanned.pdf` with `status == .noText`.
  - `addingAgainReportsDuplicates`: a second add of the same folder gives `added == 0` and `duplicates.count == 9`.
  - `stoppingEndsTheRun`: `start`, then `stop()`. Expect `!isRunning` and `progress == nil`.
- [ ] **Step 2: Run and confirm they fail.** Run with `-only-testing:FolioTests/IndexingTests`. Expect a compile failure.
- [ ] **Step 3: Implement `Indexing`.**
  - Consume `library.add(urls)` the way `Sources/folio/LibraryCommands.swift` `Add` does.
  - The ETA is `elapsed / (index - 1) * (total - index + 1)` once `index > 1`.
  - `stop()` cancels the consuming task.
  - Call `refresh` after each `.indexed` event and at the end.
- [ ] **Step 4: Wire it into `AppModel`.**
  - `add` starts `indexing`.
  - `remove` calls `library.remove` for each id, then `refresh()`.
  - At launch, if any Document is `.pending`, call `add([])`.
- [ ] **Step 5: Build `LibraryWindow`.**
  - **Table:** `Table(selection:sortOrder:)` with Name, Kind, Pages, Status and Added.
    - Status shows an icon plus text: Ready, Waiting, Indexing (the Document currently in `progress`), "No text (scan?)", or Failed with `failureReason` as selectable text.
  - **Search:** `.searchable`, a case-insensitive "contains" on the display name.
  - **Toolbar:** + sets `isAdding`. − and `.onDeleteCommand` (with `.focusable()`) show a `.confirmationDialog` titled "Remove N documents?", with the destructive button "Remove".
  - **Adding:** `.fileImporter(isPresented: isAdding, allowedContentTypes: [.item], allowsMultipleSelection: true)` with `.fileDialogConfirmationLabel("Add")`, and `.dropDestination(for: URL.self)` on the table.
  - **Progress:** a strip with `ProgressView(value:total:)`, "Indexing 3 of 40 · about 1 min left", and Stop.
  - **Report:** an inline banner ("3 added · 2 already in your Library · 5 skipped") with Dismiss.
  - Add File › Add Documents… ⌘O: `CommandGroup(after: .newItem)`, which calls `openWindow(id: "library")` and sets `isAdding = true`.
- [ ] **Step 6: Run the app tests and confirm they pass.** Build, launch, and drop the fixtures folder on the Library window. Expect progress, then the report.
- [ ] **Step 7: Commit:** `feat(app): Library window: add, index with progress, report, remove`.

### Task 10: Answer state and Answer text (pure)

**Files:**
- Create: `App/Folio/Thread/AnswerState.swift`, `App/Folio/Thread/AnswerText.swift`
- Test: `App/FolioTests/AnswerStateTests.swift`, `App/FolioTests/AnswerTextTests.swift`

**Interfaces:**
- Produces:
```swift
struct AnswerState {
    enum Phase { case searching, reading(batch: Int, of: Int, documents: [String]), writing, notFound, searchOnly(reason: String), refused(reason: String), finished(Turn), failed(String) }
    private(set) var phase: Phase = .searching
    private(set) var text = ""            // the latest .text snapshot
    private(set) var passages: [Hit] = [] // closest or best passages
    mutating func apply(_ event: AnswerEvent)
    mutating func fail(_ error: Error)
    var isReading: Bool { get }           // phase is .reading
    var isWriting: Bool { get }           // phase is .writing
    var isDone: Bool { get }              // .notFound, .searchOnly, .refused, .finished or .failed
}
enum StopAction: Equatable { case requestStopReading, cancel, none
    init(state: AnswerState, mode: Mode) }
/// Inline Markdown kept. When `linked`, each number in a `[n]` or `[n, m]` marker links to `citation:<n>`.
func answerText(_ markdown: String, linked: Bool) -> AttributedString
func citationNumber(_ url: URL) -> Int?
```

- [ ] **Step 1: Write the failing tests.**
  - **AnswerState:**
    - `followsADeepRead`: apply `[.searching, .reading(batch: 1, of: 3, documents: ["a"]), .reading(batch: 2, of: 3, documents: ["b"]), .text("A"), .text("A [1]")]`. Expect `phase` to be `.writing` and `text == "A [1]"`.
    - `keepsClosestPassagesForNotFound`: `.notFound(closest: hits)` gives `phase == .notFound` and `passages == hits`.
    - `searchOnlyCarriesItsReason`.
    - `failingEndsTheAnswer`: `fail(error)` gives `.failed(message)` and `isDone`.
  - **StopAction:**
    - `stopActions`: reading → `.requestStopReading`. Deep while writing → `.none`. Quick while writing → `.cancel`. Searching → `.cancel`. Done → `.none`.
  - **AnswerText:**
    - `linksEachCitedNumber`: `answerText("Rent is due monthly [1, 3]. Late fees apply [2].", linked: true)`. Expect the runs "1", "3" and "2" to link to `citation:1`, `citation:3` and `citation:2`.
    - `streamingTextHasNoLinks`: with `linked: false`, no run has a link and the characters are unchanged.
    - `keepsInlineMarkdown`: "**Fees** apply [2]" has a strongly emphasized run "Fees" and the link `citation:2`.
    - `readsCitationURLs`: `citationNumber(URL(string: "citation:3")!) == 3`, and an `https` URL gives `nil`.
- [ ] **Step 2: Run and confirm they fail.** Run with `-only-testing:FolioTests/AnswerStateTests` and `-only-testing:FolioTests/AnswerTextTests`.
- [ ] **Step 3: Implement.**
  - `answerText` parses with `AttributedString(markdown:options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))`, then links the numbers inside `\[\d+(?:, *\d+)*\]` runs.
- [ ] **Step 4: Run and confirm they pass.**
- [ ] **Step 5: Commit:** `feat(app): Answer state and Answer text with citation links`.

### Task 11: Asking: one Answer at a time, Stop, Tags

**Files:**
- Create: `App/Folio/Thread/Asking.swift`, `App/Folio/Thread/TagResolution.swift`
- Modify: `App/Folio/AppModel.swift`
- Test: `App/FolioTests/AskingTests.swift`, `App/FolioTests/TagResolutionTests.swift`

**Interfaces:**
- Consumes: `AnswerState`, `StopAction` (Task 10), `AppModel` (Task 8).
- Produces:
```swift
@MainActor @Observable final class Asking {
    let threadID: UUID
    let question: String
    let mode: Mode
    private(set) var state: AnswerState
    let stopReading: StopReading
}
extension AppModel {
    var asking: Asking? { get }   // the running or failed Answer (one at a time)
    func ask(_ question: String, tags: Set<DocumentID>, mode: Mode, in thread: Thread,
             stopReading: StopReading = StopReading())  // ignored while a running Answer isn't done; tests pass their own StopReading
    func stop() -> String?        // applies StopAction; returns the Question to put back when it cancelled
}
enum TagProblem: Error, Equatable { case none(String), ambiguous(String, [String])
    var message: String { get } }  // "No document matches “x”." / "“x” matches several documents: a, b. Type more of the name."
enum TagResolution {
    static func resolve(_ names: [String], in documents: [DocumentInfo]) -> Result<Set<DocumentID>, TagProblem>   // uses DocumentMatcher.match
    static func live(_ tags: [DocumentID], in documents: [DocumentInfo]) -> (kept: [DocumentID], dropped: Int)
}
```
- Behaviour of `ask`:
  - It streams `answerer.answer(question, tags: tags, mode: mode, thread: thread, stopReading:)` into `asking.state`.
  - On `.finished(turn)`, it appends the Turn to the Thread, calls `store.save`, replaces or inserts that Thread at the top of `threads`, and sets `asking = nil`.
  - On a thrown error, it calls `state.fail` and keeps `asking`, so the UI can offer Retry.

- [ ] **Step 1: Write the failing tests.**
  - **AskingTests**, using `Fixtures.home()`:
    - `askingSavesTheFinishedTurn`: scripted reply "The deposit is $2,400 [1]." Ask in `Thread()` and wait until `asking == nil`. Expect `store.list().first?.turns.first?.outcome == .answered`, and `threads.count == 1`.
    - `tagsAreSentAsGiven`: asking with `[leaseID]` saves `turn.tags == [leaseID]`. A follow-up with `[]` saves `turn.tags == []`.
    - `onlyOneAnswerRunsAtATime`: with `PendingLanguageModel`, ask in Thread A, then in Thread B. Expect `asking?.threadID == A.id`.
    - `stopInQuickPutsTheQuestionBack`: with `PendingLanguageModel`, ask "Q?" and wait for `.searching`. Expect `stop() == "Q?"`, `asking == nil`, and `store.list()` to be empty.
    - `stopWhileReadingAnswersFromWhatWasRead`:
      - Create `let stop = StopReading()` first, and pass it to `ask(…, stopReading: stop)`.
      - Deep, tagged `[leaseID]`, in a fresh Thread. A fresh Thread makes no rewrite call, so call index 0 is the first reading batch.
      - The scripted model uses a small `contextSize` (try 1200), so lease.pdf needs at least two batches.
      - `respond`: at index 0, call `stop.request()` and reply "- Fee [1]". Otherwise, reply "The lease lists a fee [1]."
      - First `#require(turn.coverage?.totalBatches ?? 0 >= 2)`. Then expect the saved Turn to be `.answered` with `flags.contains(.partial)`.
    - `stopDuringTheLastBatchStillAnswersInFull` (Review Focus 4):
      - The same setup, but with the default `contextSize` (8192), so lease.pdf fits in one batch. Index 0 is then both the first and the last batch.
      - First `#require(turn.coverage?.totalBatches == 1)`. Then expect `.answered` and `!flags.contains(.partial)`.
  - **TagResolutionTests**, with hand-made `DocumentInfo` values:
    - `resolvesQuotedAndAmbiguousNames` (Review Focus 5):
      - `TagParser.parse("Summarize @\"Q3 report.pdf\"").names` resolves to the id of "Q3 report.pdf".
      - `resolve(["Q3"])` with "Q3 report.pdf" and "Q3 summary.md` gives `.failure(.ambiguous("Q3", ["Q3 report.pdf", "Q3 summary.md"]))`.
      - `resolve(["nope"])` gives `.failure(.none("nope"))`.
    - `dropsTagsOfRemovedDocuments` (Review Focus 1): `live([id1, id9], in: [doc1])` gives `(kept: [id1], dropped: 1)`.
- [ ] **Step 2: Run and confirm they fail.** Run with `-only-testing:FolioTests/AskingTests` and `-only-testing:FolioTests/TagResolutionTests`.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run and confirm they pass.**
- [ ] **Step 5: Commit:** `feat(app): ask with Tags, one Answer at a time, Stop`.

### Task 12: Main window: Threads, the conversation, the composer, commands

**Files:**
- Create:
  - `App/Folio/Main/MainWindow.swift`, `ThreadList.swift`, `ThreadView.swift`, `TurnView.swift`, `Composer.swift`, `DocumentPicker.swift`
  - `App/Folio/Source/SourceRef.swift`
  - `App/Folio/Commands.swift`
- Modify: `App/Folio/AppModel.swift`, `App/Folio/FolioApp.swift`
- Test: `App/FolioTests/AppModelTests.swift`

**Interfaces:**
- Consumes: `asking`, `ask`, `stop` and `TagResolution` (Task 11); `answerText`, `citationNumber` (Task 10); `ThreadStore.delete` (Task 5).
- Produces:
```swift
struct SourceRef: Hashable { let documentID: DocumentID; let documentName: String; let anchor: Anchor; let text: String
    init(_ citation: Citation); init(_ passage: Passage) }
extension AppModel {
    func deleteThread(_ id: UUID, undoManager: UndoManager?) throws  // Undo re-saves the Thread
    // refresh() now reloads threads only when the threads/ folder's modification date changed, decoding off the main actor
}
extension FocusedValues { @Entry var newThread: (() -> Void)? = nil }
struct FolioCommands: Commands   // New Thread ⌘N replaces .newItem; keeps Task 9's Add Documents… ⌘O
```

- [ ] **Step 1: Write the failing tests.**
  - `deletingAThreadCanBeUndone`: save a Thread and refresh. `deleteThread(id, undoManager: um)` empties `threads`. `um.undo()` brings it back in `store.list()` and, after `refresh()`, in `threads`.
  - `threadsSavedElsewhereAppearOnRefresh`: save a Thread through a second `ThreadStore` on the same folder (as the CLI would). After `refresh()`, `threads` contains it.
- [ ] **Step 2: Run and confirm they fail.**
- [ ] **Step 3: Implement the model parts.** That's `deleteThread`, and the folder-date check in `refresh()`.
- [ ] **Step 4: Build the views**, using the SwiftUI actions in the spec's table.
  - **`MainWindow`:**
    - `NavigationSplitView` with `ThreadList` and `ThreadView`.
    - `@SceneStorage("selectedThread")` holds the selected id. A new Thread is a per-window draft `Thread()` until its first Turn saves.
    - Publish `.focusedSceneValue(\.newThread, …)`.
    - Refresh on `scenePhase == .active`.
    - The toolbar has New Thread and Library (`openWindow`).
  - **`ThreadList`:** `List(selection:)`, newest first, showing the title and a relative date. `.onDeleteCommand` and the context menu Delete call `deleteThread(id, undoManager:)`.
  - **`ThreadView`:**
    - A `LazyVStack` of `TurnView`, plus the running `asking` when its `threadID` matches.
    - The availability banner when `availability` is `.unavailable`. The copy is from the spec, with the reason mapped like `AnswerPrinter.availabilityHint`.
    - `ContentUnavailableView` for an empty Library or a new Thread.
  - **`TurnView`:**
    - The Question.
    - The Answer as `Text(answerText(turn.answer, linked: true))`, with `.environment(\.openURL, OpenURLAction { … })` mapping `citationNumber` to that Turn's `Citation`.
    - Sources rows as full-width Buttons.
    - Flags: ⚠ uncited with Closest passages, Partial, the whole-document tip, Coverage, and seconds.
    - Not Found, search-only, refused and stopped states.
    - Running states: "Searching…", "Reading 3 of 6 · names" with a determinate `ProgressView`, and the streaming text with `linked: false`.
    - Each Turn calls `onSource(SourceRef)`.
  - **`Composer`:**
    - **Chips** start from `TagResolution.live(thread.activeTags, in: documents)`. If anything was dropped, a note says "N tagged documents are no longer in your Library." Each chip has a × with a hit area of at least 24 pt.
    - **The field** is `TextField("Ask a question…", text:, axis: .vertical)` with `.onSubmit`. Typed `@names` are resolved with `TagParser.parse` and `TagResolution.resolve`. A problem's `message` shows inline, and nothing is sent.
    - **The @ button** opens a `.popover` with `DocumentPicker`, a filterable `List(selection:)` of documents.
    - **Mode:** a segmented `Picker`, Quick | Deep.
    - **Ask/Stop:** Stop has `.keyboardShortcut(".", modifiers: .command)`, and the composer has `.onExitCommand`. Stop is disabled when `StopAction` is `.none`. A returned Question goes back into the field.
    - **Prewarm:** when the field gains focus (`@FocusState`), call `app.answerer.prewarm()`.
  - **`FolioCommands`:** `CommandGroup(replacing: .newItem) { Button("New Thread") { newThread?() }.keyboardShortcut("n") }`.
- [ ] **Step 5: Run the app tests and launch.**
  - Run the app tests and expect a pass.
  - Launch, ask a question against the fixtures, and expect it to stream with citation links that become clickable when it finishes.
  - ⌘N starts a new Thread. Delete and then ⌘Z restores it.
- [ ] **Step 6: Commit:** `feat(app): Threads sidebar, conversation and composer`.

### Task 13: The Source inspector

**Files:**
- Create: `App/Folio/Source/SourceLocator.swift`, `SourceView.swift`, `PDFPageView.swift`, `HighlightedTextView.swift`
- Modify: `App/Folio/Main/MainWindow.swift`
- Test: `App/FolioTests/SourceLocatorTests.swift`

**Interfaces:**
- Consumes: `SourceRef` (Task 12), `DocumentInfo.sourceText()` and `Passage.normalized` (Task 6).
- Produces:
```swift
enum SourceLocation { case pdf(url: URL, page: Int, range: NSRange), text(NSAttributedString, range: NSRange), changed(quote: String), missing(quote: String) }
enum SourceLocator { static func locate(_ ref: SourceRef, in documents: [DocumentInfo]) async -> SourceLocation }
```
- **The rule:**
  - An unknown `documentID` gives `.missing`.
  - Otherwise, take the text at `anchor.characters`: from the PDF page's `string` (the page is `anchor.page`), or from `sourceText()`.
  - It must be in bounds, and `Passage.normalized` of it must equal `ref.text`. If not, the result is `.changed`.

- [ ] **Step 1: Write the failing tests**, using the shared fixture Library.
  - `pdfCitationsPointAtTheirPassage`: the first Passage of lease.pdf gives `.pdf(url: lease.fileURL, page: passage.anchor.page!, range: NSRange(passage.anchor.characters))`.
  - `docxCitationsPointAtTheirPassage`: a Passage of quarterly-report.docx gives `.text(attr, range)`, and `Passage.normalized((attr.string as NSString).substring(with: range)) == passage.text`.
  - `aChangedDocumentIsReportedNotHighlighted` (Review Focus 3): lease's id and anchor with the text "Something else entirely" give `.changed(quote: "Something else entirely")`.
  - `aRemovedDocumentShowsTheSavedQuote`: `DocumentID(999_999)` gives `.missing(quote: ref.text)`.
- [ ] **Step 2: Run and confirm they fail.** Run with `-only-testing:FolioTests/SourceLocatorTests`.
- [ ] **Step 3: Implement `SourceLocator`.**
- [ ] **Step 4: Build the views.**
  - **`PDFPageView`** (`NSViewRepresentable`, `PDFView`): `go(to:)` the page, then set and highlight `page.selection(for: range)`.
  - **`HighlightedTextView`** (`NSViewRepresentable`): build with `NSTextView.scrollableTextView()`. It's read-only. Set the text only when the ref changes. Add a background highlight over the range, then `scrollRangeToVisible` and `showFindIndicator(for:)`.
  - **`SourceView`:** a header with the name and page, the location view or the quote plus its note, and an Open button that calls `openURL(document.fileURL)`.
  - **`MainWindow`:** `.inspector(isPresented:)` with `.inspectorColumnWidth(min: 320, ideal: 420, max: 720)`. Clicking a Source opens it.
- [ ] **Step 5: Run the tests and check by hand.**
  - Run the app tests and expect a pass.
  - Launch, click `[1]` on a lease Answer, and expect page N with the Passage highlighted.
- [ ] **Step 6: Commit:** `feat(app): Source inspector highlights the cited Passage`.

### Task 14: Docs and final checks

**Files:**
- Create: `docs/adr/0006-mac-app-is-a-standard-xcode-app.md`
- Modify:
  - `README.md` ("Mac app" section: `make app`, the shared data folder, `make model`)
  - `docs/superpowers/specs/2026-11-19-folio-design.md` (a "Later" pointer to the 2026-12-01 design)
  - `Makefile` (`local-only` also greps `App/`)

- [ ] **Step 1: Write ADR 0006.** A standard Xcode app over the packages, no sandbox, sharing the CLI's data folder, SwiftUI first with two AppKit views.
- [ ] **Step 2: Update the README and the old spec pointer.**
- [ ] **Step 3: Run `make test`.** Expect every suite to pass: Quire, Folio and the app.
- [ ] **Step 4: Run `make local-only`.** Expect "OK" with `App/` included in the grep.
- [ ] **Step 5: Commit:** `docs: ADR 0006 and README for the Mac app`.
- [ ] **Step 6: Hands-on run (the controller, not a subagent, because it needs the UI).**
  - Run `make app`.
  - Launch `Folio.app` with a throwaway `FOLIO_HOME` holding the indexed fixtures, and `FOLIO_MODEL` set to the real model folder.
  - Walk through the spec's "Manual run" list.
  - Then launch the app's binary under `sandbox-exec -p '(version 1)(allow default)(deny network*)'` and ask one Question. Expect an Answer.
  - Record each result in the ledger.
