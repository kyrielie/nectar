# AO3 preface rendering and on-demand chapter fetch

How an article's AO3-style metadata preface gets rendered (synthesized vs.
fetched-and-real), when a chapter is fetched from AO3 on-demand, and the
networking/rate-limit layer that fetch goes through. See `ao3-feeds.md`
for the underlying HTML extractors, and `ao3-direct-feed-ingestion.md`
for the separate RSS/Atom subscription path (this doc's fetch/render
logic applies to both Ambrosia-sourced and direct-feed AO3 articles once
opened in the reader). See `ao3-integration.md` for the authenticated-
first/anonymous-fallback shape of the underlying `AO3ChapterFetcher`
fetch itself — when a session is stored, the fetch this doc describes
tries the authenticated path before any anonymous request, not after.

Two independent paths feed the same `AO3PrefaceRenderer` markup
(`<dl class='tags'>` of flat `<dt>`/`<dd>` pairs): `ArticleRenderer.
ao3SyntheticPrefaceHTML` synthesizes a preface from `Article`'s
already-parsed fields when `contentHTML == nil` (including synthesized
`AO3Link` tag, series, and collection URLs when `AO3Link.workID(fromBookKey:)`
is non-nil, and plain text otherwise); `AO3ChapterHTMLExtractor.parseWorkHeader` parses AO3's real `<dl
class="work meta group">` off a live-fetched page into the same row/stats
shape (real tag `href`s included) once a chapter fetch has succeeded. The
synthetic path is guarded to never fire when `contentHTML` is already
non-nil — which is always true for Ambrosia items, since Ambrosia's JSON
feed sets `content_html` directly, including its own preface. So an
Ambrosia-sourced article's preface is either Ambrosia's own embedded HTML
(as imported) or, after a successful `AO3ChapterHTMLExtractor` fetch,
AO3's structure re-rendered through `AO3PrefaceRenderer` — `ArticleRenderer`
never synthesizes a preface for an Ambrosia item.

The "(See the end of the work for more notes.)" pointer (`p.jump`, `href="#work_endnotes"`)
works for fetched works and for Calibre/Ambrosia content that has not been
fetched yet. WebKit hands a bare fragment link to `decidePolicyFor` as an
absolute URL equal to the article base URL plus the fragment, so
`WebViewController.isSameDocumentFragmentNavigation` recognises it before the
`disableArticleLinks` and http(s) branches, and `scrollToAnchor` (`main_ios.js`)
scrolls to the id, with Scroll Back available (`reading-progress.md`). If the id
is not in the page the link opens externally as before. Calibre links of the
form `book_split_003.xhtml#endnotes` are rewritten to `#endnotes` at load by
`localizeSplitFileLinks` (`main.js`), only for bare `.xhtml#id` hrefs whose id
exists in the document; nothing stored is modified.

