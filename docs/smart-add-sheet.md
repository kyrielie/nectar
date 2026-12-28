# Smart Add Sheet (`SmartAddSheetView`)

`SmartAddSheetView` (`iOS/Import/SmartAddSheetView.swift`) is Nectar's unified "Add Links" modal sheet, presented on `rootSplitViewController` via `SceneCoordinator.modalPresenterController()` from `SceneCoordinator.showAddFeed(initialFeed:initialFeedName:)`, `presentSmartAddFromReader(initialText:preferredManualShelf:from:)`, or `presentSmartAddFromExternalURL(initialText:)` (all preserving the active timeline and article selection while the sheet is open, and pre-selecting `preferredManualShelf` when provided) via `SmartAddHostingController`. Tapping "Open Shelf" routes through `SceneCoordinator.openFeedFromModal(_:dismissing:)`, which discloses and selects the shelf underneath the sheet without animation before dismissing it in a single reveal. It replaces the retired `AddFeedViewController` and `AO3LinkListImportView` screens, handling pasted AO3 works, AO3 series, AO3 live listing shelves, and RSS/Atom/JSON feeds in one triage flow.

## Core Files

- `iOS/Import/SmartAddSheetView.swift`: `SmartAddHostingController`, `SmartAddSheetView.makeHostingController`, `Form` layout, input card, resolution controls, destination controls, toast overlay, and post-import status/retry UI.
- `iOS/Import/SmartAddRowViews.swift`: `SelectableCheckmarkRow`, `SmartAddOneTimeRow`, `SmartAddLiveShelfRow`, `SmartAddIgnoredLinkRow`, `SmartAddOverLimitRow`, `SmartAddRateLimitBanner`, and `SmartAddChip`.
- `iOS/Import/SmartAddViewModel.swift`: `@MainActor` state machine for triage selection, opt-in metadata resolution, rate-limit observation, toast auto-dismissal, one-time import submission, series retry, and sheet reset.
- `iOS/Import/SmartAddImportCoordinator.swift`: serial live-shelf subscription runner (`createLiveShelvesSerially`) with pre-flight sign-in check (`.requiresSignIn`), AO3 cooldown check (`.pausedForRateLimit`), and 3.5 s (+ jitter) pacing between AO3 subscriptions.
- `Modules/AO3Kit/Sources/AO3Kit/LinkTriageParser.swift`: pure parser classifying pasted text into three buckets (`oneTimeItems`, `liveShelves`, `ignoredLinks`).
- `Modules/AO3Kit/Sources/AO3Kit/AO3LightweightMetadataFetcher.swift`: `@concurrent` single-work Page 1 metadata fetcher (`fetchWorkMetadata(workID:)`).
- `Modules/AO3Kit/Sources/AO3Kit/AO3ImportedWorkParsedItem.swift`: shared `ParsedItem` builder for AO3 lightweight metadata used by both `Account.importAO3Items` and `AO3ImportMetadataQueue.applyMetadata`.
- `Modules/AO3Kit/Sources/AO3Kit/AO3SeriesListingFetcher.swift`: pure series-listing page and overview fetcher (`fetchListingPage`, `fetchSeriesListingPage`, `fetchSeriesOverview`) delegated to by `AO3SeriesNavigator`.

## Triage Buckets and Selection Rules

`LinkTriageParser.parse(_:)` extracts HTTP(S) URLs from pasted text, deduplicates AO3 works by `work:<id>` and series by `series:<id>`, and sorts them into three buckets:

1. **Works & Series (`oneTimeItems`)**: AO3 work and series URLs. Newly discovered items auto-select; user deselections are preserved across subsequent edits. Each item exposes `canonicalDisplayString` (`archiveofourown.org/works/<id>` or `archiveofourown.org/series/<id>`).
2. **Live Shelves (`liveShelves`)**: recognized AO3 listing pages (tag, search, author, bookmarks, collections, Marked for Later, History) and RSS/Atom/JSON feed URLs, plus single-URL autodiscovery promotion.
   - Single valid live shelf: auto-selected when newly discovered (and not re-selected if the user unchecks it and edits unrelated text).
   - Multiple live shelves: unselected by default.
   - Over-limit filtered AO3 URLs (`exceedsLongURLLimit == true`, matching `AO3FilterURLLength.exceedsLimit`, i.e., `> 4096` UTF-8 bytes with `work_search[` parameters): hard-blocked, non-selectable, and skipped on submit.
3. **Other Links (`ignoredLinks`)**: unrecognized URLs shown in a collapsed `Other Links (N)` disclosure group. Unselected by default; selecting an eligible link attempts feed autodiscovery. Over-limit filtered AO3 URLs in this bucket (`IgnoredLink.exceedsLongURLLimit`) are also hard-blocked and non-selectable.

