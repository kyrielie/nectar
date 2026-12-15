# AO3 search-results: fetching an arbitrary page

Companion to `ao3-integration.md`'s "AO3 search subscriptions" section
(the fetch/retry/pagination stack this builds on) and `settings-screen.md`
(the feed inspector, where the UI described below lives). Confirmed
against the code as of this doc's own commit — see "Keeping this
current" in `CLAUDE.md` for what that means.

## What this is

Beyond "Load more results" (always the next sequential page), a person
can type any page number into the feed inspector for an AO3
search-results feed and fetch that page directly. Fetching is always
additive — refetching an already-fetched page adds any new works, never
removes any (same rule "Load more" already followed).

## Data model

`FeedSettings.ao3SearchFetchedPages: Set<Int>?` — every page
successfully fetched so far for this feed, stored as JSON text on the
`feedSettings` row (`FeedSettingsDatabase.swift`, `Column.ao3SearchFetchedPages`).
Replaces the old single-integer `ao3SearchLastFetchedPage`, which is left
in the schema, unused, for existing rows to backfill from
(`FeedSettingsDatabase.backfillFetchedPagesFromLegacyColumn(_:)`, run once
inside the same migration block that adds the column). The backfill is
exact, not a guess: every page fetched before this feature existed was
fetched sequentially with no gaps, so `Set(1...oldValue)` is the correct
reconstruction.

`FeedSettings.ao3SearchTotalPages: Int?` — the total page count AO3's own
pagination widget reports (`AO3ListingPagination.totalPages(_:)`),
refreshed from whichever page most recently returned one. No legacy value
to backfill from; starts `nil` for pre-existing rows until the feed is
next fetched. For a feed added after this shipped, it's populated from
the moment the feed is created, since page 1 is always fetched at add
time either way (see "Where `totalPages` is written" below).

Both properties live on `Feed` too (`Feed.ao3SearchFetchedPages`,
`Feed.ao3SearchTotalPages`), thin wrappers over the `FeedSettings`
storage, same pattern every other `FeedSettings`-backed `Feed` property
uses — writes go through `postSettingDidChange`/`.feedSettingDidChange`
so UI can observe them reactively rather than needing the value handed
back synchronously from a specific call.

## The infill rule

`AO3SearchResultsPaginator.nextPageToFetch(fetchedPages:)` — the smallest
positive integer not already in the set. For a feed with no gaps this is
identical to the old "highest + 1"; the difference only matters once an
arbitrary-page fetch has jumped ahead and left a gap behind (fetched =
`{1, 2, 3, 7}` → next is `4`, not `8`). Both `loadNextPage` (the "Load
more" action) and the Cloudflare-retry bookkeeping in
`MainTimelineModernViewController`'s load-more flow call this one shared
function — it must not be duplicated, since a caller that independently
recomputes "highest + 1" would silently mis-attribute a retried fetch to
the wrong page once gaps exist.

## Authenticated-first fetching for signed-in users

`AO3SearchResultsFetcher.fetchRequiringSignIn(url:feedURL:)` — the fetch
path this doc's `fetchSpecificPage`/`fetchPage` route through whenever a
session is stored, not just for the always-private listing types — is
now authenticated-first: it tries the stored session before any
anonymous request, falling back to the plain anonymous `fetch(url:feedURL:)`
only on an authentication-shaped failure. See `ao3-integration.md` and
`ao3-authenticated-reading.md` for the full shape. Practically, this
means an arbitrary-page fetch (this doc) for a signed-in person now goes
through the authenticated path by default for every AO3 listing page, not
just subscriptions/marked-for-later — the three call sites that gate on
`AO3Link.isAlwaysAuthenticatedListing(_:)` widen that
check to `AO3Link.isAlwaysAuthenticatedListing(_:) || AO3SessionStore.isSignedIn`.

## Validation against a known total

`AO3SearchResultsPaginator.validate(page:against:)` checks a typed page
number against `feed.ao3SearchTotalPages` without a network request:
- Total known, page in range → `.valid`.
- Total known, page out of range → `.outOfRange(totalPages:)`.
- Total unknown → `.valid` (the caller should fetch page 1 first to learn
  the total, then re-check — `fetchSpecificPage` below does this step
  automatically, so this case is rare in practice once feeds are past
  add-time).

`AO3SearchResultsPaginator.fetchSpecificPage(_:for:account:)` is the
entry point for an arbitrary-page fetch:
1. If `ao3SearchTotalPages` isn't known yet, fetch page 1 first (this
   both populates the total and is itself a legitimate, additive
   refetch), then re-validate the requested page against the now-known
   total.
