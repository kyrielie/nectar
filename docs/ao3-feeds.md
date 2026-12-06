# AO3 Feed & HTML Extraction Layer

This covers the pure-parsing side of Nectar's Archive of Our Own (AO3)
support: a cluster of files under
`Modules/AO3Kit/Sources/AO3Kit/` that turn AO3's HTML
(work pages, search-results listings, series listings, tag/user Atom feed
summaries) into structured data. Everything here is synchronous, has no
network or database dependency, and lives in `RSParser` specifically so it
can be reached from every AO3 ingestion path without a layering inversion
(`Account` depends on `RSParser`, never the reverse). The networking/session/
fetch-orchestration layer built on top of these extractors lives in the
`Account` module — see `ao3-integration.md`. The subscription/wiring layer
that actually invokes these extractors on incoming RSS/Atom items is
documented separately in `ao3-direct-feed-ingestion.md`.

All of these extractors operate on `HTMLLiteTree`/`HTMLLiteElement` — a
lightweight parsed-HTML tree type shared with the rest of `RSParser`'s HTML
parsing (`parseHTMLLiteTree`, `firstDescendant`, `descendants`,
`flattenedText` are the common traversal helpers used throughout this
cluster).

## Shared helpers: `AO3HTMLHelpers`

URL handling is not here: resolving a relative `href` (`absoluteURL(_:)`) and
reading a series id off a link (`seriesID(fromHref:)`) live on `AO3Link`, see
`ao3-link.md`. What remains is HTML-structure logic that used to be duplicated (and had drifted, in two
cases, into actual behavioral disagreement) across the extractor files:

- `classTokens(of:)` — splits an element's `class` attribute on whitespace.
- `workID(fromLI:)` / `isWorkRow(_:)` — recognizes a work-listing row,
  `<li class="... work-<id> ...">`, by scanning class tokens for a
  `work-<digits>` token rather than a fixed-position string match (since the
  full class list also carries `work`/`blurb`/`group` tokens in
  unconfirmed order).
- `isRegistrationRequired(_:)` — detects AO3's login wall: requires **both**
  a `div#signin` element **and** that div's text containing the specific
  string "This work is only available to registered users of the Archive."
  (Presence of `div#signin` alone was an earlier, looser check in one of the
  two extractors that used to disagree; the stricter version was kept,
  since misreading some other `#signin`-bearing notice as a login wall
  would block a fetch that could otherwise have succeeded.)

`AO3IgnoreList` (see below) does not use these helpers: it matches on
`ParsedItem` fields (the work ID and the author URLs), not on HTML.

## `AO3SummaryExtractor` — tag/user Atom feed entries

AO3's tag-subscription and user-subscription Atom feeds render each work's
byline, stats, series membership, and tag list as machine-generated HTML
inside the entry's `<summary>`. `AO3SummaryExtractor.extract(fromSummaryHTML:)`
parses that summary and returns `AO3ExtractionResult?` — `nil` if the HTML
doesn't look AO3-generated at all (specifically: there isn't exactly one
top-level `<p>` whose text starts with the literal `"Words:"`, AO3's
machine-generated stats paragraph), signaling the caller to fall back to
generic summary handling.

`AO3ExtractionResult` carries: `cleanedSummaryHTML`, `wordCount`,
`chapterCurrent`/`chapterTotal` (nil when AO3 itself shows `"?"`),
`isComplete`, `language`, `fandoms`/`ratings`/`warnings`/`categories`/
`characters`/`relationships`/`additionalTags`, `series: [ParsedSeriesEntry]?`,
and `ao3WorkID`. This is a second, independent source of the same kind of
metadata Ambrosia's `_ambrosia` JSON extension provides (same downstream
`ParsedItem` fields, different wire format) — used for native AO3 tag/user
RSS-Atom subscriptions rather than an Ambrosia-hosted library.

## `AO3SearchResultsExtractor` — AO3 listing pages