`appendPastedText(_:)` parses incoming paste text before mutating `rawText`: if no supported links are found, it shows a toast (`"No supported links found"`) and leaves `rawText` untouched; if every parsed ID is already present, it shows `"Link(s) already in list"` and leaves `rawText` untouched.

## Opt-In In-Triage Metadata Resolution

Resolution is foreground, opt-in ("Resolve Metadata" in the Works header), and scoped strictly to selected one-time items whose `resolvedItems` entry is `nil`, `.failed`, or `.requiresSignIn` while `isAO3SignedIn` is `true`.

- **Works**: `AO3LightweightMetadataFetcher.fetchWorkMetadata(workID:)` fetches `/works/<id>?view_adult=true` (never `view_full_work=true`, no chapter bodies) through `AO3RequestCoordinator.shared.execute(..., policy: .defaultPaced)` with authenticated-first -> anonymous fallback and `AO3WorkPageClassifier.classifyLightweight`.
- **Series**: `AO3SeriesListingFetcher.fetchSeriesOverview(ao3SeriesID:)` fetches page 1 via `fetchListingPage` and parses `AO3SeriesListingExtractor.overview(fromSeriesListingHTML:)` off `@MainActor` (`Task.detached`).
- **Pacing**: `SmartAddViewModel`'s resolution loop adds no sleeps of its own; spacing comes solely from `AO3Pacer` inside `AO3RequestCoordinator`. This is faster than `AO3ImportMetadataQueue`'s background 5.5 s delay because resolution is interactive and user-driven.
- **State machine (`ResolutionState`)**: `.idle`, `.running(completed:total:)`, `.paused(completed:total:)`, `.rateLimited(completed:total:resumeDate:)`.
  - Pause stops after the in-flight item finishes and keeps its result.
  - Cancel cancels the task, clears the pending queue, returns to `.idle`, and keeps already-resolved items.
  - A 429 leaves the rate-limited item at the head of the queue, enters `.rateLimited`, and surfaces "Retry Remaining" (which checks `AO3RateLimit.activeResumeDate()` before resuming).
  - Locked works (`.registrationRequired`, `.sessionEnded`, `.signInRequired`) record `.requiresSignIn`; signing in posts `.ao3SessionDidChange`, flipping `isAO3SignedIn` and automatically making those rows eligible to resolve again.

## Import, Series Expansion, and Retry Semantics

- `SmartAddViewModel.submit()` cancels any in-flight resolution (preserving already-resolved metadata), sets `hasSubmitted = true` immediately so the `Import` section shows live progress, and calls `account.importAO3Items(...)` with:
  - `resolvedWorkMetadata`: map of `workID -> AO3LightweightMetadata` for selected resolved works (applied to newly inserted rows and to existing unfetched placeholder stubs where `contentHTML == nil`, so downloaded works never lose stored `contentHTML`).
  - `expandSeries: true`: the sheet always expands selected series (up to 3 pages per series via `AO3SeriesNavigator.importSeriesOneTime`), regardless of `AO3PrefetchNewWorksPreference`. (The older `importAO3Links` helper still honors `AO3PrefetchNewWorksPreference`.)
  - `fetchMetadataInBackground: false`: the sheet no longer enqueues unresolved works into `AO3ImportMetadataQueue`; unresolved works are saved as `"AO3 Work <ID>"` stubs and load metadata when opened or via explicit resolution before adding.
- If a 429 occurs mid-series-expansion, `Account.importAO3Items` returns the remaining `unprocessedSeriesIDs` along with `firstUnprocessedSeriesStartPage` so "Retry Remaining" (`retryRemainingImport()`) resumes directly on the rate-limited page (e.g., page 2) without re-fetching earlier pages.
- `SmartAddImportCoordinator.createLiveShelvesSerially` checks `candidate.requiresAO3SignIn && !AO3SessionStore.isSignedIn` before any network request and records `.requiresSignIn` without blocking subsequent non-AO3 candidates.
- `resetToEmpty()` ("Import More Works") is a no-op while `isImportInFlight` is `true` (to avoid clobbering live-shelf callbacks); once idle, it clears state and re-targets `importedFeed` as the selected existing shelf.

## In-Reader AO3 Work and Series Link Import

`ReaderAO3LinkCoordinator.swift`, `AO3SeriesPreviewSheet.swift`, and `AO3ArticleLinkImportPolicy.swift` handle AO3 work links (`/works/<id>`, `/collections/<name>/works/<id>`) and series links (`/series/<id>`) inside rendered works:

