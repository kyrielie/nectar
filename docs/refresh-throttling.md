# AO3/host refresh throttling

Covers three related refresh-cycle concerns: per-feed skip logic, the
background-refresh time budget, and the Last Opened smart feed (which
`SceneCoordinator` updates on every article open, tying it to this same
refresh/state-update cycle). Distinguish AO3 HTML listing feeds from native
AO3 RSS/Atom subscriptions: listing pages are skipped during routine refresh;
tag/user RSS/Atom subscriptions still refresh with ordinary feeds. See
`ao3-direct-feed-ingestion.md` for the latter's metadata-only ingestion path.

`LocalAccountRefresher.feedShouldBeSkipped(_:_:)` runs once per feed per
refresh pass and decides whether that feed is skipped this time, checking
three independent reasons in order:

1. **Disallowed host** (`feedShouldBeSkippedForDisallowedHostReasons`) —
   permanently skips the `nectar-import://` pasted-AO3-link-list import
   feed (`Account.importedLinksFeedURL`; it has no real server behind it,
   articles are written directly via `updateAsync`, so refreshing it can
   never succeed) and a small `badHosts` list (`twitter.com`/`x.com`
   variants — feeds pointed at the old Twitter API, which no longer
   provides feeds). Both are inherited NetNewsWire behavior, not
   Nectar-specific.
2. **AO3 listing feeds** (`feedShouldBeSkippedForAO3SearchResultsReasons`,
   `AO3Link.isListingFeed` — renamed from `isAO3SearchResultsFeed` once it
   broadened past search/tag results, see `ao3-feeds.md`'s
   `AO3SearchResultsExtractor` section and
   `ao3-link.md`) — a normal
   scheduled/background/pull-to-refresh pass never re-fetches page 1 of
   any AO3 listing feed (search/tag results, author works, bookmarks,
   marked-for-later, subscriptions, a collection, or a series) once it's
   been added; only the one-off add-time fetch and explicit
   pagination/"load more" touch it after that. Matched on host (AO3's
   domain allowlist) + path shape (`/tags/.../works`, `/works` with a
   `work_search[...]` query key, `/users/<name>/works`,
   `/users/<name>/bookmarks`, `/users/<name>/readings?show=to-read`,
   `/users/<name>/subscriptions`, `/collections/<name>/works`, or
   `/series/<digits>`) — deliberately not by file extension. Two of
   these shapes (subscriptions, marked-for-later) are always private to
   the signed-in account and route through
   `AO3SearchResultsFetcher.fetchRequiringSignIn(url:feedURL:)` rather
   than the plain anonymous fetch — see
   `AO3Link.isAlwaysAuthenticatedListing(_:)` and
   `ao3-authenticated-reading.md`.
3. **Reddit** (`feedShouldBeSkippedForRedditReasons`) — Reddit allows one
   feed fetch per minute, so at most one Reddit feed refreshes per pass
   (the least-recently-checked one); this is also inherited NetNewsWire
   behavior, unrelated to Ambrosia/AO3.

This replaces upstream's general-purpose
`feedShouldBeSkippedForCacheControlReasons`/
`feedShouldBeSkippedForTimingReasons` (a courtesy minimum-refresh-interval
that protects small blog/podcast servers from being hammered), removed
with the comment "Nectar only ever refreshes feeds from the user's own
local Ambrosia server... never a public site the app needs to be polite
to."

**AO3 RSS/Atom feeds** (`AO3Link.isNativeRSSOrAtomFeed`) are public feed URLs,
not AO3 HTML listing pages. Each feed gets a **15-minute minimum interval**
between attempts, including user-triggered refreshes. A first fetch has no
`lastCheckDate` and always proceeds. Connection-level and cancellation errors
do not advance `lastCheckDate`, so a transient offline attempt does not impose
the cooldown. HTTP responses, including 429, do advance it; Downloader's
per-host Retry-After cooldown remains an additional guard. These requests
download feed metadata only and still run through `DownloadSession`. The
`format=rss`/`format=atom` query form takes precedence over the HTML listing
path classifier for routes such as `/users/<name>/works`.

