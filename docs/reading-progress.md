# Reading-progress and feed-to-card data flow

How a parsed feed item becomes a timeline card, and separately, how scroll
position / read-progress is tracked and restored for an open article. Both
pipelines route through `WebViewController`, which also owns the article
scrollbar-visibility setting (`AppDefaults.shared.showArticleScrollbar`) —
unrelated to this doc's scroll-position tracking, but the same file, worth
knowing before assuming a scroll-related bug here also affects that
setting or vice versa. See `book-identity.md` for the `bookKey`-sharing
mechanism referenced throughout the reading-progress section below.

1. `JSONFeedParser` parses an Ambrosia JSON Feed response into `ParsedItem`s,
   reading `summary` and `_ambrosia.*` as sibling fields to `content_html`
   (or rendering `markdown` to HTML when present).
2. Account sync code (or, for `.sqlite` feeds, `AmbrosiaSQLiteImportTable`)
   persists these into `ArticlesDatabase`, producing `Article` values with
   `summary`, `bookKey`, and the Ambrosia fields populated, and
   `contentHTML` stored LZFSE-compressed.
3. `MainTimelineCellData.init(article:...)` calls
   `ArticleStringFormatter.shared.truncatedSummary(article)` for the card's
   body preview, and reads `article.wordCount`/`fandoms`/`isComplete`/
   `ratings`/`warnings` directly for the metadata line.
4. `ArticleStringFormatter.truncatedSummary` prefers `article.summary` when
   present and non-empty, falling back to `article.body`
   (`contentHTML ?? contentText ?? summary`, decompressing `contentHTML` as
   needed) otherwise, then truncates to 300 characters and caches the
   result keyed by `(articleID, accountID)`.

## Reading-progress data flow

1. `WebViewController.scrollViewDidScroll` forwards to `ReaderProgressCoordinator` (`iOS/Article/ReaderProgressCoordinator.swift`), which samples the native scroll view
   synchronously for live progress, reading-stat credit, completion marking,
   and the page counter. It ignores samples during restore/provisional content
   and rejects a shrinking document height. `windowScrollY` is updated from
   that sample.
