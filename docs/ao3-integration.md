# AO3 Integration (Account layer)

This covers the networking, session, and orchestration layer built on top of
the pure HTML extractors in `ao3-feeds.md`, living in
`Modules/Account/Sources/Account/LocalAccount/`. Where the extraction layer
answers "what does this AO3 page say," this layer answers "when do we fetch
a page, with what credentials, how often, and what do we do with the
result." All of it is scoped to Nectar's Local account type — AO3 works are
ingested either as native AO3 tag/user feed subscriptions, AO3 search
subscriptions, or Ambrosia-sourced library items, and this layer is what
keeps their content current after the initial parse.

### Fetch triggers, philosophy

Every AO3 network request traces back to something the user directly did:
opening an article, tapping "Check for updates," or tapping a series
First/Previous/Next navigation link (itself opening a different article).
Nothing fetches AO3 content on the user's behalf while they aren't
present — not on a timer, not in response to an account refresh
finishing, not speculatively for something they haven't looked at yet. A
future automatic trigger (a background sweep, etc.) would contradict this
deliberately, not by omission — see "Fetch paths and triggers" below for
the full, current list.

**One deliberate, opt-in exception**: `AO3PrefetchNewWorksPreference`
(off by default). A native AO3 tag/user RSS feed has no way to fetch
content at listing time, so a work that's deleted, locked, or moved
between being listed and the person opening it fails its one and only
fetch attempt — `AO3ChapterFetcher` sets `ao3ConfirmedMissingAt` (only
on positive evidence, see `ao3-preface-rendering.md`) and never retries (see "Eligibility and staleness" below), and the work's
text is gone for good, even though its metadata survived in the feed.
With this preference on, a newly-discovered AO3-work article is handed to
`AO3PrefetchQueue` at refresh time instead of waiting for the person to
open it, trading some upfront AO3 traffic for a chance at capturing the
text before it can disappear. This is why it needs an explicit opt-in
rather than being on by default: it's the one case in this app where
content is fetched before the person has looked at anything.

## `AO3ChapterFetcher` — on-demand chapter fetch and storage

The central piece: `AO3ChapterFetcher.shared` fetches an AO3 work's live
page (`?view_full_work=true&view_adult=true`) on demand and persists the
extracted `contentHTML` for any article whose `bookKey` identifies it as an
AO3 work (`"ao3-work:<id>"` prefix — see `ambrosia-feed.md` for `bookKey`
derivation). It's modeled directly on `HTMLMetadataDownloader`: the same
anti-hammering `attemptDates` gate, the same `ActivityLog`
start/complete/fail call sequence, and the same "leave existing content
alone on failure" philosophy.

### Eligibility and staleness

- Gated purely on `article.bookKey` having the `"ao3-work:"` prefix —
  **not** on `article.isAmbrosiaItem`. An Ambrosia-sourced article is
  exactly as eligible for a live fetch as a natively-subscribed AO3-RSS
  article; the only way to opt an Ambrosia-sourced article out entirely is
  `AmbrosiaAO3NetworkPreference.updatesEnabled` (see `ambrosia-feed.md`).
- Anthology/series-group book keys (`"ao3-series:"`, `"calibre-series:"`
  prefixes) are never eligible — there's no single AO3 work URL to fetch for
  a Calibre-merged compilation of several works.
- `AO3FetchPolicy.isStale` becomes permanently `false` once a work's stored chapter count
  matches `chapterCurrent` from the feed — a "settled," complete work stops
  being auto-rechecked based on chapter count alone. **`AO3PrefaceRefetchPreference`**
  (`.yearly`/`.monthly`/`.weekly`/`.daily`/`.always`, default `.monthly`)
  is a second, independent trigger layered on top: refetch if the last
  successful preface fetch is older than the chosen interval, regardless of
  chapter-count settledness — this is what still picks up new comments/
  kudos/hit counts or a formatting fix on an otherwise-finished work.
