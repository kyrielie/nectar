# AO3Link: URL policy for AO3

`Modules/AO3Kit/Sources/AO3Kit/AO3Link.swift` is the single home for every
decision about what an AO3 URL is. It is a caseless `public enum` of static
functions and `Sendable` constants: no state, no networking, no async.
Tests: `Modules/AO3Kit/Tests/AO3KitTests/AO3LinkTests.swift`.

## Two host lists

Recognizing a link as AO3 and trusting a host with a cookie are different
jobs, so there are two lists.

- `recognizedHosts` (18 entries): AO3's own `permitted_hosts` list, the one
  its work-skin proxy-detection script carries (the work and series
  fixtures under `AO3KitTests/Resources` embed it), plus
  `www.archiveofourown.gay` and `www.archive.transformativeworks.org`. Exact match,
  case-insensitive. Includes three raw IPs that are AO3's own server
  addresses (not Ambrosia's; Ambrosia feed identity is host-independent, see
  `ambrosia-feed.md`). Used to RECOGNIZE: `isAO3Host`, `workID`,
  `isListingFeed`, `isAlwaysAuthenticatedListing`.
- `credentialHosts` (12 entries): the subset that may be sent a stored
  cookie (including `www.archiveofourown.gay` and
  `www.archive.transformativeworks.org`). Leaves out the raw IPs, `insecure.`
  and `download.` hosts.
  `mayReceiveSession(_:)` additionally requires `https`.
  `sessionURL(for:)` upgrades an `http` URL on a credential host to `https`
  (a feed can be stored as `http://archiveofourown.org/...`; the app allows
  arbitrary loads) and returns nil for everything else.
  `isAO3CookieDomain(_:)` ignores one leading dot and exact-matches
  `credentialHosts`.
- `AO3CookieCapture.headerValue(from:)` (separate file) turns a
  `[HTTPCookie]` from a WKWebView into the stored `name=value; ...` Cookie
  header. It keeps only cookies for which `isAO3CookieDomain` is true and
  returns nil when none remain. The login screen and the challenge solver
  both use it.
- `loginURL` and `worksURL` are fixed `https://archiveofourown.org` URLs
  (`/users/login`, `/works`) for the login screen and the generic
  browser-verification fallback.

## Ids and builders

- `workID(from:)` / `workID(fromPermalink:)`: requires an AO3 host and a
  path starting `/works/<id>` or `/collections/<name>/works/<id>`. Query and
  fragment never take part. The id is the leading run of ASCII digits
  (`123abc` is `123`; non-ASCII digits are not digits). A host-less string
  such as `/works/123` is nil.
- `seriesID(fromHref:)`: path starts `/series/<digits>`. No host check (it is
  fed raw markup hrefs).
- `workURL(id:fullWork:adultView:)`, `seriesURL(id:page:)`: built with
  `URLComponents`; nil unless the id is one or more ASCII digits. Query
  order for both flags is `view_full_work=true&view_adult=true`.
- `tagURL(for:)`: encodes AO3's reserved tag characters (`/` -> `*s*`,
  `&` -> `*a*`, `.` -> `*d*`, `?` -> `*q*`, `#` -> `*h*`) before
  percent-encoding into `/tags/<encoded>/works`.
- `collectionURL(slug:)`: percent-encodes a non-empty collection slug into
  `/collections/<encoded>`.
- `kudosURL`, `workReferer(id:)`, `absoluteURL(_:)`.
  `absoluteURL("//host/x")` deliberately stays on AO3 with a double slash.

## Listing classifiers

`isListingFeed(_:)` (which URL shapes are subscribable/pageable AO3 listings, including trailing-slash normalization and `/works/search?work_search[...]`),
`isNativeRSSOrAtomFeed(_:)` (native `.atom`/`.rss` paths and `format=rss|atom`
query endpoints, excluding listing pages), and `isAlwaysAuthenticatedListing(_:)`
(subscriptions and marked-for-later).

## Smart Add classification helpers

- `AO3Link.seriesID(from:)`: host-checked `/series/<digits>` extractor.
- `AO3Link.AO3ListingKind` & `listingKind(for:)`: semantic classification (`.tag`, `.search`, `.author`, `.bookmarks`, `.markedForLater`, `.subscriptions`, `.collection`, `.series`, `.nativeFeed`).
- `AO3Link.normalizedListingSuggestion(for:)`: suggests `/works` for bare `/users/<name>` or `/collections/<slug>` URLs.
- `AO3Link.suggestedDisplayTitle(for:)`: human-readable offline shelf title before any network fetch.

## Adoption status

Moved so far: URL builders (`AO3ChapterFetcher.download`,
`AO3KudosManager`, `AO3SeriesNavigator.fetchListingPage` and its placeholder
stub, `AO3KudosRequest`, `Article.ao3SeriesURL`) and the extractors'
`absoluteURL`/`seriesID` (the per-extractor wrappers and the
`AO3HTMLHelpers` copies are gone). Still on their own logic: work-id parsing,
host checks, listing classifiers, credential gating. This section is removed
once every caller has moved.

`AO3SeriesNavigator.downloadAndAwait` refuses a malformed work id up front:
`AO3ChapterFetcher.download` returns without posting a completion or failure
notification when it cannot build a URL, which would leave the awaiting
continuation suspended forever.

## Reader link interception

In-reader AO3 link handling lives in `iOS/Article/ReaderAO3LinkCoordinator.swift` (with the ephemeral series preview UI in `iOS/Article/AO3SeriesPreviewSheet.swift`), owning `nectar-series:` navigation, `nectar-ao3-fetch:` update triggers, HTTP AO3 work/series tap routing, long-press context menus, and direct manual-shelf imports. `WebViewController` delegates link events and conforms to `ReaderAO3LinkPresentationDelegate`.