2. If the page is out of range, return `.noResults` without a network
   request for the requested page.
3. Otherwise fetch it, sharing the same `fetchPage` implementation
   `loadNextPage`/`refreshFirstPage` use. `refreshFirstPage` is a thin
   wrapper: `fetchSpecificPage(1, ...)`.

## Where `totalPages` is written

Sourced once, at the bottom of the call graph
(`AO3SearchResultsExtractor.extract`, RSParser — reads AO3's own
pagination widget), and threaded up through exactly the layers that need
it to reach `feed.ao3SearchTotalPages`:

- `AO3SearchResultsOutcome.success`/`.noResults` (RSParser) both carry
  `totalPages: Int?`. `.noResults` carries it too, not just `.success`:
  a zero-result response for an otherwise-nonempty search can still
  render a pagination widget with the true (possibly since-shrunk)
  total, letting a caller self-correct a stale cached value instead of
  leaving it wrong indefinitely.
- `AO3SearchResultsFetchOutcome.success`/`.noResults` (`AO3SearchResultsFetcher`)
  mirror the same field, purely to carry it across the fetch wrapper —
  `AO3SearchResultsPaginator.fetchPage` and the two add-time call sites
  below only ever see this type, never the raw `AO3SearchResultsOutcome`.
- Nothing above this layer needs it threaded further — `PageOutcome`,
  `AO3SearchResultsImporter.ImportOutcome`, and
  `AO3SearchResultsFetchCoordinator.Outcome` don't carry `totalPages`;
  the write happens inside whichever function already has both `feed`
  and the raw fetch outcome, before that function constructs its own
  return value. UI reads `feed.ao3SearchTotalPages` reactively via
  `.feedSettingDidChange` instead.

Four call sites write `feed.ao3SearchFetchedPages`/`.ao3SearchTotalPages`
on a successful fetch — all four must move together, since they share
one bookkeeping contract:

| Site | When it runs |
| --- | --- |
| `LocalAccountDelegate.createFeed`'s AO3 branch | Manual Add Feed, page-1 add-time fetch |
| `AO3SearchFeedRefresher.refresh` (AO3Kit), called from `LocalAccountRefresher` | Routine refresh and OPML-import add-time fetch of a listing feed's page 1 |
| `AO3SearchResultsPaginator.fetchPage` | Shared by `loadNextPage`, `refreshFirstPage`, `fetchSpecificPage` |
| `AO3SearchResultsImporter.importFetchedPage` | Cloudflare-WKWebView-harvest bookkeeping, shared by the create-time and load-more/arbitrary-fetch challenge retries (offloads HTML extraction via `@concurrent`, then mutates `account`/`feed` on `@MainActor`; `AO3SearchResultsFetcher` likewise offloads UTF-8 decoding, Cloudflare sniffing, and extraction via `@concurrent`) |

## Feed naming: set once, at creation, only

Automatic naming off a fetched page's `<title>` happens once, at add
time; nothing overwrites it automatically after that (a person's own
rename always wins). `AO3SearchResultsFetchCoordinator.presentSolverAndRetry`
takes an explicit `updatesFeedName: Bool` parameter for this reason —
`AddFeedViewController` (create-time Cloudflare challenge) passes `true`;
every other caller (load-more's Cloudflare retry, the inspector's
arbitrary-fetch Cloudflare retry) passes `false`. This is a separate,
explicit parameter rather than inferred from `advancePageTo == 1`,
since the inspector's arbitrary-fetch action can deliberately refetch
page 1 itself (a real, expected case under the "additive" rule) without
that meaning "this is the initial add-time fetch."

## Long filtered URLs and AO3's fallback page

AO3 does not error on a filtered (`work_search[...]`) URL it can't
process. It serves its unfiltered "Latest Works" listing as an ordinary
200, structurally identical to a real results page, so nothing in the
extractor can tell it apart. The one reliable marker is the page title,
`Latest Works | Archive of Our Own` (`AO3FilterFallbackPage`), which the
extractor's suffix-stripping leaves intact because it only strips
` - Works | Archive of Our Own`.

`AO3FilterURLLength` decides which requests are inspected. The limit is
4096 bytes of `URL.absoluteString`. What was confirmed: a 3,949-character
filtered URL worked, and a longer one (exact length unknown, the capture
was truncated at 4,096) got the fallback. 4096 is a chosen bound, not a
documented AO3 number, and URLs between 3,950 and 4,095 are untested by
design: they are never checked. It decides "filtered" via
`AO3SearchResultsFetcher.requestHasFilters(_:)`, which lives in that
file's `private extension` but is explicitly marked `internal` so
the cross-file call compiles.