- An anti-hammering floor (`secondsBetweenAttempts = 60`) prevents the same
  article from being refetched twice in rapid succession regardless of the
  cadence preference — its only job is to stop duplicate requests from a
  fast re-open, not to pace legitimate refetches (that's the cadence
  preference's job).

### Fetch paths and triggers

Every AO3 network request traces back to a user action — see "Fetch
triggers, philosophy" above. Concretely, that's:

1. **Open-time, unconditionally**: `WebViewController.setArticle` calls
   `fetchIfNeeded(for:)` whenever an article is displayed, regardless of
   read state. `AO3FetchPolicy.isStale`'s cadence check and the anti-hammering floor in
   `downloadIfNeeded` are what actually gate whether a request goes out —
   this is the only automatic-and-on-by-default AO3 fetch trigger in the
   app.
2. **Refresh-time, opt-in only**: with `AO3PrefetchNewWorksPreference`
   enabled, `LocalAccountRefresher` hands every newly-discovered
   AO3-work article from an ordinary tag/user RSS/Atom feed refresh to
   `AO3PrefetchQueue.enqueue(_:)`. The queue calls `fetchIfNeeded(for:)`
   for each one, paced by `AO3ChapterFetcher.secondsBetweenAO3PagedRequests`
   and capped at 20 fetches per top-level refresh pass
   (`AO3PrefetchQueue.maxArticlesPerRefreshCycle`) — articles beyond that
   cap in a single pass are dropped from the queue, not carried into the
   next refresh, and fall back to open-time fetching like any other
   article. Deliberately excludes AO3 search-results-feed items (see
   `isAO3SearchResultsFeed`) — search results are a browse/preview list
   the person hasn't subscribed to the way a tag/user feed is, and keep
   the existing "no proactive content fetch" behavior. Off by default.

The primary fetch is authenticated-first when a session is stored — see
"Authenticated retry" below, which now describes an authenticated-first
attempt with an anonymous fallback, not the reverse.

### Authenticated-first fetch, anonymous fallback

When `AO3SessionStore.isSignedIn`, the authenticated attempt in
`AO3ChapterFetcher.download` is tried **first**, before any anonymous request — a request with the
stored session's Cookie header attached by hand, via
`AO3AuthenticatedFetcher`. This deliberately bypasses `Downloader.shared`
entirely: `Downloader`'s response cache is keyed on URL alone, and mixing
authenticated and anonymous responses for the same URL through one cache
would risk silently handing back the wrong one on a later request.
`AO3AuthenticatedFetcher` uses its own ephemeral, cache-free `URLSession`
(mirroring `Downloader`'s own cookie-disabling configuration, so the
*only* cookie ever sent is the one attached by hand). It is one
long-lived static session capped at one connection per host, so
authenticated requests queue the way `Downloader`'s do, and under unit
tests it routes through `TestingURLProtocol` as `Downloader` does.

It does share `Downloader`'s per-host rate-limit cooldown, through
`AO3RateLimit` (and `DownloadSession` also synchronizes 429 cooldowns with
`Downloader.shared` so RSS/Atom refreshes and on-demand AO3 requests share the
same cooldown state): while a cooldown is active the request is not sent, and a
429 received here starts the same cooldown (`Downloader.recordRateLimit`).
`fetch` returns `AO3AuthenticatedFetchResult` (`.noSession`,
`.rateLimited(until:)`, `.response`), and a rate limit is never folded
into the anonymous fallback, since that would hit the same host and the
same limit. `AO3KudosFetcher` checks and records the same cooldown for its
POST and runs through `AO3RequestCoordinator` with `.uncoalescedUnpaced` so
POST concurrency is still bounded alongside active AO3 workers, while the
list-view kudos CSRF fetch goes through `Downloader` (cache vetoed).
A multi-select love now runs its CSRF fetches one at a time with
`secondsBetweenAO3PagedRequests` between them, rather than all at once.

All HTML AO3 fetchers (`AO3AuthenticatedFetcher`, `AO3SearchResultsFetcher`,
`AO3ChapterFetcher.anonymousFetch`, `AO3SeriesListingFetcher` / `AO3SeriesNavigator`,
`AO3LightweightMetadataFetcher`, and `AO3KudosFetcher`) route through
`AO3RequestCoordinator.shared.execute(key:policy:operation:)`. `AO3HTMLTransport`
centralizes the shared authenticated-first attempt and coordinated guest/clearance
`Downloader.shared` download (including interstitial cache-veto and 429 cooldown
lookup) for `AO3LightweightMetadataFetcher`, `AO3SeriesListingFetcher`, and
`AO3SearchResultsFetcher`.
`AO3RequestKey` partitions in-flight coalescing by `(url, method, sessionScope)`
(`.guest`, `.authenticated`, or `.clearanceCookie`) so guest and signed-in
responses never collide, `RequestCoalescer` retains in-flight tasks until
completion even if an earlier waiter cancels, and `AO3Pacer` enforces monotonic
pacing using `ContinuousClock`.

Each coalesced waiter owns a `WaiterGate`, which holds its continuation and a
release-once flag. The cancellation handler and the in-body `Task.isCancelled`
branch both try `releaseOnce()`, and only the winner decrements the entry's
waiter count, so one cancelled waiter cannot cancel the shared task for others
still awaiting it.

`AO3SeriesNavigator.downloadAndAwait` keeps its continuation, a pending result,
a finished flag, the notification observers and the 60-second timeout in one
lock-protected state. A cancellation that lands before the continuation is
stored is held as the pending result and delivered when the continuation
arrives, so a cancelled caller returns `.failure(.fetchFailed("Cancelled"))`
instead of hanging, and a caller that was already cancelled never starts the
download. The `download` closure parameter is the test seam.

The anonymous `Downloader.shared` path is the **fallback**. Both attempts
are classified by `AO3WorkPageClassifier` and, for an interactive fetch,
retried once (see below). After the authenticated attempt:

| Authenticated result | What happens |
|---|---|
| success | stored, done |
| `.registrationRequired` | session rejected: `AO3SessionStore.endSession(reason: .rejectedByAO3)`, fail with `.sessionEnded`, no fallback |
| `.rateLimited`, `.challenge`, `.serviceUnavailable`, `.hiddenUntilRevealed`, `.permissionDenied`, `.adultGate` | terminal, no anonymous fallback |
| `.workMissing` | remembered for dual confirmation, then fall back |
| network error, `.http`, `.unrecognizedPage`, session cleared mid-flight | fall back |

When no session is stored at all, the fetch goes straight to the anonymous
path. Every fallback is logged to the Activity Log via `updateProgress` (a
progress note, not a failure) as well as `os.Logger`. The anonymous
download vetoes caching of an interstitial body
(`AO3WorkPageClassifier.isInterstitial`), so a Cloudflare or 503 page is
never replayed from `Downloader`'s cache.

**Retry (`AO3RetryPolicy`).** An interactive fetch (a reader opened the
article, or pressed Check for Updates) retries each attempt once, after 2
seconds plus up to 1 second of jitter, on HTTP 502/503/504/525, AO3's own
503 page, `URLError.timedOut` and `.networkConnectionLost`. A background
fetch (`AO3PrefetchQueue` passes `priority: .background`) never retries. No
retry happens if a shared cooldown became active in the meantime.

This same authenticated-first/anonymous-fallback shape now also applies
to `AO3SearchResultsFetcher.fetchRequiringSignIn(url:feedURL:)` (search/
tag/listing pages — see `ao3-arbitrary-page-fetch.md` and
`ao3-authenticated-reading.md`) and `AO3SeriesNavigator.fetchListingPage`
(series listing pages, which previously had no authenticated path at
all). RSS/Atom feed ingestion and `AO3KudosFetcher` are unaffected —
native feed parsing never scrapes HTML, and kudos POSTs are already
inherently auth-aware.

**Worth noting:** routing every page fetch through the authenticated,
cache-free `AO3AuthenticatedFetcher` by default (for a signed-in person)
means signed-in readers lose `Downloader`'s conditional-GET/response
caching and shared per-host 429 cooldown tracking on the common case, not
just the previously-gated case — more full requests to AO3 per signed-in
session than before this change.

### Content-regression guard

`AO3RegressionThreshold` (`Modules/Articles/Sources/Articles/AO3RegressionThreshold.swift`)
is a shared value used by two independent call sites that must not drift
apart: `AO3ChapterFetcher`'s content-level check (comparing a live fetch's
re-derived word/chapter counts against the stored content's own re-derived
counts) and `Article+Database`'s metadata-level watch (comparing a
feed-reported word count alone, no `contentHTML` involved). It lives in the
`Articles` module specifically because both `ArticlesDatabase` and `Account`
depend on `Articles` but neither depends on the other.

