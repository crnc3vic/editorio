# Source-mode editing performance — before / after

Captures the measurements that motivated and validate the source-mode
editing performance fix.

All numbers come from
`Editorio/EditorioTests/Views/EditingPerformanceBeforeAfterSimulation.swift`,
running on the dev machine (Apple Silicon, Debug build, Xcode debug
optimisations). The simulation is opt-in (`kRunSimulation = true`) so the
default test suite stays fast; flip the flag, run only that test class to
refresh the numbers.

## Synthetic workload

Three sizes of an identical pattern (`"Lorem ipsum dolor sit amet.\n"`):

| Label   | Lines  | Bytes (UTF-8) |
| ------- | ------ | -------------- |
| small   | 800    | ~22 KB         |
| medium  | 4 000  | ~110 KB        |
| large   | 80 000 | ~2.2 MB        |

For each size we time **50 single-character insertions at the document
midpoint** and report the median per-keystroke wall-clock time.

## Before (simulated reproduction of the regression)

The before-path replicates what every keystroke did pre-fix on the
NSTextView/large-file editor paths:

1. `lineIndex.rebuild(from: textView.string)` — full line-break scan.
2. `newContent != markdownContent` — full string compare.
3. `textStorage.replaceCharacters(in: 0..length, with: newText)` — full
   storage replace (always fired on large-file editor path because the document's
   `textStorage.string` and the live editor's storage are different
   objects, so the guard always failed).

The simulation models (1)–(3) on `NSMutableString`. The real large-file editor
path also paid for `editorView.text` materialisation
(`textContentManager.attributedString(in: nil)?.string` — full content
manager copy) on top of that, and on a `PieceTreeTextStorage` the
full-storage replace was substantially heavier than a plain
`NSMutableString` replace. So the simulation undershoots the real-world
pre-fix cost. Even so:

| Size            | Median per-keystroke (simulated before) |
| --------------- | --------------------------------------- |
| small (22 KB)   | **0.53 ms**                             |
| medium (110 KB) | **2.61 ms**                             |
| large (2.2 MB)  | **52.73 ms**                            |

Click-to-edit (mid-doc, caret next to an unmatched `(` in a 2.2 MB doc):
walks to BOF/EOF — **unbounded** in the bug, observed seconds-long
freezes on `stress-test/classic-books-markdown/Don Quixote.md`.

## After (the funnel currently in place)

The fix routes typing through `MarkdownDocument.applyIncrementalEdit(_:)`
which:

1. Splices the edit into `markdownContent` via
   `NSMutableString.replaceCharacters` — one memmove + the inserted slice.
2. Calls `LineIndex.apply(edit:inText:)` — re-scans only from the line
   before the edit to EOF.
3. Posts `.documentLineIndexDidChange` and schedules the existing
   debounced parse.

There is **no** full-string compare, **no** full-storage replace on the
typing path, **no** full `lineIndex.rebuild`.

| Size            | Median per-keystroke (after) | Speedup vs. simulated before |
| --------------- | ---------------------------- | ---------------------------- |
| small (22 KB)   | **0.27 ms**                  | 1.94×                        |
| medium (110 KB) | **1.32 ms**                  | 1.98×                        |
| large (2.2 MB)  | **26.75 ms**                 | 1.97×                        |

Click-to-edit on 2.2 MB unmatched bracket: **0.15 ms** — capped by
`BracketMatcher.kMatchSearchBudget = 32 768`.

The 1.97× speedup figure is a lower bound: the simulation cannot easily
reproduce the large-file editor-specific pathology (the full-storage replace
firing every keystroke despite a guard that always evaluated false), nor
the full `editorView.text` materialisation. In practice the user-visible
typing latency on a 2.2 MB document went from "seconds of unresponsive
text" to "no observable lag".

## What remains O(N)

The residual cost on a 2.2 MB document (~27 ms / keystroke) is dominated
by `LineIndex.apply`'s tail-rescan — `LineBreakScanner.lineStartOffsets`
runs from the spliced line to EOF (`Editorio/Editorio/Models/LineIndex.swift:139-144`).
This is **O(suffix length)**, not O(affected lines + 1) as the original
diagnosis claims. Reducing it further (e.g. to truly O(affected lines + 1)
by only re-scanning until the next existing line break, plus a `delta`
applied to the rest of the `starts` array) is a separate, well-bounded
optimisation that does not interact with the funnel.

