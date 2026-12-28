# Database Layer

Nectar is built on SQLite throughout, accessed via FMDB (vendored as
Objective-C in `RSDatabaseObjC`) rather than a Swift-native SQLite wrapper.
There is no single "the database" — each subsystem owns its own `.db` file,
each with its own access pattern (serial dispatch queue vs. Swift actor).
This doc covers the shared low-level plumbing in `RSDatabase`, the main
per-account articles store in `ArticlesDatabase`, and the smaller
special-purpose databases scattered across other modules.

## Shared plumbing: `RSDatabase`

`RSDatabaseObjC` wraps the C SQLite3 library (`FMDatabase`/`FMResultSet`,
forked from FMDB) with a handful of NetNewsWire-specific convenience
categories (`FMDatabase+RSExtras`, `FMResultSet+RSExtras`,
`NSString+RSDatabase`). `RSDatabase` (Swift) builds the app-facing API on
top of that:

- `DatabaseDictionary = [String: Any]` — a row's values keyed by column name,
  used for generic insert/update helpers (`database.insertRow(_:insertType:tableName:)`
  etc., in `FMDatabase+Extras.swift`).
- `DatabaseTable` — a thin protocol (`name: String`) most per-table wrapper
  types conform to, mostly for `containsColumn(_:in:)` migration checks.
- **`DatabaseQueue`** — the workhorse. One `DatabaseQueue` per SQLite
  connection, wrapping a single `FMDatabase` behind a private serial
  `DispatchQueue` and an `OSAllocatedUnfairLock`-protected state struct
  (`isCallingDatabase`, mainly as a reentrancy precondition check). Exposes
  sync/async variants of "run a block against the database," with and
  without wrapping it in a transaction:
  - `runInDatabaseSync` / `runInDatabase`
  - `runInTransactionSync` / `runInTransaction`
  - `runCreateStatements(_:)` — runs every line beginning with `create`
    (case-insensitive) from a multi-line SQL string; the idiom used
    everywhere to define a table's initial schema.
  - `vacuum() async`

  On open, every database gets `PRAGMA journal_mode = DELETE` (not WAL;
  every database here is single-connection and fully serialized through one
  queue, so WAL buys nothing and only adds `-wal`/`-shm` files on disk),
  `PRAGMA synchronous = 1`, `PRAGMA busy_timeout = 5000`, and
  `PRAGMA foreign_keys = ON`, plus statement caching enabled.
  `ArticlesDatabase` leaves `trusted_schema` at SQLite's default (`OFF`)
  because `AmbrosiaSQLiteImportTable` and `BackupSQLiteImportTable`
  `ATTACH` external `.sqlite` files on the same connection.

- **`SQLiteIDList`** — encodes arbitrary-length `String` or `Int64` ID sets as
  a single JSON array parameter for SQLite's `json_each(?)` table-valued
  function (`<column> IN (SELECT value FROM json_each(?))`), avoiding
  `SQLITE_MAX_VARIABLE_NUMBER` limits on large `IN (...)` lookups.

- **`RSDatabaseInfoTable`** — a shared one-row-per-key metadata table
  (`RSDatabaseInfo`) that every database using `FMDatabase.vacuumIfNeeded()`
  gets automatically. Currently used only to persist `lastVacuumDate`, so a
  database only vacuums when it's been more than
  `defaultDaysBetweenVacuums` (13) days since the last one — vacuuming is a
  blocking, full-file-rewrite operation, so it's throttled rather than run
  on every launch.

Two connection styles are used across the codebase, chosen per-database:
- **`DatabaseQueue`-based** (`ArticlesDatabase`, `FeedSettingsDatabase`,
  `ImageMetadataDatabase`) for `@MainActor`-adjacent stores where callers
  use dispatch-queue-serialized sync/async blocks (`DatabaseQueue` confines
  `FMDatabase` to its private serial `DispatchQueue` and uses an
  `OSAllocatedUnfairLock` only around the reentrancy guard, never across
  SQLite I/O).
- **Swift `actor`-based** (`ErrorLogDatabase`, `HTMLMetadataDatabase`)
  where a single `FMDatabase` is captured directly by the actor and all
  access is serialized by actor isolation instead of a dispatch queue. These
  call `FMDatabase.openAndSetUpDatabase(path:)` (a convenience that opens,
  runs the same PRAGMAs as `DatabaseQueue`, and enables statement caching)
  directly rather than going through `DatabaseQueue`.

## `ArticlesDatabase` (per-account article store)

One `ArticlesDatabase` instance per account, at a `databaseFilePath` inside
that account's folder. This is the largest and most actively evolved
database in the app — its schema carries the marks of Nectar's AO3/Ambrosia
features layered on top of upstream NetNewsWire's original article model.

### Schema (v7 Current)