```swift
isRegression(from oldCount: Int, to newCount: Int) -> Bool
// true when: newCount < oldCount
//         AND percent drop >= 10%
//         AND absolute drop >= 300
```

Both conditions must hold — a percentage-only rule is noisy on short works
(a 200-word ficlet trimmed by 20 words is a meaningless 10% drop), and an
absolute-only rule would flag ordinary large-work copy-edits. 10%/300 are
documented as reasoned starting constants (ordinary AO3 copy-edits move
counts well under 1%; real regressions — a deleted chapter, an orphaned/
gutted work — are typically 30%+ drops), not data-derived, and deliberately
not exposed as a Settings slider.

Reconstructing a `ParsedItem` for a refetch is subtle: `Account.updateAsync`
is the *only* write path for `contentHTML` (there's no single-field "update
just this" API), and `Article+Database.changesFrom` diffs the whole incoming
`ParsedItem` against the existing `Article` field by field — so every
existing field has to be carried through unchanged into the rebuilt item,
or an "update content" fetch would blank title/summary/fandoms/etc. on that
article. The work's `ao3WorkID` for the refetch URL is recovered directly
from the existing article's own `bookKey` (stripping the `"ao3-work:"`
prefix) rather than needing `isAnthology`/`ao3SeriesID`/`seriesName` carried
through separately, since `bookKey` only resolves to `"ao3-work:<id>"` when
`isAnthology` wasn't already true.