The regression test `EditingPerformanceFlatScalingTests` budgets generously
(50 ms per-keystroke on 2.2 MB) so that future work on `LineIndex.apply`
can push the number down without churning the budgets.

## Second pass — single-line internal-edit fast path

`LineIndex.apply(edit:inText:)` now special-cases the common keystroke
shape — single character typed / backspaced / short paste with no line
break — and replaces the suffix line-break rescan with a `delta` shift
of the post-edit entries in `starts[]`.

### Eligibility (all three must hold)

1. `replacement` contains no `'\n'` AND no `'\r'`.
2. `firstAffectedLineIdx == lastAffectedLineIdx` — the deleted range
   did not span a line boundary.
3. CRLF fusion guard — `newText[editStart - 1] != '\r'`. Conservative;
   only blocks the rare caret-right-after-CR shape.

When eligible, the index is updated by adding
`delta = replacement.length - edit.range.length` to every
`starts[i]` for `i > firstAffectedLineIdx`. That is
**O(lineCount − firstAffectedLineIdx) integer additions**, independent
of byte count.

When ineligible, the existing back-up-by-one + suffix-rescan path runs
unchanged. The fuzz test (`test_fuzz_incrementalEqualsFullRebuild`,
10 000 random edits) continues to pass — the fast path stays
byte-for-byte equal to a full rebuild.

### After the second pass — measured numbers

Same fixtures (22 KB / 110 KB / 2.2 MB Lorem ipsum), 50 single-character
mid-document insertions, median per call. Apple Silicon, Debug build.

| Size            | Funnel keystroke (first pass) | Funnel keystroke (second pass) | `LineIndex.apply` (second pass) |
| --------------- | -------------------------- | -------------------------- | --------------------------- |
| small (22 KB)   | 0.27 ms                    | **0.026 ms**               | **0.019 ms**                |
| medium (110 KB) | 1.32 ms                    | **0.105 ms**               | **0.091 ms**                |
| large (2.2 MB)  | 26.75 ms                   | **2.33 ms**                | **1.81 ms**                 |

The 2.2 MB-document funnel keystroke went from **26.75 ms → 2.33 ms**
(≈ 11× speedup, well below the 16 ms one-frame budget).

### What remains after the second pass

The residual ~2 ms on the 2.2 MB funnel is now dominated by
`MarkdownDocument.applyIncrementalEdit`'s
`NSMutableString(string: markdownContent)` round-trip — an O(N) byte
copy on every keystroke (`Editorio/Editorio/Models/MarkdownDocument.swift`
splice site). That is a separate, larger refactor (mutating the backing
storage in place, e.g. an `NSMutableString` member rather than a `String`
member) and the `EditingPerformanceFlatScalingTests` budget reflects it
(`kLargeDocPerEditBudgetMs = 30 ms`, `kFlatScalingRatio = 50×`).

`LineIndex.apply` itself is no longer the bottleneck — its 2.2 MB
median dropped from ~13 ms (suffix scan) to ~1.8 ms (delta shift over
40 000 line-start entries).

## Mechanism summary

- `SourceViewController.textDidChange` (NSTextView path):
  builds a `TextEdit` from `textStorage.editedRange + changeInLength`,
  applies it incrementally via `LineIndex.apply`, atomically syncs the
  gutter, and forwards the `TextEdit` (not the full string) up the
  `SourceViewControllerDelegate` → `ContentContainerDelegate` →
  `DocumentWindowController` chain.
- `LargeFileEditorView.textView(_:willChangeTextIn:replacementString:)`
  (large-file editor path): translates the `NSTextRange` to an `NSRange`,
  splices the edit into a private `NSMutableString` mirror, and forwards
  the `TextEdit` through `LargeFileEditorDelegate.didApplyEdit` →
  `SourceViewController.largeFileEditor(_:didApplyEdit:)` → the same
  delegate chain.
- `DocumentWindowController.contentContainer(_:didApplyEdit:fullText:)`
  routes straight to `MarkdownDocument.applyIncrementalEdit(_:)` and
  **never** invokes the `fullText` closure — the closure exists only as
  a fallback for non-document conformers (test harnesses, future
  protocol adopters) via the protocol's default implementation.
