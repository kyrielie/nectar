# Upstream Drift: Nectar vs. NetNewsWire

Tracks how the Nectar fork's source tree differs from upstream
[NetNewsWire](https://github.com/Ranchero-Software/NetNewsWire), so a future audit
(or an AI engineer onboarding onto this codebase) can see what changed without
re-running a full file-by-file sweep from scratch. This complements the
topic docs indexed in `CLAUDE.md`, which document what the code *does*;
this file tracks *where it differs from upstream* at the file level.

## Ownership Tiers

| Tier | Modules / Paths | Audit Rule |
|---|---|---|
| **Nectar-Owned** | `AO3Kit`, `AnnotationsKit`, `AppChrome`, `ArticleTheming`, `ArticlesDatabase` (except `SearchTable.swift`), `BackupRestore`, `HexColor`, `ReadingStats`, `ReadingTime`, `NectarWidgets`, `Themes/` | Permanently diverged. Never diff against upstream NetNewsWire; audit strictly on Nectar's own product requirements. |
| **Upstream-Tracked** | `RSWeb`, `RSParser`, `FeedFinder`, `RSCore`, `RSDatabase`, `Shared/Article Rendering`, `iOS/Article/WebViewController.swift`, `PreloadedWebView.swift`, `iOS/SceneCoordinator.swift`, `ArticlesDatabase/SearchTable.swift` | Shared engine surface. Only these paths are in scope for upstream security, WebKit, crash, and parser bugfix backports. |
| **Frozen / Quarantined** | `RSTree`, `ShareExtension/` (intentionally unhooked), legacy UIKit cells/storyboards not under active rewrite | Do not refactor or diff unless a real user-facing bug hits them. |

## Explicitly Rejected Upstream Changes

| Upstream Feature | Decision | Rationale |
|---|---|---|
| iOS 18+ `Synchronization.Mutex` & `@Observable` | Rejected | Nectar targets iOS 16.0 (`OSAllocatedUnfairLock` + `ObservableObject`). |
| Non-local sync backends (`CloudKit`, `Feedbin`, `Feedly`, `NewsBlur`, `ReaderAPI`, `Miniflux`) & `ArticleExtractor` | Permanently removed | Nectar is a single-local-account reader (see `module-layout.md`). |
| `DownloadedImageCache` / `ImageDatabase` rewrite | Deferred | Revisit only if non-AO3 RSS image volume becomes a bottleneck. |
| `MediaRSS`, `[[primary_media]]`, `[[enclosures]]`, `template7.3.html` | Deferred | Nectar's reader is optimized for AO3/Ambrosia text works and custom themes. |
| `ErrorLogDatabase` (SQLite persistence) | Deferred | Revisit only if persistent cross-launch diagnostics are needed. |
| `UIFindInteraction` system find bar | Deferred | Pending explicit compatibility verification with Nectar's custom annotation and text-replacement highlight pipeline. |
| Upstream `Resources/Themes/` & SwiftUI Settings rewrite | Rejected | Replaced by Nectar's own theme gallery and settings architecture. |

## Forward-Only Maintenance Policy

- **Do not retroactively audit or revert historical divergences.** The existing diffs in `Upstream-Tracked` paths reflect deliberate Nectar features (`_ambrosia` JSON Feed fields, per-host 429 pacing in `Downloader`, AO3 preface/annotation rendering, theme state hooks), intentional multi-account/macOS trims, and iOS 16 compatibility. They are the accepted baseline.
- **Treat upstream NetNewsWire as a forward-only CVE and engine-bug feed.** On new upstream releases, skim `Technotes/ReleaseNotes-iOS.markdown` for `[Security / Privacy / Crash / WebKit / RSWeb / RSParser / LocalAccount]` fixes and inspect only `Upstream-Tracked` paths via `python3 scripts/upstream-diff.py --upstream ../NetNewsWire --tracked-only`.
- **Decompose God-files opportunistically.** Extract Nectar-specific code out of large carryover files (`Account.swift`, `SceneCoordinator.swift`, `MainFeedCollectionViewController.swift`, `WebViewController.swift`, `MainTimelineModernViewController.swift`, `ArticlesTable.swift`) into extension seams when modifying them for real features or bugfixes, rather than doing speculative big-bang refactors.

## Snapshot provenance

| | |
|---|---|
| Upstream snapshot source | Local `Ranchero-Software/NetNewsWire` checkout via `scripts/upstream-diff.py` |
| Upstream version / describe | `iOS-7.4-7250-4-ga80656c6c` |
| Upstream commit SHA | `a80656c6cb61c01344c1277b0e872d7e97080613` (`2026-12-15 12:07:01 -0800`) |
| Snapshot generated | 2026-12-15 |
| Upstream release baseline | NetNewsWire iOS 7.4 (7250), 2026-12-14 (covering 7.1.2 through 7.4) |
| Nectar tree compared | Working tree at `scripts/upstream-diff.py` run |

## Backported from upstream (7.1.2 through 7.4)

| Area | Upstream release | Summary |
|---|---|---|
| WebKit privacy & crash hardening | 7.1.3, 7.1.4, 7.3, 7.4 | Non-persistent `WKWebsiteDataStore`, non-main-frame navigation blocking, media-tap `.linkActivated` cancellation, `webViewProcessDidTerminate` reload guard, `WebViewFullscreenKeeper` KVO retention, and `URL.preparedForOpeningInBrowser()` scheme allowlist (`nectar` included). |
| `RSWeb` networking reliability | 7.1.3, 7.1.4, 7.2, 7.3 | `NetworkMonitor` optional initial `isConnected` (`?? true`) + `.networkStatusDidChange` (preserving `OSAllocatedUnfairLock` for iOS 16), `Downloader` pre-callback state cleanup, `DownloadSession` empty-batch completion / `URLSessionTask` dict key / sync `cancelAll()`, `HTTPResponse429` locale-safe lowercasing and `Date() > resumeDate`, and domain-matched `URL.isYoutubeURL`. |
| iOS timeline & coordinator | 7.1.2 | Snapshotted `markAllAsReadInTimeline(_:completion:)` without duplicate haptic; scroll/selection restoration guarded against active tracking/dragging/decelerating. |
| Feed discovery, XML parsers & FTS5 | 7.1.3, 7.2 | Post-redirect URL resolution in `FeedFinder`, `nonFeedDomains` / `nonFeedExtensions` filtering in `HTMLFeedFinder`, `AtomParser` `xml:base` tracking, `RSSParser` `<textinput>` skip, and `SearchTable` `normalizedForSearchIndex` (preserving the 500k FTS cap and `isFTSEnabled` guards). |
| Article rendering CSS/JS | 7.1.3, 7.2, 7.3 | `core.css` `.articleBody`/`.article-body` `position: relative`, empty `.articleTitle` hide, `pre, code` `tab-size: 4`, `.twemoji` sizing (preserving `overflow-x: hidden`); `main.js` `instapaper_ignore` removal, Optimole `data-opt-src` iframe unwrapping, and Substack footnote normalization. |

## Summary

Comparing every path common to both trees via `python3 scripts/upstream-diff.py --upstream ../NetNewsWire` (content compared with line endings and trailing newlines normalized):

| Category | Count | Meaning |
|---|---|---|
| Identical carryover | 322 | Unmodified from upstream |
| Modified from upstream | 251 | Same path, different content (87 in `Upstream-Tracked` paths) |
| Nectar-original | 3,083 | No upstream counterpart (includes Themes, AO3/Ambrosia modules, docs, tests, assets) |
| Upstream-only (out-of-scope) | 487 | `Mac/`, `Widget/`, `NetNewsWire.xcodeproj/`, `AppStore/`, `Appcasts/`, `AppleScript/`, `Intents/`, `AppKit/`, `RSCoreObjC/`, `MacWebBrowser`, `Tests/NetNewsWireTests/`, and deleted sync/extractor modules |
| Upstream-only (deleted) | 371 | Upstream-only paths outside the out-of-scope list (36 in `Upstream-Tracked`) |

Corrected from this audit's original 225/1 split: `nectar-architecture.md`
was counted as Nectar-original when this snapshot was generated but has
since been deleted (its content split into the topic docs indexed in
`CLAUDE.md`). Removed from the itemized list below rather than left as a
stale entry; the rest of this table's counts were not independently
re-verified against that deletion.

The upstream-only count splits into two very different buckets:

- `Mac/` -- 262 files
- `Widget/` -- 18 files
- `NetNewsWire.xcodeproj/` -- 7 files
- `AppStore/` -- 1 files
- `Appcasts/` -- 3 files
- `AppleScript/` -- 5 files
- `Intents/` -- 3 files

These 299 files are **out of scope entirely**, not deleted features:
Nectar only builds the iOS target (per `module-layout.md`'s note that
"several `#if os(macOS)` branches survive... but nothing macOS is
currently built or shipped"). `Mac/`, `Widget/`, `NetNewsWire.xcodeproj/`,
`AppStore/`, `Appcasts/`, `AppleScript/`, and `Intents/` are all macOS-app-target
or non-source-tree content upstream has no iOS-only equivalent for. Not itemized
below -- if that ever changes (e.g. a macOS build gets revived), this section is
the place to start.

The remaining upstream-only files are genuine **deleted features/backends**,
itemized below.

## Deleted from upstream (intentional)

Confirms `module-layout.md`'s note that the non-local account
backends are "fully deleted from the tree, not merely unreachable-but-compiled."

**`Modules/Account/`** (69 files)

- `CloudKit/` -- 14 files
- `Feedbin/` -- 11 files
- `Feedly/` -- 10 files
- `NewsBlur/` -- 2 files
- `ReaderAPI/` -- 9 files
- 23 files directly under the module (Package.swift, top-level sources/tests, `.gitignore`, README)

**`Modules/CloudKitSync/`** (7 files)

- 7 files directly under the module (Package.swift, top-level sources/tests, `.gitignore`, README)

**`Modules/NewsBlur/`** (15 files)

- `Models/` -- 8 files
- 7 files directly under the module (Package.swift, top-level sources/tests, `.gitignore`, README)

**`Modules/RSCore/`** (30 files)

- `AppKit/` -- 25 files
- 5 files directly under the module (Package.swift, top-level sources/tests, `.gitignore`, README)

**`Modules/RSWeb/`** (2 files)

- 2 files directly under the module (Package.swift, top-level sources/tests, `.gitignore`, README)

**`Modules/Secrets/`** (6 files)

- 6 files directly under the module (Package.swift, top-level sources/tests, `.gitignore`, README)

**Other non-Modules deletions:**

- `.github/` -- 1 file
- `NetNewsWire-CI.xctestplan/` -- 1 file
- `NetNewsWire.xctestplan/` -- 1 file
- `Resources/Themes/` -- 25 files
- `Shared/` -- 1 file
- `Shared/Article Extractor/` -- 2 files
- `Shared/Article Rendering/` -- 1 file
- `Shared/Commands/` -- 1 file
- `Shared/ExtensionPoints/` -- 2 files
- `Shared/Importers/` -- 2 files
- `Shared/Settings/` -- 1 file
- `Shared/ShareExtension/` -- 6 files
- `Shared/SmartFeeds/` -- 1 file
- `Shared/Timer/` -- 1 file
- `Shared/Widget/` -- 4 files
- `Technotes/` -- 11 files
- `Technotes/Testing/` -- 1 file
- `Tests/NetNewsWireTests/` -- 18 files
- `buildscripts/` -- 3 files
- `buildscripts/certs/` -- 3 files
- `buildscripts/profile/` -- 2 files
- `iOS/` -- 1 file
- `iOS/Account/` -- 4 files
- `iOS/Article/` -- 1 file
- `iOS/IntentsExtension/` -- 3 files
- `iOS/Resources/` -- 10 files
- `iOS/Settings/` -- 2 files
- `iOS/ShareExtension/` -- 8 files
- `setup.sh/` -- 1 file
- `xcconfig/` -- 7 files

(Mostly extension targets removed alongside their backends -- ShareExtension,
IntentsExtension -- plus the account-specific storyboards/entitlements/xcconfig
files that went with them, and `iOS/Settings/ArticleThemesTableViewController.swift`,
superseded by Nectar's `iOS/Settings/ArticleThemeListView.swift`. Worth calling
out specifically: `Resources/Themes/` -- upstream's 25 built-in `.nnwtheme`
bundles -- are gone entirely, replaced by Nectar's own 20+ themes listed under
"Nectar-original" below. Confirm that's intentional (a full swap) rather than
an accidental loss of upstream themes worth porting forward, since it isn't
called out explicitly in `theme-system.md` or any other current topic doc.)

Full per-file list is mechanically reproducible (see Regeneration procedure) --
not enumerated file-by-file here since the directory-level grouping above is the
actionable unit (an entire backend, not individual files, is what's either present
or absent).

## Deliberate behavior notes

- **Full-screen top inset.** Upstream `hideBars()` cancels only the bottom safe-area inset.
  Nectar once also cancelled the top inset; that was removed, so the top notch inset stays
  and Nectar matches upstream here. Nectar adds `notchCoverView` on top of that. See
  `nnwtheme-format.md`, "Full-screen reading".

- **Feed image (`#nnwImageIcon`).** Upstream renders it in every theme, draws it through
  `IconView` at 48x48 (the request fails when there is no image), and makes it tappable:
  `showFeedInspectorSetup()` in `main_ios.js` gives it `role=button` and an aria label
  (`nnwGetFeedInfoLabel`, injected from `WebViewConfiguration`) and posts `showFeedInspector`.
  Nectar strips every `nnwimageicon:` image in `main.js` unless the `<img>` has
  `data-nnw-keep`, draws it directly at 192 points (a transparent PNG when there is none,
  the AO3 mark for AO3 links; `ArticleIconSchemeHandler`, `IconImageCache.imageForArticleAvatar`),
  and `reloadArticleImage()` finds the image by its `nnwimageicon:` source rather than by id.
  `showFeedInspectorSetup` and the `nnwGetFeedInfoLabel` script are absent, so no image opens
  Feed Info; the unused Swift `showFeedInspector` handler in `WebViewController` has also been
  removed. Whether the removal was deliberate is not recorded. The built-in
  `template.html`, the bundled templates and the gallery templates no longer carry
  `[[avatar_src]]` except Birdsite and Watch Later (so `Themes/System.nnwtheme` still equals
  the built-in template, as `gallery/test_build.py` requires), and the strip step only matters
  for imported themes. The edit bumped each changed bundle's `Version` and re-keyed the
  Default, System, Duskbloom and Midnight Blue entries of `ThemeColorTable.json`. See `nnwtheme-format.md`.

- **`Article.isRestricted`.** Nectar adds a nullable `isRestricted` (AO3 archive lock) to
  `Article` (`Modules/Articles`), `ParsedItem` (`Modules/RSParser`) and the `articles` table
  (in the `CREATE TABLE` literal), and includes it in `Article`'s `==`. Upstream has no such field. See
  `ao3-feeds.md` ("Archive lock") and `database.md`.
- **`Article.language` and `Article.collections`.** Nectar adds a nullable AO3 display
  `language` (text) and `collections` (`[ArticleCollectionEntry]`, name and slug) to `Article`,
  `ParsedItem` (as `ao3Language` and `collections`) and the `articles` table, and includes both
  in `Article`'s `==`. Upstream has neither. See `ao3-feeds.md` ("Language and collections")
  and `database.md`.

- **iOS 16 Deployment Target & Compatibility Shims.** Upstream targets iOS 17+. Nectar
  lowers `IPHONEOS_DEPLOYMENT_TARGET` to `16.0` (and `platforms: [.iOS(.v16)]` across all 21 module
  packages under `Modules/`) with zero degradation on iOS 17+. Compatibility shims:
  - `observeTraits`: Defined in `iOS/UIKit Extensions/TraitChangeObserving.swift`. Uses native
    `registerForTraitChanges` on iOS 17+ and a zero-size hidden `TraitChangeObserverView`
    (overriding `traitCollectionDidChange`) on iOS 16.
  - `EmptyStateView`: Defined in `iOS/Shared/EmptyStateView.swift`. Renders native
    `ContentUnavailableView` on iOS 17+ and falls back to `EmptyStateFallbackView` on iOS 16.
  - `scrollClipDisabledIfAvailable()`: Defined in `iOS/Shared/ViewAvailability.swift`.
  - Swift `Observation` backport: `DinosaursViewModel`, `AO3SettingsModel`, and `AO3WorksNeedingAttentionViewModel`
    conform to `ObservableObject` with `@Published` and `Combine` publishers rather than iOS 17+ `@Observable`.
  - `Tidemark` package removed from `Modules/RSParser/Package.swift` and `ParsedItem.swift` because
    Tidemark's package requires iOS 17+. `ParsedItem.markdown` is preserved and carried without rendering.
  - Isolated WebKit Data Store fallback: In `AO3AuthenticatedWebViewController`, iOS 17+ uses
    `WKWebsiteDataStore(forIdentifier:)` while iOS 16 falls back to an app-lifetime `WKWebsiteDataStore.nonPersistent()`.

## Nectar-original (no upstream counterpart)

Files that are wholly new in Nectar -- new features, not modifications of
existing upstream files. Grouped by top-level directory.

### `.github/` (1 file)

- `.github/workflows/release.yml`

### `Modules/` (79 files)

- `Modules/Account/Sources/Account/AO3LinkListImporter.swift`
- `Modules/Account/Sources/Account/LocalAccount/AO3AuthenticatedFetcher.swift`
- `Modules/Account/Sources/Account/LocalAccount/AO3ChallengeSessionStore.swift`
- `Modules/Account/Sources/Account/LocalAccount/AO3ChapterFetcher.swift`
- `Modules/Account/Sources/Account/LocalAccount/AO3ChapterNotification.swift`
- `Modules/Account/Sources/Account/LocalAccount/AO3KudosFetcher.swift`
- `Modules/Account/Sources/Account/LocalAccount/AO3KudosManager.swift`
- `Modules/Account/Sources/Account/LocalAccount/AO3KudosNotification.swift`
- `Modules/Account/Sources/Account/LocalAccount/AO3KudosOnLikePreference.swift`
- `Modules/Account/Sources/Account/LocalAccount/AO3KudosRequest.swift`
- `Modules/Account/Sources/Account/LocalAccount/AO3PrefaceRefetchPreference.swift`
- `Modules/Account/Sources/Account/LocalAccount/AO3PrefetchNewWorksPreference.swift`
- `Modules/Account/Sources/Account/LocalAccount/AO3PrefetchQueue.swift`
- `Modules/Account/Sources/Account/LocalAccount/AO3SearchResultsFetcher.swift`
- `Modules/Account/Sources/Account/LocalAccount/AO3SearchResultsImporter.swift`
- `Modules/Account/Sources/Account/LocalAccount/AO3SearchResultsPaginator.swift`
- `Modules/Account/Sources/Account/LocalAccount/AO3SeriesNavigator.swift`
- `Modules/Account/Sources/Account/LocalAccount/AO3SessionStore.swift`
- `Modules/Account/Sources/Account/LocalAccount/AmbrosiaAO3NetworkPreference.swift`
- `Modules/Account/Sources/Account/LocalAccount/AmbrosiaFeedIdentity.swift`
- `Modules/Account/Sources/Account/LocalAccount/AmbrosiaSQLiteTransferFetcher.swift`
- `Modules/Account/Sources/Account/LocalAccount/AmbrosiaSQLiteTransferWalkState.swift`
- `Modules/Account/Sources/Account/LocalAccount/AmbrosiaSQLiteWireFormat.swift`
- `Modules/Account/Sources/Account/LocalAccount/AmbrosiaTransferFormatPreference.swift`
- `Modules/Account/Sources/Account/LocalAccount/NectarAppGroupUserDefaults.swift`
- `Modules/Account/Tests/AccountTests/AO3ChapterFetcherTests.swift`
- `Modules/Account/Tests/AccountTests/AO3KudosRequestTests.swift`
- `Modules/Account/Tests/AccountTests/AO3LinkListImportAccountTests.swift`
- `Modules/Account/Tests/AccountTests/AO3LinkListImporterTests.swift`
- `Modules/Account/Tests/AccountTests/AO3SeriesNavigatorTests.swift`
- `Modules/Account/Tests/AccountTests/Resources/ambrosia_preface_fixture.html`
- `Modules/Account/Tests/AccountTests/Resources/ao3-series-nav-empty.html`
- `Modules/Account/Tests/AccountTests/Resources/ao3-series-nav-page1-with-work-one.html`
- `Modules/Account/Tests/AccountTests/Resources/ao3-series-nav-page1.html`
- `Modules/Account/Tests/AccountTests/Resources/ao3-series-nav-page2.html`
- `Modules/Account/Tests/AccountTests/Resources/ao3-work-single-chapter.html`
- `Modules/Articles/Sources/Articles/AO3RegressionThreshold.swift`
- `Modules/Articles/Tests/ArticlesTests/AO3RegressionThresholdTests.swift`
- `Modules/Articles/Tests/ArticlesTests/ArticleSeriesEntryTests.swift`
- `Modules/ArticlesDatabase/Sources/ArticlesDatabase/AmbrosiaSQLiteImportTable.swift`
- `Modules/ArticlesDatabase/Sources/ArticlesDatabase/ArticleSQLiteExportTable.swift`
- `Modules/ArticlesDatabase/Sources/ArticlesDatabase/BookStateTable.swift`
- `Modules/ArticlesDatabase/Sources/ArticlesDatabase/ContentHTMLCompression.swift`
- `Modules/ArticlesDatabase/Tests/ArticlesDatabaseTests/AmbrosiaSQLiteImportAsymmetryTests.swift`
- `Modules/ArticlesDatabase/Tests/ArticlesDatabaseTests/AmbrosiaSQLiteImportTableTests.swift`
- `Modules/ArticlesDatabase/Tests/ArticlesDatabaseTests/ArticleSQLiteExportTableTests.swift`
- `Modules/ArticlesDatabase/Tests/ArticlesDatabaseTests/ArticlesTableUpdateTests.swift`
- `Modules/ArticlesDatabase/Tests/ArticlesDatabaseTests/BookKeySQLParityTests.swift`
- `Modules/ArticlesDatabase/Tests/ArticlesDatabaseTests/BookStateTableTests.swift`
- `Modules/ArticlesDatabase/Tests/ArticlesDatabaseTests/ClearContentHTMLTests.swift`
- `Modules/ArticlesDatabase/Tests/ArticlesDatabaseTests/ContentHTMLCompressionTests.swift`
- `Modules/ArticlesDatabase/Tests/ArticlesDatabaseTests/TestFixtures.swift`
- `Modules/RSCore/Sources/RSCoreResources/RSCoreResources.swift`
- `Modules/AO3Kit/Sources/AO3Kit/AO3ChapterHTMLExtractor.swift`
- `Modules/AO3Kit/Sources/AO3Kit/AO3HTMLHelpers.swift`
- `Modules/AO3Kit/Sources/AO3Kit/AO3ListingPagination.swift`
- `Modules/AO3Kit/Sources/AO3Kit/AO3PrefaceRenderer.swift`
- `Modules/AO3Kit/Sources/AO3Kit/AO3SearchResultsExtractor.swift`
- `Modules/AO3Kit/Sources/AO3Kit/AO3SeriesListingExtractor.swift`
- `Modules/AO3Kit/Sources/AO3Kit/AO3SummaryExtractor.swift`
- `Modules/RSParser/Sources/RSParser/Feeds/ParsedSeriesEntry.swift`
- `Modules/AO3Kit/Sources/AO3Kit/HTMLLiteTree.swift`
- `Modules/AO3Kit/Tests/AO3KitTests/AO3ChapterHTMLExtractorTests.swift`
- `Modules/AO3Kit/Tests/AO3KitTests/AO3PrefaceRendererTests.swift`
- `Modules/AO3Kit/Tests/AO3KitTests/AO3SearchResultsExtractorTests.swift`
- `Modules/AO3Kit/Tests/AO3KitTests/AO3SeriesListingExtractorTests.swift`
- `Modules/AO3Kit/Tests/AO3KitTests/AO3SummaryExtractorTests.swift`
- `Modules/RSParser/Tests/RSParserTests/Resources/ambrosia.json`
- `Modules/RSParser/Tests/RSParserTests/Resources/ao3-search-results.html`
- `Modules/RSParser/Tests/RSParserTests/Resources/ao3-series-listing.html`
- `Modules/RSParser/Tests/RSParserTests/Resources/ao3-work-adult-content-gate.html`
- `Modules/RSParser/Tests/RSParserTests/Resources/ao3-work-multi-chapter.html`
- `Modules/RSParser/Tests/RSParserTests/Resources/ao3-work-single-chapter.html`
- `Modules/RSParser/Tests/RSParserTests/Resources/ao3-work-two-series.html`
- `Modules/RSParser/Tests/RSParserTests/Resources/ao3-work-workskin.html`
- `Modules/RSParser/Tests/RSParserTests/Resources/longseries.html`
- `Modules/RSParser/Tests/RSParserTests/Resources/testfeed.atom`

### `Nectar-CI.xctestplan/` (1 file)

- `Nectar-CI.xctestplan`

### `Shared/` (11 files)

- `Shared/ArticleStyles/ArticleThemeColorExtractor.swift`
- `Shared/ArticleStyles/ArticleThemeOverrides.swift`
- `Shared/ArticleStyles/CSSImportExtractor.swift`
- `Shared/Exporters/ArticleCSVExporter.swift`
- `Shared/Extensions/ArticleFeedNaming.swift`
- `Shared/Extensions/SurfacePaletteNavigationBarAware.swift`
- `Shared/ManageStorage/ManageStorageViewModel.swift`
- `Shared/SmartFeeds/LastOpenedFeedDelegate.swift`
- `Shared/SmartFeeds/LovedFeedDelegate.swift`
- `Shared/SmartFeeds/ReadFeedDelegate.swift`
- `Shared/SmartFeeds/SmartFeedArticleGrouping.swift`

### `Tests/` (16 files)

- `Tests/NetNewsWire-iOSTests/AccentColorAssetsResolutionTests.swift`
- `Tests/NetNewsWire-iOSTests/AccentColorTableViewControllerSelectionTests.swift`
- `Tests/NetNewsWire-iOSTests/ArticleCSVExporterTests.swift`
- `Tests/NetNewsWire-iOSTests/ArticleRendererSeriesNavigationTests.swift`
- `Tests/NetNewsWire-iOSTests/ArticleRendererStripFakeParagraphIndentsTests.swift`
- `Tests/NetNewsWire-iOSTests/ArticleThemeColorExtractorTests.swift`
- `Tests/NetNewsWire-iOSTests/ArticleThemePlistFamilyTests.swift`
- `Tests/NetNewsWire-iOSTests/ArticleThemePreviewSampleTests.swift`
- `Tests/NetNewsWire-iOSTests/ArticleThemeSelectorCoverageTests.swift`
- `Tests/NetNewsWire-iOSTests/BadgeColorPaletteMigrationTests.swift`
- `Tests/NetNewsWire-iOSTests/BadgeColorTableTests.swift`
- `Tests/NetNewsWire-iOSTests/CSSImportExtractorTests.swift`
- `Tests/NetNewsWire-iOSTests/SettingsAccentColorLiveUpdateTests.swift`
- `Tests/NetNewsWire-iOSTests/SettingsCellBackgroundHostingTests.swift`
- `Tests/NetNewsWire-iOSTests/SurfacePaletteAssetsResolutionTests.swift`
- `Tests/NetNewsWire-iOSTests/TimelineCustomizerCellAccentTintTests.swift`

### `Themes/` (73 files)

24 new `.nnwtheme` bundles (article-view CSS themes) as of this snapshot, not
itemized individually here -- see `docs/theme-system.md` for the theme system
itself. Of these, only Black & White, Duskbloom, Ember, Powder Pink, Tumblr Blue
and Vintage Letter Green still ship in `Themes/`; the other 18 named below lived
in `gallery-themes/` at the time of this snapshot (see `docs/nnwtheme-format.md`).
**Stale as of the current tree:** `gallery-themes/` has grown well past 19 bundles
(85 at last count, including seven added after this drift entry was written:
Craft Table, Didone Editorial, Four Nations, Illuminated Codex, Mid-century
Jost, Screenplay, Sticker Pop). This section is a point-in-time diff against
upstream at the commit it describes, not a running total -- see
`docs/theme-gallery.md` for the current gallery-only theme count.
Names: `Aldine.nnwtheme`, `Beetlejuice.nnwtheme`, `Black & White.nnwtheme`, `Broadsheet.nnwtheme`, `Charcoal Rose.nnwtheme`, `Constellations.nnwtheme`, `Deco Line.nnwtheme`, `Dracula.nnwtheme`, `Dusky Purple.nnwtheme`, `Ember.nnwtheme`, `Kelmscott.nnwtheme`, `Kennerley.nnwtheme`, `Marigold Press.nnwtheme`, `Midnight Teal.nnwtheme`, `Moonlit Wisteria.nnwtheme`, `Pastel Whimsy.nnwtheme`, `Poudre et Plume.nnwtheme`, `Powder Pink.nnwtheme`, `Rosarivo.nnwtheme`, `Rosé Pine Dawn.nnwtheme`, `Rosé Pine Moon.nnwtheme`, `Rosé Pine.nnwtheme`, `Tumblr Blue.nnwtheme`, `Vintage Letter Green.nnwtheme`.

### `appstore/` (1 file)

- `appstore/source.template.json`

### `buildscripts/` (1 file)

- `buildscripts/theme-generation/generate_ported_themes.py`

### `docs/` (22 files)

This project's own documentation set (including this file). Declared as
6 files as of this audit's original snapshot; the topic-doc set has grown
substantially since (new docs split out, `console-warnings.md` added,
then `investigate-later.md` added during a later vibecoding-cleanup
pass and since removed) and was not kept in sync here — see the correction note above for
`nectar-architecture.md`'s deletion, which is one but not the only cause.
The overall Summary table's 224 Nectar-original total has not been
recomputed to reflect this specific +16; treat it as a further stale
input on top of the already-noted `nectar-architecture.md` discrepancy.

### `iOS/` (31 files)

- `iOS/Article/AO3AuthenticatedWebViewController.swift`
- `iOS/Article/ShareAO3SeriesLinkActivity.swift`
- `iOS/Article/TableOfContentsViewController.swift`
- `iOS/Import/AO3LinkListImportView.swift`
- `iOS/Import/OPMLImportCoordinator.swift`
- `iOS/MainTimeline/Cell/BadgeColorTable.swift`
- `iOS/Nectar-iOS-Bridging-Header.h`
- `iOS/Resources/About.rtf`
- `iOS/Resources/Assets.xcassets/archiveOfOurOwnFeedIcon.imageset/Contents.json`
- `iOS/Resources/Assets.xcassets/archiveOfOurOwnFeedIcon.imageset/archiveOfOurOwnFeedIcon.svg`
- `iOS/Resources/Assets.xcassets/listBackgroundColor.colorset/Contents.json`
- `iOS/Resources/Assets.xcassets/settingsBackgroundColor.colorset/Contents.json`
- `iOS/Resources/Assets.xcassets/settingsCellBackgroundColor.colorset/Contents.json`
- `iOS/Resources/Credits.rtf`
- `iOS/Resources/Dedication.rtf`
- `iOS/Resources/Nectar-dev.entitlements`
- `iOS/Resources/Nectar.entitlements`
- `iOS/Resources/Thanks.rtf`
- `iOS/Settings/AO3AccountSettingsView.swift`
- `iOS/Settings/AO3ChallengeSolverViewController.swift`
- `iOS/Settings/AO3LoginViewController.swift`
- `iOS/Settings/AO3SearchResultsFetchCoordinator.swift`
- `iOS/Settings/AccentColorTableViewController.swift`
- `iOS/Settings/ArticleThemeListView.swift`
- `iOS/Settings/ArticleThemePreviewWebView.swift`
- `iOS/Settings/BadgeColorPalettePreviewCell.swift`
- `iOS/AccountStats/AccountStatsView.swift` (merged Library Stats & Storage)
- `iOS/Settings/SettingsBackgroundPalette.swift`
- `iOS/Settings/StatsVisibilityCell.swift`
- `iOS/Settings/SurfacePaletteAware.swift`
- `iOS/Settings/SurfacePalettePreviewCell.swift`

### `make-zip.sh/` (1 file)

- `make-zip.sh`

### `project.yml/` (1 file)

- `project.yml`

### `scripts/` (4 files)

- `scripts/repo.sh`
- `scripts/repo2.sh`
- `scripts/setup.sh`
- `scripts/update_source.py`
## Modified from upstream

Same path in both trees, different content. This is the highest-value list for
code review or regression triage -- anything not here is either untouched or
wholly new (see above). One-line reasons are given only where already confirmed
by this session's tracing or by one of the topic docs indexed in `CLAUDE.md`;
everything else is listed without a guessed reason, per this project's own
rule against asserting things that haven't been verified by reading the code.

### `.github/` (1 file)

- `.github/workflows/ci.yml`

### `.gitignore/` (1 file)

- `.gitignore`

### `.swiftlint.yml/` (1 file)

- `.swiftlint.yml`

### `CODE_OF_CONDUCT.md/` (1 file)

- `CODE_OF_CONDUCT.md`

### `CONTRIBUTING.md/` (1 file)

- `CONTRIBUTING.md`

### `Modules/` (67 files)

- `Modules/Account/Package.swift`
- `Modules/Account/Sources/Account/Account.swift`
- `Modules/Account/Sources/Account/AccountDelegate.swift`
- `Modules/Account/Sources/Account/AccountError.swift`
- `Modules/Account/Sources/Account/AccountManager.swift` -- AO3/Ambrosia account wiring
- `Modules/Account/Sources/Account/AccountSettings.swift`
- `Modules/Account/Sources/Account/DataExtensions.swift`
- `Modules/Account/Sources/Account/Feed.swift`
- `Modules/Account/Sources/Account/FeedSettings.swift`
- `Modules/Account/Sources/Account/FeedSettingsDatabase.swift`
- `Modules/Account/Sources/Account/FeedSettingsImporter.swift`
- `Modules/Account/Sources/Account/LocalAccount/LocalAccountDelegate.swift` -- AO3/Ambrosia account delegate hooks
- `Modules/Account/Sources/Account/LocalAccount/LocalAccountRefresher.swift` -- AO3/Ambrosia refresh routes
- `Modules/Account/Sources/Account/SidebarItem.swift`
- `Modules/Account/Tests/AccountTests/FeedSettingsImporterTests.swift`
- `Modules/ActivityLog/Package.swift`
- `Modules/ActivityLog/Sources/ActivityLog/Activity.swift`
- `Modules/ActivityLog/Sources/ActivityLog/ActivityKind.swift`
- `Modules/ActivityLog/Sources/ActivityLog/ActivityLog.swift`
- `Modules/ActivityLog/Sources/ActivityLog/ActivityOwner.swift`
- `Modules/ActivityLog/Sources/ActivityLog/Resources/Localizable.xcstrings`
- `Modules/Articles/Package.swift`
- `Modules/Articles/Sources/Articles/Article.swift`
- `Modules/Articles/Sources/Articles/ArticleStatus.swift`
- `Modules/ArticlesDatabase/Package.swift`
- `Modules/ArticlesDatabase/Sources/ArticlesDatabase/ArticlesDatabase.swift`
- `Modules/ArticlesDatabase/Sources/ArticlesDatabase/ArticlesTable.swift` -- bookKey/BookStateTable integration -- see docs/database.md
- `Modules/ArticlesDatabase/Sources/ArticlesDatabase/Constants.swift` -- new table/column constants for BookStateTable etc.
- `Modules/ArticlesDatabase/Sources/ArticlesDatabase/Extensions/Article+Database.swift`
- `Modules/ArticlesDatabase/Sources/ArticlesDatabase/Extensions/ArticleStatus+Database.swift`
- `Modules/ArticlesDatabase/Sources/ArticlesDatabase/Extensions/ParsedArticle+Database.swift`
- `Modules/ArticlesDatabase/Sources/ArticlesDatabase/StatusesTable.swift`
- `Modules/ErrorLog/Package.swift`
- `Modules/FeedFinder/Package.swift`
- `Modules/HTMLMetadata/Package.swift`
- `Modules/HTMLMetadata/Sources/HTMLMetadata/HTMLMetadataDownloader.swift`
- `Modules/Images/Package.swift`
- `Modules/Images/Sources/Images/IconImage.swift`
- `Modules/RSCore/Package.swift`
- `Modules/RSCore/Sources/RSCore/CoalescingQueue.swift`
- `Modules/RSCore/Sources/RSCore/RSScreen.swift`
- `Modules/RSCore/Sources/RSCore/UIKit/PoppableGestureRecognizerDelegate.swift`
- `Modules/RSCore/Tests/RSCoreTests/Resources/apple.html`
- `Modules/RSCore/Tests/RSCoreTests/Resources/daringfireball.html`
- `Modules/RSDatabase/Package.swift`
- `Modules/RSDatabase/Sources/RSDatabase/DatabaseTable.swift`
- `Modules/RSParser/Package.swift`
- `Modules/RSParser/Sources/RSParser/Feeds/JSON/JSONFeedParser.swift`
- `Modules/RSParser/Sources/RSParser/Feeds/ParsedItem.swift` -- carries new AO3/series metadata fields -- see ParsedSeriesEntry.swift (Nectar-original)
- `Modules/RSParser/Sources/RSParser/Feeds/XML/AtomParser.swift` -- AO3 Atom feed handling
- `Modules/RSParser/Sources/RSParser/Feeds/XML/RSSItem.swift`
- `Modules/RSParser/Sources/RSParser/Feeds/XML/RSSParser.swift` -- AO3 RSS feed handling
- `Modules/RSParser/Sources/RSParser/XML/XMLEncoding.swift`
- `Modules/RSParser/Tests/RSParserTests/Feeds/JSON/JSONFeedParserTests.swift`
- `Modules/RSParser/Tests/RSParserTests/Resources/coco.html`
- `Modules/RSParser/Tests/RSParserTests/Resources/donthitsave.xml`
- `Modules/RSParser/Tests/RSParserTests/Resources/kc0011.rss`
- `Modules/RSParser/Tests/RSParserTests/Resources/livemint.xml`
- `Modules/RSParser/Tests/RSParserTests/Resources/macworld.rss`
- `Modules/RSParser/Tests/RSParserTests/TestHelpers.swift`
- `Modules/RSParser/Tests/RSParserTests/XML/XMLEncodingTests.swift`
- `Modules/RSTree/Package.swift`
- `Modules/RSWeb/Package.swift`
- `Modules/RSWeb/Sources/RSWeb/Downloader.swift`
- `Modules/RSWeb/Sources/RSWeb/WebServices/TestingURLProtocol.swift`
- `Modules/SyncDatabase/Package.swift`
- `Modules/SyncDatabase/Sources/SyncDatabase/SyncStatus.swift`

### `NetNewsWire-iOS.xctestplan/` (1 file)

- `NetNewsWire-iOS.xctestplan`

### `README.md/` (1 file)

- `README.md`

### `Shared/` (33 files)

- `Shared/AccountType+Helpers.swift`
- `Shared/Activity/ActivityManager.swift`
- `Shared/ActivityLog/ActivityLogViewModel.swift`
- `Shared/Article Rendering/ArticleRenderer.swift`
- `Shared/Article Rendering/WebViewConfiguration.swift`
- `Shared/Article Rendering/core.css`
- `Shared/Article Rendering/main.js`
- `Shared/Article Rendering/stylesheet.css`
- `Shared/Article Rendering/template.html`
- `Shared/ArticleStyles/ArticleTheme.swift`
- `Shared/ArticleStyles/ArticleThemePlist.swift`
- `Shared/Assets.swift` -- accent-color and surface-palette asset accessors added
- `Shared/Commands/MarkStatusCommand.swift`
- `Shared/DefaultAccountNames.xcstrings`
- `Shared/Extensions/ArticleStringFormatter.swift`
- `Shared/Extensions/ArticleUtilities.swift`
- `Shared/Extensions/IconImageView.swift`
- `Shared/Extensions/RSImage+Extensions.swift`
- `Shared/Extensions/SmallIconProvider.swift`
- `Shared/IconImageCache.swift`
- `Shared/Localizable.xcstrings`
- `Shared/SmartFeeds/PseudoFeed.swift`
- `Shared/SmartFeeds/SmartFeed.swift`
- `Shared/SmartFeeds/SmartFeedsController.swift`
- `Shared/SmartFeeds/StarredFeedDelegate.swift`
- `Shared/SmartFeeds/TodayFeedDelegate.swift`
- `Shared/SmartFeeds/UnreadFeed.swift`
- `Shared/Timeline/ArticleArray.swift`
- `Shared/Timeline/ArticleSorter.swift`
- `Shared/Timeline/FetchRequestOperation.swift`
- `Shared/UserInfoKey.swift`
- `Shared/UserNotifications/UserNotificationManager.swift`

### `Technotes/` (1 file)

- `Technotes/Themes.md` -- since moved to `docs/nnwtheme-format.md`;
  `Technotes/` itself was removed once every remaining file in it was
  confirmed to be unmodified, unreferenced upstream boilerplate

### `Tests/` (1 file)

- `Tests/NetNewsWire-iOSTests/ActivityItemSourceTests.swift`

### `Themes/` (9 files)

- `Themes/Appanoose.nnwtheme/template.html`
- `Themes/Biblioteca.nnwtheme/stylesheet.css`
- `Themes/Biblioteca.nnwtheme/template.html`
- `Themes/Hyperlegible.nnwtheme/stylesheet.css`
- `Themes/NewsFax.nnwtheme/template.html`
- `Themes/Promenade.nnwtheme/template.html`
- `Themes/Sepia.nnwtheme/stylesheet.css`
- `Themes/Tiqoe Dark.nnwtheme/stylesheet.css`
- `Themes/Verdana Revival.nnwtheme/stylesheet.css`

### `buildscripts/` (3 files)

- `buildscripts/build_and_test.sh`
- `buildscripts/crash-logs.sh`
- `buildscripts/quiet_build_and_test.sh`

### `iOS/` (46 files)

- `iOS/AccountStats/AccountStatsView.swift`
- `iOS/Import/SmartAddSheetView.swift`
- `Modules/AppChrome/Sources/AppChrome/Palettes.swift` -- AccentColor/SurfacePalette/BadgeColorPalette/HighlightPalette enums (see app-chrome-palette.md); `iOS/AppDefaults.swift` only stores the selections
- `iOS/AppDelegate.swift`
- `iOS/Article/ArticleSearchBar.swift`
- `iOS/Article/ArticleViewController.swift`
- `iOS/Article/ContextMenuPreviewViewController.swift`
- `iOS/Article/ImageTransition.swift`
- `iOS/Article/PreloadedWebView.swift`
- `iOS/Article/WebViewController.swift`
- `iOS/CurrentActivity/CurrentActivityView.swift`
- `iOS/Inspector/AccountInspectorViewController.swift`
- `iOS/Inspector/ShelfInspectorView.swift`
- `iOS/Inspector/Inspector.storyboard`
- `iOS/KeyboardManager.swift`
- `iOS/MainFeed/Collection View Cells/MainFeedCollectionViewCell.swift`
- `iOS/MainFeed/Collection View Cells/MainFeedCollectionViewFolderCell.swift`
- `iOS/MainFeed/MainFeedCollectionViewController.swift` -- AO3/Ambrosia feed additions, accent-color button retinting (see accent-color-light-dark-fix.patch), chevron-only back button on the timeline screen (`backButtonDisplayMode = .minimal`)
- `iOS/MainFeed/RefreshProgressView.swift`
- `iOS/MainTimeline/Cell/MainTimelineCell.swift`
- `iOS/MainTimeline/Cell/MainTimelineCellData.swift`
- `iOS/MainTimeline/Cell/MainTimelineCellLayout.swift`
- `iOS/MainTimeline/MainTimelineModernViewController.swift` -- AO3/Ambrosia timeline additions, accent-color button retinting (see accent-color-light-dark-fix.patch), streamlined timeline context menu (hides `Mark Above as Read`, `Mark Below as Read`, and `Mark All in Shelf as Read` from the UI while retaining the underlying coordinator/controller methods; moves Copy and Export as EPUB into the native Share Sheet via `applicationActivities`), and trailing swipe replaces `More` with `Love`/`Unlove` and renames Read Later `Remove` to `Unsave`
- `iOS/MainTimeline/MarkAsReadAlertController.swift`
- `iOS/Resources/Assets.xcassets/AppIcon.appiconset/Contents.json`
- `iOS/Resources/Info.plist` -- `UIDesignRequiresCompatibility` = true, opts the app out of iOS 26 Liquid Glass rendering. Apple ignores this key once built with the iOS 27 SDK (confirmed in Apple's own key documentation and the iOS 27 beta release notes), so this is a temporary bridge, not a durable setting -- revisit before adopting Xcode 27.
- `iOS/Resources/main_ios.js`
- `iOS/Resources/page.html`
- `iOS/RootSplitViewController.swift`
- `iOS/SceneCoordinator.swift`
- `iOS/SceneDelegate.swift` -- accent-color window.tintColor plumbing (see accent-color-light-dark-fix.patch)
- `iOS/Settings/AboutView.swift`
- `iOS/Settings/ActivityLogView.swift`
- `iOS/Settings/AddAccountViewController.swift`
- `iOS/Settings/ColorPaletteTableViewController.swift` -- Surface Palette settings screen -- see naming-scheme note (ColorPalette/SurfacePalette/surfaceTint three-namer)
- `iOS/Settings/DinosaursView.swift`
- `iOS/Settings/ErrorLogView.swift`
- `iOS/Settings/SettingsComboTableViewCell.swift`
- `iOS/Settings/SettingsViewController.swift`
- `iOS/Settings/TimelineCustomizerCell.swift`
- `iOS/Settings/TimelineCustomizerCollectionViewController.swift`
- `iOS/UIKit Extensions/UIViewController+Extras.swift`
- `iOS/UIKit Extensions/VibrantButton.swift`
- `iOS/UIKit Extensions/VibrantLabel.swift`
- `iOS/UIKit Extensions/VibrantTableViewCell.swift`

### `xcconfig/` (3 files)

- `xcconfig/NetNewsWire_iOSTests_target.xcconfig`
- `xcconfig/NetNewsWire_iOSapp_target.xcconfig`
- `xcconfig/common/NetNewsWire_codesigning_common.xcconfig`

## Regeneration procedure

Run the checked-in diff script against a local NetNewsWire checkout or Repomix XML snapshot:

```bash
python3 scripts/upstream-diff.py --upstream ../NetNewsWire --tracked-only
python3 scripts/upstream-diff.py --upstream ../NetNewsWire --json
```

1. **Refresh the upstream checkout** (or capture a fresh Repomix XML) and record its commit SHA, `git describe`, and date in **Snapshot provenance** above.
2. **Triage `Upstream-Tracked` diffs** (`--tracked-only`) alongside upstream's `Technotes/ReleaseNotes-iOS.markdown` for `[Security / Privacy / Crash / WebKit / RSWeb / RSParser / LocalAccount]` fixes.
3. **Update the Summary table and Change log** below with the date, upstream commit/tag, and key movements.

## Change log

- **2026-12-15**: Checked in `scripts/upstream-diff.py` and refreshed this ledger against upstream NetNewsWire (`iOS-7.4-7250-4-ga80656c6c`, `a80656c6cb61c01344c1277b0e872d7e97080613`). Added **Ownership Tiers** and **Explicitly Rejected Upstream Changes** tables, and removed stale entries for moved/deleted files (`Shared/ArticleStyles/ArticleThemesManager.swift`, `iOS/Account/Account.storyboard`, `iOS/Settings/Settings.storyboard`).

- **2026-08-19**: Unified the previously-separate top/bottom article
  toolbar customization screens (`ArticleToolbarCustomizerViewController`
  + `BottomToolbarCustomizerViewController`, and their four backing cell
  types) into one `ToolbarsCustomizerViewController` driven by a
  `ToolbarBar` (`.top`/`.bottom`) segmented control, per
  `docs/settings-screen.md`'s "Toolbars screen" section. Net file churn:
  7 deleted (`ArticleToolbarCustomizerViewController.swift`,
  `BottomToolbarCustomizerViewController.swift`,
  `ArticleToolbarToggleCell.swift`, `BottomToolbarToggleCell.swift`,
  `ArticleToolbarOverflowToggleCell.swift`,
  `ArticleToolbarPreviewCell.swift`, `BottomToolbarPreviewCell.swift`),
  5 added (`ToolbarFunctionCell.swift`, `ToolbarOverflowToggleCell.swift`,
  `ToolbarPreviewCell.swift`, `ToolbarsCustomizerViewController.swift`,
  `Tests/NetNewsWire-iOSTests/UnifiedToolbarsMigrationTests.swift`), all
  under `iOS/Settings/` unless noted. None of the deleted/added files
  appear in either the `iOS/` "Nectar-original" or "Modified from
  upstream" bucket lists above by name, and this pass did not rerun the
  full Repomix diff against an upstream snapshot to re-bucket them --
  the bucket lists and file counts above are otherwise unchanged from
  the 2026-08-10 audit and should not be read as reflecting this
  churn until the next full regeneration pass. This is itself a
  Nectar-specific deviation with no upstream NetNewsWire counterpart
  (upstream's article reader toolbars are fixed, not user-customizable),
  consistent with the two screens it replaces.
- **2026-08-18**: Added `UIDesignRequiresCompatibility` = true to
  `iOS/Resources/Info.plist` to opt the app out of iOS 26 Liquid Glass
  rendering while the UI is adapted. Annotated the existing
  `iOS/Resources/Info.plist` entry under "Modified from upstream" ->
  `iOS/` accordingly. Note this key is ignored once the app is built with
  the iOS 27 SDK, so it's a temporary measure, not a long-term fix.
- **2026-08-10**: First version of this file. Generated from a Repomix
  snapshot of upstream NetNewsWire (version identified via the snapshot's own
  `Technotes/Status.md` as iOS 7.1/7.1.1, Mac 7.1.1 -- exact commit SHA not
  captured, see "Snapshot provenance" above) diffed against the Nectar tree
  as of this audit. 466 identical, 173 modified, 225 Nectar-original
  (excluding scratch/build-artifact noise), 553 upstream-only (299 of which
  are out-of-scope macOS/widget/extension targets Nectar doesn't build; 254
  are genuinely deleted backends/features, itemized under "Deleted from
  upstream" above).

## Theme state hooks

Nectar adds a hidden `#nectarState` span at the start of the article body, a `setNectarState` function in `main.js`, and `data-kind`/`data-value` attributes on AO3 preface rows. Upstream NetNewsWire has none of these. See `nnwtheme-format.md`, "Nectar state hooks".

## Optional Full-Text Search (FTS5)

Unlike upstream NetNewsWire (where the `search` FTS5 table is unconditionally created and maintained), Nectar makes FTS5 optional via `FullTextSearchPreference` (`AO3Kit`), `ArticlesDatabase+OptionalFTS.swift`, metadata `LIKE` fallback + partial-index union in `ArticlesTable+FetchingAndSaving.swift` and `ArticlesTable+LibrarySearch.swift`, bidirectional restore reconciliation in `BackupManager.importBackup`, and storage/rebuild controls in `AccountStatsView.swift`.