Despite its name (predates this section's broadening — see
`nectar-toolbar-ao3-listing-feeds.md`), this extracts one `ParsedItem`
per work row from *any* AO3 listing page, not just search-results
pages: a `GET .../works?work_search[...]&view_adult=true` page, a
`/tags/<tag>/works` tag-listing page, an author's `/users/<name>/works`
(or pseud-scoped `/users/<name>/pseuds/<pseud>/works`) page, someone's
`/users/<name>/bookmarks`, `/users/<name>/subscriptions`,
`/users/<name>/readings?show=to-read` (marked for later), a
`/collections/<name>/works` collection, or a `/series/<digits>` series
listing (confirmed by `AO3SeriesListingExtractorTests`'s
`searchResultsExtractorParsesAllTenRowsFromSeriesListingFixture` to
work unmodified against the same fixture `AO3SeriesListingExtractor`
uses — see that extractor's own section below). All of these share the
same `.index.group` blurb-row markup and `ol.pagination` pager; the
extractor selects `li.work-<id>` rows anywhere in the document rather
than scoping to a page-type-specific container, so no page-type
branching was needed to support the rest of AO3's listing types beyond
the original two — only routing (`AO3Link.isListingFeed(_:)`,
see `refresh-throttling.md`) needed broadening.

For subscriptions specifically: the extractor currently recognizes work
rows only, not the series blurbs a subscriptions page can also contain
— subscribed-series handling is deliberately deferred (Option B in
`nectar-toolbar-ao3-listing-feeds.md` item 2), not silently dropped.
Series blurbs on a subscriptions page are simply not matched by
`isWorkRow(_:)` and so don't appear in the result today.

```swift
enum AO3SearchResultsOutcome {
    case success([ParsedItem], hasNextPage: Bool, pageTitle: String?)
    case noResults(pageTitle: String?)
    case registrationRequired
}

static func extract(fromResultsPageHTML html: String, feedURL: String) -> AO3SearchResultsOutcome
```

Flow: checks the registration wall first; finds every `<li>` matching
`isWorkRow(_:)`; maps each to a `ParsedItem`; filters the result through
`AO3IgnoreList.shouldExclude(_:)`; if filtering empties an otherwise
non-empty result, that's reported as `.noResults` too (an ignored-to-empty
page has no meaningful "next page" signal). `hasNextPage` comes from
`AO3ListingPagination.hasNextPage(_:)`. `pageTitle` is the page's own
`<title>`, suffix-stripped and trimmed, carried on both `.success` and
`.noResults` so a create-time caller can name the feed after the page
rather than leaving it "Untitled" — see `LocalAccountDelegate.createFeed`'s
AO3 branch.

Two listing types — subscriptions and marked-for-later — are always
private to the signed-in account, so a plain anonymous fetch of them is
expected to always hit the registration wall. `AO3SearchResultsFetcher`'s
`fetchRequiringSignIn(url:feedURL:)` (see that file) wraps `fetch(url:feedURL:)`
with an anonymous-then-authenticated retry for exactly these two types,
gated by `AO3Link.isAlwaysAuthenticatedListing(_:)`
— see `ao3-authenticated-reading.md` for the authenticated-fetch
mechanism itself.

The header comment is candid about provenance: the row/title/stats
selectors were validated by reading (not transcribing — the source is
explicit about this licensing boundary) the selector *choices* of the
third-party GPL-3.0 tool `ao3downloader`, then independently reimplemented
in Swift, plus later reconciliation against a real captured search-results
page and a user-supplied View Source capture for date/language/stats
selectors specifically. Several selectors are flagged in-source as
"plausible but not independently confirmed" against every page shape (e.g.
the disabled-`next`-on-last-page pagination case) — a documented, explicit
uncertainty rather than a guess presented as fact, consistent with the
project's rule against asserting unverified markup.

Two different `p.datetime` elements can appear on the same row, and the
extractor deliberately reads them with two different selectors rather
than one shared helper: `datetime(fromLI:)` takes the first `p.datetime`
anywhere in the `<li>`, which on every listing type except bookmarks is
the work's own `div.header p.datetime` — its last-updated date, mapped to
`ParsedItem.dateModified` (AO3 doesn't expose original publish date on a
listing row at all). A `/users/<name>/bookmarks` row additionally carries
a sibling `div.user p.datetime` — when *that bookmark* was made, not when
the work last changed — so `dateBookmarked(fromLI:)` scopes its search to
inside `div.user` specifically, landing on `ParsedItem.dateBookmarked`.
On every other listing type there's no `div.user` block at all, so
`dateBookmarked(fromLI:)` returns `nil` structurally, with no separate
feed-type gating needed at parse time.

`AO3SearchResultsOutcome` deliberately has no rate-limit case of its own:
AO3's search-results rate limiting is a genuine HTTP 429, already
intercepted by `Downloader`'s per-host cooldown before any HTML reaches this
extractor (unlike chapter fetches, which can return HTTP 200 for what is
actually a rate-limit interstitial — see `AO3ChapterExtractionOutcome`
below).