## Session storage: login and Cloudflare challenges

Two independent Keychain-backed stores, both scoped to a single stored
value (no generic "store any credential" API — the project has no existing
credentials wrapper elsewhere, so each is a minimal, purpose-built type):

| | `AO3SessionStore` | `AO3ChallengeSessionStore` |
|---|---|---|
| Represents | An AO3 login session (account-scoped) | A Cloudflare clearance cookie (anonymous — proves "real browser," not identity) |
| Captured via | `AO3LoginViewController` (WKWebView login) | `AO3ChallengeSolverViewController` (WKWebView challenge solve) |
| Lifetime | Long-lived until explicit sign-out or a rejected retry | Deliberately short: `cookieHeaderValueIfFresh` refuses to hand back a cookie older than a 20-minute freshness window, chosen conservatively shorter than Cloudflare's typical (unpublished, per-site) `cf_clearance` lifetime — serving with an already-expired cookie just costs one more challenge, but treating an expired one as fresh would silently hide a real wall from `AO3SearchResultsFetcher`. |
| Keychain accessibility | `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`, allowing background-refresh fetches while the device is locked without including the session cookie in backups | none |
| Cleared by | Explicit "Sign Out" action, or a rejected authenticated retry | (analogous — a request sent with this cookie that still comes back challenged) |

Both are consulted, not verified independently — validity is only
discoverable by actually making a request; each store's caller is
responsible for clearing it when AO3/Cloudflare rejects what was sent.

## Kudos-on-like

`AO3KudosOnLikePreference.isEnabled` (default **off** — this POSTs to a
third-party service on the user's behalf, so it needs explicit opt-in) gates
`AO3KudosManager`, which has two entry points funneling into one shared
attempt path:

- **Piggyback path** (`attemptKudosIfNeeded(article:workID:csrfToken:)`) —
  called from `AO3ChapterFetcher.download`'s success handler, reusing the
  CSRF token that fetch's own page load already scraped. No extra request:
  opening/refreshing an already-loved article's chapter is common (every
  stale-check refetch), so this piggybacks for free.
- **List-view path** (`attemptImmediateKudosIfNeeded(for:)`) — called from
  `SceneCoordinator` when an article is loved from a list action (swipe/
  context menu) with no accompanying page fetch to piggyback a token off
  of. This dispatches its own dedicated, token-only fetch, since waiting
  for the next natural chapter refetch could mean never (once
  `AO3FetchPolicy.isStale` goes permanently false).

