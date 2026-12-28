# Module layout

Map of `Modules/`, `Shared/`, and `iOS/` and what each owns. Start here if
you don't yet know which package/target a change belongs in.

SPM packages live under `Modules/`. All 21 local packages use `swift-tools-version:6.2` with explicit `.swiftLanguageMode(.v6)` on every test target, link statically into `Nectar-iOS` (no `type: .dynamic`, no `embed: true`), and `Nectar-iOSTests` inherits their symbols through `TEST_HOST`/`BUNDLE_LOADER` rather than linking duplicate static copies. The ones with app-specific relevance:

- **Modules/RSParser** — feed/OPML/HTML parsing, no app dependencies.
- **Modules/AO3Kit** -- AO3 HTML extraction, authenticated AO3 utilities,
  preferences, and search-result import mechanics. It never depends on Account
  or ArticlesDatabase (`ArticleChanges` lives in `Articles`, with a
  compatibility typealias in `ArticlesDatabase`).
  `AO3FetchPolicy` holds the pure fetch decisions (which articles may touch
  the network, `isStale`, `detectRegression`, `compareContent`,
  `planPersistence` in `AO3ChapterPersistencePlan.swift`, `rebuildParsedItem`,
  workID/bookKey mapping); Account's `AO3ChapterFetcher` keeps the orchestration.
  `AO3ArticleLinkImportPolicy.swift` and `AO3UpdateCheckMessaging.swift` also
  live in `AO3Kit`.
  Its tests are `AO3FetchPolicyTests` in AO3KitTests.
  `JSONFeedParser` reads the standard JSON Feed fields (`summary`,
  `content_html`/`content_text`) and separately reads the `_ambrosia`
  extension object, producing a `ParsedItem` with both the standard fields
  and the Ambrosia-specific ones: `wordCount`, `chapterCurrent/Total`,
  `isComplete`, `fandoms`, `relationships`, `characters`, `ratings`,
  `warnings`, `categories`, `series`, plus the book-identity fields
  `ao3WorkID`, `isAnthology`, `ao3SeriesID`, and `seriesName` (the
  Calibre-derived fallback name for an anthology with no AO3 series id).
  `ParsedItem` also carries `tags: Set<String>?` — the standard JSON Feed
  1.1 field, not an `_ambrosia` one — which becomes `Article.additionalTags`
  (renamed, converted to a sorted `[String]?` for stable ordering; see
  `Modules/Articles`, below). `ParsedItem` also carries `isAmbrosiaItem` (true whenever an `_ambrosia`
  object is present at all, regardless of which fields inside it are
  populated) and a computed `bookKey`, used for identifying "the same book"
  across feeds/re-subscriptions/re-imports — see `book-identity.md`.
  `ParsedItem` separately carries a cluster of AO3-native fields that are
  **not** part of `_ambrosia` at all — `commentCount`/`kudosCount`/
  `bookmarkCount`/`hitCount`/`isRestricted`/`ao3Language`/`collections`/`dateBookmarked` — populated from a live AO3
  fetch or listing-page scrape rather than the feed itself; see
  `ambrosia-feed.md` for the distinction and `ao3-feeds.md` for where each
  one is read.
  `ParsedItem` also carries a `markdown` field: `markdown` is carried and
  persisted, but not rendered (the Tidemark package dependency was dropped to
  enable iOS 16 deployment). `JSONFeedParser` also logs, via `os.Logger`
  (`.notice`), an item-count summary for every parse plus a reason for
  each individual dropped item (missing `uniqueID`, missing content) and
  each same-`uniqueID` collision within one feed — read this log first
  when chasing "why did this item disappear." `RSParser` also has a
  second, independent ingestion path that doesn't go through
  `JSONFeedParser` at all — see `ao3-direct-feed-ingestion.md`.
- **Modules/Articles** — the persisted domain model. `Article` mirrors
  `ParsedItem` field-for-field, including the Ambrosia fields, `markdown`,
  and `bookKey` (always resolves to at least `uniqueID`, so it's
  non-optional), and a `summary: String?` distinct from
  `contentHTML`/`contentText` — with one exception: `ParsedItem.tags`
  becomes `Article.additionalTags`, above. `ArticleStatus` holds per-article mutable
  state — `read`, `starred`, `loved`, and `readingProgress: Double?`
  (local UI state, not synced, same tier as scroll position).
