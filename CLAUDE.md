# Nectar engineering guide

Nectar is a private iOS fork of NetNewsWire, repointed at "Ambrosia" — a
JSON Feed–based backend that extends the JSON Feed 1.1 spec with an
`_ambrosia` object carrying fic-reader/book metadata (word count,
chapters, fandom, rating/warnings, series, book identity), plus a
paginated SQLite transfer route for large-collection sync. `nectar-
architecture.md` (repo root) no longer exists as a single file — its
content has been split into the topic docs below, each scoped to what an
engineer needs for one system. **Read only the doc(s) relevant to your
task**, not this whole index cover-to-cover.

## Read this first if you're fixing something in...

- **Feed parsing / JSON Feed / `_ambrosia` extension** → `module-layout.md`, `ambrosia-feed.md`
- **Annotations (highlights + notes), anchor resolution, the annotations toolbar/settings UI** → `annotations.md`
- **Text Replacement (3-way global mode, per-work overrides, bidirectional quote normalization, live reader sync, JS edit/selection guardrails)** -> `text-replacement.md`
- **AO3 RSS/Atom subscription (the feed itself)** → `ao3-direct-feed-ingestion.md`, `ao3-feeds.md`
- **AO3 search-results pagination, "Load more", or fetching a specific page number** → `ao3-arbitrary-page-fetch.md`, `ao3-integration.md`
- **Add Links / Smart Add sheet (link triage, in-sheet metadata resolution, over-limit URL block, live shelf subscription, manual shelf import)** → `smart-add-sheet.md`
- **AO3 HTML extraction internals** (summary/work-page/series parsing) → `ao3-feeds.md`
- **AO3 login/session, kudos-on-like, the in-app AO3 browser** → `ao3-authenticated-reading.md`
- **AO3 networking/session layer generally** → `ao3-integration.md`
- **What counts as an AO3 URL (host lists, work/series id parsing, URL builders, which hosts may receive a cookie, listing-shape classifiers)** → `ao3-link.md`
- **AO3 preface rendering or on-demand chapter fetch in the reader** → `ao3-preface-rendering.md`
- **The AO3 "Works Needing Attention" screen (pending updates, regression flags, works flagged missing; its Retry Now / Review Update / Clear Content / Export EPUB actions)** → `ao3-works-needing-attention.md`
- **Library Health & Update Feedback (Library Cleanup duplicates/anthologies/unfetchable report, Dinosaurs Stalled Works mode, honest AO3 update-check outcomes)** → `library-health.md`
- **Article scroll position / reading progress** → `reading-progress.md`
- **"Same book" identity across feeds/re-imports** (`bookKey`) → `book-identity.md`
- **Feed drag-reorder within a container (sidebar manual ordering)** → `feed-reordering.md`
- **Folder drag-reorder, or folders nested inside folders (up to 3 levels)** → `nested-folders.md` (and `feed-reordering.md` for the shared `OrderedSet` mechanism)
- **A feed's address changing / OPML repoint** → `feed-repointing.md`
- **Refresh not firing, firing too often, or background refresh** → `refresh-throttling.md`
- **Article background/notch color, or webview appearance live-update** → `article-color-pipeline.md`
- **Accent Color / Surface Palette / nav bar tinting (app chrome)** → `app-chrome-palette.md`
- **Badge Colors (timeline rating/category/warning pill tinting)** → `app-chrome-palette.md`
- **Article theme (`.nnwtheme`) system itself** → `theme-system.md`
- **Creating a new theme (start here), required names, bundle checklist** → `creating-a-theme.md`
- **`.nnwtheme` bundle format / authoring reference / theme families** → `nnwtheme-format.md`
- **Why themes need no top padding for the full-screen notch cover, the cleanup record, the leftover-rule lint in `gallery/build.py`** → `theme-fullscreen-audit.md`, `nnwtheme-format.md`
- **Theme color probe/store tests, check matrix, article fixtures, `nnwdump`, regenerating `ThemeColorTable.json`, when to bump the probe version** → `theme-testing.md`
- **Theme mockups, review page, title check, mockup-to-bundle conversion history** → `theme-mockups.md`
- **The theme gallery (`gallery/`), its build pipeline, or the install deep link** → `theme-gallery.md`
- **Landing page (`landing/`), its `site.json` config and optional sections** → `landing-page.md`
- **Full-text / faceted library search, saved searches, or normalized tags** → `database.md`
- **Database schema / SQLite storage layer** → `database.md`
- **Settings screen, any toggle, or "does setting X exist"** → `settings-screen.md` (main screen) **and** `ao3-authenticated-reading.md` (the separate AO3 account screen — easy to miss)
- **Reading Time limits / bedtime lockout / enforcement overlay** → `reading-time.md`
- **Reading Stats (words/time tracking, streaks, annual goals)** → `reading-stats.md`
- **Activity History & Privacy (reading sessions, searches, imports, annotations)** → `activity-history.md`
- **Home Screen & Lock Screen Widgets (`NectarWidgets`, App Group snapshots, pending actions, `nectar://widget/...` deep links)** → `widgets.md`
- **UI vocabulary (Shelf/Chapter/Work/Library) vs. the underlying Feed/Article code vocabulary, or wording for a new user-facing string** → `terminology.md`
- **Full device backup / restore, the Backup settings section, and backup size optimization** → `backup-restore.md`, `backup-size-optimization-plan.md`
- **The in-app Guide (Settings → Help → Guide), its overlay presentation, or its static page content** → `guide.md`
- **Favicon / page metadata extraction** → `metadata-extraction.md`
- **"What differs from upstream NetNewsWire"** → `upstream-drift.md`
- **A recurring Auto Layout / UIKit console warning** (before re-investigating one from scratch) → `console-warnings.md`
- **`fastlane snapshot` screenshots, offline UI-test demo data, `-UITestSeedDemoData`, `appstore/screenshots`** → `ui-test-demo-data.md`
- **Cutting a release: `./scripts/release-local.sh`, local testing `./test.sh`, tag creation, `source.json`, `scripts/update_source.py`** → `release-pipeline.md`
- **EPUB 3.3 export (`EPUB3Generator`, `ShareEPUBActivity`, `SwiftSoup`/`ZIPFoundation` packaging)** → `epub-export.md`
- **Project roadmap, proposal inventory, and active/unverified initiatives** → `roadmap.md`
- **AltStore / IPA sideloading instructions for users** → `sideloading-guide.md`
- **Whether iPad is supported, and how far** (supported at functional parity, not layout polish) → `module-layout.md` ("Platform scope")
- **Minimum OS / iOS 16 support / trait change & empty state shims** -> `module-layout.md` ("Minimum OS and compatibility shims"), `upstream-drift.md`
- **Local development references / `CLAUDE.local.md` conventions** -> `local-dev-references.md`