Both paths share one eligibility gate: feature enabled, book loved, a CSRF
token available, and no already-authenticated kudos attempt on record for
that book (`Account.kudosAttempt`/`setKudosAttempted` on `BookStateTable`).
A prior *guest* attempt is retried once signed in — a guest kudos and an
authenticated kudos are distinct identities on AO3's side — but an
authenticated attempt, successful or not, is never auto-retried. Both
entry points are entirely fire-and-forget; failures surface only via the
Activity Log (`ActivityOwner.ao3KudosManager`).

### `AO3KudosRequest` — wire format

Kept separate from the actual networking (`AO3KudosFetcher`), the same way
`AO3ChapterHTMLExtractor` (pure) is kept separate from `AO3ChapterFetcher`
(networking) — lets the request/response shape be unit tested against
fixture data with no network involved. Posts to AO3's `kudos.js` XHR
endpoint (the same one the work page's own kudos button uses, not the
plain non-JS `/kudos` redirect endpoint), with `x-csrf-token`,
`x-requested-with: XMLHttpRequest`, a matching `referer`, and a
form-urlencoded body (`authenticity_token`, `kudo[commentable_id]`,
`kudo[commentable_type]=Work`). The endpoint/field shape was
cross-checked against — not ported from — the MIT-licensed `ao3_api`
project's `utils.kudos()`, per the project's licensing convention for
reverse-engineered AO3 behavior.

`AO3KudosOutcome` interprets AO3's documented response contract:
`.success` (HTTP 201), `.alreadyKudosed` (HTTP 422 with a `user_id`/
`ip_address` error — AO3's own idempotent response to a duplicate, treated
the same as success for storage purposes but logged distinctly),
`.authError` (422, `auth_error` — expired/mismatched CSRF token, not
retried automatically; the next natural page fetch will scrape a fresh
one), `.invalidWork` (422, `no_commentable`), `.rateLimited` (429), or
`.otherFailure`.

## AO3 search subscriptions

A person can subscribe to an AO3 search-results query as a feed. This has
its own fetch/retry/pagination stack, layered on top of
`AO3SearchResultsExtractor` (`ao3-feeds.md`). Beyond "Load more results"
below, a person can also fetch an arbitrary page directly from the feed
inspector — see `ao3-arbitrary-page-fetch.md` for that feature's own data
model (`FeedSettings.ao3SearchFetchedPages`/`.ao3SearchTotalPages`),
validation flow, and UI; the summary below describes the pre-existing
fetch/retry/pagination stack it's built on top of.

- **`AO3SearchResultsFetcher`** — fetches through the shared `Downloader`
  (inheriting its per-host 429/Retry-After cooldown for free, deliberately
  not reimplemented here), with its own bounded retry budget covering both
  5xx responses and timeouts under one counter. Adds two outcomes
  `AO3SearchResultsOutcome` (RSParser) has no way to represent, since that
  type only ever sees HTML AO3 itself sent:
  - `.rateLimited` — a genuine 429, not retried here since `Downloader`
    has already recorded its own cooldown by the time this returns.
  - `.cloudflareChallenge(challengedURL:)` — sniffed from the response
    body independently of status code (a Cloudflare block/challenge page
    can arrive as a 200, 403, or overlapping a 429).
  - `.filtersNotApplied`: only for a filtered request URL at or past
    `AO3FilterURLLength.limit`, whose 200 response is AO3's unfiltered
    "Latest Works" fallback. Shorter requests are never inspected. See
    `ao3-arbitrary-page-fetch.md`.
- **`AO3SearchResultsImporter`** — factors out the shared "parse fetched
  HTML and import it" sequence (`AO3SearchResultsExtractor.extract` →
  `account.updateAsync` → `account.sendNotificationAbout` → insert into
  `feed.ao3SearchFetchedPages`) so it's usable both by the ordinary
  headless fetch path and by a WKWebView HTML-harvest fallback (iOS target,
  outside this module) used when a headless fetch comes back
  Cloudflare-challenged. `deleteOlder` is always `false` for any single
  page import — a page is a partial view of the search, not the whole
  feed, so treating it as authoritative for pruning would delete every
  work that only appears on a different page.