## `AO3SeriesListingExtractor` — series listing pages

Extracts work permalinks from a fetched `GET .../series/<id>` page — the
same `li.work-<id>` row shape as search results (confirmed byte-for-byte
identical against a real captured page), just under a differently-classed
`<ul>` container (not relied upon; the row selector alone is sufficient).
Used for two purposes:
1. Finding the "first work" in a series (AO3's work page has previous/next
   Work links but no "first work in series" link anywhere — reaching work
   #1 requires fetching the series-listing page itself).
2. (Inline-series-navigation phase) `workPermalinks(fromSeriesListingHTML:)`
   extracts every work row on one page (metadata including authors,
   chapters, completion, updated date, and `Part N` index) plus whether another
   page exists, for `AO3SeriesNavigator`'s bounded multi-page walk and the
   ephemeral series timeline (`AO3SeriesTimelineSheet`, see
   `ao3-integration.md`). This extractor is deliberately page-scoped — it
   parses whatever single page it's handed and does not itself walk
   pagination.

## `AO3ListingPagination`

One shared `hasNextPage(_:)` check (`li.next` wrapping a live `<a href>`)
used by both `AO3SearchResultsExtractor` and `AO3SeriesListingExtractor`,
hoisted out once both needed byte-identical logic on confirmed-identical
markup.

## `AO3ChapterHTMLExtractor` — full work pages

The largest and most heavily-used extractor: turns a fetched
`GET .../works/<id>?view_full_work=true&view_adult=true` page into
storable article content.

AO3 wraps a work's title, its own summary, and every concatenated posted
chapter in a single `<div id="workskin">` — present and non-empty even for
works with no custom skin. When a work has one, an immediately-preceding
`<style>` block (its rules scoped `#workskin .classname {...}`) has to be
captured alongside the wrapper, since neither means anything without the
other. Separately, the Work Header metadata (rating/warning/category/
fandom/relationships/characters/tags/language/series/collections/stats)
lives in its own `<dl class="work meta group">`, a sibling of `#work-skin`
outside it entirely — this is parsed independently and re-rendered by
`AO3PrefaceRenderer` before being prepended to `contentHTML` as its own
unit.

```swift
enum AO3ChapterExtractionOutcome {
    case success(AO3ChapterExtractionResult)
    case adultContentGate     // expected unreachable now that every fetch sends view_adult=true
    case registrationRequired
    case cloudflareChallenge
    case serviceUnavailable   // AO3's own "Error 503 - Service unavailable" page or its beta banner
    case hiddenUntilRevealed  // unrevealed challenge work
    case workNotFound         // AO3's explicit "couldn't find the work" copy
    case permissionDenied     // AO3's explicit "no permission" copy
    case unrecognizedPage     // nothing above matched; never evidence of a missing work
}
```

The extractor distinguishes every outcome by document shape alone. After
the `#workskin` success branches, it tests in a fixed order: adult gate,
registration required, Cloudflare challenge, AO3 503 page, hidden until
revealed, not-found copy, permission-denied copy, then `.unrecognizedPage`.
Copy matching folds the three apostrophe spellings (`'`, `&#x27;`, `&#39;`)
and the typographic one first (`AO3HTMLHelpers.foldedForCopyMatching`). The
copy strings come from FanFicFare's AO3 adapter; whether they appear on
Nectar's `?view_full_work=true&view_adult=true` page has not been verified
against live captures, and the test fixtures for these cases are synthetic.
HTTP status is not visible here. `AO3WorkPageClassifier` (see
`ao3-preface-rendering.md`) combines status and body.

`AO3ChapterExtractionResult` carries: `contentHTML` (the merged
metadata+workskin unit, ready to store/render), `chapters:
[AO3ExtractedChapter]` (id + title, document order, for table-of-contents
UI only — chapter content itself lives in `contentHTML`, not per-chapter),
the four live stat counts (`commentCount`/`kudosCount`/`bookmarkCount`/

### Lightweight metadata extraction (`AO3LightweightMetadata`)

For batch link imports where full chapter prose must never be scraped or downloaded in bulk, `AO3ChapterHTMLExtractor.extractLightweightMetadata(fromWorkPageHTML:)` parses `<dl class="work meta group">` and `<div class="preface group">` on Page 1 / Preface without `view_full_work=true`.

It produces `AO3LightweightMetadata`:
- Title, authors, fandoms, relationships, characters, rating, archive warnings, categories, additional tags, language, series, collections
- Summary (from `<div class="summary">`)
- Chapter counts: `chapterCurrent`, `chapterTotal`, `isComplete`
- Stat counts: `wordCount`, `commentCount`, `kudosCount`, `bookmarkCount`, `hitCount`, `datePublished`, `dateUpdated`
- Full chapter prose is omitted (`contentHTML` is not generated or stored).
`hitCount`, each independently nilable — Comments and Bookmarks rows are
known to sometimes be absent even on a normal page), a `wordCount` distinct
from `Article.wordCount` (this one exists purely to feed
`AO3ChapterFetcher`'s content-regression guard — see `ao3-integration.md`
— by comparing the fetched page's own count against the stored content's
re-derived one, independent of whatever the originating feed reported),
`isRestricted: Bool?` (AO3's archive lock, see below), `csrfToken` (scraped from AO3's `<meta name="csrf-token">`, present on
every page regardless of sign-in state, used for the kudos-on-like
feature), and `seriesEntries: [AO3SeriesSpanResult]` — per-series-membership
previous/next-work data read off each `<span class="series">` block's own
navigation links (superseding an earlier design that collapsed multiple
series memberships into one article-wide previous/next pair, which lost
information for a work belonging to more than one series).

### Language and collections (`Article.language`, `Article.collections`)

Both come from AO3 pages, never from feed-level metadata.

- **Language** is AO3's display name (`English`), text only. `ParsedItem.language`
  is deliberately not used: it carries each parser's feed-level language *code*
  (an Atom `xml:lang`, an RSS channel language, a JSON Feed item language), so
  persisting it would mix codes and display names in one column. The AO3
  extractors set the separate `ParsedItem.ao3Language` instead. Sources:
  work page `dd.language` (`AO3WorkPageMetadata.language`), search/bookmarks
  blurbs, and series listing rows (`WorkListingEntry.language`, carried into
  `AO3SeriesNavigator.placeholderStub(from:feedID:)`). RSS/Atom summaries do
  parse a "Language:" stat, but it is not wired to `ao3Language`; those rows stay
  `nil` until a page or listing supplies it. Update rule: write when non-nil and
  different, and a live page with no language row keeps the stored value
  (`AO3FetchPolicy.rebuildParsedItem`).
- **Collections** are read from the work page's `dd.collections` links as
  `{name, slug}`. The slug is the percent-decoded `<slug>` of
  `/collections/<slug>` (`AO3ChapterHTMLExtractor.collectionSlug(fromHref:)`),
  the stable identifier; the name is the editable display title. Tri-state:
  `nil` when no work-page header was parsed (unknown, keeps the stored value),
  `[]` when the header was parsed and the work is in no collections (replaces
  the stored value, so a removed membership clears). Listings, RSS/Atom and
  Ambrosia carry no collection data and leave it `nil`.

### Archive lock (`isRestricted`)

AO3 marks a work visible only to signed-in users with a lock `<img>`
(`alt="(Restricted)" title="Restricted"`) beside the title. The value is
tri-state `Bool?` end to end: `nil` is "unknown" (no heading was seen, or
the source carries no lock data), never "not restricted".
`AO3HTMLHelpers.isRestrictedMarker` matches on `title`/`alt`, not `src`, and
every caller scopes it to the work's own title heading:

- **Work page** (`AO3ChapterHTMLExtractor.captureAndStripRestrictedMarker`):
  the work-level `h2` in `div.preface.group`. Returns `true`/`false`, or `nil`
  when that heading is missing. It also removes the icon (direct children of
  the heading only) from the tree before `serializedContentHTML`, so stored
  `contentHTML` never carries it or its relative `/images/lockblue.png` src.
  Both success branches (multi-chapter and single-chapter) call it.
- **Search/bookmarks blurb** (`AO3SearchResultsExtractor.parsedItem`): the
  row's `h4.heading`; always `true` or `false` for a parsed row.
- **Series listing** (`AO3SeriesListingExtractor.WorkListingEntry.isRestricted`,
  carried into `AO3SeriesNavigator.placeholderStub(from:feedID:)`).
- RSS/Atom (`AO3SummaryExtractor`) and Ambrosia JSON feeds carry no lock and
  leave it `nil`.

The `[Restricted Work]` items in a work's "inspired by" list are parent works
the viewer cannot see, not this work's lock, and do not set the flag (the
work-level heading scope excludes them).