`ArticlesDatabase` uses `currentSchemaVersion = 7` with normalized `works`,
`workContent`, `workState`, and `shelfMemberships` tables replacing the legacy
per-feed `articles` + `statuses` + `bookState` tables:

```sql
CREATE TABLE if not EXISTS works (
  workID TEXT NOT NULL PRIMARY KEY, uniqueID TEXT NOT NULL,
  title TEXT, contentText TEXT, markdown TEXT,
  url TEXT, externalURL TEXT, summary TEXT, imageURL TEXT, bannerImageURL TEXT,
  datePublished DATE, dateModified DATE, firstAddedAt DATE NOT NULL DEFAULT 0,
  searchRowID INTEGER, authors TEXT,
  wordCount INTEGER, chapterCurrent INTEGER, chapterTotal INTEGER, isComplete BOOL,
  fandoms TEXT, relationships TEXT, characters TEXT, ratings TEXT, warnings TEXT,
  categories TEXT, additionalTags TEXT, series TEXT, commentCount INTEGER,
  kudosCount INTEGER, bookmarkCount INTEGER, hitCount INTEGER, isRestricted BOOL,
  language TEXT, collections TEXT, dateBookmarked DATE, lastPrefaceFetchDate DATE,
  isAmbrosiaItem BOOL, bookKey TEXT,
  pendingUpdateDetectedAt DATE, wordCountRegressionFlaggedAt DATE,
  ao3ConfirmedMissingAt DATE
);

CREATE TABLE if not EXISTS workContent (
  workID TEXT NOT NULL PRIMARY KEY REFERENCES works(workID) ON DELETE CASCADE,
  contentBytes INTEGER NOT NULL DEFAULT 0,
  pendingUpdateBytes INTEGER NOT NULL DEFAULT 0,
  contentHTML BLOB,
  pendingUpdateContentHTML BLOB
);

CREATE TABLE if not EXISTS workState (
  workID TEXT NOT NULL PRIMARY KEY, read BOOL NOT NULL DEFAULT 0,
  starred BOOL NOT NULL DEFAULT 0, loved BOOLEAN NOT NULL DEFAULT 0,
  scrollPosition REAL NOT NULL DEFAULT 0, readingProgress REAL, lastOpenedAt DATE,
  updatedAt DATE NOT NULL DEFAULT 0, kudosAttemptedAt DATE,
  kudosAttemptedAuthenticated BOOL NOT NULL DEFAULT 0
);

CREATE TABLE if not EXISTS shelfMemberships (
  feedID TEXT NOT NULL, workID TEXT NOT NULL, dateAdded DATE NOT NULL DEFAULT 0,
  PRIMARY KEY (feedID, workID)
);

CREATE TABLE if not EXISTS annotations (
  annotationID TEXT NOT NULL PRIMARY KEY, articleID TEXT NOT NULL, bookKey TEXT,
  quoteExact TEXT NOT NULL, quotePrefix TEXT NOT NULL DEFAULT '',
  quoteSuffix TEXT NOT NULL DEFAULT '', rootSelector TEXT NOT NULL DEFAULT '.articleBody',
  startOffset INTEGER NOT NULL, endOffset INTEGER NOT NULL, color TEXT NOT NULL DEFAULT 'yellow',
  note TEXT, createdAt DATE NOT NULL, updatedAt DATE NOT NULL, orphanedAt DATE,
  lastReanchoredAt DATE, chapterTitle TEXT, hasHighlight BOOL NOT NULL DEFAULT 1,
  originalText TEXT, replacementText TEXT
);

CREATE VIRTUAL TABLE if not EXISTS search using fts5(title, body);
```

Additional tables: `activityEvents` (reading/search/import/annotation history), `tags`, `article_tags`, `ignoreRules`, `allowlistRules`,
and `hiddenArticles`.

`ArticlesDatabase.init` checks `PRAGMA user_version` first:

- **Version 7 (current).** Fresh installs (`user_version == 0`) create all v7
  tables and triggers and stamp `PRAGMA user_version = 7`.
- **Versions 1 to 6 and > 7 are unsupported.** If `0 < user_version < 7` or
  `user_version > 7`, `init` logs at fault level and returns early before
  creating any v7 tables so legacy data is left untouched (upgrade from v6 via
  backup/restore; see `backup-restore.md`).

### Columns Inventory