2. At drag/deceleration completion (and scroll-to-top), the controller
   coalesces a JavaScript sample through a 0.3s `CoalescingQueue`. That sample
   evaluates JS to read `scrollY`/`scrollHeight`/
   `innerHeight`, writes the raw offset via
   `account.saveScrollPosition(_:forArticleID:)` — resolved to the
   article's `bookKey` and written to `BookStateTable` when a `bookKey` is
   available (shared across every feed's copy of the same book), and also
   written to the per-article `StatusesTable` column (see
   `book-identity.md`) — and separately checks the existing 99%-of-height
   threshold to mark the article read.
3. `setArticle` restores position for the article being opened via
   `account.fetchScrollPosition(forArticleID:)` (or synchronously via
   `account.fetchScrollPositionSync(forArticleID:)` when cold-launch state
   restoration passes a pre-fetched `initialScrollPosition` for an already
   body-loaded article), resolved `bookKey`-first
   with a `StatusesTable` fallback that applies both when no `bookKey`
   resolves and when a `bookKey` resolves but has no `bookState` row yet
   (see `book-identity.md`; a missing row is not read as position 0).
   `isAwaitingInitialScrollFetch` suppresses `viewDidLoad`'s unconditional
   render-at-0 while this fetch is in flight. Separately,
   `isRestoringScrollPosition` (a single `Bool`, not a count) suppresses
   `scrollPositionDidChange` samples during the restore script's own
   multi-point settle (`DOMContentLoaded`/`load`/`fonts.ready`/
   `ResizeObserver`-driven reflows), so a reset/attempt sampled before the
   document reaches final height doesn't get treated as a real scroll and
   overwrite the just-restored position. It's cleared either by a valid
   `scrollRestoreComplete` JS confirmation message (matching
   `loadWebViewGeneration` with `scrollHeight > 0`, which also seeds
   `maxObservedScrollHeight`) or, if that message never arrives after a
   committed load (`hasCommittedCurrentArticleLoad`), a generation-gated
   5s failsafe timer (`scrollRestoreFailsafeWorkItem`). On cold launch,
   `SceneCoordinator.selectArticle` assigns `pendingInitialScrollPosition`
   and `article` before `rootSplitViewController.show(.secondary)` so
   `ArticleViewController.viewDidLoad()` performs a single initial load,
   and `WebViewPool.dequeueWebView` only pops pooled webviews whose
   `isPreloadReady` is true (allocating a fresh untouched on-demand
   `PreloadedWebView` instead of cancelling an in-flight `blank.html`
   file load and racing `loadHTMLString`).
4. Relaunch and Handoff restoration now go through the same per-book/
   per-article path as (2)/(3)
   (`SceneCoordinator.restoreSelectedSidebarItemAndArticle`/`selectArticle`),
   not a separate global. An earlier version threaded a single
   `AppDefaults.shared.articleWindowScrollY` value (shared across every
   open article) through this path instead; that property and the
   `didSet` write that fed it have both been removed (see the comments on
   `WebViewController.windowScrollY`'s `didSet` and
   `SceneCoordinator.restoreSelectedSidebarItemAndArticle`) now that
   relaunch/Handoff restore no longer needs it. If you find a stray
   reference to `articleWindowScrollY` elsewhere, it's describing this
   removed mechanism historically, not a live property -- update or
   remove it rather than assuming it still exists.
5. `readingProgress` is `bookKey`-shared the same way scroll
   position/read/starred/loved are, but with the opposite primary read
   store: the UI reads it from `statuses` (`ArticleStatus.readingProgress`),
   with `bookState` as the durable cross-feed record. See
   `book-identity.md`, "`readingProgress`: durable record vs. live read
   model."

## Per-sample evaluation and the completion threshold

`ReadingProgressEvaluator` (`Shared/ReadingProgress/`) owns the pure math
for one scroll sample: the completion fraction
(`(scrollY + innerHeight) / scrollHeight`, clamped to 0...1 for
persistence and display), the "is this article done" decision, and the
page-counter numbers. It has no UIKit/WebKit dependency, so it is covered by
`ReadingProgressEvaluatorTests` without a live `WKWebView`.

`WebViewController.scrollPositionDidChange` still owns everything that
depends on its private state: the discard guards (article-identity check
across async JS evaluation, the `33554432` sentinel,
`isRestoringScrollPosition`, shrinking `scrollHeight`, and
`isContentProvisional`) and the side effects (persist scroll position and
reading progress, mark read, feed `ReadingStatsTracker`, update the page
counter). `flushLastKnownScrollState` applies the same restore/provisional/
initial-fetch guards plus committed-load, matching `lastRenderedArticleID`,
and positive `maxObservedScrollHeight` checks (`shouldFlushScrollState`)
before persisting on teardown or backgrounding so a failed or blank load
cannot overwrite the saved scroll position with 0. `setArticle` resets
`lastKnownReadingProgress` to `nil` on article switch so
progress cannot bleed across articles. It builds a `ReadingProgressSample`
only after the guards pass.

- **One threshold.** `ReadingProgressEvaluator.completionThreshold` (0.99)
  is the single definition of "complete". `WebViewController` (mark read)
  and `ReadingStatsTracker` (completed-work credit) both call
  `ReadingProgressEvaluator.isComplete(_:)`, so a threshold change cannot
  desync "marked read" from "counted as completed". The two are still
  different events; see `reading-stats.md`.
- **A document that fits in the viewport is complete on open.** Its
  fraction is at or above 1 on the first accepted sample, so a one-screen
  chapter is marked read as soon as it is displayed. This is existing
  behavior, pinned by
  `ReadingProgressEvaluatorTests.documentThatFitsInViewport_readsAsComplete`.
- **Page counter edge cases.** In page-count mode the current page is
  always within `1...total` (rubber-band overscroll past the top no longer
  shows page 0), and a reported viewport height of 0 leaves the label
  unchanged instead of converting an infinite ratio to `Int`.
- **Non-finite input** (`NaN`/infinity in any of the three readings) or a
  non-positive `scrollHeight` produces no sample, so nothing is persisted
  or credited for it.

## In-article jump history (scrollBack)

`WebViewController.scrollJumpHistory` (`iOS/Article/WebViewController.swift`)
is a separate, session-only mechanism from the scroll-position tracking
above -- it does not persist, is not read/written through `Account`, and
has no `bookKey` sharing. It is a plain `[Double]` stack of pre-jump
`windowScrollY` values.

- **Scope (deliberately narrow):** only explicit programmatic "jump to X"
  calls push onto this stack -- `scrollToHeading(tocIndex:)` (Table of
  Contents), `scrollToAnnotation(annotationID:)` (tapping an annotation
  reference) and `handleSameDocumentAnchor(_:)` (tapping a same-document
  fragment link such as AO3's "more notes" pointer). The first two push
  `windowScrollY` immediately before issuing their own `evaluateJavaScript`
  call; the anchor jump captures it first and pushes only if JS reports the
  target id exists (`scrollToAnchor` returns a Bool). Large manual scroll deltas (e.g. a fast
  fling, or scrolling back up by hand to reread something) are **not**
  detected as jumps and do not push anything. This was a deliberate choice,
  not an oversight: detecting manual scrolls as jumps would need a
  heuristic (e.g. flagging a delta between consecutive coalesced samples
  that exceeds some multiple of `innerHeight`) with real false-positive
  risk -- a fast fling scroll isn't "jumping back to check something," it's
  just fast reading -- and that heuristic would need its own tuning pass
  against real reading sessions before shipping. If manual-scroll jump
  detection gets built later, it's a genuinely separate mechanism layered
  on top of this stack, not an extension of it.
- **`scrollBack()`** pops the most recent entry and calls the JS-side
  `scrollToWindowY` (added in `main_ios.js` alongside `scrollToHeading`,
  using the same `withEncodedArg` convention) to jump back to it. No-op if
  the stack is empty.
- **`isScrollBackAvailable`** exposes `!scrollJumpHistory.isEmpty` for UI
  binding. `ArticleViewController` uses it to enable/disable the
  `.scrollBack` `ToolbarFunction`'s bar button and overflow-menu action,
  following the same per-article/session-live-state pattern already used
  for `.checkForUpdates`'s eligibility and `.prevNext`'s next/prev
  availability (see `ArticleViewController.overflowActions(for:)`'s own doc
  comment).
- **`scrollToTop()`/`scrollToBottom()`** are unrelated to the jump stack --
  they don't push or pop anything, since "go to the top/bottom" isn't a
  position a person would want to jump back from the way a Table-of-Contents
  or annotation jump is.

The 99%-of-document-height completion point (`ReadingProgressEvaluator.completionThreshold`) also feeds `ReadingStatsTracker` for reading-activity accounting; changes to this threshold affect both read-state behavior and stats.