Do not conflate these with AO3 HTML listing feeds: those are skipped during
routine refresh after add-time and are fetched by explicit pagination or
manual check. Do not describe all AO3 feed refreshes as manual-only.

## AO3 prefetch queue budget

Separate from the RSS/Atom pacing policy above: `AO3PrefetchQueue`
(backing `AO3PrefetchNewWorksPreference`, off by default — see
`ao3-integration.md`'s "Fetch triggers, philosophy") is its own
deliberately bounded and paced request source, not a general per-feed
throttle. Every newly-discovered AO3-work article from an ordinary
tag/user feed refresh, across every feed in that refresh pass, funnels
through this one shared actor:

- **Paced** at `AO3ChapterFetcher.secondsBetweenAO3PagedRequests` (5s)
  between each `fetchIfNeeded` call it fires — the same constant
  `AO3SeriesNavigator`'s own page-1-to-computed-page pacing uses, rather
  than a second "don't hammer AO3" number.
- **Capped** at `AO3PrefetchQueue.maxArticlesPerRefreshCycle` (20)
  fetches per top-level refresh pass, reset via
  `resetForNewRefreshCycle()` alongside `LocalAccountRefresher`'s own
  `newArticlesCount` reset. Articles beyond the cap in one pass are
  dropped from the queue, not carried into the next refresh's budget —
  a first-time subscription to a very active feed falls back to
  ordinary open-time fetching for whatever didn't fit, rather than this
  preference turning into a slow full-backlog crawl across many
  refreshes.

This budget exists because prefetching is inherently a burstier request
pattern than the rest of this app's AO3 traffic (one request per article
someone actually opens) — it's sized to cover ordinary day-to-day feed
activity, not to bound a large backlog import, and hasn't been tuned
against real subscription sizes.

## Architectural Invariant: Isolation of AO3 Work Content from Routine Feed Refreshes

> [!IMPORTANT]
> **Routine feed refreshes (`LocalAccountRefresher`) must NEVER fetch AO3 work HTML or chapter bodies.**
>
> 1. **Listing Feeds are Skipped**: All AO3 listing feeds (searches, tags, author works, bookmarks, subscriptions, collections, series) are permanently skipped after their initial add-time fetch (`feedShouldBeSkippedForAO3SearchResultsReasons`). They only refresh via explicit user pagination ("Load More") or manual check.
> 2. **Atom/RSS Feeds are Metadata-Only**: Subscribed AO3 tag/user `.atom` feeds only download the lightweight XML feed. They ingest article metadata stubs (`contentHTML = nil`) without fetching work or chapter HTML.
> 3. **Work Content is Strictly On-Demand**: Full work/chapter HTML is only fetched when a user actively opens an article in the reader (`WebViewController.setArticle` → `AO3ChapterFetcher.fetchIfNeeded`).
> 4. **Prefetching is Opt-In and Bounded**: `AO3PrefetchQueue` is disabled by default (`AppDefaults.shared.ao3PrefetchNewWorks == false`). When enabled, it strictly limits background prefetching to a maximum of 20 works per refresh pass with a 5.0-second delay between requests (`AO3ChapterFetcher.secondsBetweenAO3PagedRequests`).
>
> **Warning for Future Modifications**: Do NOT attempt to add bulk or automatic chapter/work downloads into feed refresh routines or background tasks. Bypassing this isolation will trigger AO3 Cloudflare interstitials and HTTP 429 rate-limiting bans.

## Background refresh budget and interrupted-feed retry

iOS background refresh runs on `BGTaskScheduler`
(`com.kyrielie.Nectar.FeedRefresh`, registered and scheduled from
`iOS/AppDelegate.swift`), which replaced upstream's in-process
`Timer`-based `AccountRefreshTimer` entirely (not a reimplementation under
a new name — a wholesale move to the standard iOS background-task API).