AO3's own "Series this work belongs to:" module (`div#series.series.module`,
shipped inside `#workskin`) duplicates Nectar's series UI and its links open in
the browser, so `main.js` `removeAO3SeriesModule` removes it at render time,
but only when `#ao3SeriesFooter` is present. Works fetched before the footer
existed keep AO3's module as a fallback. An `.afterword` left empty by the
removal is removed too. Stored content is not modified. AO3's "Works inspired
by this one" module (`div#children.children.module`, last in the afterword) is
left as AO3 wrote it; `AO3ChapterHTMLExtractorTests` pins that the extractor
ships it (the fixture is hand-built from AO3's source, not captured).

The work's archive-lock icon (in the work-level title `h2`) is the one piece
of `#workskin` the extractor removes before serializing: it is read into
`AO3ChapterExtractionResult.isRestricted` and dropped from `contentHTML`
(see `ao3-feeds.md`, "Archive lock"). Consequence for
`AO3FetchPolicy.detectRegression`, which re-extracts stored `contentHTML`:
that re-extract reports `isRestricted == false` for a locked work, so the
flag is read only from a live fetch, never from re-extracted stored HTML.
`AO3FetchPolicy.rebuildParsedItem` takes the live value and falls back to the
stored one when the live value is `nil`; it is not gated on
`applyStatsUpdate`, and a login-wall failure never reaches it, so a stored
`true` survives a signed-out fetch.

Each row of that shared markup is either bounded (renders inside the
label-adjacent value column) or wide (`AO3PrefaceRow.isWide`, renders
`class='wide'` on both `<dt>`/`<dd>`, spanning the preface's full width on
its own line below the label instead of squeezed into a `1fr` column --
see `AO3PrefaceRenderer.swift`'s doc comment on `isWide` for the layout
rationale). Both paths agree on which rows are wide:
`AO3ChapterHTMLExtractor.parseWorkHeader` sets it from the AO3 `<dt>`'s
class token -- `fandom`/`relationship`/`character`/`freeform` (unbounded
value count), plus `warning` (bounded count, but each value is a long
fixed AO3 phrase and works commonly carry two or three at once) and
`collections` (comma-joined without a `<ul>` wrapper, same overflow
problem as the others) -- while `ArticleRenderer.ao3SyntheticPrefaceHTML`
hardcodes the same wide set (Archive Warning, Fandom, Relationships,
Characters, Additional Tags, Collections) by literal label, since it has
no AO3 class tokens to read. Rating, Category, and Language are bounded on
both paths. Synthetic prefaces also render `Additional Tags`, `Language`,
`Collections`, and optional engagement stats (`Comments`, `Kudos`,
`Bookmarks`, `Hits`) whenever those fields are populated on `Article`. The Series row is wide
unconditionally via a separate flag (`isSeriesNavigation`, not `isWide`)
-- see `seriesNavigationRowsHTML` -- since its per-entry First/Previous/
Next links need the same full-width treatment regardless of entry count.

`AO3ChapterFetcher.fetchIfNeeded(for:)` is called from
`WebViewController.setArticle(_:updateView:)` (i.e. whenever an
article is opened in the reader), regardless of the article's read
state. It requires `article.bookKey` to have the
`ao3-work:` prefix (`AO3FetchPolicy.workID(fromBookKey:)` returns
`nil` otherwise):

- **Anthology/combined-series articles still can't be individually
  refetched, but this is no longer a silent no-op.** `ParsedItem.bookKey`
  resolves anthologies (`isAnthology == true`) to `ao3-series:<id>` or
  `calibre-series:<name>`, never `ao3-work:<id>`, so
  `AO3FetchPolicy.workID(fromBookKey:)` still returns `nil` immediately
  (`AO3FetchPolicyTests` asserts this directly — deliberate scope, not
  an oversight, since there's no single AO3 URL a Calibre-merged
  compilation could fetch from; fetching+merging every member work was
  explicitly deferred in `ao3-merged-plan.md` — cited in-code but, like
  `nectar-audit-remediation-plan.md` and `nectar-implementation-plan.md`
  (see `refresh-throttling.md`), not present
  anywhere in the current tree). What changed:
  `fetchIfNeeded` now calls `noteAnthologyUnsupportedIfNeeded`, which logs
  an `ActivityKind.skipAO3SeriesFetch` entry and records a
  `lastFetchFailureMessage` ("Combined AO3 series can't be refreshed
  individually — showing imported content") the first time each such
  article is seen, reusing the `attemptDates` dictionary as an
  already-noted gate so reopening the same article repeatedly doesn't
  spam the Activity Log. These articles remain locked to whatever HTML
  Ambrosia supplied at import; `ArticleRenderer`'s "Full text
  unavailable" notice still only fires when `contentHTML == nil`, which
  never happens for an Ambrosia-sourced row, so the failure message
  currently surfaces only in the Activity Log, not inline in the reader.
- **An already-fetched work's content only ever updates via an open or an
  explicit "Check for updates," never in the background.** There is no
  sweep, timer, or refresh-triggered *re*fetch of any kind: an AO3-work
  article that already has `contentHTML` and sits unread and unopened
  does not pick up new formatting, comments, kudos, or hit counts on its
  own, no matter how long it sits there or how many account refreshes
  happen in the meantime. The only way its stored content becomes
  current again is the person opening it (which runs `fetchIfNeeded`
  above, regardless of read state) or tapping "Check for updates"
  (`checkForUpdates(for:)`, unconditional on read state and on
  `AO3FetchPolicy.isStale`'s cadence check). This applies equally to read and unread
  articles — there is no read-state distinction anywhere in this path.
  This is specifically about *updates* to a work already fetched at
  least once — a brand-new article with no `contentHTML` yet can still
  get its first fetch at refresh time rather than open time, if
  `AO3PrefetchNewWorksPreference` is on (see `ao3-integration.md`'s
  "Fetch triggers, philosophy"). That's a one-time initial capture, not
  a background re-check, and it's off by default.

CSS for the preface (`#ao3SyntheticPreface`/`#ao3Preface`, `dl.tags`
grid layout with `dt`/`dd` on the same row) now lives in `Shared/Article
Rendering/core.css`, not `stylesheet.css`. `ArticleTheme.composeStylesheet(coreCSS:themeCSS:)` builds a theme's CSS as
`core.css` (`@layer core-base` and `@layer nectar-chrome`) + `@layer theme { ... }`
wrapping the theme's `stylesheet.css` (from its `.nnwtheme` bundle under `Themes/`) —
`core.css` is the one file guaranteed to load for every theme, default or
custom, where `Shared/Article Rendering/stylesheet.css` only loads for the
default theme. Moving the rules fixes the same-line `dt`/`dd` grid layout
for any custom theme (confirmed none of the bundled ones, e.g. Sepia,
define their own `dl`/`dt`/`dd`/`ao3Preface` rules), which previously fell
back to the browser's default `<dl>` box model under a non-default theme.

AO3 fetch requests (`AO3ChapterFetcher.download`) go through
`Downloader.shared`, not `DownloadSession` — a deliberate choice per the
class's own doc comment (one-shot download vs. a feed-refresh session).
`Downloader`'s `URLSessionConfiguration` sends the app's real User-Agent
(`UserAgent.headers()`, from Info.plist's `UserAgent`/`UserAgentExtended`
keys — now `"Nectar (https://github.com/kyrielie/nectar; ...)"`, pointing
at the Nectar project itself rather than the upstream NetNewsWire fork it
was inherited from), forces cookies off, and caps
`httpMaximumConnectionsPerHost` at 1. `Downloader` now has its own
per-host 429/`Retry-After` handling, mirroring (not sharing code with)
`DownloadSession`'s `handle429Response`/
`requestShouldBeDroppedDueToActive429`: a 429 response is parsed into an
`HTTPResponse429` (`Retry-After` header if present and positive, else a
10-minute default — the same default `DownloadSession` uses) and recorded
per lowercased host in `retryAfterMessages`. Any subsequent `download(_:)`
call for that host before the recorded `resumeDate` short-circuits with a
synthetic 429 `HTTPURLResponse` and no network request, until the cooldown
expires. This is a genuine behavior change from `AO3ChapterFetcher`'s own
60-second `attemptDates` floor, which is still per-`articleID` and
unrelated: a rate-limit response for one AO3 article's fetch now also
pauses `Downloader`-routed fetches for *other* AO3 articles (or anything
else on the same host) opened in the same window, via the new per-host
cooldown, in addition to that article's own 60-second floor.

### Work-page classification and the missing flag

`AO3WorkPageClassifier.classify(data:statusCode:)` (AO3Kit) turns a fetched
work page into content or one typed `AO3FetchFailure`, and both the
anonymous and the authenticated paths in `AO3ChapterFetcher` use it. Order:
429 gives `.rateLimited`; 404 or 410 gives `.workMissing`; a Cloudflare
challenge on a non-2xx status gives `.challenge` (so a 403 challenge page
is not reported as `.http(403)`); a 5xx gives `.http`, or
`.serviceUnavailable` when the body is AO3's 503 page; other non-2xx gives
`.http`; an empty body gives `.http`; otherwise the extractor outcome is
mapped (see `ao3-feeds.md`). A 2xx body is deliberately left to the
extractor, which tests for a real work first, so story text that happens to
contain a challenge marker phrase is not read as an interstitial.
`AO3WorkPageClassifier.isInterstitial(_:)` is the predicate meant for a
caching veto.

`ao3ConfirmedMissingAt` is set only on positive evidence
(`AO3FetchFailure.evidencesMissing`, which is true only for
`.workMissing`: HTTP 404/410 or AO3's explicit not-found copy). When signed
in, the authenticated attempt must also have reported `.workMissing`
(dual confirmation). An unrecognized page, a Cloudflare page, AO3's 503 page
and every other failure are transient and set no flag. Each failure's
message comes from `AO3FetchFailure.localizedMessage`, which reuses the
earlier English strings, so a generic non-429 failure still reads "Could not
reach AO3 (HTTP `<code>`)" and a 429 still reads "AO3 rate limit hit --
backing off before retrying".

Typed failures are kept per article: `AO3ChapterFetcher.lastFetchFailure(forArticleID:)`
returns the `AO3FetchFailure`, and `lastFetchFailureMessage(forArticleID:)`
returns its `localizedMessage`, which is what `ArticleRenderer` and the
`.ao3ChapterFetchDidFail` notification's `message` key carry. A failure
that Nectar does not recognize (`.unrecognizedPage`) is logged to the
Activity Log with its own message so real deleted-work page shapes can be
learned.

Not yet changed: existing `ao3ConfirmedMissingAt` values written before
this classification are not cleared until the schema 6 migration (T11).

The lightweight update check (`AO3ChapterFetcher.downloadWithUpdateGate`)
fetches page 1 and compares it against the stored row; any of a changed
chapter count, a changed completion flag, a changed word count or a newer
modified date sends it on to the full download. The date test is
`AO3FetchPolicy.hasNewerModifiedDate`: against a stored `dateModified` it is a
plain later-than; a row with no stored `dateModified` (an Ambrosia import)
compares the fetched date against the stored `datePublished`, and with neither
stored date it is never newer. The full download then stores `dateModified`, so
the comparison does not repeat. When the check finds the work up to date, page 1
was reached, so `ao3ConfirmedMissingAt` is cleared. `wordCountRegressionFlaggedAt`
is cleared too, but only when no `pendingUpdateContentHTML` exists, because that
flag stays set until the reader resolves the pending update (see
`ao3-works-needing-attention.md`).

## Table of contents and author headings

`main_ios.js`'s `tocNodes()` (document-wide `h1, h2.heading,
h2.toc-heading`) drives the table of contents, and `annotations.js`'s
`buildHeadingIndex` keeps a copy of the same selector for `chapterTitle`.
For AO3-fetched works both now skip everything inside `#workskin` except
the extractor's own chapter headings, via `isAuthorContentHeading` (defined
in `main_ios.js`, copied into `annotations.js`; keep the two in sync).

The contract between the two sides: `AO3ChapterHTMLExtractor.extractedChapter`
rewrites each chapter's `h3.title` into `h2.heading`, and that `h2` stays a
direct child of its `div.chapter.preface.group`. The JS treats exactly that
shape as a chapter and everything else under `#workskin` as author content.
`AO3ChapterHTMLExtractorTests.everyChapterHeadingIsADirectChildOfItsChapterPrefaceGroup`
pins the Swift half; `Tests/JS/toc/toc-nodes.test.js` pins the JS half. If
the extractor's chapter-heading shape changes, both must change together, or
the TOC silently loses every chapter.

Why this exists: authors write their own `<h1>`s (and occasionally
`<h2 class="heading">`s) inside chapters, e.g. a work styled as a
news feed with dozens of headlines. Every `h1` counts as a "book" in
`TableOfContentsViewController`, so one such work flipped the TOC into its
anthology layout with dozens of bogus books and chapters nested under the
wrong ones (a real 32-chapter work produced 72 entries instead of 33).
Author markup is deliberately left in the DOM untouched, because a work skin's
own `#workskin h1 { ... }` rules must keep applying; the headings just aren't
navigable. The rule is structural, not marker-based, so works fetched before
it existed are corrected without a refetch. Non-AO3 content (Calibre/Ambrosia
anthologies) has no `#workskin` and is unaffected.

Consequence for single-chapter works: an author's own `h2.heading` sections
inside a one-chapter work are no longer TOC rows; the TOC shows the lone
template `<h1>` row, same as any other single-chapter work.

Not covered: `Shared/Article Rendering/main.js`'s theme-opt-in
`applyChapterDividers`/`applyVersalCaps` select `h2.heading, h3.title`
independently, so an author-written `<h2 class="heading">` inside a work can
still receive a chapter divider under a theme that enables them.

## Work skin CSS round trip

The author's `<style>` block is captured by `precedingStyleElement` and
re-serialized through `HTMLLiteTree.swift`'s `serializeHTMLLiteNodes`. The
scanner delivers `<style>` contents verbatim (raw text, no entity decoding),
so the serializer writes `<style>` text back verbatim too. Escaping it, as
every other text node is, turned CSS child combinators (`a>b`) into
`a&gt;b`, which a browser does not decode inside `<style>`; the selector
became invalid and the author's rule was silently dropped.
`<script>` text is intentionally still escaped. Comments between the skin's
`</style>` and `<div id="workskin">` (AO3 emits two) do not break
`precedingStyleElement`, because `HTMLScanner` discards comments before the
tree builder sees them.

The article renderer's `stripStyles()` function removes inline `<style>`
elements from fetched HTML to prevent author CSS from leaking into the app
chrome. It preserves any `<style>` element whose immediate next sibling has
`id="workskin"` (the author workskin `<style>` tag) or that is itself inside
`#workskin`, so that author work-skin rules continue to apply inside the
article view without polluting global styles.

Outside an active author workskin `<style>` block (or everywhere when
`Hide Creator's Style` is enabled), `stripStyles()` also removes deprecated
`<font size/face/color>` attributes and inline `font-size`/`line-height`
declarations so standalone inline styling cannot override the reader's font
size.

**Known limitation (`<small>` and `<big>` tags):** AO3's HTML sanitizer permits
`<small>` and `<big>` in works that have no author workskin. Works pasted from
Tumblr or rich-text editors occasionally wrap every paragraph in `<small>`
(for example, `<div class="k31gt"><p><small>...</small></p></div>`), which
WebKit's default user-agent stylesheet renders at `font-size: smaller`
(roughly `0.833em`). `stripStyles()` intentionally leaves `<small>` and `<big>`
alone so short inline uses (whispered dialogue, fine print, captions, or
shouting) remain intact. If bulk normalization is needed later, add a scoped
CSS class toggle in `stripStyles()` when a majority of body text is wrapped in
`<small>` or `<big>`, paired with `font-size: inherit` in `stylesheet.css`,
rather than unwrapping DOM nodes (which would shift `annotations.js` character
offsets).


## Row kinds (`data-kind`) and category values (`data-value`)

`AO3PrefaceRow.kind` (nil by default) renders as `data-kind='...'` on both the `<dt>` and
`<dd>` of the row, including each per-entry pair of the series row. Producers:
`AO3ChapterHTMLExtractor.parseWorkHeader` (from each `dt`'s class token; `language`,
`series` and `collections` are set directly) and `ArticleRenderer.ao3SyntheticPrefaceHTML`
(`appendRow` takes a `kind`; the synthetic preface emits all row kinds
including `freeform`, `language`, and `collections` when populated). Values: `rating`, `category`, `warning`, `fandom`, `relationship`, `character`,
`freeform`, `language`, `series`, `collections`. A nil kind renders exactly as before.

In a `category` row each value carries `data-value` from a fixed map (`F/F` ff, `F/M` fm,
`M/M` mm, `Gen` gen, `Multi` multi, `Other` other): on the `<a>` when linked, on a wrapping
`<span>` when plain text. Text outside the map gets nothing.

Caveat: the fetched preface is baked into stored `contentHTML`, so items fetched before this
change keep class-less rows until their next refetch. See `nnwtheme-format.md`, "Nectar state
hooks". The hidden `#nectarState` marker is separate: it is built per render and not stored.


## Per-Chapter Fingerprinting & Metadata Snapshots

- `AO3ChapterHTMLExtractor` computes a normalized `#workskin`-only `contentHash` and per-chapter `chapterFingerprints` (excluding `#ao3Preface` and `dl.stats`) so kudos/hit churn never triggers false content changes.
- `AO3FetchPolicy.compareContent` classifies fetches into `.regressed`, `.unchanged`, `.pureChapterAppend`, or `.existingChaptersEdited`. Pure chapter appends overwrite `workContent` in place (archiving an `ambrosia` baseline once with `isProtected = 1`), while any edit to an existing chapter archives the outgoing copy into `workRevisions`.
- Archival metadata snapshots (`AO3ArchivalMetadataSnapshot`) hash all non-stat metadata fields and seed the prior stored metadata row on first change.
## AO3 stub rendering parity and fetch-start deduplication

Before a work's first chapter fetch (`article.contentHTML == nil`), `ArticleRenderer` wraps AO3 work and anthology stubs in a synthetic `#workskin` + `div.preface.group` block (`ArticleRenderer.ao3SyntheticWorkskinStubHTML`) containing `h2.title.heading`, optional `h3.byline.heading`, and optional `div.summary.module > h3.heading + blockquote.userstuff`:

- **Theme parity:** `Reversi`'s `.rv:has(#workskin) .rvHead { display: none; }` rule applies on stubs as well as fetched works, keeping `#ao3SyntheticPreface` at the top followed by centered title, byline, and summary. The five editorial themes (`Dark Academia`, `Nectar`, `Night Amber`, `OLED Black`, `Solarized`) also apply their `.summary.module` styling on stubs, matching fetched works without a visual jump when `contentHTML` lands.
- **Notice placement:** For stubs (`contentHTML == nil`), `.ao3ChapterFetchNotice` renders below the synthetic `#workskin` block (where chapters will appear once fetched) and above `#ao3SeriesFooter`, keeping the header, preface, and summary stationary on swap. For cached works (`contentHTML != nil`), update-check failure notices remain at the top of the body so they are immediately visible.
- **Versal cap exclusion:** `main.js`'s `applyVersalCaps()` includes `.ao3ChapterFetchNotice` in `isApparatus(paragraph)` so drop-cap themes (`Nectar`, `Dark Academia`) never attach a drop cap to status or error banners.
- **Single initial load:** `WebViewController.setArticle` starts `AO3ChapterFetcher.shared.fetchIfNeeded(for:)` before calling `loadWebView` and tracks `isStartingInitialArticleLoad` plus `lastRequestedAO3StubArticleID`/`lastRequestedAO3StubFetching` (`WebViewController.shouldReloadForAO3ChapterFetchStart`), so opening an unfetched stub renders directly in the fetching state without flashing the idle stub notice and immediately reloading on `.ao3ChapterFetchDidStart`.

## Persistence Planning

`AO3FetchPolicy.planPersistence(...)` (`Modules/AO3Kit/Sources/AO3Kit/AO3ChapterPersistencePlan.swift`) computes the pure `AO3ChapterPersistencePlan` (regression hold, unchanged refresh, chapter append with optional Ambrosia baseline archival, pinned edit archival, unpinned edit archive-and-apply, or initial fetch) that `AO3ChapterFetcher.finishSuccessfulFetch` executes against SQLite.

## Fetcher and queue dependency injection

`AO3ChapterFetcher`, `AO3ImportMetadataQueue`, and `AO3KudosManager` keep their `.shared` singletons for production callers while exposing public initializers that accept `accountLookup: @MainActor @Sendable (String) -> Account?` and `activityLogProvider: @MainActor @Sendable () -> ActivityLog` (defaulting to `AccountManager.shared.existingAccount(accountID:)` and `ActivityLog.shared`). Tests can construct isolated instances without mutating global singleton state. `AO3PrefetchQueue` and `AmbrosiaPrefetchQueue` remain separate due to their distinct pacing and local-network semantics.