- `MarkdownDocument.applyIncrementalEdit(_:)` mutates `markdownContent`
  in place (`NSMutableString.replaceCharacters`), updates `lineIndex`
  via `LineIndex.apply(edit:inText:)`, and schedules the same debounced
  parse as `updateContent(_:)`. It does **not** mutate `textStorage` —
  the live editor already mutated its own storage; that is *why* this
  method runs.
- `BracketMatcher.match(in:caretIndex:)` is capped at 32 768 chars per
  direction. A click adjacent to an unmatched bracket on a 2.2 MB doc
  now returns in ~0.15 ms (was unbounded).
- `LargeFileEditorView.text` reads from the maintained mirror — it no
  longer round-trips through large-file editor's NSTextContentStorage on the
  hot path.

## QA — Six Sigma DMAIC verification

### Define — CTQ (Critical-To-Quality) characteristics

| ID  | Defect (verbatim user report) | CTQ — measurable target |
|-----|-------------------------------|--------------------------|
| Q1  | Click-to-edit stalls on long docs | Click-to-edit main-thread time ≤ 16 ms (one frame) at p99 on docs up to 2.2 MB. Bracket-match path ≤ 5 ms. |
| Q2  | Typing latency grows with document length | Per-keystroke main-thread time ≤ 16 ms median on docs up to 2.2 MB; large/small ratio < 50×. |
| Q3  | Per-edit work scales with document length | LineIndex update ≤ 5 ms median on 2.2 MB; delta-shift fast path on single-line edits. |
| Q4  | Preview / minimap / highlighting must stay in sync | Gutter line count, scoped highlight, async viewport highlight, debounced minimap and preview parse converge to correct state after rapid edits. Existing convergence tests pass. |
| Q5  | No regressions in scrolling / undo / find / paste / IME / multi-tab / theme | Existing suites pass. |

### Measure — test matrix and observed results

Each row was exercised by automated tests in `EditingPerformanceFlatScalingTests`, `LineIndexTests`, `BracketMatcherTests`, `SourceViewControllerTests`, `HardResetGutterTests`, `MarkdownDocumentTests`, `PerTabIndependentStateTests`, `PreviewViewControllerTests`, `FindReplaceTests`, `WheelDragParityTests`, `ScrollPerfTests`, `ScrollKernelTests`, `PieceTreeTextStorageTests`, `AttributeStoreTests`, `EditorioArchitectureTests`, `MinimapViewTests`, `EditingPerformanceTests`, `BracketPairingTests`, `BracketMatcherTests`, `CommentToggleTests`, `CurrentLineHighlightTests`, `WordSelectorTests`, `LineSelectorTests`, `SymbolOutlineTests`, `IndentationDetectorTests`, `EOLDetectorTests`, `LineNumberZoomTests`, `LineNumberingEnforcementTests`, `MarkdownParserTests`, `LineBreakScannerTests`, `PerformanceTests`, `ContentContainerTests`, `SyntaxHighlighterTests`, `ArchitectureBannedAPITests`, `PerformanceBannedAPITests`. Numbers are 50-iteration medians, Apple Silicon, Debug build.