| Request URL length | Add Feed screen | Fetched response |
| --- | --- | --- |
| under 4096 | nothing | not inspected |
| exactly 4096 | no warning | checked for the fallback title |
| over 4096 | blocked in the Smart Add sheet | checked for the fallback title |

The check is applied to each request URL, not once to the feed URL: a
later page appends `page=N`, so a stored page-1 URL just under the limit
can cross it on page 2. It runs at every place a results page is turned
into works: both `AO3SearchResultsFetcher` extraction sites (which feed
create, refresh, load-more and the inspector) and
`AO3SearchResultsImporter.importFetchedPage`, whose `requestURL`
parameter exists only for this (the Cloudflare-solver path never goes
through the fetcher; `presentSolverAndRetry` passes the challenged URL).
A fallback page is never imported. The result is
`AO3SearchResultsFetchOutcome.filtersNotApplied`, carried as
`PageOutcome.filtersNotApplied`, `AO3SearchResultsFetchCoordinator.Outcome.filtersNotApplied`
and `ImportOutcome.filtersNotApplied`.

What each caller does with it:

- **Add Feed:** the feed is not kept. `LocalAccountDelegate.createFeed`
  creates the feed before fetching, so it removes it again before
  throwing `AccountError.ao3FiltersNotApplied`; the Cloudflare-solver
  path in `AddFeedViewController` removes the feed it had already added.
  Both show an alert containing the error description and recovery
  suggestion (`presentError(_:)` alone would drop the suggestion).
- **Refresh:** reported through `reportFeedRefreshError`; nothing imported.
  `AO3SearchFeedRefresher.refresh` — called from `LocalAccountRefresher`, per the call-site table above — handles
  `.filtersNotApplied` the identical way: `reportFeedRefreshError`,
  nothing imported, feed kept. This is the same routine-Refresh behavior,
  not a separate code path; it's distinct from manual Add Feed's
  create-then-remove-on-failure behavior above only because an
  OPML-imported feed already exists as a feed before this fetch runs, the
  same way a routine refresh's feed already exists.
- **Load more / inspector page fetch:** shown as the footer or
  validation error text.

**Test coverage:** `AO3SearchResultsFetcherTests` covers
`AO3SearchResultsFetcher`'s `.filtersNotApplied` outcome (including the
URL-length gate), `AO3SearchResultsPaginatorTests` covers gap-filling and
page-1 discovery before arbitrary-page fetches, and `AO3FilterURLLengthTests`,
`LinkTriageParserTests`, `SmartAddAndInspectorTests`, and one importer-test
outcome cover URL-length tiers, the Smart Add hard block, and fallback
detection. Remaining gaps: `LocalAccountDelegate.createFeed`'s
feed-removal-on-failure branch and `AO3SearchFeedRefresher`'s handling of
`.filtersNotApplied`.

`SmartAddSheetView` hard-blocks over-limit filtered AO3 URLs (both live shelves
and unrecognized links) rather than offering an override: continuing could only
fail once the fallback check rejects AO3's unfiltered response (see
`smart-add-sheet.md`).

## Delete-and-re-add

Fetched-page history clears at re-add time (both the manual delete/re-add
path and an OPML re-import of the same URL land on the same
`FeedSettings` row and reset it via the add-time write sites in the
table above), but a system Undo of a delete restores the same
`Feed`/`FeedSettings` object with no fetch and no reset — a perfect,
instant revert. Clearing inside `removeFeed` itself was deliberately not
done, since that would make Undo restore a feed that's lost its
page-fetch history.

## UI: feed inspector

`FeedInspectorViewController` (`iOS/Inspector/`) is a storyboard-driven
(`Inspector.storyboard`) static-cell `UITableViewController`. Rather than
extend the storyboard itself, the "AO3 Pages" section is appended in
code as one additional section after every storyboard section — present
only when `feed.isAO3SearchResultsFeed`, always the table's last
section, handled by a parallel set of guards in each
`UITableViewDataSource`/`UITableViewDelegate` override rather than
folded into the existing storyboard-index `shift(_:)` machinery. The
section holds one self-contained cell, `AO3PagesInspectorCell`
(private, same file):

```
Fetched: 1, 2, 3, 7  (12 pages total)

Fetch a page:  [   4   ]  [ Fetch ]

Fetched pages are additive -- refetching a
page adds any new works, never removes any.
```

- "(N pages total)" only appears once `feed.ao3SearchTotalPages` is
  known — true from add time onward for any feed added after this
  shipped.
- Numeric-keyboard text field; the Fetch button is disabled until the
  typed text parses as a positive integer.