If nothing above fits, grep the codebase before assuming it's
undocumented — this split is complete as of the date below, but the
codebase moves faster than docs do. See "Keeping this current" below.

## Local Testing and Release (Primary Workflow)

Like Ambrosia, Nectar uses a **local Apple Silicon machine testing and release workflow** instead of relying on GitHub Actions macOS runners (avoiding runner queue stalls, timeouts, and unreliability):

- **Local test runner:** `./test.sh` (SwiftLint + unit tests). Supports `-q/--quiet`, `--no-lint`, `--lint-only`, `--filter PATTERN`. For automated/agent runs, prefer `./test.sh -q` and read `testresults.txt` (falling back to `/tmp/nectar-test-output.log` or `/tmp/nectar-js-test-output.log` only if a failure needs fuller context).
- **Local release:** `./scripts/release-local.sh <version>` (or via `release.sh local <version>` from `macos-app-release`).
  - Pre-flight test & lint validation
  - iOS archive build & unsigned `.ipa` packaging (`dist/Nectar-unsigned.ipa` + SHA-256)
  - GitHub Release creation (`gh release create`)
  - AltStore `source.json` synchronization on `gh-pages` branch
  - Supports `--dry-run`, `--skip-tests`, `--prerelease`, and `--notes` flags

Automated test runs on push/PR in GitHub Actions are disabled; `.github/workflows/release.yml` remains available only as a manual `workflow_dispatch` backup.

## Conventions every doc here follows

- **Confirmed-vs-inferred language.** These docs describe what the code
  currently does, verified by reading it — not what a comment claims, not
  what a variable name implies, not what's "supposed to" happen. Where a
  doc can't confirm something, it says so rather than asserting it.
- **Describes behavior, not grievances.** Known bugs/gaps are called out
  inline where relevant to understanding the system, but this doc set is
  not a bug tracker or a TODO list.