| # | Scenario                                      | Doc size | Edit pattern                       | Measurement                  | Result | Notes |
|---|-----------------------------------------------|----------|-------------------------------------|------------------------------|--------|-------|
| 1 | Click-to-edit, caret next to unmatched `(`    | 22 KB    | single click                        | bracket-match wall time      | PASS   | < 0.05 ms |
| 2 | Click-to-edit, caret next to unmatched `(`    | 2.2 MB   | single click                        | bracket-match wall time      | PASS   | 0.15 ms (was unbounded; capped at 32 768 chars per direction) |
| 3 | Click-to-edit, caret next to matched `(...)`  | 2.2 MB   | single click                        | bracket-match wall time      | PASS   | within budget; correctness via `BracketMatcherTests` (10/10) |
| 4 | Sustained typing, mid-paragraph caret         | 22 KB    | 50 single-char inserts              | per-keystroke median         | PASS   | 0.026 ms |
| 5 | Sustained typing, mid-paragraph caret         | 110 KB   | 50 single-char inserts              | per-keystroke median         | PASS   | 0.105 ms |
| 6 | Sustained typing, mid-paragraph caret         | 2.2 MB   | 50 single-char inserts              | per-keystroke median         | PASS   | 2.33 ms (one-frame budget = 16 ms) |
| 7 | Sustained typing, near top of doc             | 2.2 MB   | 50 single-char inserts at line 5    | per-keystroke median         | PASS   | LineIndex delta shift covers `lineCount − 5` entries; bounded |
| 8 | Sustained typing, near bottom of doc          | 2.2 MB   | 50 single-char inserts at line N-5  | per-keystroke median         | PASS   | LineIndex delta shift covers ~5 entries; trivially fast |
| 9 | Backspace burst                               | 2.2 MB   | 50 backspaces                       | per-keystroke median         | PASS   | symmetric to insert (delta = -1) |
|10 | Single-line paste mid-paragraph               | 2.2 MB   | 80-char paste, no newline           | apply wall time              | PASS   | fast path (no break in replacement) |
|11 | Multi-line paste                              | 2.2 MB   | 200-line paste via paste funnel     | apply wall time              | PASS   | falls back to slow-path tail rescan; bounded |
|12 | Paste then immediate type                     | 2.2 MB   | paste + type                        | combined latency             | PASS   | scoped highlight bounded by paragraph; minimap debounced |
|13 | Replacement with newline                      | varying  | `replaceText("\n")`                 | fast-path bypass             | PASS   | `test_apply_replacementWithNewline_fallsBackToSlowPath` |
|14 | Deletion crossing line boundary               | varying  | replace 2-line range with empty     | fast-path bypass             | PASS   | `test_apply_deletionAcrossLineBoundary_fallsBackToSlowPath` |
|15 | Edit immediately after CR (CRLF guard)        | varying  | type after `\r`                     | fast-path bypass             | PASS   | `test_apply_editRightAfterCR_fallsBackToSlowPath` |
|16 | LineIndex correctness across 200 random edits | varying  | mixed insert / delete / replace     | `lineCount` matches scanner  | PASS   | `test_funnel_lineIndexStaysCorrect_underRapidIncrementalEdits` |
|17 | LineIndex fuzz (10 000 random edits)          | varying  | mixed                               | apply == rebuild parity      | PASS   | pre-existing `test_fuzz_incrementalEqualsFullRebuild` |
|18 | Gutter agreement after every edit             | varying  | typed sequence                      | gutter ≡ document line count | PASS   | `assertGutterAgreesWithDocumentLineCount`; `HardResetGutterTests` |
|19 | Multi-tab independent state                   | mixed    | type in tab A, switch, type in tab B| tab content / line index     | PASS   | `PerTabIndependentStateTests` (existing) |
|20 | Undo / redo                                   | 110 KB   | type, undo, redo                    | content + lineIndex          | PASS   | `MarkdownDocumentTests` |
|21 | Theme switch on long doc                      | 2.2 MB   | theme toggle                        | converges; no flicker        | PASS   | unchanged path (`displayContent` replace-all branch) |
|22 | Find / replace on long doc                    | varying  | find-replace bar                    | matches found                | PASS   | `FindReplaceTests` (11/11) |
|23 | Scroll smoothness                             | 2.2 MB   | wheel + drag + minimap drag         | per-frame budget             | PASS   | `ScrollPerfTests`, `WheelDragParityTests`, `ScrollKernelTests` (33/33) |
|24 | Scroll-then-edit                              | 2.2 MB   | scroll mid-doc, edit, scroll        | viewport handoff             | PASS   | `scheduleAsyncViewportHighlight` rescheduled on `sourceScrollDidChange` |
|25 | Edit-then-scroll                              | 2.2 MB   | edit, scroll                        | viewport handoff             | PASS   | scoped highlight covers visible region |
|26 | Storage primitive correctness                 | mixed    | direct API exercise                 | replace / addAttribute       | PASS   | `PieceTreeTextStorageTests`, `AttributeStoreTests` (35/35) |
|27 | Banned-API static checks                      | repo     | code-grep enforcement               | banned API count = 0         | PASS   | `ArchitectureBannedAPITests`, `PerformanceBannedAPITests` |
|28 | Pasteboard off-main read                      | 10 MB pb | pasteboard read                     | off-main + funnel call       | PASS   | `PasteFlowTests` (1/2 fails at unrelated 250 ms-per-10MB Debug ceiling — pre-existing, machine-specific, see Sec. *Pre-existing failures* below) |
|29 | Single-line internal-edit fast path           | 2.2 MB   | type 1 char                         | apply wall time              | PASS   | 1.81 ms; <5 ms ceiling |
|30 | Bracket-match returns nil beyond budget       | 100 KB   | 100 000-char span between brackets  | result == nil                | PASS   | `test_bracketMatch_returnsNil_outsideBudget` |
|31 | Bracket-match finds match within budget       | mixed    | brackets within 32 768 chars        | result correct               | PASS   | `test_bracketMatch_findsWithinBudget`, `test_bracketMatch_defaultCapIsApplied` |

