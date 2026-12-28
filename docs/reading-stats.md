# Reading Stats

Reading Stats is independent of Reading Time and is enabled by default. `ReadingStatsTracker` observes the active article and reading-progress updates from `WebViewController`.

Daily entries contain words, active seconds, completed work keys, overlapping fandom/tag word totals, and (as of the `worksByFandom`/`worksByTag` migration below) per-work-completion breakdowns by fandom and tag. The rolling history retains thirty-five dates. Per-work progress and all-time word totals are stored separately so the display history can be pruned without losing accounting state.

Fandoms and tags intentionally receive the full credited word count (or, under the "works" metric, the full completion credit) for a work when multiple values are present; their totals are attribution buckets, not mutually exclusive percentages. This means a period's fandom/tag totals can add up to more than that period's total words read or works completed — expected, not a bug, and disclosed in `ReadingStatsView`'s section footers.

## Baseline seeding

`setArticle(_:)` seeds `sessionBaseline` from
`max(AppDefaults.shared.readingStatsProgressByBookKey[key] ?? 0,
article.status.readingProgress ?? 0)` — the larger of the persisted
per-book high-water mark and the article's own last-known reading
progress. Previously it read only the persisted high-water mark with no
fallback, so a fresh install or a re-sync where that dictionary hadn't
caught up yet could seed at 0 and over-credit an already-partially-read
work as if it were being read from the start.

`readingStatsProgressByBookKey` itself no longer means "the position this
session started crediting from" — it's now purely "the furthest absolute
position ever reached for this book," used only to seed the *next*
session's baseline. It's written via `max(existing, clamped)` in
`recordProgress(_:)`, so it only ever grows for a given book.

### Re-reading completed works

When an article has previously reached completion (`persistedHighWaterMark >= completionThreshold`),
`ReadingStatsEngine` recognizes a re-read when the reader re-opens or scrolls near the beginning
(`progress < 0.2`). Rather than pinning the baseline at 1.0, `sessionStartProgress` and
`sessionBaseline` reset to the re-read starting point. Forward scroll displacement then
credits words read as the reader progresses through the work again, bounded by the 500 wpm
speed cap.

## Per-sample cap

`recordProgress(_:)` bounds how many words a single scroll sample can
credit by a plausible reading speed — `ReadingStatsTracker.maxWordsPerMinute`
(500 words/minute) times the elapsed time since the previous sample —
so a table-of-contents jump, a scroll-to-bottom, or a fast scrollbar drag
can't credit every word it skips over as if it had been read. The
session's *first* sample is exempt from this cap: there's no meaningful
elapsed time to measure against yet, and capping it would incorrectly
zero out legitimate baseline-seeded credit (e.g. resuming a book already
40% read). 500 words/minute is a starting constant, not a researched
value for this app's readers.

## Session model

A "session" is `ReadingStatsTracker`'s notion of one continuous stretch of
reading a given book, tracked via `sessionStartProgress` (the position the
session began crediting from) and `sessionCreditedWords` (words already
credited within it). A session starts (via `startSessionIfNeeded()`) the
first time `setArticle(_:)` or `recordProgress(_:)` runs with no session
currently open, and ends (`endSession()`) when:

- `setArticle(_:)` is called with a different book than the one currently
  open, or with `nil`.
- The app resigns active (`willResignActive`). The tracker's timer and
  resign/become-active observers are set up by a `ForegroundTicker`; see
  `reading-time.md`, "Active-time accounting".
- No scroll sample has arrived within `idleSessionThresholdSeconds` (see
  below) — checked at the top of every `tick()`.

This replaces the old model, where credit was computed directly against
the persistent per-book high-water mark with no session concept at all.
See "Baseline seeding" above for the known gap in how re-reads interact
with this model.

## Interaction-gated seconds

`secondsActive` only accrues for a tick if a scroll sample
(`recordProgress(_:)`) has arrived within the last
`idleSessionThresholdSeconds` (180 seconds) — so leaving the reader open,
unscrolled, in the foreground while doing something else in the real
world stops crediting active reading time until the next scroll. 180
seconds is an explicit starting constant, not a value derived from actual
reading-pattern data; it doubles as the idle-session-end threshold above,
so the two can't disagree about what counts as "idle."

## The provisional-content guard