- **Cross-references by filename**, e.g. `see book-identity.md`, not "see
  above/below" — these docs are meant to be read individually, not as
  chapters of one long file.
- **AO3 fetching invariant.** Routine feed refreshes (`LocalAccountRefresher`)
  must NEVER fetch AO3 work HTML or chapter bodies, and AO3 search/listing
  feed stubs must NEVER be enqueued into `AO3PrefetchQueue`. Subscribed
  feeds only ingest XML metadata stubs (`contentHTML = nil`). Full HTML
  fetches are strictly on-demand on reader open (`WebViewController.setArticle`
  → `AO3ChapterFetcher.fetchIfNeeded`) or via the bounded, opt-in
  `AO3PrefetchQueue` (max 20 works, 5s delay). `AO3ImportMetadataQueue`
  separately performs 5.5s-paced lightweight Page 1 metadata fetches for
  legacy pasted link imports (`importAO3Links`), while `SmartAddSheetView`
  uses opt-in foreground resolution through `AO3LightweightMetadataFetcher`
  and `AO3RequestCoordinator`. Never add bulk AO3 scraping to background refresh
  cycles (see `refresh-throttling.md` and `ao3-direct-feed-ingestion.md`).
- **Single-account invariant.** Nectar ships a single local account in
  production (`AccountManager.shared.defaultAccount`, `AccountType.onMyMac`;
  see `module-layout.md`). Legacy upstream remote-sync plumbing has been
  removed while keeping per-account database folders on disk for
  `TestAccountManager` and backup-zip compatibility. New features do not
  need multi-account fan-out or sync-backend branching.
- **Unbundled Share Extension (`NectarShareExtension`).** `NectarShareExtension`
  is intentionally NOT embedded in `project.yml` (free Apple ID sideloading via
  AltStore/SideStore is capped at 10 App IDs per 7 days, and the app +
  `NectarWidgets` already consume App IDs). The `nectar://smart-add?text=...`
  deep link and `ShareExtensionHandoff` remain supported in the main app for
  Apple Shortcuts and external handoffs; do not re-embed the Share Extension
  target without explicit approval (see `module-layout.md`,
  `sideloading-guide.md`, and `smart-add-sheet.md`).
- **Hot-path persistence, main-actor parsing, and cache-bounds invariant.**
  Zero SQLite writes or full-JSON `UserDefaults` encoding inside scroll
  callbacks (`scrollViewDidScroll`) or 1 Hz timer ticks; zero HTML, zip, or
  bulk-export parsing on `@MainActor`; every in-memory cache must enforce
  a size/TTL bound or observe both `.lowMemory` and `.appDidGoToBackground`.
- **Anti-archaeology comments.** Record multi-paragraph history in git
  commits or `docs/`, not as long block comments inside `.swift` files.
- **Audit scope.** Treat existing `Upstream-Tracked` divergences as
  the accepted baseline and track upstream NetNewsWire **forward-only**
  for `[Security / Privacy / Crash / WebKit / RSWeb / RSParser / LocalAccount]`
  fixes (`docs/upstream-drift.md`, "Forward-Only Maintenance Policy"). Do
  not flag **Nectar-Owned** modules for upstream drift, do not re-propose
  items listed under **Explicitly Rejected Upstream Changes** in
  `docs/upstream-drift.md`, and do not propose refactors in **Frozen /
  Quarantined** files without a reproduced bug.
- **Large-file refactoring rule.** Line count alone is not a refactoring
  trigger. Do not split large files horizontally into `+Extension.swift` files
  just to lower file length while leaving shared mutable state coupled. Extract
  opportunistically only when creating a state-isolated vertical seam (pure
  value type, single-owner collaborator, or injectable dependency) that breaks
  coupling or unlocks unit testing (see `docs/module-layout.md`).
- **Plans are local working material.** Keep active plans in the
  gitignored `plans/` directory and completed plans in `docs/plans/finished/`.
  Put durable behavior and decisions in the tracked topic docs; don't cite
  ignored plan files from tracked source or documentation.

## Keeping this current

**If you're an AI engineer (or anyone) making a change, update the
relevant doc(s) below as part of the same change — not as a follow-up,
not "someone will get to it."** A stale doc is worse than no doc, because
it's trusted by default. Specifically:

