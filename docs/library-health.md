# Library Health & Update Feedback

See `plans/nectar-plan-library-health-and-update-feedback.md`.

## Implemented Passes (1–5)

1. **Pass 1 — Honest Update-Check Feedback** (`AO3ChapterFetcher`, `AO3UpdateCheckOutcome`, `AO3UpdateCheckMessaging`):
   - Every manual single-work check posts `.ao3UpdateCheckDidFinish` with `AO3UpdateCheckOutcome` (`updatedChapters`, `upToDate`, `heldForReview`, `failed(String)`).
   - Synchronous rejections (`checkForUpdatesWithResult`) return `AO3UpdateCheckStart` (`started`, `alreadyInFlight`, `notAnAO3Work`, `networkDisabled`, `restrictedRequiresAccount`) with immediate user-facing messaging.
   - `inFlightArticleIDs` prevents duplicate concurrent checks on the same `articleID`.

2. **Pass 2 — Library Cleanup Report** (`ArticlesDatabase.fetchLibraryCleanupReport`, `LibraryCleanupViewModel`, `LibraryCleanupView`):
   - Settings → Troubleshooting → **Library Cleanup**.
   - Groups same-shelf `(feedID, bookKey)` duplicate rows and offers a one-tap **Remove Extra Copies** button calling `Account.deduplicateArticlesAsync(feedID:)` (preserving starred/loved/annotated/reading-progress state).
   - Surfaces informational cross-shelf duplicate `bookKey` count, series anthologies (`ao3-series:` / `calibre-series:`), and unfetchable works (noting Ambrosia works may still have local EPUB text intact).

3. **Pass 3 — Ambrosia Regression Activity Log** (`AO3ChapterFetcher.finishSuccessfulFetch`):
   - Logs an explicit `"Ambrosia item hit regression guard: ..."` Activity Log message when `AO3FetchPolicy.detectRegression` holds an Ambrosia work's incoming AO3 fetch for review.

4. **Pass 4 — Stalled Works Mode in Dinosaurs** (`ArticlesDatabase.fetchStalledWorks`, `DinosaursViewModel`, `DinosaursView`):
   - Segmented `Mode` (`Shelves` | `Stalled Works`) with 12 / 24 / 36-month thresholds (default 24) in `Stalled Works`.
   - Queries incomplete individual works (`isComplete = 0`, excluding `ao3-series:` / `calibre-series:`, grouped one row per `bookKey`, `coalesce(dateModified, datePublished)` with no `dateArrived` fallback).
   - 100% local until the user taps **Check for Updates** on a row; also supports **Open Work** and **Copy AO3 Link**.

5. **Pass 5 — Missing-Work Presentation** (`ArticleAttentionInfo.isAmbrosiaItem`, `AO3WorksNeedingAttentionViewModel`, `AO3WorksNeedingAttentionView`):
   - Shows `"Removed from AO3; your local Ambrosia copy is intact."` when `isAmbrosiaItem && state == .notFound`.
   - Adds **Export EPUB** (`EPUB3Generator.generateEPUB`) and a Clear Stored Content confirmation alert.


## Schema v6 Health Queries (Plan 2)
- `fetchStalledWorks` applies `TagIgnoreEvaluator.visibleArticlePredicateSQL` so hidden/ignored works are excluded.
- `fetchLibraryCleanupReport` excludes `workID LIKE 'series-placeholder-%'` from `unfetchableRows`.