- A fetch in flight shows a spinner in place of the Fetch button.
- Validation (`AO3SearchResultsPaginator.validate(page:against:)`) runs
  before any network request; an out-of-range page shows an inline
  error without fetching.
- A Cloudflare challenge shows the same opt-in verification alert
  pattern the "Load more" footer already uses
  (`MainTimelineModernViewController.presentAO3LoadMoreVerificationPrompt`) —
  never presents the WKWebView solver automatically.
- Error copy for the shared failure cases (rate-limited,
  registration-required, not-signed-in, Cloudflare-blocked) reuses the
  same strings `AO3LoadMoreFooterView` already produces, rather than
  writing new copy for the same underlying failures.
- The cell refreshes reactively via `.feedSettingDidChange` (observed
  only when `feed.isAO3SearchResultsFeed`, scoped to `object: feed`) —
  a successful fetch anywhere (this cell, "Load more", a background
  refresh) updates the "Fetched:"/"(N pages total)" line without the
  inspector needing to re-fetch anything itself.
- Tappable "already fetched" page numbers for one-tap refetch are
  deferred — type-a-number-and-tap-Fetch only, for this first pass.

## Dismissing the challenge sheet

`presentSolverAndRetry` presents `AO3ChallengeSolverViewController` in a
`UINavigationController` and awaits `SolverDelegate.onFinish`. `SolverDelegate`
is both the solver's delegate (Cancel or success) and the sheet's
`UIAdaptivePresentationControllerDelegate`, so a swipe-down dismissal finishes
too and the awaiting caller resumes with `.cancelled`; without that, callers
holding in-flight flags (`isAO3LoadMoreInFlight`, `isFetchingAO3Page`) would
stay stuck. `SolverDelegate.finish()` is idempotent, so Cancel plus the
dismissal callback resume the continuation once.

## Symbols touched, for search

`FeedSettings.ao3SearchFetchedPages`, `FeedSettings.ao3SearchTotalPages`,
`Feed.ao3SearchFetchedPages`, `Feed.ao3SearchTotalPages`,
`AO3SearchResultsPaginator.nextPageToFetch(fetchedPages:)`,
`AO3SearchResultsPaginator.validate(page:against:)`,
`AO3SearchResultsPaginator.fetchSpecificPage(_:for:account:)`,
`AO3SearchResultsImporter.importFetchedPage`,
`AO3SearchResultsFetchCoordinator.presentSolverAndRetry`'s
`updatesFeedName` parameter, `FeedInspectorViewController`'s AO3 Pages
section, `AO3PagesInspectorCell`, `AO3FilterURLLength`,
`AO3FilterFallbackPage`, `AO3SearchResultsFetchOutcome.filtersNotApplied`,
`AccountError.ao3FiltersNotApplied`, `SmartAddSheetView`'s long-URL
block (`LinkTriageParser` / `SmartAddOverLimitRow`).
Search-result importing and pagination are implemented in `Modules/AO3Kit`
behind `AO3ArticleUpdating` and `AO3SearchFeedPageTracking`.

## Typed failures and the refresher

`AO3SearchFeedRefresher.refresh(url:feedURL:feedID:tracker:updater:activity:)`
(AO3Kit) owns the page-1 fetch and import for a listing feed. It chooses
`fetchRequiringSignIn` for always-private listings (and for any listing once
a session exists) and the plain anonymous `fetch` otherwise, imports with
`deleteOlder: false` (page 1 is a partial view of a lazily paginated
search), writes `ao3SearchFetchedPages = [1]` and `ao3SearchTotalPages`, and
records `AO3ChallengeSessionStore.lastChallengedURL` on a Cloudflare
challenge. It returns `.imported(workCount:)`, `.noResults`, or
`.failure(AO3FetchFailure)`; the caller keeps `lastCheckDate`, task
accounting and error reporting.

`AO3SearchResultsFetchOutcome`, `AO3SearchResultsPaginator.PageOutcome` and
`AO3SearchResultsImporter.ImportOutcome` each expose `failure:
AO3FetchFailure?`. `AO3SearchResultsFetchCoordinator.Outcome` is
`imported`, `noResults`, `needsVerification`, `cancelled` or
`failed(AO3FetchFailure)`, so the Feed Inspector, timeline load-more row and
Add Feed all show `failure.localizedMessage` instead of hand-written text.


## UI Host (Plan 3)
- The AO3 Pages section is now hosted in SwiftUI `ShelfInspectorView` (`iOS/Inspector/ShelfInspectorView.swift` & `ShelfInspectorViewModel.swift`), replacing `FeedInspectorViewController` / `AO3PagesInspectorCell`.