| If your change touches... | Update... |
| --- | --- |
| `RSParser`/`JSONFeedParser`, the `_ambrosia` extension fields, `ParsedItem` | `module-layout.md`, `ambrosia-feed.md` |
| `bookKey` / `WorkIdentity` computation (Swift or the SQL `CASE` mirror), `workState` | `book-identity.md` |
| `OrderedSet<Feed>`, `Container.topLevelFeeds`, `addFeedToTreeAtTopLevel(_:at:)`, `AccountDelegate.moveFeed`'s `targetIndex` parameter | `feed-reordering.md` |
| `OrderedSet<Folder>`, `Container.folders`, `Folder.parent`/`.pathNames`, `addFolderToTree(_:at:)`, `AccountDelegate.moveFolder`, `ContainerIdentifier.folder`/`SidebarItemIdentifier.folder`'s path encoding, `OPMLNormalizer`'s nesting behavior, the depth-3 cap | `nested-folders.md` |
| `TagIgnoreEvaluator`, `TagBlacklistView`, the reader's "Ignore This Work"/"Ignore Author" actions (`ArticleIgnoreActions`, shared by the full-screen context menu and the `ToolbarFunction.ignore` toolbar item), `AO3SummaryExtractor` call sites in `RSSItem`/`AtomParser`, AO3 RSS/Atom subscription wiring | `ao3-direct-feed-ingestion.md` |
| `FeedSettings.ao3SearchFetchedPages`/`.ao3SearchTotalPages`, `AO3SearchResultsPaginator.nextPageToFetch`/`.validate`/`.fetchSpecificPage`, `AO3SearchResultsImporter.importFetchedPage`, `AO3FilterURLLength`, `AO3FilterFallbackPage`, `SmartAddSheetView`'s long-URL block, `AO3SearchResultsFetchCoordinator.presentSolverAndRetry`'s `updatesFeedName` parameter, `ShelfInspectorView`'s AO3 Pages section | `ao3-arbitrary-page-fetch.md` |
| `SmartAddSheetView`, `SmartAddViewModel`, `SmartAddRowViews`, `SmartAddImportCoordinator`, `AO3LightweightMetadataFetcher`, `AO3SeriesListingFetcher`, `AO3ImportedWorkParsedItem`, `LinkTriageParser` | `smart-add-sheet.md` |
| The AO3 HTML extractors themselves (`Modules/AO3Kit/Sources/AO3Kit/`), `SeriesGapAnalyzer` | `ao3-feeds.md` |
| `Feed.repoint(to:)`, `collectionKeyIndex`, `rewriteAmbrosiaJSONFeedURLs` | `feed-repointing.md` |
| `LocalAccountRefresher.feedShouldBeSkipped`, `BGTaskScheduler`/`backgroundRefreshDeadline`, `LastOpenedFeedDelegate` | `refresh-throttling.md` |
| `WebViewController`'s scroll-position tracking, `ReadingProgressEvaluator`/`ReadingProgressSample`, the completion threshold, `BookStateTable` reading-progress fields, `articleWindowScrollY` | `reading-progress.md` |
| `AO3ChapterFetcher`, `AO3ChapterHTMLExtractor`, `AO3PrefaceRenderer`, `Downloader`'s per-host 429 handling, `AO3UpdateCheckMessaging`, `UpdateCheckBanner` | `ao3-preface-rendering.md`, `library-health.md` |
| `AO3Link`, or any AO3 host check, id parse, hand-built AO3 URL, or listing-shape classifier | `ao3-link.md` |
| `AO3WorksNeedingAttentionView`, `AO3WorksNeedingAttentionViewModel`, `ArticleAttentionInfo`, `fetchAO3AttentionInfo` | `ao3-works-needing-attention.md` |
| `LibraryCleanupView`, `LibraryCleanupViewModel`, `LibraryCleanupReport`, `LibraryHealthViews` (`StaleWIPsView`, `SeriesGapsView`), `StalledWorkInfo`, `DinosaursViewModel` (Stalled Works mode) | `library-health.md` |
| `AO3SessionStore`, `AO3AuthenticatedFetcher`, `AO3AuthenticatedWebViewController`, `AO3ChallengeSessionStore`, `AO3KudosManager`, `AO3AccountSettingsView`, or any `NectarAppGroupUserDefaults`-backed AO3 preference | `ao3-authenticated-reading.md` |
| `ArticleThemeColorExtractor`, `ArticleResolvedColors`, `WebViewController.applyResolvedBackgroundColors`/`observeTraits` | `article-color-pipeline.md` |
| `TraitChangeObserving.swift`, `EmptyStateView.swift`, `ViewAvailability.swift`, iOS 16 minimum deployment target | `module-layout.md`, `upstream-drift.md` |
| `SurfacePalette`, `AccentColor`, `SurfacePaletteNavigationBarAware`, `ToolbarStyle`/`toolbarStyle`, `BadgeColorPalette`, `BadgeColorTable` | `app-chrome-palette.md` |
| `.nnwtheme` bundles, `ArticleTheme`, `ArticleThemesManager`, `core.css`/`stylesheet.css` structure | `theme-system.md` |
| `iOS/Resources/ThemeColorTable.json`, `ThemeColorTableGeneratorTests`/`ThemeColorTableGuardTests`, `ArticleThemeColorProbe.version`, editing `core.css` or a bundled theme's `stylesheet.css`/`template.html` (the table must be regenerated) | `theme-testing.md` (and `article-color-pipeline.md`) 
| `ArticleThemeCheckMatrixTests`, `ArticleThemeSmokeTests`, `ArticleThemeRenderDiffTests`, `ThemeCheckColumns`, `Tests/NetNewsWire-iOSTests/Fixtures/ThemeCheck/` (article fixtures, `upstream-core.css`), the `nnwdump` capture command, which suites CI skips (`ci.yml`'s `theme_suites` input), `scripts/regenerate-theme-colors.sh`, `.github/workflows/theme-color-table.yml`, `Nectar-Performance.xctestplan` | `theme-testing.md` (and `module-layout.md`, `release-pipeline.md` for the plans and the gate) |
| `.nnwtheme` bundle-file layout, `Info.plist` `CreatorName`/`License.md` (description, attribution), per-theme fonts, theme families, `template.html` conventions, styleable blocks and ornament placement, the `#nectarState` marker and `data-kind`/`data-value` preface hooks (`setNectarState` in `main.js`), full-screen title spacing, AO3 preface styling variables, `--nnw-*` color tokens and the page-color rule | `nnwtheme-format.md` |
| `WebViewController.hideBars()` top safe-area handling, `notchCoverView`, the retired 68px clearance rule and its cleanup record | `theme-fullscreen-audit.md`, `nnwtheme-format.md` |
| Creating a new theme end to end, required file/key/selector names, `buildscripts/theme-generation/theme_inventory.py` (current bundle counts) | `creating-a-theme.md` |
| Theme mockups (fixed page layout, sample text, review page, title check), mockup-to-bundle conversion, `buildscripts/theme-mockups/` (not in this checkout) | `theme-mockups.md` |
| `gallery/build.py` (zip naming, bundle checks, `--check-release-identity`), `gallery/test_build.py`, `gallery/test_upstream_pins.py`, `gallery/index.template.html`, `BUNDLED`/`BUNDLED_ID_PREFIXES`, `.github/workflows/gallery.yml`, the `theme-gallery` and `upstream-compat` jobs in `.github/workflows/ci.yml`, `gallery/upstream-compatible.txt`, `gallery/upstream_compat.py`, `gallery/test_upstream_compat.py` | `theme-gallery.md` |
| `landing/` (`build.py`, `template.html`, `site.json`), the optional-section rules, `gallery.yml` (publishes landing page and gallery) | `landing-page.md` |
| `ArticlesDatabase` schema/tables (including `WorkIdentity`, `shelfMemberships`, `workRevisions`, `workMetadataRevisions`) not covered by a more specific doc above, `ArticleTagIndexer`, `ArticlesTable+LibrarySearch`, `LibrarySearchState`, `TagSuggestionScorer`, `TagVariantKey`, `TypoDistance` | `database.md` |
| `SavedSearchStore`, `SavedSearchesController`, `LibrarySearchFeedDelegate`, `LibrarySearchSheetView` | `database.md` (and `settings-screen.md` if defaults change) |
| Any row/destination in `SettingsView.swift`, `SettingsModel.swift`, `SettingsSearchIndex.swift`, `AppDefaults`, or an `AppDefaults+<Feature>.swift` extension file | `settings-screen.md` |
| `.swiftlint.yml`'s `file_length`/`type_body_length` thresholds, or adding a large new file/type to `iOS/` | `module-layout.md` |
| `ReadingTimeTracker`, `ReadingTimeEnforcementOverlay`, `ReadingTimeSettingsView` | `reading-time.md` |
| `ReadingStatsTracker`, `ReadingStatsView`, `ReadingGoalMath`, how completed works are counted | `reading-stats.md` |
| `NectarWidgets`, `Shared/Widgets/`, `WidgetSnapshotWriter`, `WidgetPreferences`, `WidgetDeepLinkRouter`, `WidgetSettingsView` | `widgets.md` (and `module-layout.md`, `backup-restore.md` if keys change) |
| Any new or renamed user-facing string, or a decision about which vocabulary (UI vs. code) a screen should use | `terminology.md` |
| `BackupManager`, `BackupRestoreCoordinator`, `BackupIgnoreList`, `IgnoreList.json`, the backup zip's file layout, `scripts/nectar_backup_to_epub.py`, backup size optimization planning, `AutomaticBackupManager`, `AutomaticBackupSettingsView` | `backup-restore.md`, `backup-size-optimization-plan.md` |
| `ActivityHistoryRecorder`, `ActivityHistoryView`, `ActivityEventsTable`, `HistoryPrivacySettingsView` | `activity-history.md`, `database.md`, `settings-screen.md` |
| `EPUB3Generator`, `ShareEPUBActivity`, `SeriesOmnibusEPUBGenerator`, `SeriesOmnibusExportSheet` | `epub-export.md` |
| `GuideOverlayView`, `GuideContent`, `HelpRow.guide` | `guide.md` |
| `HTMLMetadata`/favicon extraction | `metadata-extraction.md` |
| `AnnotationsTable`, `Annotation`, `AnnotationsKit`, `annotations.js`, the `textWasSelected`/`annotationWasTapped` message-handler cases, `AnnotationCSVExporter`, the `annotations` table in `ArticleSQLiteExportTable` | `annotations.md` |
| `TextReplacementRuleTable`, `TextReplacementPerWorkOverride`, `TextReplacementQuoteConversion`, `AppDefaults+TextReplacement`, `iOS/Article/TextReplacement/`, `ReaderAnnotationCoordinator` text replacement pass | `text-replacement.md` (and `settings-screen.md` if Settings rows change) |
| Anything you deliberately did differently from upstream NetNewsWire behavior, or `scripts/upstream-diff.py` | `upstream-drift.md` |
| `Platform.isUITestingWithSeedDemoData`, `TestingURLProtocol` wiring in `DownloadSession`/`Downloader`/`URLSession+Webservice`, `iOS/UITestDemoData/`, `demo-feeds/`, `Tests/NetNewsWire-iOSUITests/NectarUITests.swift`, `fastlane/Fastfile` (all lanes), `appstore/screenshot-manifest.json` | `ui-test-demo-data.md` |
| `.github/workflows/release.yml`, `scripts/update_source.py`, `appstore/source.template.json`, the `appstore-assets` job in `.github/workflows/ci.yml` | `release-pipeline.md` |
| Local dev conventions, `CLAUDE.local.md`, or gitignored `plans/` rules | `local-dev-references.md` |

If a change doesn't fit any row above — new system, new cross-cutting
concern, or something genuinely new — **add a new doc** rather than
folding it into an unrelated one (see `ao3-authenticated-reading.md` for
a recent example: a big enough new feature cluster to earn its own file
rather than being wedged into `ao3-preface-rendering.md`), and add a row
to both the routing list above and this table.

If you're an AI engineer and can't tell which doc(s) your change touches,
err toward updating more rather than fewer — a doc that mentions a system
in passing, even briefly, should still get its cross-reference or a
one-line note refreshed if that mention goes stale, not just the doc
that's "primarily about" that system.

Plans are gitignored working material and may not exist in another
checkout. Record lasting decisions in the relevant tracked topic doc.

## Files not covered by any topic doc

As of this audit, there are none — every module/file cluster below has at
least one topic doc that covers it, per the routing table above. This
section exists to list any gap that turns up later, not to leave a claim
of completeness unverifiable; if a file or system stops fitting any row
above, name it here rather than leaving it silently undocumented.

`nectar-architecture.md` itself is retired — deleted once this split was
verified to cover its full section list 1:1. It is not one of the "files
not covered" above; it simply no longer exists. If you find a stray
reference to it (comments, other docs, tooling), replace it with the
specific current topic doc from the routing table above, not with a
reference to this section.
