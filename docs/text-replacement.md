# Text Replacement

Automatic render-time text replacement transforms article prose in the reader WebView without mutating stored HTML or persisting SQLite `Annotation` rows. All matching runs ephemerally at render time and reverts cleanly before annotation anchoring or manual text edits.

## Architecture and File Map

- **Core engine (`Modules/AnnotationsKit/Sources/AnnotationsKit/`)**:
  - `TextReplacementRuleTable.swift`: `TextReplacementRule`, `TextReplacementRuleTable`, `TextReplacementRuleEngine` (word-boundary lookaround matching `(?<!\w)` / `(?!\w)` so parenthesized tokens such as `(Y/N)` match in prose; table order resolves overlapping matches).
  - `TextReplacementPerWorkOverride.swift`: `[bookKey: TextReplacementRuleTable]` plus backward-compatible `titlesByBookKey: [String: String]` cache, `allBookKeys`, `setTable(_:forBookKey:title:)`, and `mergedRules(forBookKey:globalReaderInsert:globalCustom:)`.
  - `TextReplacementQuoteConversion.swift`: `TextReplacementQuoteStyle` (`.original`, `.double`, `.single`) and balanced-pair quote normalizer for both straight (`'...'` <-> `"..."`) and curly (`‘...’` <-> `“...”`) dialogue quotes, preserving contractions, possessives, leading elisions, and unpaired inch marks while swapping nested quotes when converting double to single.
- **Defaults and persistence (`iOS/`)**:
  - `AppDefaults.swift` and `AppDefaults+TextReplacement.swift`: `TextReplacementMode` (`.off`, `.perWork`, `.allWorks`), `textReplacementQuoteStyle`, `textReplacementEnabledBookKeys`, `textReplacementDisabledBookKeys` (frozen key), `textReplacementPerWorkOverride`, `textReplacementReaderInsertTable`, and `textReplacementCustomTable`. All text-replacement setters post `.textReplacementSettingsDidChange`.
- **Reader orchestration (`iOS/Article/`)**:
  - `ReaderAnnotationCoordinator.swift`: idempotent revert-first `applyTextReplacementRulesIfNeeded(showBanner:)` and `reapplyTextReplacementRulesForSettingsChange()`.
  - `ArticleViewController.swift`: observes `.textReplacementSettingsDidChange` for live WebView re-application, presents the work sheet (`presentTextReplacementWorkSheet(_:)`), and shows the summary banner (`presentTextReplacementSummaryBanner(replacementCount:)`).
  - `ArticleToolbarController.swift`: keeps the Text Replacement toolbar/overflow item always enabled when an article is open, using monochrome system icons (`text.badge.checkmark` / `text.badge.xmark`).
  - `PreloadedWebView.swift` & `WebViewController.swift`: adds a `"Replace..."` action to the native text-selection callout menu when `textReplacementMode != .off`, opening `TextReplacementRuleEditorSheet` with a `This Work` / `Global Custom` scope picker.
- **SwiftUI menus (`iOS/Article/TextReplacement/`)**:
  - `TextReplacementRuleRow.swift`: read-only `Find -> Replace` row and `TextReplacementRuleEditorSheet` with explicit `Cancel` and `Save` toolbar buttons.
  - `TextReplacementWorkSheetView.swift`: per-work reader sheet with an `Enabled` toggle, per-work `Rules` section, and a `Global Settings` link showing the active mode (`Off` / `Per Work` / `All Works`).
  - `TextReplacementSettingsView.swift`: global settings screen with the 3-way `Mode` picker (`Off` / `Per Work` / `All Works`), `Quotes` picker (`Original` / `"Double"` / `'Single'`), `Work Overrides` disclosure row with count badge, `Reader-Insert` rules, and `Custom Rules`.
  - `TextReplacementWorkOverridesListView.swift` and `TextReplacementPerWorkOverrideView.swift`: list and detail editor for works with active overrides or per-work rules.

## Global Mode and Per-Work State

`TextReplacementMode` (`AppDefaults.Key.textReplacementMode`) controls how automatic replacement applies across works, with a legacy fallback reading `textReplacementApplyAutomatically` (`.allWorks` when `true`, `.off` when `false`):

- `.off`: disabled everywhere. The per-work `Enabled` switch in `TextReplacementWorkSheetView` is disabled and off.
- `.perWork`: off by default. Flipping `Enabled` on for a work adds its `bookKey` to `textReplacementEnabledBookKeys`.
- `.allWorks`: on by default. Flipping `Enabled` off for a work adds its `bookKey` to `textReplacementDisabledBookKeys`.

`AppDefaults.shared.textReplacementOverriddenBookKeys` returns the sorted union of `textReplacementPerWorkOverride.allBookKeys` and only the active mode's override set (`textReplacementDisabledBookKeys` in `.allWorks`, `textReplacementEnabledBookKeys` in `.perWork`, empty in `.off`), preventing stale ghost rows when switching modes.

Saving a new per-work rule (from the work sheet, the per-work override editor, or the reader selection `"Replace..."` menu) automatically enables text replacement for that work when the global mode is `.perWork` or `.allWorks`.

## Interaction with Annotations and Manual Edits

- **Precedence**: Manual one-off text edits always win over automatic rules. `Shared/Article Rendering/annotations.js` marks manual edit wrappers (`mark.nnw-highlight` and `span.nnw-edit-only` created from edit annotations) with `data-text-edit="1"`. `applyEphemeralReplacementsEncoded` skips any range inside `[data-text-edit='1']` while still allowing ephemeral replacement inside plain highlight `<mark>` spans.
- **Canonical offset isolation**: `revertEphemeralReplacements` restores all `[data-ephemeral-replacement='1']` spans to their `data-original-text` before `renderAnnotations`, `computeTextEditPlanEncoded`, and `computeRevertPlanEncoded`, and `ReaderAnnotationCoordinator` re-applies rules afterward.
- **Whole-span selection snapping**: In `annotations.js`, `mapLocalOffsetToCanonical` and `addHighlightFromSelection` snap partial selections that start or end strictly inside an ephemeral replacement span to the whole span's canonical boundaries so highlights never split replaced text.
- **Common typo fixes removed**: The legacy shipped typo table (`defaultTypoTable`, `textReplacementTypoFixesEnabled`, `textReplacementTypoTable`) has been removed; custom word corrections belong in `Custom Rules` or manual one-off edits.