- **Modules/ArticlesDatabase** -- SQLite-backed persistence for works,
  out-of-line bodies, reading state, shelf memberships, and search
  (`ArticlesTable`, `SearchTable`, `ArticleTagIndexer`). Under Schema v7,
  `workContent.contentHTML` and `pendingUpdateContentHTML` are stored as raw
  LZFSE-compressed SQLite `BLOB`s (`ContentHTMLCompression`, with legacy
  Base64 fallback on read); a row that fails to
  decode/decompress falls back to returning the stored string as-is rather
  than throwing. `BookStateTable` holds book-level state, one row per
  `bookKey` — see `book-identity.md`. `AmbrosiaSQLiteImportTable` /
  `ArticlesDatabase.importAmbrosiaSQLiteTransfer` handle the SQLite
  transfer import route via `ATTACH DATABASE` + `INSERT OR REPLACE ...
  SELECT`, computing `bookKey` per row with a SQL `CASE` expression that
  mirrors `ParsedItem.bookKey`'s precedence. Nectar-owned secondary domains are exposed as scoped stores under `Sources/ArticlesDatabase/Stores/` (`WorkRevisionsStore` / `WorkRevisionsStoring`, `ActivityHistoryStore` / `ActivityHistoryStoring`, `AnnotationsStore` / `AnnotationsStoring`, `TagRulesStore` / `TagRulesStoring`) and surfaced as `account.workRevisions`, `account.activityHistory`, `account.annotations`, and `account.tagRules`.
- **Modules/Account** — account management and sync services (Feedbin,
  Feedly, Reader API, NewsBlur, CloudKit, local/Ambrosia), built on top of
  `ArticlesDatabase`. Only the local/Ambrosia backend is reachable —
  `AccountType` has exactly one live case, `.onMyMac`; the
  Feedbin/Feedly/NewsBlur/ReaderAPI/CloudKit delegate code, and the
  `Modules/CloudKitSync`/`Modules/NewsBlur` packages, are fully deleted
  from the tree, not merely unreachable-but-compiled (intentional: an
  unsigned IPA can't use iCloud, and the removed backends have no route to
  reach without it). `LocalAccountRefresher` (LocalAccount) routes AO3
  listing feeds to `AO3SearchFeedRefresher` and standard/Ambrosia feeds to
  `DownloadSession`, and separately decides per-refresh whether a feed should
  be skipped this pass at all (see `refresh-throttling.md`). A
  feed's fetch address (the Ambrosia server's LAN IP) can change without
  changing its `feedID` — see `feed-repointing.md`.
  Standalone Ambrosia identity, preferences, content-fetching, and prefetch
  utilities live under `Sources/Account/LocalAccount/Ambrosia/`. They remain in
  Account because they orchestrate Account refreshes and database APIs; there
  is intentionally no standalone Ambrosia package or shared identity package.
  `Account.isLibraryReachable` (backed by `AccountSettings`, defaulting to
  `true` when never set) tracks whether the paired Ambrosia server
  responded as of the last refresh; `LocalAccountRefresher` sets it false
  on a failed refresh attempt and true again on the next successful one,
  and `MainFeedCollectionViewController`/`SceneCoordinator` read it for
  "server unreachable" UI state.
- **Modules/RSCore / RSWeb / RSDatabase / RSTree** — cross-cutting utility
  layers (AppKit/UIKit helpers, HTTP/download plumbing, SQLite wrapper,
  tree/outline data structure) carried over from NetNewsWire, largely
  unmodified by the Ambrosia work.
- **Modules/Images, HTMLMetadata, FeedFinder, ActivityLog, ErrorLog** -- supporting
  services (icon/favicon downloading, page metadata, feed autodiscovery,
  activity and error logging). `Images` takes value-typed `FeedIconRequest`
  inputs rather than depending on `Account`. CloudKitSync, NewsBlur, Secrets,
  and SyncDatabase are deleted from this fork.
- **Modules/HexColor** — `UIColor` <-> CSS hex string conversion and WCAG
  contrast-ratio comparison, extracted from `ArticleThemeColorExtractor.swift`
  (Modularization Stage 0a) because its reach turned out to span 14 files
  across the Accent Color / Surface Palette / Badge Color / Highlight
  Palette systems, not just that file's own CSS-stylesheet scanner.
  Dependency-free beyond `UIKit`.