Because the icon is stripped, `isRestricted` is only valid on an extraction
of a live fetch. Re-extracting stored `contentHTML` (as
`AO3FetchPolicy.detectRegression` does) reports `false` for a locked work, so
the value must never be read from such a re-extract.

The fixtures: the blurb case is covered by the real
`ao3-search-results-tdwp.html`; the work-page case uses
`ao3-work-restricted-synthetic.html`, a single-chapter fixture with the icon
injected, until a real signed-in capture replaces it. Whether the icon is ever
wrapped in another element inside the heading is unconfirmed.

## `AO3PrefaceRenderer` — synthesizing the preface

Once `AO3ChapterHTMLExtractor` (or, before a live fetch has ever succeeded,
a feed-derived synthetic source) has structured preface data, this file
renders it into the app's own preface presentation:

- `AO3TagEntry` — one value within a row (a tag, a fandom, a series link).
  `href` is nil for plain text and for every field of a pre-fetch synthetic
  preface (no AO3 URLs exist yet to link to); `prefix` holds unlinked text
  ahead of the value (used only by series rows, e.g. `"Part 1 of "` ahead of
  a linked series name). `ao3ID`/`previousWorkURL`/`nextWorkURL` carry
  inline-series-navigation data on entries that belong to a series-navigation
  row, so the renderer can build First/Previous/Next links right alongside
  the series name in one pass rather than a parallel array that could drift
  out of sync positionally.
