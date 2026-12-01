# Folio for Mac: design (2026-12-01, revised after the axiom and ponytail review)

## Context
- **The engine is done and tested:**
  - Quire: files in, ranked Passages with exact Anchors out.
  - FolioEngine: cited Quick and Deep Answers, plus Threads with follow-ups and sticky Tags.
  - The `folio` CLI is the daily tool and test bench.
- **The Mac app is its UI**, per the original vision: add documents, ask in plain English, get answers whose citations you can check, all on this Mac.
- **Who it's for:** "someone who wants to research".
- **The handoff** was recovered from session 8ce6d71e.

**Decided by the user in this session:**
- No notes: "a user can only chat with the docs".
- "Keep chat sessions/threads in the sidebar and the documents will have a different home … a new view which opens from a button, use HIG principles to decide."
- "In a new chat you can pick/tag a document … or you can just write a query and the LLM finds relevant docs and answers."
- "A standard Xcode app while CLI, engine, and other components which are independent can be a package."
- "AnyLanguageModel to use MLX."
- "Make SwiftUI based actions", checked with axiom and reviewed for over-engineering with ponytail.

## Goals, non-goals, anti-goals
- **Goals:**
  - Threads in a sidebar: new, follow-ups, and delete with Undo. They're the same Thread files the CLI uses.
  - Asking:
    - A plain question searches every Document.
    - Picking documents with the @ button, or typing `@name`, limits the question to them.
    - Quick or Deep, and Stop.
  - Answers stream. Citations can be clicked once the Answer finishes. Every outcome is shown clearly: Not Found, search-only, refused, uncited, partial.
  - Citations can be checked in place: the inspector shows the cited page with the Passage highlighted.
  - A Library window to add, see, remove and index Documents.
  - Fully usable by keyboard and VoiceOver.
- **Non-goals for v1** (some can come later):
  - Notes and projects.
  - Thread rename, search, date groups, pins or folders.
  - Live @-suggestions while typing.
  - Ask About Selected.
  - Folder grouping in the Library.
  - Dropping files on the main window.
  - Passage search without an answer, and the eval bench. Both stay in the CLI.
  - Saved PDF annotations.
  - Folder watching.
  - OCR.
  - App Sandbox and the Mac App Store.
  - Downloading models from the app.
  - A Settings window.
- **Anti-goals** (each a failure even if everything else works):
  - Any byte leaving the Mac (ADR 0002).
  - An answer shown as sourced when it isn't.
  - A highlight on the wrong text.
  - The app and the CLI corrupting each other's data.
  - The UI freezing while indexing or answering.
  - A finished Answer that isn't saved.

## Constraints
- **There is no agent loop. The harness is FolioEngine's `Answerer`** (ADR 0001), a fixed pipeline:
  1. A Standalone Question rewrite, for follow-ups only.
  2. Quire search with a τ gate. Not Found means no model call.
  3. Evidence packed to the token budget.
  4. One fresh model session per call.
  5. A Citation check.

  The model never chooses what to search and never calls tools. AnyLanguageModel + MLX only replaces the model behind `LanguageModelPort`. The app calls `Answerer.answer(…)` and renders its events.
- macOS 27 on Apple silicon, Swift 6.4, SwiftUI first. AppKit is used only where SwiftUI has no equivalent: `PDFView` and a read-only `NSTextView`.
- Strict concurrency: `Library` is an actor, and Answers arrive as `AsyncThrowingStream<AnswerEvent>`.
- Quire and FolioEngine get only the three small additive changes below, each written test-first.
- MLX needs `xcodebuild` (Metal shaders), which the Xcode app build provides.
- The app shares the CLI's data folder (`~/Library/Application Support/Folio`: `library/`, `threads/`, `model/`) and has no sandbox. SQLite WAL plus the `data_version` reload let both processes use the Library (test `aLibraryOpenElsewhereSeesNewlyAddedDocuments`).

## Approaches considered
- **UX**, in order: one window with a Library item; a chat window plus a Library window; documents first; a research workspace with Documents and Threads in the sidebar; "pick a document to talk to".
  - The user chose **Threads in the sidebar, Documents in their own home**, with optional tagging and a default that searches everything. This matches the engine and `folio chat` exactly.
