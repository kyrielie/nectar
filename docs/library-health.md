# Library Health & Update Feedback

## Implemented Passes (1–7)

1. **Pass 1 — Honest Update-Check Feedback** (`AO3ChapterFetcher`, `AO3UpdateCheckOutcome`, `AO3UpdateCheckMessaging`, `UpdateCheckBanner`):
   - Every manual single-work check posts `.ao3UpdateCheckDidFinish` with `AO3UpdateCheckOutcome` (`.newChapters(Int)`, `.upToDate`, `.refreshed`, `.heldForReview`, `.failed(String, workMissing: Bool)`).
   - Synchronous rejections (`checkForUpdatesWithResult`) return `AO3UpdateCheckStart` (`.started`, `.inFlight`, `.throttled`, `.anthologyUnsupported`, `.noWorkID`, `.pendingUpdate`, `.updatesDisabled`) with immediate user-facing messaging.
   - `inFlightArticleIDs` prevents duplicate concurrent checks on the same `articleID`.

2. **Pass 2 — Library Cleanup Report** (`ArticlesDatabase.fetchLibraryCleanupReport`, `LibraryCleanupViewModel`, `LibraryCleanupView`):
   - Settings → Troubleshooting → **Library Cleanup**.
   - Surfaces cross-shelf duplicate `bookKey` count, series anthologies (`ao3-series:` / `calibre-series:`), and unfetchable works (noting Ambrosia works may still have local EPUB text intact). Under Schema v6 (`PRIMARY KEY (feedID, workID)` on `shelfMemberships`), same-shelf duplicates cannot exist, so `defaultDeduplicateShelf` is a no-op.

3. **Pass 3 — Ambrosia Regression Activity Log** (`AO3ChapterFetcher.finishSuccessfulFetch`):
   - Logs an explicit `"Ambrosia item hit regression guard: ..."` Activity Log message when `AO3FetchPolicy.detectRegression` holds an Ambrosia work's incoming AO3 fetch for review.

4. **Pass 4 — Stalled Works Mode in Dinosaurs** (`ArticlesDatabase.fetchStalledWorks`, `DinosaursViewModel`, `DinosaursView`):
   - Segmented `Mode` (`Shelves` | `Stalled Works`) with 12 / 24 / 36-month thresholds (default 24) in `Stalled Works`.
   - Queries incomplete individual works (`isComplete = 0`, excluding `ao3-series:` / `calibre-series:`, grouped one row per `bookKey`, `coalesce(dateModified, datePublished)` with no `dateArrived` fallback).
   - 100% local until the user taps **Check for Updates** on a row; also supports **Open Work** and **Copy AO3 Link**.

5. **Pass 5 — Missing-Work Presentation** (`ArticleAttentionInfo.isAmbrosiaItem`, `AO3WorksNeedingAttentionViewModel`, `AO3WorksNeedingAttentionView`):
   - Shows `"Removed from AO3; your local Ambrosia copy is intact."` when `isAmbrosiaItem && state == .notFound`.
   - Adds **Export EPUB** (`EPUB3Generator.generateEPUB`) and a Clear Stored Content confirmation alert.

6. **Pass 6 — Search-Index Hygiene on Cleanup** (`ArticlesTable.invalidateSearchIndex`):
   - Manage Storage's Clear Content (single, orphaned, read-unprotected, size-threshold) removes the cleared works' body text from full-text search in the same transaction and re-indexes them (title only) afterward. Accepting a pending update from Works Needing Attention re-indexes the accepted body. See `database.md` (Full-text search).

7. **Pass 7 — Up-to-Date Checks Clear Attention Flags** (`AO3ChapterFetcher.downloadWithUpdateGate`, `AO3FetchPolicy.hasNewerModifiedDate`):
   - The `.upToDate` branch clears `ao3ConfirmedMissingAt` always, and `wordCountRegressionFlaggedAt` only when no pending update is stored, so a work whose flag cause has passed stops showing in Works Needing Attention.
   - A row with no stored `dateModified` now counts a fetched modified date as newer when it is later than the stored `datePublished`, so an edited Ambrosia-imported work is no longer reported up to date.


## Schema v6 Health Queries (Plan 2)
- `fetchStalledWorks` applies `TagIgnoreEvaluator.visibleArticlePredicateSQL` so hidden/ignored works are excluded.
- `fetchLibraryCleanupReport` excludes `workID LIKE 'series-placeholder-%'` from `unfetchableRows`.

## Schema v7 Storage & Shelf Inspector Queries
- Storage accounting (`fetchArticleStorageInfo`, `fetchTotalStoredContentSize`, `fetchStorageBreakdown`, `fetchAO3WorksNeedingAttention`, `fetchLibraryCleanupReport`) reads `workContent.contentBytes` and `workContent.pendingUpdateBytes` instead of scanning `works` BLOB payloads.
- `clearContentHTML` (single-work and bulk) updates or deletes `workContent` rows while keeping pending-update payloads intact and invalidating FTS5 entries.
- `ShelfInspectorViewModel` uses lightweight SQL `fetchWorkCountAsync(feedID:)` (`COUNT(*)`) and `hasTouchedWorksAsync(feedID:)` (`EXISTS(...)`) instead of hydrating all articles in a shelf.

## Library Cleanup UI & Health Views

- `LibraryCleanupView` / `LibraryCleanupViewModel` present orphaned works under the **Unshelved Works** label (including the shelf link, count, and **Clear Stored Text for Unshelved Works** action).
- A **Library Health** section inside `LibraryCleanupView` links to two dedicated views in `iOS/Settings/LibraryHealthViews.swift`:
  - `StaleWIPsView` (`StaleWIPsViewModel`): age filters (`StaleWIPAgeFilter`: All / `> 6m` / `> 1y` / `> 2y`) and date basis toggle (`StaleWIPDateBasis`: `ao3Updated` / `dateAdded`).
  - `SeriesGapsView` (`SeriesGapsViewModel`): surfaces incomplete AO3 series collections (`SeriesGapEntry`).