- **Modules/ArticleTheming** — `.nnwtheme` bundle loading, the theme
  registry (`ArticleThemesManager`), per-reader font/color overrides
  (`ArticleThemeOverrides`), and CSS color extraction
  (`ArticleThemeColorExtractor` / `ArticleResolvedColors`). Extracted from
  `Shared/ArticleStyles/` (Modularization Stage 0b). Needs one piece of
  app-target state it can't own itself (the persisted current theme name,
  which is `AppDefaults`) -- see `ArticleThemeNameStoring` for the
  protocol seam `AppDefaults` conforms to, injected by `AppDelegate.swift`
  before `ArticleThemesManager.start()` is called. Depends on `RSCore`,
  `HexColor`, and `ZIPFoundation`.
- **Modules/AppChrome** — the four public palette value types,
  `BadgeColorPalette`, `AccentColor`, `HighlightPalette` and
  `SurfacePalette`, with their `HexSet` / `IconHexSet` shapes
  (`Palettes.swift`). They were once duplicated as internal copies in
  `iOS/AppDefaults.swift`, which shadowed this module; that duplicate is
  gone, and `AppDefaults` now only stores the person's selection. Depends on
  `Articles` (for `Annotation.Color`); the pure HexSet tests live in
  `AppChromeTests` and use `HexColor`. See `app-chrome-palette.md`.
- **Modules/BackupRestore** — `BackupManager` (backup zip export and
  non-destructive merge import) and the `BackupSettingsStoring` protocol it
  reads settings through. The app side of that protocol is
  `iOS/Backup/BackupSettingsStore.swift` (`extension AppDefaults:
  BackupSettingsStoring`). Depends on `Account`, `ArticleTheming` and the
  `ZIPFoundation` package. See `backup-restore.md`.
- **Modules/ReadingStats, Modules/ReadingTime** — only the pure calendar
  and value types so far: `ReadingStatsCalendar.swift` (including the
  persisted `ReadingStatsDailyEntry`) and `ReadingTimeCalendar` (usage-day
  and bedtime-window math). The trackers, settings extensions on
  `AppDefaults`, and views remain in `iOS/ReadingStats` and
  `iOS/ReadingTime`. See `reading-time.md`.