| Columns | Table | Purpose |
|---|---|---|
| `searchRowID`, `markdown`, `authors` | `works` | upstream metadata and FTS5 link |
| `wordCount`, `chapterCurrent`, `chapterTotal`, `isComplete`, `fandoms`, `relationships`, `characters`, `ratings`, `warnings`, `categories`, `series` | `works` | Ambrosia extension metadata (fic-specific fields) |
| `commentCount`, `kudosCount`, `bookmarkCount`, `hitCount` | `works` | AO3 work-header stats, read from `dl.stats` on each live chapter fetch |
| `lastPrefaceFetchDate`, `isAmbrosiaItem` | `works` | preface refetch bookkeeping and Ambrosia-vs-native-AO3 marker |
| `contentBytes`, `pendingUpdateBytes`, `contentHTML`, `pendingUpdateContentHTML` | `workContent` | out-of-line LZFSE-compressed HTML bodies and byte counters |
| `pendingUpdateDetectedAt`, `wordCountRegressionFlaggedAt` | `works` | pending-content-update diff/regression guard. `wordCountRegressionFlaggedAt` is set by a feed-derived word count drop (`Article+Database.changesFrom`) and blocks `AO3FetchPolicy.isStale` auto-fetch. Cleared by `resolvePendingContentUpdate`, `clearWordCountRegressionFlagAsync`, and Clear Content |
| `read`, `starred`, `loved`, `scrollPosition`, `readingProgress`, `lastOpenedAt`, `updatedAt`, `readAt`, `starredAt`, `lovedAt` | `workState` | canonical per-work reading state (`readingProgress` is nullable `0...1`, `NULL` = never computed; `lastOpenedAt` backs Last Opened; `readAt`/`starredAt`/`lovedAt` record status transition timestamps) |
| `kudosAttemptedAt`, `kudosAttemptedAuthenticated` | `workState` | kudos-on-like attempt tracking, forward-only |
| `feedID`, `workID`, `dateAdded` | `shelfMemberships` | many-to-many shelf membership and per-shelf arrival date |
| `bookKey` | `works` | book-level identity key (see `book-identity.md`) |
| `additionalTags` | `works` | structured AO3/JSON-feed tag metadata |
| `dateBookmarked` | `works` | AO3 bookmark-row date, distinct from work dates |
| `ao3ConfirmedMissingAt` | `works` | timestamp for confirmed missing AO3 works |
| `isRestricted` | `works` | AO3 archive lock, nullable BOOL (`NULL` = unknown). Written when non-nil and different (`Article+Database.changesFrom`). See `ao3-feeds.md`, "Archive lock" |
| `language` | `works` | AO3 display language name (`English`), nullable TEXT (`NULL` = unknown). Written when non-nil and different. See `ao3-feeds.md`, "Language and collections" |
| `collections` | `works` | AO3 collections, JSON array of `{name, slug}` in TEXT. `NULL` = unknown, `[]` = known to be in none; an empty array clears prior membership while `nil` never writes |
| `ruleID`, `kind`, `value`, `normalizedValue` | `allowlistRules` | Crossover Allowlist entries (`TagIgnoreEvaluator`). A matching tag rule removes a work from `hiddenArticles`; an explicit per-work ignore remains effective. Indexed on `(kind, normalizedValue)` |

The Swift `ParsedItem.bookKey` and SQL bulk-import expression are covered by
`BookKeySQLParityTests`; changes to either implementation require running that
test.

### Date fields: `datePublished`, `dateModified`, `dateArrived`

Three distinct date columns, not interchangeable:

- **`datePublished`** (articles) — the feed/source's own "originally published"
  date: Atom's `published`, JSON Feed's `date_published`, AO3's `dl.stats`
  "Published:" row. May be `nil` if the source never exposes it (see below).
- **`dateModified`** (articles) — the feed/source's own "last updated" date:
  Atom's `updated`, JSON Feed's `date_modified`, AO3's `dl.stats`
  "Updated:"/"Completed:" row. `AtomParser` also falls back `dateModified` to
  `datePublished` (and vice versa) when only one of Atom's two elements is
  present in the feed itself — that in-parser fallback is unrelated to the
  storage-layer one described below and is not affected by it.
- **`dateArrived`** (v5 statuses; Schema v6: `shelfMemberships.dateAdded`) —
  when the article/book entered the local library, per shelf. Never derived
  from the other two; set once, at first insert (`INSERT OR IGNORE`). The
  Recently Added list (`fetchArticlesSince`), its unread counts, and the SQL
  effective-date fallback all use `shelfMemberships.dateAdded`.
  `works.firstAddedAt` (earliest across shelves) comes from the v5 to v6
  migration; do not use it for new queries unless the save path writes it.
  `workState.updatedAt` is not an arrival date (the migration fills it from
  `lastOpenedAt`).

**AO3 items specifically expose these two dates across two separate
fetches, not one:** `AO3SearchResultsExtractor` (a feed/search-results row)
only has AO3's "last updated" text available and sets `dateModified`,
leaving `datePublished` nil (`ao3-feeds.md` covers the extractor itself).
`AO3ChapterHTMLExtractor` (the full work-page fetch, triggered later when
the article is actually opened/read) parses both the real `datePublished`
and `dateModified` from `dl.stats`. For any work updated after its original
posting, the real `datePublished` that shows up on the second fetch is
*earlier* than the `dateModified` already known from the first.