`AppDelegate` computes the OS-granted remaining execution time, subtracts
a safety margin, and stores the result as
`AccountManager.shared.backgroundRefreshDeadline`.
`LocalAccountRefresher` checks `Date() >= deadline` mid-pagination and, if
the deadline has passed, stops early rather than risking termination
mid-write; feeds it didn't get to are tracked as interrupted. On
completion, `LocalAccountDelegate` posts
`.refreshDidCompleteWithInterruptedFeeds` with the interrupted feed URLs,
which `AppDelegate` observes to decide whether to request another
background pass. `backgroundRefreshDeadline` is cleared (`nil`) once a
refresh pass completes normally or the app returns to the foreground, so
it never leaks a stale deadline into a later foreground-triggered refresh.

## Last Opened smart feed

`LastOpenedFeedDelegate` (`Shared/SmartFeeds/`, Nectar-original, no
upstream counterpart) is a fifth smart feed alongside
Today/Unread/Starred/Loved/Read: the 10 most recently opened articles,
mirroring `ReadFeedDelegate`/`LovedFeedDelegate`'s shape but with a fixed
`FetchType.lastOpened(10)` limit rather than an unbounded fetch — the cap
is enforced via `SQL LIMIT` in `ArticlesTable.fetchLastOpenedArticles`,
not client-side truncation. `SceneCoordinator` calls
`Account.recordBookOpened(articleID:)` (→ `BookStateTable.lastOpenedAt`)
whenever an article is opened, except when the *current* timeline feed is
itself the Last Opened feed (`SidebarItem.forcesLastOpenedSort`, `true`
only for this delegate) — opening an article from inside "Last Opened"
doesn't re-order the list out from under the user mid-browse. Unlike
Read/Loved/Read Later, there's no natural running total to show as a
badge count (the feed is always capped at 10, which says nothing about
library size), so `fetchUnreadCount` is hardcoded to `0` rather than
repurposing the badge for something misleading.


## Unified AO3 Request Coordination & Pacing
- `AO3RequestCoordinator.execute` calls `AO3Pacer.pace()` before acquiring a concurrency slot, centralizing pacing across `AO3ChapterFetcher`, `AO3SearchResultsFetcher`, `AO3SeriesListingFetcher` (and `AO3SeriesNavigator`), `AO3LightweightMetadataFetcher`, and `AO3ImportMetadataQueue`. `AO3HTMLTransport` centralizes coordinated guest/clearance downloads, interstitial cache-veto, 429 cooldown reads, and authenticated-first attempts across `AO3LightweightMetadataFetcher`, `AO3SeriesListingFetcher`, and `AO3SearchResultsFetcher`.
- In-triage metadata resolution in `SmartAddSheetView` (`AO3LightweightMetadataFetcher` / `AO3SeriesNavigator.fetchSeriesOverview`) uses `AO3RequestCoordinator` pacing only (`.defaultPaced`) with no additional sleep in the view-model loop, and stops immediately on HTTP 429 (see `smart-add-sheet.md`).
- `SmartAddImportCoordinator` creates live AO3 shelves serially with 3.5s spacing (+ jitter), halting remaining AO3 shelves on 429 cooldown.
- `AO3ImportMetadataQueue` resets batch counters across idle sessions, supports `pause()`/`resume()`/`cancelPending()`, uses a 5.5s default delay plus `0.0...0.8s` request jitter, uses authenticated-first fetch, and deduplicates against `AO3PrefetchQueue.enqueue` (which returns accepted `workID`s).

## Code Organization

Per-feed skip/throttling rules live in `FeedRefreshThrottlePolicy.swift`, and the Ambrosia SQLite transfer and serial AO3 search-results refresh paths live in `AmbrosiaTransferRefresher.swift` (both extensions on `LocalAccountRefresher`).