- **Shared/** — cross-platform (iOS/Mac target scaffolding, though only iOS
  is actually built — see below) formatting and rendering:
  `ArticleStringFormatter` (title/summary truncation and caching),
  `ArticleRenderer` (HTML page assembly for the web view), `Exporters/` (`EPUB3Generator`, `EPUB3Stylesheets`, `EPUB3XMLBuilders`, `SeriesOmnibusEPUBGenerator` -- UIKit-free EPUB generation), `Assets.swift`
  (icon/color constants, including the fork's Loved/heart and Ambrosia
  additions), `ReadingProgress/ReadingProgressEvaluator` (the pure math
  behind per-scroll-sample reading progress and the shared completion
  threshold, split out of `WebViewController` so it can be unit-tested; see
  `reading-progress.md`), and `SmartFeeds/` (Today/Unread/Starred/Loved/Read/**Last
  Opened** smart feeds — `LovedFeedDelegate` uses a dedicated filled-heart
  icon, not the Starred bookmark icon; `LastOpenedFeedDelegate` is a
  Nectar-original smart feed with no upstream counterpart, described in
  `refresh-throttling.md`).
- **iOS/** — the only compiled app target. Key areas for current work:
  - `iOS/MainTimeline` — the article list. `MainTimelineCellData` builds
    per-row display state from an `Article`; `MainTimelineCellLayout`
    computes rects; `MainTimelineCell` renders.
  - `iOS/Article` — `WebViewController` (article web view, scroll
    tracking, read-marking; the per-sample progress math itself lives in
    `Shared/ReadingProgress`), `ArticleViewController`.
  - `iOS/AppDefaults.swift`: the settings singleton. Feature-owned settings
    are split into `extension AppDefaults` files:
    `iOS/ReadingTime/AppDefaults+ReadingTime.swift`,
    `iOS/ReadingStats/AppDefaults+ReadingStats.swift`,
    `iOS/AppDefaults+Annotations.swift`,
    `iOS/AppDefaults+Toolbars.swift`,
    `iOS/AppDefaults+ArticleDisplay.swift`, and
    `iOS/AppDefaults+TextReplacement.swift`; see `settings-screen.md`.
  - `iOS/Settings` -- SwiftUI `SettingsView` / `SettingsModel` /
    `SettingsSearchIndex` (hosted in `SettingsHostingController`) and
    `TimelineCustomizerCollectionViewController` (Timeline Layout screen:
    icon size, line count, and a live `MainTimelineCell` preview). See
    `settings-screen.md`.
  - `iOS/Widgets/` -- `WidgetSnapshotWriter`, `WidgetPreferences`, and
    `WidgetDeepLinkRouter` (host-app widget snapshot publishing, pending action
    draining, and `nectar://widget/...` routing; see `widgets.md`).
  - `iOS/Utilities/DatabaseMaintenanceCoordinator.swift` -- debounced SQLite
    checkpoint/vacuum orchestration backed by `RSDatabase.SQLiteFileMaintenance`.
  - `SceneCoordinator`/`SceneDelegate` -- navigation, state restoration,
    Handoff.
- **Shared/Widgets/** -- `WidgetAppGroup.swift`, `WidgetSnapshotModels.swift`, `WidgetSelectionMath.swift`, `WidgetSnapshotStore.swift`, `WidgetStylePalette.swift`,
  and `WordCountFormatting.swift`, compiled into both `Nectar-iOS` and the
  `NectarWidgets` extension target.
- **NectarWidgets/** -- embedded iOS 17.0 WidgetKit extension target (host app
  remains iOS 16.0) hosting `NectarWidgetsBundle`, 7 widgets, `WidgetIntents`,
  and pure-SwiftUI widget styling components; see `widgets.md`.
- **ShareExtension/** -- intentionally unhooked from `project.yml` (kept on disk
  only, not built or embedded) to save a Personal Team App ID under SideStore
  sideloading.

Note: several `#if os(macOS)` branches survive from the upstream NetNewsWire
codebase but nothing macOS is currently built or shipped for Nectar.

## Concurrency boundaries

- **Swift 6 strictness in core packages:** All 21 local packages use `swift-tools-version:6.2` with `NonisolatedNonsendingByDefault`, `InferIsolatedConformances`, and explicit `.swiftLanguageMode(.v6)` on every test target.
- **Legacy UIKit / app target (`iOS/`, `Shared/`):** Most app-target coordinators (`SceneCoordinator`, `WebViewController`, `MainTimelineModernViewController`) remain `@MainActor` UIKit classes or carryover `DispatchQueue` / `@unchecked Sendable` types from upstream NetNewsWire. New asynchronous state or networking in `AO3Kit`/`Account` should prefer actors and `async/await` rather than adding new `DispatchQueue` state locks.

- **Injectable AO3 orchestrators (`Modules/Account`):** `AO3ChapterFetcher`, `AO3ImportMetadataQueue`, and `AO3KudosManager` inject `accountLookup` and `activityLogProvider` closures (defaulting to `AccountManager.shared` and `ActivityLog.shared`) so unit tests can instantiate isolated coordinators without touching process singletons.
- **Reader coordinators (`iOS/Article`):** `WebViewController` delegates reading progress (`ReaderProgressCoordinator`), highlights/notes/text-edits (`ReaderAnnotationCoordinator`), and AO3 link/series interception (`ReaderAO3LinkCoordinator` + `AO3SeriesPreviewSheet`) to focused `@MainActor` coordinators over `ReaderJSBridge`.

- **Track D decompositions (`iOS/MainFeed`, `iOS/MainTimeline`, `iOS/Article`, `Modules/ArticlesDatabase`, `Modules/Account`):** `SidebarExportCoordinator` owns sidebar CSV/SQLite export, `MainTimelineModernViewController` extensions are split by concern (`+AO3Pagination`, `+Notifications`, `+Search`, `+ArticleActions`) with `ObserverBag`, `ArticleFindController` and `+Paging` are extracted from `ArticleViewController`, `ReadingStateStore` (`Account+ReadingState.swift`) wraps local per-article/per-book reading and AO3 state, and `AO3ChapterFetcher+Persistence.swift` separates SQLite persistence from fetch orchestration.

## Platform scope

iPad is supported at functional parity, not layout polish. `TARGETED_DEVICE_FAMILY = 1,2`
(`xcconfig/common/NetNewsWire_ios_target_common.xcconfig`) stays. In scope: no crashes, no unusable
layouts, and article reading working in split view and full screen. Layout polish beyond that is out of
scope until the owner says otherwise. iPad-aware code that exists: the `UISplitViewController` size
workaround for `WKWebView` in `WebViewController`, `isSidebarHidden(for:)` in
`MainTimelineModernViewController`, and a persisted `splitViewPreferredDisplayMode`.

**Smoke audit.** Static portion done by reading code: all 16 `UIAlertController(... .actionSheet)`
sites in `iOS/` set a popover anchor within the presenting scope (checked with a 70-line window
search for `popoverPresentationController`, so it is a heuristic), and the three
`UIActivityViewController` presentations (the fourth match is the `ShareAO3SeriesLinkActivity` `UIActivity` subclass, which presents nothing) set one. **Not run:** the simulator pass (iPad 11-inch and
13-inch, portrait and landscape, Stage Manager resizing): article paging in split view with the
sidebar hidden and shown, annotation popovers, the annotation editor and the table of contents, and
theme width on a wide window. File defects found there as separate issues.

## Lint size ratchet

`.swiftlint.yml` enables `file_length` and `type_body_length` as
warnings only. They exist to make growth in the app target's largest
files visible, not to enforce a target size: `swiftlint lint --strict`
runs in CI (`.github/workflows/ci.yml`, which runs only as the release gate or
by hand; see `release-pipeline.md`) and promotes any reported warning
to a failure, so each threshold must stay above the current worst file or
it breaks the build.

- `file_length` is 2000 (the largest files are `ArticlesTable.swift` at
  ~1,980 lines, `ArticlesDatabase.swift` at ~1,882 lines, `Account.swift` at ~1,874 lines, `iOS/SceneCoordinator.swift` at ~1,851 lines, and
  `ArticlesDatabase.swift` at ~1903 lines after extracting `ArticlesDatabase+Schema.swift`).
- `type_body_length` is 1350.
- Lower both numbers as the large files shrink, re-measuring with SwiftLint.
  Do not jump to SwiftLint's defaults (400 / 250), which would flag most of
  the largest files at once.

The files this is aimed at are the ones over 1,000 lines in `iOS/` and
`Modules/`, including `SceneCoordinator`, `ArticleViewController`,
`MainFeedCollectionViewController`, `AppDefaults`, `WebViewController`,
`MainTimelineModernViewController`, `EPUB3Generator`, `ArticlesTable`,
`ArticlesDatabase`, `Account`, `AO3ChapterHTMLExtractor`,
`AO3SeriesNavigator`, and `LocalAccountRefresher`. `Shared/` has none. The pattern that keeps
them from growing further is to extract logic downward into plain
value types or the owning package (e.g. `Shared/`, `ArticlesDatabase`) and
test it there, rather than adding more to the view controller; see
`ProvisionalAO3StubDetectionTests` and
`SurfacePaletteNavigationBarAwareToolbarStyleTests` for the two extraction
patterns already used in this repo.

### Addressing large files: coupling over line count

Raw file length is a symptom, not the defect. The real maintenance cost of a
large file comes from **coupling and shared mutable state**: multiple unrelated
responsibilities mutating the same stored properties, UIKit lifecycle intertwined
with domain logic, or hard-wired global singletons that block unit testing.

- **Do not split horizontally just to shrink line count.** Moving methods into
  `Type+PartA.swift` / `Type+PartB.swift` extensions while every extension still
  reads and writes the same `self` properties keeps the same coupling, weakens
  `private` encapsulation to `internal`, and adds file-jumping overhead without
  improving isolation or testability.
- **Extract vertically along state-isolation seams.** When you are already
  touching a large file for a feature or bugfix, extract code opportunistically
  (never as a big-bang rewrite) into one of three shapes:
  1. **Pure value types or evaluators** (inputs in, value out; zero UIKit or
     singleton dependencies, e.g. `ReadingProgressEvaluator`,
     `ProvisionalAO3StubDetection`).
  2. **Single-owner collaborators** that hold their own private mutable state
     behind a narrow interface rather than sharing properties with the parent
     (e.g. a dedicated WebKit message router, cache, or coordinator helper).
  3. **Injectable dependency seams** (defaulted parameters such as
     `UserDefaults = .standard` or closure/protocol seams) that decouple state
     transitions from global singletons so they can be unit tested in isolation.
- **Leave cohesive facades intact.** If a large type is a single tightly bound
  state machine where splitting would only scatter invariants across files, leave
  it whole and rely on the lint ratchet to prevent unrelated responsibilities
  from accumulating inside it.

## Test plans

CI runs `Nectar-CI.xctestplan` (`-testPlan Nectar-CI` in
`.github/workflows/ci.yml` and `test.sh`); `NetNewsWire-iOS.xctestplan` is
the default plan and runs only `Nectar-iOSTests`. A package's test target
only runs in CI if it is listed in `Nectar-CI.xctestplan`: having a
`.testTarget` in a package's `Package.swift` is not enough. When adding a
package test target, add its entry there too. `scripts/check-test-plan.sh`
enforces this: it reads every `Modules/*/Package.swift`, and exits 1 naming
any `.testTarget` that `Nectar-CI.xctestplan` does not list. CI runs it in
the `swiftlint` job (it needs no Xcode), so a new package test target that
is not added to the plan fails the build. Both of those plans have
`codeCoverage` enabled so coverage of the large `iOS/` files can be tracked
over time; it does not change test behavior. CI passes `-enableCodeCoverage NO`,
so the setting only applies to local runs.

`Nectar-CI.xctestplan` lists the 31 XCTest `measure` tests under `skippedTests` for
`RSParserTests` and `RSCoreTests`; `Nectar-Performance.xctestplan` selects exactly those
(`./test.sh performance`). CI also skips the three heavy theme suites at the command line
(`-skip-testing:`, not in the plan) unless theme-related files changed. See
`theme-testing.md` ("CI scope").

All 21 local packages now have a `.testTarget` (including `ImagesTests`, `HTMLMetadataTests`, and `RSTreeTests`) listed in `Nectar-CI.xctestplan`.
The `AppChrome`, `ReadingStats` and `ReadingTime` targets each hold only a
small smoke test, so a green run there says little about the moved code.

## Page-state push (`main.js`)

`setNectarState(state)` in `Shared/Article Rendering/main.js` sets `data-*` attributes on the hidden `#nectarState` marker (built by `ArticleRenderer.nectarStateMarkerHTML`). `WebViewController.statusesDidChange` calls it with the article's starred and loved values so themes can react without a re-render. Covered by `Tests/JS/nectar-state/`. See `nnwtheme-format.md`, "Nectar state hooks".