- **Guards:** Links to the currently open work (`AO3Link.workID(fromBookKey: article.bookKey)`) and links to a series the current work already belongs to (`article.series`) are excluded so chapter links and inline series navigation are unaffected.
- **Single-tap behavior (`AppDefaults.shared.ao3WorkLinkTapBehavior`):** Defaults to `.openAddLinks` (presents `SmartAddSheetView` via `SceneCoordinator.presentSmartAddFromReader(...)` without clearing the active timeline). When `ao3WorkLinkTapBehavior` is `.openAddLinks` or `.importToShelf` and a tapped AO3 work already exists in the local database (`ao3-work:<id>` via `Account.fetchArticlesAsync(bookKeys:)`), Nectar skips the import flow and opens the existing work directly via `SceneCoordinator.selectArticleDirectly(_:account:)` (preferring downloaded copies and the current shelf). For new works or series, `.importToShelf` imports directly into the current manual shelf with a floating reader banner ("Imported to <Shelf>" / "Already in <Shelf>"), falling back to the Add Links sheet when the current timeline is not a manual shelf. `.openInBrowser` routes through `InAppLinkRouter`.
- **Long-press context menu (`WKUIDelegate`):** Prepends "Open in Nectar" when an AO3 work already exists in the local database, followed by direct shelf import (when on a manual shelf), Add Links, Open on AO3, Copy Link, and Share without loading a WebKit link preview (avoiding unpaced background requests to AO3).

## iOS Share Extension (`NectarShareExtension` — currently unbundled)

`NectarShareExtension` (`ShareExtension/ShareViewController.swift`, `ShareExtension/Info.plist`, and `xcconfig/Nectar_ShareExtension_target.xcconfig`) exists in the repository to share AO3 links, series URLs, RSS feeds, or text containing links from Safari and other iOS apps directly into Nectar's Add Links sheet. It is currently unbundled from `project.yml` (not embedded in `Nectar-iOS`) to save an App ID slot on free sideloading accounts and because responder-chain `openURL:options:completionHandler:` handoff is unreliable from some host apps:

- **No App Group required:** Shared URLs and plain text are normalized and deduplicated by `ShareExtensionHandoff` (`Shared/ShareExtension/ShareExtensionHandoff.swift`, compiled into both the extension and the host app) and passed via `nectar://smart-add?text=<encoded>`, so sideloaded builds work without `com.apple.security.application-groups` entitlements.
- **Host app routing:** `SceneDelegate.scene(_:openURLContexts:)` decodes `nectar://smart-add` payloads via `ShareExtensionHandoff.extractPayloadText(from:)` and calls `SceneCoordinator.presentSmartAddFromExternalURL(initialText:)`, which preserves the active timeline/article selection and pre-selects the active manual shelf when applicable.

## Surface Palette Wiring

`SmartAddSheetView.makeHostingController` mirrors `SettingsView.makeHostingController`: it wraps `SmartAddSheetView` in `.surfacePaletteAware(observer:)` inside `SmartAddHostingController`, refreshes `SurfacePaletteObserver` via `observeTraits([.userInterfaceStyle])`, and applies `.surfacePaletteListBackground()` on the `Form` and `.surfacePaletteRowBackground()` on each `Section`.

## Test Map

- `Modules/AO3Kit/Tests/AO3KitTests/LinkTriageParserTests.swift`: long-URL limit alignment (`AO3FilterURLLength.exceedsLimit`), `IgnoredLink.exceedsLongURLLimit`, non-AO3 long URLs, `OneTimeItem.canonicalDisplayString`.
- `Modules/AO3Kit/Tests/AO3KitTests/AO3WorkPageClassifierTests.swift`: `classifyLightweight` outcomes (success, 429, 404, 5xx, registration wall, Cloudflare, hidden-until-revealed).
- `Modules/AO3Kit/Tests/AO3KitTests/AO3SeriesListingExtractorTests.swift`: `overview(fromSeriesListingHTML:)` title, page-1 work count, total pages, and empty/malformed HTML.
- `Modules/AO3Kit/Tests/AO3KitTests/AO3LightweightMetadataFetcherTests.swift`: auth-first, anonymous fallback, registration wall session end, 429 cooldown, no `view_full_work=true`.
- `Modules/Account/Tests/AccountTests/AO3LinkListImportAccountTests.swift`: `resolvedWorkMetadata` persistence, `expandSeries` override, `unprocessedSeriesIDs` on 429, `onSeriesProcessed` callback.
- `Modules/Account/Tests/AccountTests/AO3SeriesNavigatorTests.swift`: `fetchSeriesOverview` happy path and failure cases.
- `Tests/NetNewsWire-iOSTests/SmartAddAndInspectorTests.swift`: selection/reparse rules, over-limit non-selectability, resolution loop (happy path, pause/resume, 429/retry, cancel/text-edit, locked-work sign-in), submit persistence, series 429 retry, `resetToEmpty`, paste validation toasts, and `SmartAddImportCoordinator` `.requiresSignIn` handling.