- **Build:**
  - **A standard Xcode app plus packages (the user's choice).** Views and view models live in the app target. Quire, FolioEngine and the CLI stay Swift packages, linked locally. The cost is that the app's tests copy the roughly 50-line scripted model.
  - A thin shell around a package module was rejected as more structure than needed.
  - A script-built `.app` was rejected because `Bundle.module` looks for resource bundles at the app root, which code signing rejects.

## The design

### SwiftUI actions for every interaction (checked against axiom `axiom-macos`, `axiom-swiftui`)

| Interaction | How |
|---|---|
| Main window | `WindowGroup` (a primary `Window` would quit the app on close), `.commands { SidebarCommands(); InspectorCommands(); … }` |
| New Thread ⌘N | `CommandGroup(replacing: .newItem)` calls an action the window publishes with `.focusedSceneValue`, read with `@FocusedValue` |
| Ask (Return) | `TextField(axis: .vertical)` + `.onSubmit` |
| Stop (⌘. / Esc) | `Button` + `.keyboardShortcut(".", modifiers: .command)`, and `.onExitCommand` on the composer |
| Quick / Deep | `Picker` + `.pickerStyle(.segmented)` |
| Pick documents | an **@** `Button` + `.popover` with a filterable `List(selection:)` |
| Click a citation | `[n]` as `AttributedString` links (for example `citation:3`) + `.environment(\.openURL, OpenURLAction { … })` |
| Source pane | `.inspector(isPresented:)` + `.inspectorColumnWidth(min:ideal:max:)`. `InspectorCommands` gives ⌥⌘I. |
| Open the document | `@Environment(\.openURL)` with the Library copy's file URL |
| Delete a Thread | `List(selection:)` + `.onDeleteCommand`, with Undo via `@Environment(\.undoManager)` (re-save the Thread) |
| Library window ⇧⌘L | `Window("Library", id: "library")` + `.keyboardShortcut("l", modifiers: [.command, .shift])` on the scene. The toolbar button uses `openWindow(id:)`. |
| Add Documents… ⌘O | `CommandGroup(after: .newItem)`: `openWindow(id: "library")` and set the app model's `isAdding` |
| Add (dialog / drop) | `.fileImporter(…, allowsMultipleSelection: true)` (files and folders) + `.fileDialogConfirmationLabel("Add")`; `.dropDestination(for: URL.self)` on the table |
| Remove Documents | `Table(selection:)` + `.focusable()` + `.onDeleteCommand` + `.confirmationDialog` |
| Filter the Library | `.searchable` |
| Empty states | `ContentUnavailableView` |
| Restore the last Thread | `@SceneStorage` (the selected Thread id) |
| Pick up CLI changes | `@Environment(\.scenePhase)` + `.onChange` |
| AppKit, only where needed | `PDFView` and a read-only `NSTextView` (scroll to and highlight a range) via `NSViewRepresentable`. Build the text view with `NSTextView.scrollableTextView()` and compare before setting properties (axiom `appkit-interop.md`). |

**Where state lives** (axiom: no app-wide singleton for window state):
- **App level** (`@State private var app = AppModel()` in the `App`, shared with `.environment`):
  - The `Library`, `ThreadStore` and `Answerer`.
  - The Document list.
  - Indexing progress and the report.
  - `isAdding`.
  - The running Answer: its Thread id, task and latest events.
- **Per window:**
  - The selected Thread (`@SceneStorage`).
  - The composer text, the chips and the mode.
  - The inspector's visibility and the selected Citation.
- **Notes:**
  - Keep `@State` models `private` (Xcode 27's `@State` macro).
  - Add `typealias Thread = FolioEngine.Thread`, as the CLI does (`Sources/folio/Folio.swift:62`).

### Main window
- **Sidebar:** Threads newest first, each showing its title (`Thread.title`) and its date. Delete is available, with Undo.
- **Middle:** the Thread's Turns (the Question, then the Answer area), with the composer pinned at the bottom. The window title is the Thread's title.
- **Composer:**
  - **Chips** above the field show the Thread's active Tags (`thread.activeTags`), each with ×. With none, it says "All documents".
    - Tags whose Document is no longer in the Library are dropped, with one line: "lease.pdf is no longer in your Library."
  - The **@** button opens the picker.
  - **A typed `@name`** is resolved on Ask with `TagParser.parse` and `DocumentMatcher.match`. If no Document matches, or several do, an inline message lists the matches (the CLI's wording) and nothing is sent.
  - **Quick | Deep**, plus **Ask/Stop**.
- **Toolbar:** New Thread and Library. The sidebar and inspector toggles come from the system.
- **Empty states:**
  - No Documents: "Add documents to start", with an "Open Library" button.
  - A new Thread: "Ask anything about your N documents, or use @ to pick some."
- **Answer model unavailable:** an inline banner, never an alert: "No answer model, so Folio shows the best passages instead." It includes the fix (`make model`). Apple's reasons map to `AnswerPrinter.availabilityHint`.

### How a Turn shows each `AnswerEvent` (mirror `Sources/folio/AnswerPrinter.swift`)

| Event | Shown |
|---|---|
| `.searching` | "Searching…" with a spinner |
| `.reading(batch, of, documents)` | "Reading 3 of 6 · lease.pdf, fees.md" with a determinate bar |
| `.text(s)` | The streaming Answer. `s` is cumulative and Citation-safe. `[n]` is styled, and becomes a link when the Answer finishes, because the Citations arrive with `.finished`. |
| `.notFound(closest)` | "Not found in your documents." plus Closest passages |
| `.searchOnly(reason, hits)` | The banner, plus Best passages |
| `.refused(reason, closest)` | The reason, plus Closest passages |
| `.finished(turn)` | The final Answer and Sources (`turn.cited`). Flags: ⚠ uncited with Closest passages, Partial, the whole-document tip, the Coverage line for Deep, and elapsed time. Outcome `.stopped`: "Stopped before anything relevant was read." **Save the Thread.** |
| stream error | An inline error with Retry |

**Stop needs no engine change:**
- **While a Deep Answer is reading** (the latest event is `.reading`): `StopReading.request()`. It answers from what was read, marked Partial, and saves.
- **In Quick, or before reading starts:** cancel the Answer task. Nothing is saved, and the Question goes back into the composer.
- **While Deep is writing** (after its first `.text`): Stop is disabled ("Writing the answer…"). This takes seconds, and it means minutes of reading are never thrown away.

### Asking: wiring to the engine
- **Tags:** pass `tags: Set(chips)`. An empty set means every Document (`Answerer.answer`).
- **One Answer at a time across the app**, because one model is loaded. It keeps running if you switch Threads, and saves when done. Ask is disabled elsewhere while it runs.
- **Call `answerer.prewarm()`** when the composer gets focus.
- **Shared objects:**
  - `home` = `URL.applicationSupportDirectory/Folio`, the CLI's default.
  - `Library(directory: home/library)` and `ThreadStore(directory: home/threads)`.
  - `Answerer(library:model: answerModel(directory: home/model))`. `answerModel` comes from the MLX plan.
- **Refresh when the app becomes active:**
  - Reload the Documents every time (one SQL query).
  - Reload the Threads only if the `threads/` folder's modification date changed. Saves are atomic, so every save or delete changes it. Decode off the main actor, because `ThreadStore.list()` decodes every file in full.

### Checking a Source (the inspector)
- **Opens** when you click a `[n]` link, a Sources row, or a Closest/Best passage row.
- **PDF:** `PDFView` on the Library's copy (`DocumentInfo.fileURL`). Go to `anchor.page`, then select and highlight `page.selection(for: NSRange(anchor.characters))`.
- **Other kinds:**
  - The Library's copy is read with **the same importer Quire used**, through Quire's new helper, so the UTF-16 Anchor ranges line up.
  - It's shown in a read-only `NSTextView`, with `NSRange(anchor.characters)` highlighted and scrolled into view.
- **Before highlighting:**
  - Compare the whitespace-normalised text at the range with `Citation.text`. If they differ, show the saved quote and "This document changed after this answer".
  - If the Document is gone, show the saved quote and "No longer in your Library".
- **Footer:** an Open button that opens the file in its default app (`openURL`).

### The Library window (HIG decision)
- **What it is:** `Window("Library", id:)`, opened by the toolbar button, by ⇧⌘L, or by ⌘O, which also opens the add dialog.
  - It's a window because a sheet would block the chat while a big folder indexes, and a popover is too small and closes when you click away.
- **Toolbar:** Add (+), Remove (−), and a search field.
- **Table:**
  - Columns: Name (the display name, which already shows subfolders), Kind, Pages, Status, Added.
  - Columns sort, and several rows can be selected.
  - Status shows an icon plus text: Ready, Waiting, Indexing, "No text (scan?)", or Failed with its reason in selectable text (`DocumentInfo.failureReason`).
- **Adding:** use +, ⌘O, or drop onto the table. Each calls `library.add(urls)`.
  - **Progress:** one strip, "Indexing 3 of 40 · about 1 min left", with a determinate bar and Stop, which cancels the task. Pending Documents stay pending. The rest of the app stays usable.
  - **After an add:** an inline report that stays until dismissed ("3 added · 2 already in your Library · 5 skipped"), built from `IndexingEvent`. `.overLimit` gives a warning.
- **Remove:** a confirmation, because it deletes the Library's copy and can't be undone. Threads keep their saved quotes.
- **Waiting Documents resume on launch** (`library.add([])`).

### Engine additions (TDD, in the package tests)
- **FolioEngine:** `ThreadStore.delete(_ id: UUID)`.
- **Quire:**
  - One public helper that opens a Document's Library copy exactly as indexing read it, as an `NSAttributedString` whose `.string` is what Anchors index into. `Reader` stays internal, and the builder picks the shape.
  - `DocumentInfo.failureReason: String?`, exposing the error `Store` already saves in `documents.error`. Without it, a failure's reason is lost after relaunch and never shown for Documents the CLI indexed.
- **The approved MLX plan** (local planning file `and-using-matt-pocococks-stateful-turing.md`, its steps copied into `docs/superpowers/plans/2026-12-01-folio-mac-app.md`): `OpenLanguageModel` and `answerModel(directory:)`.

### Project layout and build
- **Layout:**
  - `App/Folio.xcodeproj` with targets **Folio** and **FolioTests**.
  - Sources in `App/Folio/` and `App/FolioTests/`.
  - Local package references to the repo root (`FolioEngine`) and to `Packages/Quire` (`Quire`).
- **Settings:** macOS 27.0, Swift 6 mode, no App Sandbox, "Sign to Run Locally".
- **Makefile:**
  - `app` runs `xcodebuild -project App/Folio.xcodeproj -scheme Folio`.
  - `test` also runs the app tests.
  - `local-only` also greps `App/` for networking APIs.
- **Docs:**
  - ADR `docs/adr/0006-mac-app-is-a-standard-xcode-app.md`: standard Xcode app, no sandbox, shared data folder.
  - A README "Mac app" section.
  - A pointer from the 2026-11-19 spec.

### Edge cases
- **Removed or changed Documents:** handled in the inspector and the chips (above).
- **An unknown or ambiguous `@name`:** an inline message, and nothing is sent.
- **The app and CLI saving the same Thread at once:** the last save wins. Accepted.
- **Both indexing at once:** duplicate work, with the same result. Accepted.
- **Scans:** shown as "No text (scan?)".
- **Over 100k Passages:** a warning.
- **Touch-display Macs (macOS 27):**
  - The chips' × and the toolbar buttons get a hit area of 24–36 pt without changing the layout.
  - Inline `[n]` links stay text-sized, so the full-width Sources rows are the touch targets.
  - Nothing is hover-only (axiom `touch.md`).
- **The HTML importer and the network (unverified, and it already applies to Quire today).**
  - `NSAttributedString`'s HTML import may fetch remote images or CSS.
  - Check it by indexing and showing an HTML file with a remote image, under `sandbox-exec` with networking denied, and look for denied network operations in the sandbox log.
  - If it does fetch, strip remote URLs before importing, in Quire's `Reader` and therefore in the helper.
- **The HTML importer runs on the main thread** (Apple's rule), so a very large HTML file briefly freezes the UI. Accepted for v1.

## My calls (please check)
1. **The Library is its own window**, opened by the toolbar button, ⇧⌘L, or ⌘O (which also opens the add dialog).
2. **The app shares the CLI's data folder** with no sandbox. App and CLI Threads are interchangeable, and the App Store is out of scope.
3. **"AnyLanguageModel to use MLX"** means the approved MLX plan is built **first**, then the app.
4. **Stop:**
   - While Deep is reading, it gives a partial Answer.
   - In Quick, it cancels and puts the Question back.
   - It's disabled while Deep is writing.
   - No engine change.
5. **Tagging uses the @ button or a typed `@name`**, as in the CLI. No live suggestions.
6. **Threads:** newest first, Delete with Undo, and nothing more for now.
7. **`[n]` becomes clickable when the Answer finishes.**
8. **One Answer at a time.** It keeps running if you switch Threads.
9. **The UI uses the glossary's words:** Thread, Tag, Source, Library, Document.
10. **The app's tests copy the scripted model.**

## Left to the builder
- Visual details within the HIG: SF Symbols, spacing, text styles, and a placeholder icon.
- Glass only on system chrome.
- Markdown rendering: parse outside `body`, and give each Turn its own observable object so only the streaming one redraws.
- Pane and window sizes, the bundle id, whether to honour `FOLIO_HOME` (handy for tests), and the copy.
- The `.pbxproj`: hand-written with file-system-synchronized groups, checked with `xcodebuild -list`.
- Confirm that Return in a vertical `TextField` triggers `.onSubmit` on macOS 27. If it doesn't, use `.onKeyPress(.return)`.

## Phases (after approval)
1. Save this design as `docs/superpowers/specs/2026-12-01-folio-mac-app-design.md` and commit it. Then write the step-by-step TDD plan with `superpowers:writing-plans`.
2. **MLX answer model:** the approved plan. Its spike settles whether `xcodebuild` honours the `MLX` trait. If not, stop and report.
3. **Engine additions:** `ThreadStore.delete`, the Quire helper, and `DocumentInfo.failureReason`. Also the HTML network check, plus the fix if needed.
4. **App skeleton:** the Xcode project, targets and packages. It opens the shared home and shows the empty states, and the Library window opens.
   - It must link and run the MLX model inside `Folio.app`. If the trait or the metallib doesn't carry over, stop and report.
5. **Library window.**
6. **Threads and asking.**
7. **Source inspector.**
8. **Accessibility, the availability banner, restoring the last Thread, and docs.**
9. **Verify,** run `/code-review`, and commit.

## Verification
- **Tests:**
  - Quire with `swift test`.
  - FolioEngine with `xcodebuild test`.
  - The app with `xcodebuild test -project App/Folio.xcodeproj -scheme Folio`. Its view-model tests use a real Quire Library on the fixtures plus the scripted model, and cover:
    - each `AnswerEvent` → Turn state
    - save after `.finished`
    - sticky versus cleared Tags
    - a removed Document's Tag being dropped
    - `@name` errors
    - Stop while reading → Partial and saved
    - Stop in Quick → nothing saved and the Question restored
    - highlights matching `Citation.text` for the PDF and DOCX fixtures, and changed-Document detection
    - add events → progress and report
    - Threads reloading only when the folder changed
- **Manual run:**
  1. Open the Library (⇧⌘L) and drop `Packages/Quire/Tests/QuireTests/Fixtures/docs` on it. Expect progress, "notes.xyz skipped", and scanned.pdf shown as "No text".
  2. Ask "How much is the security deposit?" and expect a streamed Answer.
  3. Click `[n]` and expect lease.pdf with the page highlighted in the inspector.
  4. Ask the follow-up "when is it returned?".
  5. Pick warranty.doc with @, then type `@lease`.
  6. Deep "summarize @lease", then Stop while reading, and expect a partial Answer.
  7. Delete a Thread, then Undo.
  8. Remove lease.pdf, reopen the lease Thread, and expect the "no longer in your Library" note.
  9. Relaunch and expect the last Thread to be restored.
  10. Check that `folio threads` lists the app's Threads and that `folio chat --resume last` continues one.
- **Offline:** `make local-only` passes. The app binary, run under `sandbox-exec` with networking denied, still answers.