- `AO3PrefaceRow` — one renderable row (Rating/Warning/Category/Fandom/
  Relationships/Characters/Additional Tags/Language/Series/Collections),
  `label` already carrying its own trailing colon exactly as AO3's own
  `<dt>` markup does.

This same renderer produces both the real, post-fetch preface (from
`AO3ChapterExtractionResult`'s parsed Work Header) and a pre-fetch synthetic
preface built from feed-derived metadata alone (Ambrosia's `_ambrosia`
fields or `AO3SummaryExtractor`'s output) — see `ArticleRenderer`'s
`ao3SyntheticPrefaceHTML(for:)` in `ao3-integration.md`/`theme-system.md`
for where that synthetic path is invoked.

## `AO3IgnoreList` — by-work / by-author filtering

A `UserDefaults`-backed (app-group suite) allow/deny list of AO3 work IDs
and author URLs, consulted at `ParsedItem` construction time —
`shouldExclude(_:)` is called right after raw items are mapped to
`ParsedItem`s: from `RSSParser`/`AtomParser` through the
`AO3FeedExtending`/`AO3FeedExtensionPoint` seam (see below), and directly
from `AO3SearchResultsExtractor`.
Filtering this early is what makes one mechanism simultaneously solve
"don't show," "don't fetch," and "don't save": an excluded item never
becomes a persisted `Article` at all, so it never reaches account update,
`AO3ChapterFetcher`, or the timeline.

- `ignoredWorkIDs: Set<String>` — bare numeric AO3 work IDs (matching
  `ParsedItem.ao3WorkID`'s shape), not full permalinks.
- `ignoredAuthorURLs: Set<String>` — full author URLs, matched by exact
  string equality (display names collide and are never used for matching).
- `shouldExclude(_:)` — excludes on `ao3WorkID` membership, or if *any*
  co-author's URL is in the ignored set (multi-author default: any one
  ignored co-author is sufficient to hide the whole work).
- Explicitly **not retroactive**: adding a rule only affects items parsed
  after the rule was added. There is no cleanup pass over already-stored
  articles, and none is planned — a documented, deliberate scope
  limitation, not an oversight.

Lives in `AO3Kit` (`Modules/AO3Kit/Sources/AO3Kit/AO3IgnoreList.swift`), not
`RSParser`: `RSParser` cannot depend on `AO3Kit` (the dependency points the
other way), so `RSSParser`/`AtomParser` reach it through the
`AO3FeedExtending` protocol and `AO3FeedExtensionPoint.provider` in
`RSParser`, and `AO3FeedExtension` in `AO3Kit` (the registered provider)
forwards to `AO3IgnoreList.shouldExclude(_:)`. The search extractor and the
pasted-link-list import are in `AO3Kit` and call it directly.

The rules are stored in the app-group `NectarAppGroupUserDefaults` suite
(keys `ao3IgnoredWorkIDs`, `ao3IgnoredAuthorURLs` and the two label
dictionaries), not in `AppDefaults`, so they are not in
`AppDefaults.backupEligibleKeys` — instead, `BackupManager` and
`BackupIgnoreListStore` serialize them to `IgnoreList.json` inside the
backup zip (see `backup-restore.md`). Where rules are added and managed
is in `ao3-direct-feed-ingestion.md`.

## Pasted-AO3-link-list import destinations

`Account.importPastedAO3Links(_:destination:)` (`AO3LinkListImportView`'s
"Import" action) writes into one of three places, chosen via
`Account.AO3LinkImportDestination`:

- **`.sharedTopLevel`** (the default, and the only option before this
  destination picker existed) — the single top-level feed at the fixed
  URL `Account.importedLinksFeedURL`
  (`nectar-import://pasted-ao3-links`), reused across every import
  regardless of when it happened. Every pre-existing install's already-
  imported articles stay attached to this exact feed identity.
- **`.newFolder(name:)`** — creates (or reuses, by exact name match at
  the account's top level) a folder, then imports into a feed inside it.
  `AO3LinkListImportView`'s "New dated folder" row prefills `name` with
  today's date (`MM-dd-yy`) but it's freely editable.
- **`.existingContainer(_:)`** — an already-existing folder, or the
  account's own top level (both reachable, not merely "in principle" —
  see `nested-folders.md`'s note on `accountFilter` previously dropping
  that top-level row), picked via `FolderPickerView` (see
  `nested-folders.md`'s note on that shared component), scoped by
  `AddFeedFolderViewController.accountFilter` to just the account already
  selected in `AO3LinkListImportView`'s own account picker.

`AO3LinkListImportView`'s "Add to" section presents these three
destinations as a single-line-per-row list (no per-row descriptive
subtitles), matching Add Feed's own folder row style rather than a
description-and-chevron disclosure row. The "Imported Links" and "New
dated folder" rows are mutually exclusive — selecting one fades the
other's text to secondary and moves the checkmark — while the "Folder"
row (labelled "Folder" with the currently-chosen folder, or the
account's own root name, as its detail text) always stays in normal text
color rather than fading, since picking a folder isn't mutually
exclusive with the other two in the same visual sense: it's always a
live, ready destination. Selecting "New dated folder" is still driven by
focusing its text field (`AO3LinkListImportView`'s
`isNewFolderNameFocused`), so a `destinationMode` `onChange` handler
resigns that focus whenever a different row becomes the active
destination — without it, switching away from the date row left its
text field focused (cursor still blinking) even though the row no longer
showed as selected, since `@FocusState` doesn't resign itself just
because a sibling row's own `Button` action ran.

A folder destination's feed URL is `Account.importedLinksFeedURL` plus
`/` plus the folder's `pathNames` joined by `/` — deliberately *not* the
same fixed URL the shared destination uses, so a folder import can never
collide with the shared feed or with another folder's own feed. This is
also how re-importing into the *same* folder name/path reuses that
folder's one feed rather than creating a duplicate each time: the URL is
derived from the folder's identity, not generated fresh per import.
`LocalAccountRefresher.feedShouldBeSkippedForDisallowedHostReasons`
(`refresh-throttling.md`) matches on the `nectar-import` URL *scheme*,
not the exact `importedLinksFeedURL` string, so every folder-scoped
import feed is still correctly permanently refresh-skipped the same way
the shared one always was.


## Unified Smart Add, Manual Shelves & Series Import (Plan 3)
- `LinkTriageParser` (`AO3Kit`) classifies pasted tab dumps into 3 buckets: (1) AO3 Works & Series, (2) Recognized Live Shelves (including normalized `/users/<name>` and `/collections/<slug>` suggestions, plus 1-URL autodiscovery promotion), and (3) Other Links.
- Newly created manual shelves use UUID URLs (`nectar-import://shelf/<UUID>`) and default to `Date Added` descending sort.
- Series one-time import respects `AO3PrefetchNewWorksPreference.isEnabled`: when ON, `AO3SeriesNavigator.importSeriesOneTime` expands up to 3 pages; when OFF, a zero-network `series-placeholder-<id>` row is inserted and expands on tap in `SceneCoordinator.selectArticle(_:)`.
- Move/Copy between manual shelves uses 1-query `shelfMemberships` mutations (`Account.addMembership` / `Account.moveMembership`) via `ManualShelfPickerSheet`.