- **`AO3SearchResultsPaginator`** — the explicit "Load more results" user
  action, plus the arbitrary-page-fetch entry point
  (`ao3-arbitrary-page-fetch.md`). A standalone `@MainActor` enum,
  deliberately **not** routed through `LocalAccountRefresher.refreshFeeds`'s
  shared batch-refresh session state (`isRefreshing`, `outstandingParseTasks`,
  pending-feed coalescing) — that machinery exists to coordinate many feeds
  finishing together for one overall progress UI, and piggybacking a
  single-feed, user-triggered "load more" tap on it risks silent
  interaction with an in-flight full refresh. `loadNextPage(for:account:)`
  fetches the smallest page not yet in `feed.ao3SearchFetchedPages`
  (infill, not just "highest + 1" — see `ao3-arbitrary-page-fetch.md`)
  and inserts it into that set on success; `refreshFirstPage(for:account:)`
  re-fetches page 1 without touching it (plumbing for a future "check for
  new results" affordance, not yet wired to a user action). Page URLs are
  built by replacing/appending a `page` query item on the feed's stored
  (page-1) URL — page 1 itself is passed through unmodified, since AO3's
  own listing pagination omits `page=1` on its links (confirmed against a
  captured pagination widget).

## Series navigation

`AO3SeriesNavigator.openSeriesWork(ao3SeriesID:direction:targetWorkURL:targetIndex:existingArticle:account:)`
handles First/Previous/Next taps on a per-series inline navigation link
(see `AO3PrefaceRenderer`/`AO3ChapterHTMLExtractor.seriesEntries` in
`ao3-feeds.md`). It's bounded to **at most two series-listing page fetches**
regardless of series length, via a fixed sequence:

1. **Cache check** (skipped for `.first`, whose target id isn't known yet) —
   if an already-fetched article for the target work id exists under the
   same feed, return it directly with no listing fetch at all.
2. **Fetch page 1**, always — series listings run in ascending Part order,
   so work #1 is never on a later page, and this is the only fetch `.first`
   ever needs. Every work found is batch-stubbed into the feed in one
   `account.updateAsync` call (not one per work). `.previous`/`.next`
   targets that land on page 1 resolve here too.
3. **Fetch the computed page** — only for `.previous`/`.next` whose target
   wasn't on page 1. The target page number is computed from
   `targetIndex`/page size, paced by
   `AO3ChapterFetcher.secondsBetweenAO3PagedRequests` before the request. The
   target's presence is *verified against the actually-parsed listing*,
   never trusted from the index math alone — a mismatch returns
   `.seriesListingMismatch` rather than trying a third page. This
   verification is what makes "two pages maximum" a structural guarantee,
   not just a soft cap.
4. **Fetch the target's real content** via the same `AO3ChapterFetcher.shared.download`
   + notification-wait shape used elsewhere.

**Accepted gap**: works strictly between the two fetched pages are never
pre-stubbed by this flow. They still work correctly if opened directly
later (bookKey/BookStateTable sharing doesn't depend on pre-stubbing) —
they just don't appear as timeline rows until then. This is a deliberate
cost of the two-page cap, not an incomplete-import bug.

**Dedup**: every series-listing page necessarily includes whatever work the
person is currently reading. A naive stub-every-row pass would create a
duplicate row for it whenever its existing `uniqueID` doesn't equal its
bare AO3 work id (the normal case for an Ambrosia-synced article).
`Article.bookKey` — resolved through `AO3FetchPolicy.workID(fromBookKey:)`
— is used as a scheme-independent identity key to both skip re-stubbing an
already-present work and resolve which existing `articleID` a target should
be refetched under.

### Tracing a nav tap: log lines by category

Every leg of a First/Previous/Next tap now logs at `.debug` via `os.Logger`,
following the app's established `Self.logger.debug("Prefix: message
key=\(value, privacy: .public)")` convention (see `ArticlesDatabase.swift`,
`Account.swift`). Filter Console.app on these categories, in the order a tap
actually flows through them, to see the whole path from tap to opened work:

1. **`ReaderAO3LinkCoordinator`** (invoked by `WebViewController`) -- `handleNectarSeriesLink: tapped ...` (the tap
   itself, with direction/ao3ID/workURL), then either `... ignored, already
   in flight ...` (double-tap guard) or `... starting openSeriesWork ...`,
   and finally `... openSeriesWork succeeded ...` or the pre-existing `...
   navigation failed ...` line.
2. **`AO3SeriesNavigator`** -- the interesting decisions all happen here:
   `openSeriesWork` entry (full parameters), the Step 1 same-feed cache-check
   result (content already fetched / stub needing a fetch / no hit), the
   Step 1b cross-feed cache-check result (a fetched copy of the same work
   found under a different feed and copied in, or no hit), Step 2's page 1
   fetch/parse/stub counts, target resolution (found on page 1, or falling
   through to Step 3), Step 3's computed page number and its
   fetch/parse/stub counts, and the final match/mismatch outcome. Then
   `downloadAndAwait`'s own start/success/failure lines, which are the only
   place this trace observes `AO3ChapterFetcher`'s `.ao3ChapterFetchDidComplete`/
   `.ao3ChapterFetchDidFail` notification pair.
3. **`SceneCoordinator`** -- `SceneCoordinator: navigateToTimelineAndSelectArticle
   articleID=...`, the last leg of a successful tap, once the reader hands
   off back to the timeline.

A stall with no further log lines after `AO3SeriesNavigator: openSeriesWork
fetching computed page N ...` means the second listing fetch (or the
`AO3ChapterFetcher.secondsBetweenAO3PagedRequests` pacing sleep before it) is
still in flight -- that sleep is real wall-clock time, not a bug, before
the second `fetchListingPage` call goes out.

## Summary of preferences

| Preference | Type/default | Purpose |
|---|---|---|
| `AO3PrefaceRefetchPreference.current` | `.yearly/.monthly/.weekly/.daily/.always`, default `.monthly` | Time-based refetch trigger independent of chapter-count staleness. |
| `AO3KudosOnLikePreference.isEnabled` | `Bool`, default `false` | Master gate for kudos-on-like. |

Both, plus `AmbrosiaTransferFormatPreference` and
`AmbrosiaAO3NetworkPreference` (see `ambrosia-feed.md`), live in the
`Account` module rather than the iOS app's `AppDefaults`, and are backed by
the same `NectarAppGroupUserDefaults.store` app-group suite — the
consistent pattern across every AO3/Ambrosia setting is: the code that
actually needs to read the preference (a fetcher/manager in `Account`)
shouldn't have to depend on the iOS app target, and a later Settings UI
should read/write the exact same key rather than risk a second UserDefaults
suite drifting out of sync with it.
The shared AO3 extraction and independent authenticated-request utilities are
owned by `Modules/AO3Kit`. Account retains persistence-coupled orchestration.

## Batch work import pacing (`AO3ImportMetadataQueue`)

When users paste AO3 links via `Account.importAO3Links(_:destination:)` and `AO3LinkListImportView.swift`, Nectar immediately creates synthetic stubs under `Account.importedLinksFeedURL` (`nectar-import://pasted-ao3-links`) titled `"AO3 Work <ID>"`.

To populate these stubs with rich metadata without stressing OTW servers or violating archive etiquette:
- **Lightweight Page 1 / Preface Requests**: Requests are made to `https://archiveofourown.org/works/<workID>?view_adult=true` WITHOUT `view_full_work=true`. This avoids multi-chapter MySQL `MEDIUMTEXT` content selects and hits Memcached fragment caches on the OTW backend.
- **Zero Full-Text Scraping**: Full chapter text is never scraped or downloaded during batch imports (`contentHTML` remains `nil` in the SQLite database).
- **Serialized 1-Slot Queue with 5.5-Second Pacing**: `AO3ImportMetadataQueue` maintains a serialized FIFO queue with a default 5.5-second pause between consecutive requests (`defaultDelayBetweenRequests = 5.5`, plus jitter).
- **429 Rate Limit Cooldown**: Hooks into shared cooldown state (`AO3RateLimit.activeResumeDate()`). If a 429 response is encountered, `AO3ImportMetadataQueue` records the cooldown and suspends draining until the cooldown has expired.
- **Progress Reporting**: Posts `AO3ImportMetadataQueue.progressNotification` with `progressCompletedKey` and `progressTotalKey`. `SmartAddSheetView` no longer enqueues into `AO3ImportMetadataQueue` (passing `fetchMetadataInBackground: false` and using opt-in foreground resolution instead; see `smart-add-sheet.md`).
- **Database Persistence**: Updates the placeholder article record in SQLite with metadata (title, author, fandom, tags, summary, chapter counts, stats) and stamps `lastPrefaceFetchDate = Date()`.

## Schema 6: confirmed-missing reset

`ArticlesDatabase` schema version 6 runs
`UPDATE articles SET ao3ConfirmedMissingAt = NULL` once. Values written
before interstitial classification existed cannot be told apart from false
ones (a Cloudflare or 503 page used to read as "work missing"), so all are
cleared; a work that is really gone is re-flagged on its next fetch.
Restoring an older backup can reintroduce stale flags.

The reader's Check for Updates menu item becomes "Review Pending Update"
when a fetched update is waiting (`pendingUpdateContentHTML != nil`), since
re-checking is blocked in that state. Check for Updates is also available in
the timeline long-press context menu (`MainTimelineModernViewController.checkForUpdatesAction(_:)`)
for single AO3 works (`AO3FetchPolicy.canCheckForUpdates(for:)`, including AO3
RSS feeds, search results, series stubs, and Ambrosia works when AO3 network
updates are enabled). Manual `AO3ChapterFetcher.shared.checkForUpdates(for:)`
calls bypass the 60-second automatic-fetch cooldown so users can immediately
retry fetching stub or errored works after an internet or AO3 outage.

## Multi-step backoff (`AO3RetryPolicy`)

`AO3RetryPolicy.performWithBackoff(url:delays:sleep:attempt:)` wraps a
single-URL fetch with a stepped exponential backoff. The default `delays`
sequence is `[2, 8, 30]` seconds (3 retries, 4 total attempts). On each
failure the delay doubles and the next attempt is dispatched after `sleep`.
If all attempts exhaust the delay list, the last `AO3WorkPageFetch` result is
returned. A non-retryable result, an active AO3 rate limit, or task cancellation
stops the loop early. The `sleep` and `attempt` parameters allow unit tests to
inject a no-op sleep and an attempt counter. No production call site currently
uses this method; the existing interactive `perform(interactive:url:sleep:attempt:)`
path remains a single-retry flow.

The stub-notice HTML (`ArticleRenderer.ao3StubNoticeHTML`) now also shows an
inline failure banner on works that have cached content (non-nil
`article.contentHTML`) but carry a `lastFailureMessage`. Previously a cached
work with a later fetch failure showed no indication that the cache might be
stale; now the banner appears inline above the cached content.

## Anthology and series-group filtering

Works whose `isAnthology == true` or whose `bookKey` starts with
`"ao3-series:"` or `"calibre-series:"` are unsupported import types (AO3 series
collection pages, Calibre series entries). These are now filtered out at every
import entry point:

- **Feed refresh** (`Account.updateAsync(feed:parsedFeed:isPartial:)`): items
  matching either condition are silently dropped before being passed to
  `ArticlesTable.update`.
- **Ambrosia SQLite transfer** (`AmbrosiaSQLiteImportTable.copyItems`): the
  bulk-INSERT `SELECT` and the `INSERT INTO articles … SELECT` both carry a
  `WHERE COALESCE(t.is_anthology, 0) != 1 AND (t.ao3_series_id IS NULL OR t.ao3_series_id = '')`
  guard so anthology rows are never written.
- **Schema v5 migration**: a one-time `DELETE FROM articles WHERE bookKey LIKE
  'ao3-series:%' OR bookKey LIKE 'calibre-series:%' OR …` purges any
  pre-existing rows on the first upgrade.


## Unified Request Coordination & Direct Async Series Fetch
- `AO3ChapterFetcher`, `AO3SearchResultsFetcher`, `AO3SeriesNavigator`, `AO3LightweightMetadataFetcher`, and `AO3ImportMetadataQueue` route through `AO3RequestCoordinator`.
- `AO3ChapterFetcher.downloadAndAwait(workID:...)` provides a direct `async` entry point, and `AO3ChapterFetcher.downloadWithUpdateGate` handles terminal failures immediately while triggering Step 2 on word/chapter count changes in either direction.
- `AO3IgnoreList` has been retired into `TagIgnoreEvaluator` (SQLite `ignoreRules`).