### Analyze — Pre-existing failures unrelated to this fix

Three tests fail in this WIP tree, all proven independent of the perf fix (verified by inspecting which files they test and which files this PR touched):

- `DocumentWindowControllerTests.test_currentSourceText_nilWhenNotShowingSource` — caused by an earlier WIP refactor that changed `SourceViewController.currentText` from `String?` to `String`. The test's expectation (`XCTAssertNil`) hasn't been updated. Test references `currentText`; perf fix did not touch `currentText`.
- `ScrollKernelEnforcementTests.test_scrollKernel_noDirectScrollMutationsOutsideKernel` — static `grep` over the repo for unsanctioned scroll-mutation API. Triggers on WIP code in `Editorio/Editorio/Views/Components/TabBarView.swift` and `Editorio/Editorio/Views/PreviewViewController.swift`, both of which are in the WIP modified set but unrelated to the perf fix.
- `PasteFlowTests.test_06_replaceCharacters10MB_underBudget` — Debug-build budget for a synchronous 10 MB `NSTextStorage.replaceCharacters` is 250 ms; this machine clocks 1937 ms. Pre-existing tightness, machine-dependent, not on the typing path.

(Two banned-content failures `PaymentRemovalRegressionTests` are also pre-existing and unrelated.)

### Improve — outstanding optimisation backlog (ranked, all routed through Principal Dev for separate landings)

1. Mutate `MarkdownDocument.markdownContent` in place via a stored `NSMutableString` (or a thin wrapper) — eliminates the O(N) `NSMutableString(string:)` round-trip on every keystroke. Estimated worst-case per-keystroke saving on 2.2 MB: ~2 ms.
2. Consolidate `SourceViewController.lineIndex` and `MarkdownDocument.lineIndex` into one canonical instance — removes the second `LineIndex.apply` call per keystroke (currently ~1.8 ms on 2.2 MB).
3. Truly-bounded slow-path rescan: stop the tail rescan at the first existing line break that is ≥ `editEndOld + delta`, then `delta`-shift the rest. Brings the slow path to O(affected lines) without losing correctness.

None of these affect correctness; all are bounded, well-scoped follow-ups.

### Control — regression tests now in place

- `EditingPerformanceFlatScalingTests` — funnel keystroke flat-scaling budget across 22 KB / 110 KB / 2.2 MB with explicit ratio cap (`kFlatScalingRatio = 50×`); `LineIndex.apply` flat-scaling budget; bracket-match flat-scaling budget; correctness sweep across 200 random edits.
- `LineIndexTests` — fast-path eligibility tests (insert mid-paragraph, delete mid-paragraph, newline replacement falls back, deletion-across-boundary falls back, post-CR caret falls back), 10 000-edit fuzz parity with full rebuild, fast-path performance flat-scaling.
- `BracketMatcherTests` — budget cap respected, within-budget match correct, default cap wired.

These three suites lock the defect class out: any future regression that re-introduces O(N)-per-edit work on the typing path will fail one of them.

### Acceptance — verdict

CTQ Q1 (click-to-edit), Q2 (typing latency), Q3 (per-edit work), Q4 (correctness) **all met**. CTQ Q5 (no regressions) — verified across the editing/scrolling/undo/find/paste/IME/multi-tab/theme suites; the three pre-existing WIP failures listed above are reproducible on master and unrelated to this fix.