## Minimum OS and compatibility shims

Nectar's minimum deployment target is **iOS 16.0** (`IPHONEOS_DEPLOYMENT_TARGET = 16.0` in `xcconfig/NetNewsWire_project.xcconfig`, `project.yml`, and `.iOS(.v16)` across all 21 `Modules/*/Package.swift` manifests).

To preserve zero degradation on iOS 17+ without scattering `#available` checks across UI call sites:
- **`observeTraits`** (`iOS/UIKit Extensions/TraitChangeObserving.swift`): Polyfills `registerForTraitChanges` on iOS 16 using a hidden zero-size `TraitChangeObserverView` that overrides `traitCollectionDidChange`.
- **`EmptyStateView`** (`iOS/Shared/EmptyStateView.swift`): Uses native `ContentUnavailableView` on iOS 17+ and falls back to centered `EmptyStateFallbackView` on iOS 16.
- **`scrollClipDisabledIfAvailable()`** (`iOS/Shared/ViewAvailability.swift`): No-op on iOS 16; calls `scrollClipDisabled()` on iOS 17+.
- **`ObservableObject`**: View models (`DinosaursViewModel`, `AO3SettingsModel`, `AO3WorksNeedingAttentionViewModel`) conform to `ObservableObject` with `@Published` and `Combine` rather than the Swift 5.9 `Observation` framework (`@Observable`).
- **`WKWebsiteDataStore`**: In `AO3AuthenticatedWebViewController`, falls back to `WKWebsiteDataStore.nonPersistent()` on iOS 16 where `WKWebsiteDataStore(forIdentifier:)` is unavailable.