`WebViewController.isContentProvisional` is true while the rendered
content is a not-yet-fetched AO3 stub (`isProvisionalAO3Stub(_:)`: the
article's `bookKey` has the `ao3-work:` prefix and `contentHTML` is nil or
empty), or briefly while a fetched chapter's content is being swapped in.
While true, the scroll-position message handler discards the sample
entirely — no `windowScrollY` write-back, no `recordProgress`/Reading
Stats credit, and no mark-read or position-persistence side effects —
since none of those numbers reflect the real document yet.

The guard is set in three places:

- `setArticle(_:updateView:)`, from `isProvisionalAO3Stub(article)`, for
  the initial (possibly-stub) render.
- `ao3ChapterFetchDidComplete(_:)`, unconditionally set to `true` right
  before `loadWebView(reason:)` swaps in the real fetched content —
  making the provisional window explicit around the content swap itself.
- Cleared in the `scrollRestoreComplete` message handler, once the newly
  rendered content's scroll position has settled; this also re-calls
  `ReadingStatsTracker.shared.setArticle(article)` so the tracker's
  snapshot (word count, fandoms, tags) reflects the real fetched content
  rather than the stub's.

`ReadingStatsTracker.setArticle(nil)` is also now called from
`viewWillDisappear`, so leaving the reader (returning to the timeline,
opening settings, etc.) doesn't leave `secondsActive` accruing against
whatever book was last open.