**Storage rule: each column is written and updated exactly as parsed, with
no cross-field coercion.** `Article.init(parsedItem:maximumDateAllowed:...)`
(`Article+Database.swift`) previously copied `dateModified` into
`datePublished` whenever `parsedItem.datePublished` was `nil`, before that
value ever reached the database. That coercion is what caused the "timeline
date moves backward after content fetch" bug: it made the DB's
`datePublished` column hold a placeholder (the AO3 search-result's "last
updated" date) instead of staying `nil`, and `changesFrom(_:)`'s
if-changed-and-non-nil update rule (further down in the same file) then
couldn't tell that placeholder apart from a genuine value — so the real,
earlier `datePublished` supplied by the later content fetch always looked
like a legitimate change and overwrote it. Both `datePublished` and
`dateModified` are now stored independently: a genuinely `nil` value from
the parser stays `nil` in the row (never coerced from the other field), and
an existing non-nil value is only ever overwritten by a new non-nil value
(the pre-existing "don't blank out data we already have" rule, unchanged).
Both date columns can still be individually clamped to `nil` by
`maximumDateAllowed` (a feed lying about a far-future date), independently
of each other.

**Display/sort rule: the later of the two wins, not `datePublished`
unconditionally.** `Article.logicalDatePublished`
(`Shared/Extensions/ArticleUtilities.swift`, used by the timeline cell,
`ArticleSorter`, `SmartFeedArticleGrouping`, the in-article dateline, and
the share-sheet preview) resolves to `max(datePublished, dateModified)`
when both are set, falling back to whichever one is set, falling back to
`status.dateArrived` when neither is. This is a display/sort-time decision,
not a storage decision — the two fields keep their own, independently
correct values in the database regardless of which one
`logicalDatePublished` currently prefers.

Any SQL query that orders by "the article's effective date" (four
limit-bounded fetches in `ArticlesTable.swift`, plus the Dinosaurs debug
screen's per-feed latest-date aggregate) uses the same logic via the shared
`ArticlesTable.logicalDatePublishedSQL` SQL fragment,
`coalesce(max(datePublished, dateModified), datePublished, dateModified,
(select min(sm.dateAdded) from shelfMemberships sm where sm.workID =
works.workID))` — the outer `coalesce` is required because SQLite's
multi-argument `max()` returns `NULL` if *either* argument is `NULL`
(unlike `coalesce`), so `max(datePublished, dateModified)` only resolves
anything when both columns are non-null. Any new query that needs "this
article's effective/displayed date" for ordering or filtering should use
`Self.logicalDatePublishedSQL` rather than hand-rolling
`coalesce(datePublished, dateModified, dateArrived)` again, which silently
reintroduces the datePublished-first bug at the SQL layer.

### `workID`, `bookKey`, and `workState`

Under Schema v6/v7, `works` is deduplicated by canonical `workID` (computed by
`WorkIdentity`), `shelfMemberships(feedID, workID, dateAdded)` tracks which
shelves contain each work, and `workState(workID, ...)` is the single source of
truth for `read`, `starred`, `loved`, `scrollPosition`, `readingProgress`,
`lastOpenedAt`, `updatedAt`, and kudos attempt state. A work appearing on
multiple shelves shares one `works` row and one `workState` row automatically.
See `book-identity.md` for `WorkIdentity` and `bookKey` precedence.

### Content compression

`ContentHTMLCompression` (`ContentHTMLCompression.swift`) compresses
`contentHTML` and `pendingUpdateContentHTML` at rest using
`NSData.compressed(using: .lzfse)` and stores the raw compressed bytes in
native SQLite `BLOB` columns (avoiding the ~33% Base64 size inflation).
`compress` degrades gracefully — nil/empty input passes through as `nil`, and
a compression failure falls back to storing the UTF-8 `Data` of the original
string rather than losing content. `decompressAny` handles both modern `Data`
(`BLOB`) and legacy Base64-encoded `String` rows, falling back to plain UTF-8 /
uncompressed strings so pre-v2 rows still render without crashing.

### Full-text search

`search` is an FTS5 virtual table (`title`, `body`), populated and queried
via `SearchTable.swift`; `articles.searchRowID` links an article row to its
FTS row. `search` remains a standard content-storing FTS5 table rather than
`content=''` contentless because Nectar's iOS 16.0 minimum deployment target
ships SQLite 3.39.5, which lacks `contentless_delete=1` (added in SQLite 3.43)
needed by `articles_after_delete_trigger_delete_search_text`.
`indexUnindexedArticles()` is kicked off asynchronously right after table
creation/migration finishes, to backfill any articles that predate indexing or
were added while search was unavailable. Queries in `ArticlesTable.fetchArticlesMatching` sanitize and quote user
terms (preserving `AND`/`OR` between terms, while quoting `NOT`/`NEAR` and
punctuation safely), order by `bm25(search) LIMIT 500`, and load matching
articles via `SQLiteIDList` (`json_each(?)`). Async search paths attach a
`SQLiteCancellationToken` (`sqlite3_progress_handler`) via
`withTaskCancellationHandler` so cancelled searches abort mid-scan, and
`fetchArticlesMatching` self-heals on `SQLITE_CORRUPT`/`SQLITE_NOTADB` by
recreating `search`, clearing `searchRowID`, and kicking off
`indexUnindexedArticles()`.

Anything that rewrites or clears a work's body must also invalidate its FTS
row, or search keeps matching text the reader no longer holds. The three
content-mutating paths in `ArticlesTable` (`clearContentHTML`,
`clearContentMatching` -- used by the orphaned, read-unprotected and
size-threshold bulk clears -- and `resolvePendingContentUpdate(accept: true)`)
all call `invalidateSearchIndex(whereClause:arguments:database:)` inside their
transaction and before the content `UPDATE`: it deletes the matching `search`
rows and nulls `works.searchRowID`. After commit each path schedules
`indexUnindexedArticles()` on the main queue, which re-indexes from what the
work holds then (`ArticleSearchInfo.bodyForIndex` prefers `contentHTML`, then
`contentText`, so accepting a pending update indexes the accepted body with no
separate `contentText` rewrite; a cleared work keeps its title row only).
`resolvePendingContentUpdate(accept: false)` leaves the index alone because
`contentHTML` is unchanged.

#### Optional FTS5 Lifecycle & Metadata Fallback

Full-text indexing is controlled by `FullTextSearchPreference.isEnabled` (default `true`, stored in `NectarAppGroupUserDefaults.store`) and passed into `ArticlesDatabase.init(..., isFTSEnabled:)`.

- **Split schema & guards:** `search` and `works_after_delete_trigger_delete_search_text` live in `ArticlesDatabase.searchTableCreationStatements` and are omitted when FTS is off. All raw `DELETE FROM search` sites (`invalidateSearchIndex`, `ArticlesDatabase+WorkUpdates`, `BackupSQLiteImportTable`, `AmbrosiaSQLiteImportTable`) gate on `ArticlesTable.searchTableExists(in: database)`, and `ArticlesTable.indexUnindexedArticles()` enforces a central per-hop lock guard (`isFTSEnabled && !isIndexingPaused && generation == currentGeneration && searchTableExists`).
- **Tokenizer:** New and rebuilt `search` tables use `tokenize='unicode61 remove_diacritics 2'` (pre-existing tables retain `remove_diacritics 1` until rebuilt).
- **Disable / Vacuum / Rebuild:** `disableFullTextSearchAsync(vacuum:onDidDrop:)` runs a 2× post-drop live-size disk-space preflight when `vacuum == true` (throwing `FTSDisableError.insufficientDiskSpaceForVacuum` before dropping anything), drops the trigger and `search` table while deferring `UPDATE works SET searchRowID = NULL` to enable/rebuild time, and optionally runs `VACUUM`. `enableAndRebuildFullTextSearchAsync(runRebuild:onProgress:)` recreates the table + trigger, clears stale `searchRowID`s, and indexes in 40-work batches; `pauseFullTextSearchRebuild()` pauses in-memory without dropping indexed rows (auto-resuming on next launch).
- **Query fallback & partial-index union:** When `search` is absent, both Timeline Search (`fetchArticleSearchMatchesOrdered`) and Library Search (`fetchArticleSearchMatches`) fall back to escaped `LIKE` matching over `works.title`, `works.summary`, and `works.authors` with `snippet = nil`. When `search` exists but unindexed (`searchRowID IS NULL`) rows remain, both paths union FTS5 hits with metadata `LIKE` hits on unindexed rows and apply the 500-row cap after merging.

### Normalized tags, tag blocklist & faceted library search

`ArticleTagIndexer.swift` maintains normalized `tags(tagID, name, normalizedName, category)` and
`article_tags(articleID, tagID)` tables (plus an `AFTER DELETE ON articles`
trigger) synced on `saveNewArticles`, tag-touching `saveUpdatedArticle`
updates, `AmbrosiaSQLiteImportTable`, and `BackupSQLiteImportTable`.
`TagIgnoreEvaluator.swift` maintains `ignoreRules`, `allowlistRules`, and the
derived `hiddenArticles` table for display-only tag/metadata hiding:
user-facing fetch, count, and search queries apply
`TagIgnoreEvaluator.visibleArticlePredicateSQL`. By default
`keepProtectedWorksVisible` is `false` (all matching works are hidden); when
enabled (`true`), starred, loved, `readingProgress > 0`, and annotated works
stay visible,
while internal/sync/storage/`articleIDs`/`bookKeys`/`includeHidden: true` tag
suggestions remain unfiltered. Feed-scoped counts (`fetchReadArticlesCount`,
`fetchStarredArticlesCount`, `fetchLovedArticlesCount`, `articleCounts`) scope
through `shelfMemberships` with an `exists` subquery, so a work on two
requested shelves counts once; a failed count query is logged at error level
instead of silently returning 0. `ArticlesTable+LibrarySearch.swift` compiles `LibrarySearchState`
queries (combining optional FTS5 `search` matches with tag include/exclude
clauses, completion/crossover/language/word-count filters, and custom sort
orders — with `.dateAdded` ordering by `max(shelfMemberships.dateAdded)` falling
back to `works.firstAddedAt` and `works.datePublished`) and powers fandom-scoped
tag autocomplete (`fetchTagSuggestions`) and language discovery
(`fetchAvailableLanguages`). Tag suggestion ranking uses
`TagSuggestionScorer.swift` (`TagSuggestionMatchClass` tiers from exact/prefix
through relationship-permuted and fuzzy distance 1–2), `TagVariantKey.swift`
(deterministic relationship/alias normalization), and `TypoDistance.swift`
(bounded Optimal String Alignment / Damerau-Levenshtein distance with adaptive
max distance: 0 for length `<= 3`, 1 for `4...6`, 2 for `>= 7`). Note that
SQLite's `lower()` folds ASCII only, so language filtering relies on exact
display names sourced from `articles.language` (`ParsedItem.ao3Language`).

### Bulk export/import

- **`ArticleSQLiteExportTable`** — bulk `CREATE TABLE ... AS SELECT` against
  the live `articles`/`statuses` tables into an `ATTACH`ed export database
  file, for exporting a full snapshot.
- **`AmbrosiaSQLiteImportTable`** — the reverse: `ATTACH DATABASE`s a
  downloaded Ambrosia SQLite transfer file on the *same* `DatabaseQueue`
  connection and bulk-copies rows into `articles`/`statuses`. This is why
  `ArticlesDatabase.queue` is `internal` rather than `private` — it's the
  one deliberate exception allowing a second table type direct queue access
  for an `ATTACH`-based bulk copy, everything else goes through
  `articlesTable`. See `ambrosia-feed.md` for the wire format this consumes.
- **`ArticlesDatabaseFullSnapshotExportTable`** (`ArticlesDatabaseFullSnapshotExport.swift`)
  runs `VACUUM INTO ?` against the live database, exposed as
  `ArticlesDatabase.exportFullSnapshot(toPath:)` and
  `exportFullSnapshotAsync(toPath:)`. After copying, it strips regenerable
  indexes (`search`, `article_tags`, `tags`) from the isolated snapshot file
  and runs `VACUUM` so backups stay compact while preserving `works`,
  `workContent`, `workState`, `shelfMemberships`, `annotations`, and
  ignore/allowlist rules. Used by device backup (see `backup-restore.md`).
- **`BackupSQLiteImportTable`** is the reverse of the snapshot export: it
  `ATTACH DATABASE`s a backup's `DB.sqlite3` (v6 or v7) on the same
  `DatabaseQueue` connection via `DatabaseQueue.withAttachedDatabaseAsync`
  (non-blocking) and non-destructively merges `works`, `workContent`,
  `workState`, `shelfMemberships`, and `annotations` via
  `ArticlesDatabase.importBackupSnapshotAsync(backupDatabasePath:)`. Every
  statement is additive-only (`INSERT OR IGNORE`, OR-of-booleans, or
  later-`updatedAt`-wins `UPDATE`), never `DELETE` or `INSERT OR REPLACE`.
  `FeedSettingsDatabase.mergeFromBackup(atPath:)` also uses
  `DatabaseQueue.withAttachedDatabaseAsync`. See `backup-restore.md` for
  the full per-table merge rules.

### Public API shape

`ArticlesDatabase.swift`'s header comment states the file "is the entirety
of the public API for ArticlesDatabase.framework" — everything else
(`ArticlesTable`, `StatusesTable`, `BookStateTable`, `SearchTable`, etc.) is
internal implementation reached only through this `@MainActor final class`.
Key public value types: `ArticleChanges` (new/updated/deleted sets from a
feed update), `ArticleCounts` (aggregate total/unread/starred/statuses
counts), `ArticleStorageInfo` (per-article compressed `contentHTML` size,
for the Manage Storage screen), `ArticleAttentionInfo` (an article with a
pending update, a word-count regression flag or a confirmed-missing flag,
for the AO3 Works Needing Attention screen; returned newest first by
`fetchAO3AttentionInfo(limit:)`, which selects only `hasPending` and never
loads `pendingUpdateContentHTML`, and unlike the storage query it includes
articles with no stored `contentHTML`). The single-case `RetentionStyle`
enum has been removed now that only the local `.onMyMac` account exists
(see `module-layout.md`). Schema DDL and
`ensureAllColumns` live in `ArticlesDatabase+Schema.swift`.

## Other databases

| Database | Module | Connection style | Notes |
|---|---|---|---|
| `HTMLMetadata.db` | `HTMLMetadata` | `actor` | single `metadata` table; see `metadata-extraction.md`. |
| `ImageMetadataDatabase` | `Images` | `@MainActor` + `DatabaseQueue` | favicon/feed-icon URL caching; consumed by `FaviconDownloader`/`FeedIconDownloader`. Clears in-memory caches on `.lowMemory` and `.appDidGoToBackground` and reloads lazily on next access. |
| `ErrorLogDatabase` | `ErrorLog` | `actor` | one `errors` table (`id`, `date`, `sourceName`, `sourceID`, `operation`, `fileName`, `functionName`, `lineNumber`, `errorMessage`); auto-prunes to the most recent 200 rows on init and subscribes to `.appDidEncounterError` to record entries automatically. Backs the in-app Activity/Error Log UI. |
| `FeedSettingsDatabase` | `Account` | `DatabaseQueue` | per-feed settings (home page URL, icon/favicon URLs, edited name, conditional-GET/cache-control HTTP caching info, folder relationship, AO3 search pagination cursor, etc.), keyed by `feedID`. |

`FeedSettingsDatabase` and the Ambrosia-specific transfer code live in the
`Account` module rather than `ArticlesDatabase`, since they describe
account/feed configuration rather than article content.

## Design conventions across all of these

- **Data Safety & Retention:** `cleanupDatabaseAtStartup` does **not** run `deleteOldArticles()`. In addition, `Account.updateAsync(feed:parsedFeed:isPartial:)` (`shouldPreserveAllArticles`) forces `deleteOlder: false` for all Ambrosia feeds and AO3/fanfiction feeds (complementing `AmbrosiaSQLiteTransferFetcher` and `AO3SearchFeedRefresher` / `AO3ChapterFetcher`, which are already purely additive/upsert), while ordinary RSS/Atom feeds retain `deleteOlder: !isPartial` pruning.
- **Additive-only migrations.** No database in this codebase ever drops or
  renames a column in place; every schema change is a new nullable (or
  `DEFAULT`-guarded) column behind a `containsColumn` check, run
  unconditionally at startup. This keeps upgrades cheap and safe at the cost
  of an ever-growing migration block in each database's `init`.
- **One `.db` file per concern**, not one shared database: `ArticlesDatabase`
  is per-account (so accounts are trivially deletable/movable as a unit),
  while `HTMLMetadata`, `ImageMetadataDatabase`, and `ErrorLog` are shared,
  app-global stores.
- **`vacuumIfNeeded()` everywhere**, backed by the shared
  `RSDatabaseInfoTable` convention, so compaction happens roughly weekly
  without needing to be wired into each database's specific call sites.
- **Serialization via either a dedicated `DatabaseQueue` or Swift actor
  isolation** — never ad hoc locking around a shared `FMDatabase` instance.


## Schema v7 Details (Out-of-Line `workContent` & Lazy Body Loading)

- `contentHTML` and `pendingUpdateContentHTML` live in `workContent`:
  - Column order: `workID TEXT NOT NULL PRIMARY KEY REFERENCES works(workID) ON DELETE CASCADE, contentBytes INTEGER NOT NULL DEFAULT 0, pendingUpdateBytes INTEGER NOT NULL DEFAULT 0, contentHTML BLOB, pendingUpdateContentHTML BLOB`.
  - Fixed-width byte counters (`contentBytes`, `pendingUpdateBytes`) precede the large BLOB columns so storage, attention, and presence queries (`contentBytes > 0`, `pendingUpdateBytes > 0`) avoid scanning BLOB overflow pages.
  - Row invariant (enforced by `ArticlesTable+WorkContent.swift`): a `workContent` row exists if and only if `contentHTML IS NOT NULL OR pendingUpdateContentHTML IS NOT NULL`; clearing both deletes the row.
  - Both `CREATE TABLE IF NOT EXISTS workContent (...)` and `CREATE TRIGGER IF NOT EXISTS works_after_delete_trigger_delete_work_content ...` are kept on single lines to satisfy `DatabaseQueue.runCreateStatements`'s line-based splitter.
- Timeline, smart-feed, saved-search, library-search, and FTS5 fetches use explicit `works` column lists (`worksMetadataColumns` / `worksSelectColumnsSQL`, no `SELECT works.*`) and default to `includeContent: false`, using a single `LEFT JOIN workContent` to project `(coalesce(workContent.contentBytes, 0) > 0)` as `hasContent` and `(coalesce(workContent.pendingUpdateBytes, 0) > 0)` as `hasPendingUpdate`, with `Article.isBodyLoaded == false`.
- Single-work, book-key, and series fetches (`articleIDs`, `bookKeys`, `ao3SeriesID`) default to `includeContent: true` and load `contentHTML` / `pendingUpdateContentHTML` from `workContent`.
- `BoundedArticleCache` enforces body isolation: `value(for:requireBody:)` skips metadata-only entries when a caller requires a loaded body, and `insert` never downgrades an existing full-body cache entry to a metadata-only entry.
- `WebViewController.setArticle`, `WebViewController.accountDidDownloadArticles`, `ShareEPUBActivity`, and `EPUB3Generator.generateEPUB` hydrate bodies on demand via `account.fetchArticlesAsync(.articleIDs([articleID]))` when `!article.isBodyLoaded`.

### Lazy Content Loading & Storage Breakdown

- `fetchArticles(bookKeys:includeContent:)`, `fetchArticlesAsync(bookKeys:includeContent:)`, `fetchArticlesAsync(ao3SeriesID:includeContent:)`, and `fetchArticlesAsync(articleIDs:includeContent:)` accept `includeContent` so callers that only need metadata (such as widgets, series badges, and feed reconciliation) avoid joining `workContent`.
- `StorageBreakdown` and `ArticleStorageInfo` include `pendingUpdateBytes` alongside `contentBytes`, and size cutoffs use decimal `1_000_000` bytes (1 MB) to align with `ByteCountFormatter` file sizing.
- `DatabaseIntegrityVerifier` (`Modules/ArticlesDatabase/Tests/ArticlesDatabaseTests/DatabaseIntegrityVerifier.swift`) validates Schema v7 invariants (schema version, `PRAGMA integrity_check`, `workContent` orphan and type checks, `contentBytes` accuracy, `shelfMemberships` foreign keys, and FTS5 index consistency).


## Work Versioning, Freshness & Metadata History (Additive v7)

- **`works` freshness & active-copy columns:** `metadataCheckedAt`, `metadataChangedAt`, `contentCheckedAt`, `contentFetchedAt`, `contentChangedAt`, `activeContentHash`, `activeContentSource` (`ao3`, `ambrosia`, `feed`), and `isRevisionPinned` (internal guard set to `1` when the reader manually selects an older, Ambrosia, or shorter copy so background/manual checks do not overwrite it).
- **`workContent.chapterHashesJSON`:** Lightweight per-chapter SHA-256 fingerprint array (`[{"id","hash","wordCount"}]`) used to distinguish pure chapter appends (overwritten in place) from edits to earlier chapters (archived before updating) without splitting `contentHTML`.
- **`workRevisions` (single-blob invariant):** Stores only non-active LZFSE-compressed HTML copies (`contentHTML BLOB NOT NULL` as the last column, `UNIQUE(workID, contentHash)`). `workContent.contentHTML` holds the active (`Current`) copy. Switching versions atomically swaps rows between `workContent` and `workRevisions`, invalidates FTS5, and evicts the cache. `BackupSQLiteImportTable` merges `workRevisions` additively and deduplicates any row whose `contentHash` matches `works.activeContentHash`. Fallback and Ambrosia import hash paths in `ArticlesDatabase` compute `contentHash` over whitespace-normalized decompressed HTML (`ArticlesDatabase.contentHash(forHTML:)` / `contentHash(forStoredBlob:)`) rather than raw LZFSE BLOB bytes, while AO3 live fetches supply `AO3WorkFingerprinting.workskinContentHash`.
- **`workMetadataRevisions`:** Stores dated archival metadata snapshots (`UNIQUE(workID, metadataHash)`). Volatile engagement stats (`commentCount`, `kudosCount`, `bookmarkCount`, `hitCount`) are excluded from `metadataHash` so stat churn never creates snapshots. Pure chapter appends increment `chapterCurrent`/`wordCount` and therefore automatically record a dated metadata timeline.
- **Date semantics:** `firstSeenAt` is the capture/import date displayed on version rows in `WorkHistoryView`; `lastSeenAt` is an internal deduplication timestamp updated on identical re-fetches; `contentChangedAt` tracks the latest text change or chapter append; `contentCheckedAt` and `metadataCheckedAt` drive the freshness cards inside `WorkHistoryView`.

## Scoped fandom tag suggestions

`ArticlesTable.fetchTagSuggestions` combines multiple `scopedFandoms` with `OR` (matching `appendTagFilterClauses`) so non-crossover tags from any selected fandom remain available.

## Title ignore rule normalization

`ArticlesDatabase.init` registers a deterministic SQLite scalar function `nectar_normalize_tag(text)` (`TagIgnoreEvaluator.registerNormalizeFunction(in:)`) wrapping `TagNormalizer.normalize` so `kind = 'title'` ignore rules fold Unicode case, diacritics, and whitespace identically to tag rules. Both `ArticlesTable.saveUpdatedArticle` (when `title` changes) and `ArticlesDatabase.updateAO3Metadata` (when `update.title != nil`) re-run `TagIgnoreEvaluator.evaluateHiddenArticles` so post-stub title updates are evaluated against existing title rules.