Separately: RSS/Atom-imported AO3 stubs already carry a real `wordCount`
(from the feed's own word-count field, via `AO3SearchResultsExtractor`/
`RSSItem`'s `result.wordCount`) before the chapter content is ever
fetched, and `AO3ChapterHTMLExtractor` preserves `existingArticle.wordCount`
unchanged rather than overwriting it. So `ReadingStatsTracker`'s existing
`wordCount > 0` guard in `setArticle(_:)` does not, by itself, block
tracking on a stub — the `isContentProvisional` guard above is what
prevents provisional-content scroll samples from being credited.

## `worksByFandom` / `worksByTag` migration

`ReadingStatsDailyEntry` gained `worksByFandom`/`worksByTag: [String:
Set<String>]`, populated in `recordProgress(_:)` alongside
`completedBookKeys` whenever a work crosses the 99% completion threshold.

That threshold is `ReadingProgressEvaluator.completionThreshold`, and the
check is `ReadingProgressEvaluator.isComplete(_:)`, the same predicate
`WebViewController` uses to mark the article read (see
`reading-progress.md`), so the two cannot drift apart from a threshold
change alone. They are still different events:

- Marking read fires on any accepted scroll sample at or past the
  threshold, and is sticky once set.
- The completion branch in `recordProgress(_:)` is only reached after
  `guard words > 0`, i.e. on a sample that earns credited words. Credit is
  the net movement past the session baseline (`max(readingStatsProgressByBookKey[key],
  article.status.readingProgress)`), so a work already finished to 1.0
  earns nothing on a re-read and is never counted as completed again;
  `sessionReread_literalPlanFormula_doesNotCreditAfterFullCompletion` pins
  this.
- `setArticle(_:)` clears `currentArticle` for an article without a
  positive `wordCount`, so such an article can be marked read but never
  counts toward completed works.

Making completion independent of word credit is a product decision that has
not been made; do not fold it into unrelated changes, since it would change
how stats history is counted.
`ReadingStatsCalendar.totals(history:range:calendar:)` unions these sets
across the requested date range (not a per-day sum, since the same
completed book can appear in more than one day's entry within a range)
and reports each fandom/tag's `.count` as `ReadingStatsTotals.worksByFandom`/
`.worksByTag`.

`ReadingStatsDailyEntry` has a custom `Decodable` implementation
(`decodeIfPresent` for the two new fields, defaulting to `[:]`) rather
than relying on synthesized `Codable` conformance. `AppDefaults.decode`
decodes the entire `[String: ReadingStatsDailyEntry]` dictionary with a
single `try?` — if `Decodable` synthesis required the new keys and a
single pre-migration day's entry lacked them, that one entry's decode
failure would throw for the whole dictionary, silently wiping all 35 days
of every user's history on first launch post-upgrade. The custom decode
means old days simply report an empty per-work breakdown instead.

## Reading Stats UI

`ReadingStatsView` has a shared words/works metric toggle
(`StatsMetric.words`/`.works`) that scopes both the fandom pie chart and
the top-tags list — `.words` reads from `totals.byFandom`/`.byTag` (word
totals, as before), `.works` reads from `totals.worksByFandom`/
`.worksByTag` (completed-work counts, from the migration above). Both
sections' footers disclose the multiple-counting caveat, worded per the
active metric.

The period picker's segments are labeled "Last 7 days"/"Last 30 days"
(previously "This week"/"This month", which read as calendar-aligned
periods rather than the trailing N-day windows the code actually
computes). The picker scopes Summary, By fandom, and Top tags only; the
Streaks and Monthly sections below them span the retained year and ignore
it, which is why they sit after the picker-scoped sections. (The former
"Words per day" 7-bar chart was removed: the Streaks heatmap is a daily
view of the whole year.) The picker deliberately keeps "Last 7 days"/"Last
30 days" rather than "Weekly"/"Monthly", so it can't be confused with the
calendar-month Monthly chart.

The fandom-legend percent labels use `.monospacedDigit()` and
`.fixedSize()` so a value like "100%" can't be clipped by neighboring
flexible-width text. The top-tags list was rewritten from a
`GeometryReader`-based proportional bar chart (which clipped long AO3 tag
names regardless of available width) to plain label/value rows.

## Streaks and Monthly (adapted from Aidoku)

The Streaks section (current/longest streak platters plus a year-long,
week-aligned activity heatmap) and the Monthly section (words per month,
tap-to-expand year pills when history spans more than one year) are
adapted from [Aidoku](https://github.com/Aidoku/Aidoku)'s Insights
feature, GPL-3.0. The adapted files are GPL-3.0-licensed, carry an
attribution header, and are listed in `THIRD-PARTY-NOTICES.md`:
`ReadingStatsCalendar.swift` (streak/heatmap/monthly logic),
`ReadingInsightPlatterView`, `ReadingHeatmapView`, `ReadingStreaksView`,
`ReadingMonthlyChartCard`, and `ReadingYearlyMonthChartView` (all in
`iOS/ReadingStats/`). The SwiftUI views follow Aidoku's layout and sizing
closely so upstream changes can be diffed against them; deviations are
noted in each file's header. Attribution also appears in the About
screen's Open Source text and the README.

**Storage.** These sections read `AppDefaults.readingStatsDailyWordCounts`,
a merge of two stores: `readingStatsDailyWords` (`[String: Int]`, one entry
per day, trimmed to 371 days = 53 weeks, the most the heatmap spans) and,
for any day where it recorded more words, `readingStatsDailyHistory`. The
371-day store is separate from the 35-day detailed history on purpose:
`ReadingStatsTracker.tick()` decodes, mutates, and re-encodes the whole
history JSON every second while reading, and each day's entry carries
per-fandom/per-tag maps and per-work sets, so widening it would make every
one of those writes about ten times larger. Nothing is backfilled: days
before the daily-words store existed only appear if they're still within
the 35-day history, so the heatmap and Monthly chart fill in over time.
`resetReadingStats()` clears both stores.

**Streak semantics.** `ReadingStatsCalendar.streakLengths(dailyWords:)` is
Aidoku's `getStreakLengths`: a streak needs at least 2 consecutive reading
days, and the current streak must end today or yesterday. The Summary
"Streak" card and the Streaks section both read it (the card shows 0 when
the current streak is 1 or none). "Longest streak" is the longest within
the retained 371 days, not ever. This replaced the earlier
`currentStreak(history:asOf:)`, which counted a lone day as a streak and,
when today was empty, counted back from the most recent active day however
long ago it was.

The persisted key strings and the `ReadingStatsDailyEntry` JSON shape are
pinned by `ReadingTimePersistedContractTests`; see `reading-time.md`,
"Persisted contract and test locations".

## Settings restore

`ReadingStatsTracker` caches its progress, daily history and word counters and
flushes them periodically. A settings restore calls `discardPendingStats()`
first (via `BackupRestoreCoordinator.refreshTrackersAfterSettingsRestore()`)
so the next flush cannot overwrite restored values, then posts
`.readingStatsDidChange`. See `backup-restore.md`.

## Session baseline advancement

`ReadingStatsEngine.processSample` advances `session.sessionBaseline` with `max(session.sessionBaseline, clamped)` whenever words are credited so ending a session on backgrounding or idle timeout does not re-credit already-read words when scrolling resumes.
