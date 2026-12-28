# Backup / restore

Full device backup and non-destructive restore, driven from a new
**Backup** section in Settings (`settings-screen.md`). Implemented by
`BackupManager` (`Modules/BackupRestore`, a package so its tests run without an
app host; the app supplies settings through `BackupSettingsStoring`, adapted in
`iOS/Backup/BackupSettingsStore.swift`) and
`BackupRestoreCoordinator` (`iOS/Import/BackupRestoreCoordinator.swift`,
the restore-side document-picker → merge-options → import flow).

## File layout (inside the zip)

```
manifest.json                        schema version, app version/build, export date,
                                      account list, whether settings are included
Accounts/<type>_<accountID>/DB.sqlite3          one subfolder per account
Accounts/<type>_<accountID>/FeedSettings.db
Accounts/<type>_<accountID>/Subscriptions.opml
Settings.plist                       filtered UserDefaults dump — present only if
                                      the person opted in to including settings
Themes/<n>.nnwtheme               custom-installed themes only — always included,
                                      not gated by the settings toggle
IgnoreList.json                      AO3 ignore list (works, authors, labels) — present only
                                      if there is at least one rule; not gated by the settings
                                      toggle
```

Account subfolders are named exactly the way `account.dataFolder`'s last
path component already is (`AccountManager`'s own `<type>_<accountID>`
convention) — both export and import key off this name directly rather
than a separately-invented identifier.

`manifest.json` (`BackupManifest`) carries `schemaVersion` (currently
`1`), `appVersion`/`appBuild`, `exportDate`, `accountFolderNames`,
`settingsIncluded: Bool`, and the optional `ignoreListIncluded: Bool?`.
`schemaVersion` is what makes a later additive change non-breaking — a
backup written before a field exists simply omits it, and any importer
reading an older backup already has to treat "field absent" as a normal
case. `ignoreListIncluded` was added this way: older backups decode it as
`nil`, and `schemaVersion` stayed `1` since nothing branches on it. It is
informational; import goes by whether `IgnoreList.json` is present. `settingsIncluded` is read by the restore UI (see
`BackupManager.peekSettingsIncluded(zipURL:)`) to decide whether to offer
the settings-replace toggle at all, rather than guessing from
`Settings.plist`'s mere presence.

No credential of any kind is ever written to the zip. `AO3SessionStore`
and `AO3ChallengeSessionStore` (Keychain-backed AO3 login/Cloudflare
cookies, see `ao3-authenticated-reading.md`) are never read by
`BackupManager` at all — restore always requires signing back in to AO3
by hand. The restore merge-options screen always shows a fixed,
non-toggleable notice to this effect, regardless of any other option
chosen.

## Export (`BackupManager.exportBackup(includeSettings:)`)

1. For each `AccountManager.shared.accounts`: copy `Subscriptions.opml`
   as-is; export `FeedSettings.db` off-MainActor via
   `account.exportFeedSettingsSnapshotAsync(toPath:)` (`VACUUM INTO`, then on
   the exported copy only delete orphaned `feedID` rows, clear HTTP
   Conditional-GET / Cache-Control columns for feeds inactive $>90$ days, and
   `VACUUM`); write `DB.sqlite3` off-MainActor via
   `account.exportFullSnapshotAsync(toPath:)` (`ArticlesDatabaseFullSnapshotExport`'s
   `VACUUM INTO`, see `database.md`), atomic, consistent, and the only export
   path that includes `bookState`. After `VACUUM INTO`,
   `stripSearchIndexFromSnapshot(atPath:)` drops the FTS5 `search` table and
   the normalized `article_tags`/`tags` tables, clears `articles.searchRowID`,
   and runs `VACUUM` on the exported copy to cut archive size; on
   restore/reopen, `ArticlesDatabase` recreates `search` and
   `tags`/`article_tags`, `SearchTable` re-indexes articles automatically, and
   `ArticleTagIndexer` backfills normalized tags (see
   `backup-size-optimization-plan.md`).
2. Copy the custom-installed `Themes` folder
   (`ArticleThemesManager.shared.folderPath`) into `Themes/` —
   unconditional, not gated by `includeSettings`: a custom theme file is
   user content the same way a feed subscription is, not a preference.
   Only the installed-folder contents are copied, not the themes bundled
   inside the app itself (those ship with every install already).
3. Write `IgnoreList.json` from the live `AO3IgnoreList` (via
   `BackupIgnoreListStoring`): works, author URLs and both label maps, sorted
   so output is deterministic. Unconditional like themes, since it is user
   content rather than a preference, and skipped when there are no rules.
4. If `includeSettings`, dump `Settings.plist` filtered through
   `AppDefaults.backupEligibleKeys` — an explicit, manually maintained
   allowlist (see "Settings scoping" below), not "every key minus known
   system prefixes."
5. Build and write `manifest.json` (`ignoreListIncluded` records whether step 3 wrote a file).
6. Zip the working directory's *contents* (not the directory itself) via
   `Zip.zipFiles` — the pinned `Zip` version always prefixes entries with
   the given path's own directory name, so zipping the contents
   individually is what keeps `manifest.json`/`Accounts`/`Themes`/
   `Settings.plist` at the zip's own root rather than nested one level
   down.
7. Hand back a `URL` for `SettingsView` / `BackupRestoreCoordinator` to present via
   `UIDocumentPickerViewController(forExporting:)`, matching every other
   export action in this codebase (`exportArticlesCSV`,
   `exportArticlesSQLite`, `exportOPMLDocumentPicker`) rather than a
   share sheet.
8. Logged via `ActivityLog.shared.logActivity(owner: .app, kind: .exportBackup)`,
   the same way every other bulk operation shows up in the Activity Log.

## Settings scoping: `AppDefaults.backupEligibleKeys`

`AppDefaults.Key` is a plain `struct` of `static let` strings (not
`CaseIterable`), so there's no `allCases` to filter. `backupEligibleKeys`
(`iOS/AppDefaults.swift`) is a manually maintained `[String]` allowlist
of person-facing preferences — real, ongoing maintenance burden every
time a new `AppDefaults.Key` is added, called out in the doc comment on
that array so it doesn't silently drift.

Migration/state-bookkeeping keys are deliberately excluded and must never
be replayed onto another device: `firstRunDate`,
`hasMigratedNavigationBarTintingDefault`,
`hasMigratedToolbarStyleDefault`, `hasMigratedArticleToolbarToggles`,
`didMigrateLegacyStateRestorationInfo`, `lastImageCacheFlushDate`,
`useTintedNavigationBar` (dead migration-source-of-truth only — no
property backs this key), and state-restoration keys
(`selectedArticle`/`selectedSidebarItem`), the Smart Add last-used shelf
(`lastImportManualShelfFeedID`), and the legacy toolbar migration inputs
(`toolbarConfigurationMigratedV1`, `toolbarTop/BottomUseOverflowMenu`,
`toolbarTop/BottomFunctionOrder`; their content now lives in the included
`toolbarTop/BottomConfiguration`). `AppDefaultsBackupTests`
(`Tests/NetNewsWire-iOSTests/`) has a named test per excluded key, plus a
completeness check that every current `AppDefaults.Key` is accounted for
by exactly one of `backupEligibleKeys` or the test file's own excluded
set.

Some preferences are not in `AppDefaults.store` but in the app-group suite
(`NectarAppGroupUserDefaults.store`), because modules that cannot depend on the app
target read them: the AO3 kudos-on-like, prefetch-new-works and preface-refetch settings,
the Ambrosia AO3 stats-updates setting and the Ambrosia transfer format. These are listed
in `AppDefaults.appGroupBackupEligibleKeys` (`iOS/Backup/BackupSettingsStore.swift`), and the
adapter reads and writes each key in the store that owns it. `AppDefaultsBackupTests`
round-trips every one through its preference type. Not backed up: AO3 session bookkeeping
and Ambrosia transfer walk state (runtime state). The AO3 ignore list is backed up separately
(see `IgnoreList.json` above), not through this settings mechanism.

## Import (`BackupManager.importBackup(from:includeSettings:)`, non-destructive merge)

1. Pre-scan the archive via `BackupManager.validateBackupArchive(at:)` before
   extracting anything: verify `manifest.json` is present (throwing
   `BackupManagerError.manifestMissingOrUnreadable` if absent) and enforce
   generous zip-bomb ceilings (`defaultMaxArchiveEntryCount = 10_000`,
   `defaultMaxArchiveExpandedBytes = 10 GiB`). Then unzip to a temp directory
   (`ZIPFoundation` enforces path containment and rejects uncontained symlinks),
   and decode/validate `manifest.json` **before touching any live data** (a
   corrupt manifest throws `BackupManagerError.manifestMissingOrUnreadable`
   with nothing else in the flow having run yet).
2. If `includeSettings && manifest.settingsIncluded`, overwrite
   `AppDefaults.store` for every key in the *current* app's
   `backupEligibleKeys` that the backup's `Settings.plist` actually has a
   value for. This is the one deliberate exception to "never
   delete/overwrite" in the whole restore flow (see "Merge guarantees"
   below) — scoped to `backupEligibleKeys` specifically so a backup
   written by an older app version can't smuggle in a key the current
   version doesn't recognize as eligible.
   After a settings restore, `BackupRestoreCoordinator.performImport` calls
   `refreshTrackersAfterSettingsRestore()` (`ReadingStatsTracker.discardPendingStats()`,
   `ReadingTimeTracker.invalidateCaches()`) before `postBackupRestoreNotifications()`
   (which now also posts `.readingStatsDidChange` and `.readingTimeUsageDidChange`).
   Both trackers keep in-memory copies of restored keys and flush them on a
   timer, so without this the next flush would overwrite the restore. The
   coordinator's alerts (including the two error alerts) present through
   `whenReadyToPresent(on:)`, which waits out a dismissal in flight, such as
   the document picker closing.
3. Install `.nnwtheme` files from the zip's `Themes/` folder —
   unconditional, not gated by `includeSettings`. A name collision with
   an already-installed theme (`ArticleThemesManager.themeExists(filename:)`)
   is skipped, keeping the local copy, and so is a theme whose name the app
   already ships (`isBuiltInThemeFilename`), since it could never be selected;
   this deliberately does not call
   `ArticleThemesManager.importTheme(filename:)` unconditionally, since
   that method's own contract is remove-then-copy (an overwrite), not
   skip-on-collision.
4. If `IgnoreList.json` is present, merge it into the live ignore list
   (`BackupManager.importIgnoreList`), unconditionally and by the file's
   presence, not `includeSettings`. The merge is
   `BackupIgnoreListSnapshot.merged(into:)`: union of work IDs and of author
   URLs, local labels win and the backup's label fills only a rule with none.
   Nothing local is removed, and the store is only written if the merge
   changed something. An unreadable file is logged and skipped; the rest of
   the restore carries on. Restored rules are not retroactive, like any
   ignore rule: they only affect items parsed from then on, never articles
   already stored.
5. For each account folder in the zip, matched by
   `<type>_<accountID>` folder name against a local account:
   - Unmatched folders (no local account with that name) are recorded
     and reported back, not silently dropped — restore never creates a
     new account on the person's behalf.
   - **`FeedSettings.db`** — `Account.mergeFeedSettings(fromBackupAtPath:)`
     → `FeedSettingsDatabase.mergeFromBackup(atPath:)`: `INSERT OR
     IGNORE` keyed on `feedURL`, ATTACH/BEGIN/DETACH ordering mirroring
     `BackupSQLiteImportTable` (DETACH only after an explicit
     commit/rollback, since SQLite refuses to DETACH a database still
     part of an open transaction).
   - **`DB.sqlite3`**: `Account.importBackupSnapshotAsync(backupDatabasePath:)`
     -> `ArticlesDatabase.importBackupSnapshotAsync(backupDatabasePath:)` ->
     `BackupSQLiteImportTable.importBackup` (see "Merge guarantees" per
     table, below). The backup's `DB.sqlite3` is merged as-is, never
     migrated first, so one from an older app version can lack a column
     added since (`isRestricted`, `language` or `collections`, for example). The articles
     merge reads the backup's own `PRAGMA table_info(articles)` and selects
     `NULL` for any optional column the backup lacks
     (`BackupSQLiteImportTable.articlesMergeSQL`); a backup missing
     `articleID`/`feedID`/`uniqueID` fails the merge. A column added to
     `articles` later must be added to `articleMergeOptionalColumns`.
     `articlesTable.emptyCaches()` runs afterward, since
     this import bypasses `ArticlesTable`/`StatusesTable`'s normal save
     paths entirely via raw SQL against the attached backup file, and any
     cached `Article` for an articleID a conflict-merge just touched
     needs to be dropped rather than left stale. `ArticlesTable.emptyCaches()`
     itself drops both its own `articlesCache` and, via
     `StatusesTable.emptyCaches()`, `StatusesTable`'s separate
     `StatusCache` — `StatusCache.addIfNotCached` never overwrites an
     already-cached `ArticleStatus`, so a status merged in place by
     `BackupSQLiteImportTable` would otherwise keep being served from a
     stale cached instance indefinitely, not just until the next miss.
   - **`Subscriptions.opml`** — `account.importOPML(_:completion:)`
     directly, reusing the existing add/reconcile logic (see
     "`reconcileRepairedFeeds` in a restore context" below) rather than a
     second diff-and-add-missing implementation.
6. Return a `BackupImportResult` (matched/unmatched account folder
   names, whether settings were applied, installed/skipped theme
   filenames, how many ignore rules were added) for the caller to summarize.
7. Logged via `ActivityLog.shared.logActivity(owner: .app, kind: .importBackup)`,
   wrapping the whole `importBackup` call the same way export wraps
   `exportBackup`.

The restore UI (`BackupRestoreCoordinator`) does a throwaway
`BackupManager.peekSettingsIncluded(zipURL:)` read right after the
document picker returns, purely to decide whether the merge-options
alert should offer the settings-replace choice at all — the real,
authoritative manifest read happens again inside `importBackup` itself
before anything is merged; a failure at the peek stage just hides the
toggle rather than blocking the flow, since `importBackup` will still
fail cleanly on a truly bad file.

## Merge guarantees — what restore actually does, per table

Every merge rule here is additive-only (`INSERT OR IGNORE`, an
OR-of-booleans, or a later-timestamp-wins `UPDATE` — never `DELETE` or
`INSERT OR REPLACE`), except the settings-replace step above, which is
opt-in and off by default specifically so it never happens by accident.

| Data | Rule | Why |
|---|---|---|
| `works` | `INSERT OR IGNORE` keyed on `workID` (excluding `searchRowID`) | A work's fetched content is preserved locally; newly merged works re-index cleanly. |
| `workState` (read, starred, loved) | OR the booleans | A real action should never un-happen because the other copy hadn't caught up. |
| `workState` (scrollPosition, readingProgress, lastOpenedAt) | Later `updatedAt` wins (stamped by every state mutation path) | Genuinely has one "correct current value." |
| `workState` (kudosAttemptedAt/kudosAttemptedAuthenticated) | Prefer whichever side already attempted (`kudosAttemptedAt IS NOT NULL`) | Gates a network side-effect, not reading state — "attempted" only ever skips a future attempt, never triggers a re-post. |
| `shelfMemberships` | `INSERT OR IGNORE` keyed on `(feedID, workID)` | Restores shelf assignments additively without removing any local shelf memberships. |
| Annotations (highlights/notes/text edits) | New-only entries inserted by ID; on a conflicting `annotationID`, the row with the later `updatedAt` wins in full, including `hasHighlight`/`originalText`/`replacementText` (schema version 5, see `annotations.md`'s "Storage shape") | Not a plain union — `save`/`updateNote`/`updateColor`/`markOrphaned`/`reanchor`/`setEditFields` all mutate an existing row in place and all stamp `updatedAt` (confirmed against `AnnotationsTable.swift`), so the same ID genuinely can hold diverged values on two devices; a full-row overwrite matches how `AnnotationsTable.save` itself upserts. Every column added to `annotations` has to be listed explicitly in `BackupSQLiteImportTable.mergeAnnotations`'s `INSERT OR IGNORE`/`SELECT`/`UPDATE` blocks — this function isn't a bare `SELECT *`, so a column present in the schema but missing from those three lists silently drops for merge-imported rows even though the row itself still merges successfully. |
| Feeds/folders (OPML) | Keep both; missing-locally feeds/folders added, existing untouched, plus `reconcileRepairedFeeds`'s existing re-pointing for a changed feed URL | Reuses `account.importOPML`'s existing behavior rather than a new rule. |
| `FeedSettings.db` | `INSERT OR IGNORE` keyed on `feedURL` — existing local row always wins; backup's row only fills in a feed missing locally | No per-row timestamp exists on this table to arbitrate a genuine conflict — this isn't "prefer newer," it's the only mechanically sound rule available. `editedName`/`newArticleNotificationsEnabled` are real user customization, not disposable cache, but the same no-timestamp reasoning still applies. |
| AO3 ignore list | Union of ignored works and of ignored authors; a local label wins, the backup's label fills a rule with none; nothing local removed | An ignore rule is an independent entry, so a union is the additive rule, and a restore must never drop a rule made on this device. Unlike settings it is never replaced, and not gated by the settings toggle. |
| Settings (`AppDefaults`) | Off by default; if opted in, backup's values overwrite the current device's, scoped to `backupEligibleKeys` | The one deliberate exception — restoring settings is explicitly asking to replace preferences, which is different from merging data. |
| Custom themes | Keep both; a theme missing locally gets installed, a same-filename theme already installed is left alone | Same additive/keep-local-on-conflict shape as everything else. |
| Nothing present locally but absent from the backup | Never touched | No merge rule here issues a delete against local data, ever. |

## `reconcileRepairedFeeds` in a restore context

`account.importOPML` (used directly by restore's OPML step, see Import
step 4 above) already runs `LocalAccountDelegate.reconcileRepairedFeeds`
as part of its normal add/reconcile pass — it re-points a feed whose URL
changed (e.g. an Ambrosia LAN IP change) onto the pre-existing feed
instead of creating a duplicate, preserving that feed's `feedID` and
therefore all its `works`/`workState`/`shelfMemberships` rows.

This pass was originally written for "re-import a refreshed OPML on the
same device"; restore feeds it a possibly-stale OPML from a *different*
device, which is a new calling context. Read against that question
specifically: `reconcileRepairedFeeds` matches purely by Ambrosia
collection key (`AmbrosiaFeedIdentity.collectionKey(for:)`) against
`account.flattenedFeeds()` — the account's own current local feed list —
and the incoming OPML's URLs. Nothing in its matching or repointing logic
reads or assumes anything about *which device* produced the incoming
OPML; it only ever compares "does a feed with this collection key already
exist locally" against "what URL does the incoming OPML say that
collection key is at now." That comparison is exactly as valid when the
incoming OPML came from another device's backup as when it came from a
same-device re-import. No same-device assumption is baked into the logic
itself — the earlier "needs verification" flag on this (Correction 7 in
the original plan) is resolved: the code is correct as written for the
restore case without modification.

## Ignore list and tag/fandom rules

Legacy backups could include `IgnoreList.json` (`BackupIgnoreListSnapshot`,
`BackupIgnoreList.swift` in the `BackupRestore` package) with four optional
collections (`workIDs`, `authorURLs`, `workLabels`, `authorLabels`). In current
builds, `AO3IgnoreList` and `iOS/Backup/BackupIgnoreListStore.swift` have been
retired into SQLite `ignoreRules` (`TagIgnoreEvaluator`, stored in `DB.sqlite3`
and therefore backed up inside the account database). `BackupIgnoreList.swift`
and `BackupIgnoreListTests` remain in `BackupRestore` for decoding/merging
legacy `IgnoreList.json` archives. AO3 sign-in is still never backed up.

## EPUB Export & Backup Conversion

Nectar supports EPUB 3.3 export through two coordinated channels conforming to the
Standard Ebooks Manual of Style and AO3 specifications:
1. **In-App Native Swift Exporter**: Per-book export directly to the iOS Share Sheet (`UIActivityViewController`), Apple Books, and Kindle app.
2. **Desktop Archive Exporter (`scripts/nectar_backup_to_epub.py`)**: Full backup conversion and Calibre library ingestion.

### In-App Native Swift Exporter (`iOS/Article/`)
* **`EPUB3Generator.swift`** (see `epub-export.md` for full pipeline details): Pure Swift generator producing valid EPUB 3.3 archives.
  * Decompresses stored `contentHTML` via `ContentHTMLCompression.decompress`.
  * Extracts author `<style>` blocks into `css/workskin.css` and injects dark-mode contrast guards via `SwiftSoup`.
  * Retains `<div id="workskin" class="userstuff">` around every chapter body so author workskins match 100%.
  * Preserves user annotations (`fetchAnnotations`) in a dedicated `reader-notes.xhtml` Back Matter chapter.
  * Packages the container with `mimetype` first and uncompressed (`.none`) via `ZIPFoundation`.
* **`ShareEPUBActivity.swift`**: Custom `UIActivity` ("Export as EPUB") integrated into:
  * `WebViewController.showActivityDialog()` (reader toolbar Share button).
  * `MainTimelineModernViewController.shareEPUBAction()` (timeline work cell context menu).

## Converting a backup to EPUBs (`scripts/nectar_backup_to_epub.py`)

A standalone tool (`scripts/nectar_backup_to_epub.py`) converts a Nectar backup
zip (or raw `DB.sqlite3`) into Standard Ebooks-compliant EPUB 3.3 files
organized into a clean directory tree.

The script's current behavior is documented here and in its `--help` output.
Machine-specific reference repositories and tooling notes belong in the ignored
`CLAUDE.local.md`, not in shared project documentation.

```text
<output_dir>/
  <Fandom>/
    <Author>/
      <Series Name>/
        01 - <Work Title>.epub
        02 - <Work Title>.epub
      <Author> — <Work Title>.epub
```

### Architecture & Format Parity

1. **At-rest LZFSE decompression**: Nectar compresses `contentHTML` in
   `DB.sqlite3` (`workContent.contentHTML` in Schema v7, `works.contentHTML`
   in v6) as raw LZFSE-compressed bytes in native SQLite `BLOB` columns, with
   legacy Base64 fallback (`ContentHTMLCompression.swift`). The script hooks
   directly into macOS's native
   `/usr/lib/libcompression.dylib` using standard `ctypes`, requiring **zero pip
   dependencies**.
2. **Author Workskin / Workstyle Fidelity**:
   - Author `<style>` blocks are extracted into `css/workskin.css` with dark-mode contrast guards.
   - Chapter bodies retain `<div id="workskin" class="userstuff">` so author CSS applies without selector loss.
3. **Ambrosia Tag Synonyms & Metatag Resolution (`ao3_tag_seeds.db`)**:
   - Inward canonicalization maps conversational/non-canonical tags to official AO3 canonical tags.
   - Expands formal relationships into colloquial portmanteau ship names (e.g. `Stucky`, `Dramione`) for e-reader searchability.
   - Inherits parent umbrella fandoms from `tag_parent_links`.
4. **Standard Ebooks & EPUB 3.3 Compliance**:
   - `mimetype`: Uncompressed (`ZIP_STORED`) at byte 0.
   - `content.opf`: OPF 3.0 metadata (`dc:identifier` canonical AO3 URL, MARC relators `scheme="marc:relators" role="aut"`, typed `dc:subject` tags, Calibre series tags, and loved/starred ratings).
   - `toc.xhtml`: EPUB 3 Navigation Document with `<nav id="toc" epub:type="toc">` and `<nav id="landmarks" epub:type="landmarks">`.
   - `toc.ncx`: Backward-compatible NCX for older e-readers.
   - Standard Ebooks typography engine (smart quotes, em-dashes, en-dashes, ellipses).
   - Personal reader annotations preserved into `reader-notes.xhtml`.
5. **Calibre Library Ingestion**:
   - Supports `--calibre-add` and `--calibre-library <path>` to auto-import newly generated EPUBs into Calibre via `calibredb`.
6. **Full metadata preservation (beyond default AO3 EPUBs)**:
   - **Extended stats**: Default AO3 EPUB exports omit dynamic stats, but Nectar
     tracks them locally. The script preserves `kudosCount`, `commentCount`,
     `bookmarkCount`, `hitCount`, `dateBookmarked`, `isRestricted` (archive lock),
     and `collections` directly in the preface's `<dl class="tags">` and in OPF metadata.
     The preface remains clean and authentic to AO3's layout (personal reading state
     such as read/unread or progress is kept out of the preface).
   - **Personal reader annotations**: Highlights and notes taken in Nectar (`annotations`
     table) can be preserved into a dedicated `split_annotations.xhtml` ("Reader Highlights & Notes")
     with quotes, note comments, color badges, chapter titles, and timestamps (omitted with
     `--no-annotations`).
7. **Zero stub EPUBs guarantee**: Works without body story text (such as unopened
   feed metadata subscriptions or empty bodies) are strictly skipped rather than
   generating empty shell/stub EPUBs. When `--fetch-missing` is enabled, the script
   downloads the full, official EPUB directly from AO3.
8. **Filesystem sanitization**: Strips illegal path characters (`/`, `:`, `\`,
   `?`, `*`, `"`, `<`, `>`, `|`) and normalizes whitespace while bounding length.

### Usage

```bash
# Basic conversion from a Nectar backup zip:
python3 scripts/nectar_backup_to_epub.py /path/to/NectarBackup.zip -o ~/Documents/MyFicLibrary

# Or point directly to an unzipped backup folder or DB.sqlite3:
python3 scripts/nectar_backup_to_epub.py Accounts/Local_accountID/DB.sqlite3 -o ~/Documents/MyFicLibrary

# Exclude personal notes and highlights:
python3 scripts/nectar_backup_to_epub.py /path/to/NectarBackup.zip -o ~/Documents/MyFicLibrary --no-annotations

# Download missing/uncached stubs from AO3 (rate-limited at 5s/work):
python3 scripts/nectar_backup_to_epub.py /path/to/NectarBackup.zip -o ~/Documents/MyFicLibrary --fetch-missing

# Download restricted works using your AO3 session cookie:
python3 scripts/nectar_backup_to_epub.py /path/to/NectarBackup.zip -o ~/Documents/MyFicLibrary --fetch-missing --ao3-cookie "<cookie_value>"
```



## Backup v2 (`currentSchemaVersion = 2`)

- `BackupManifest.currentSchemaVersion` is `2`.
- Both `peekSettingsIncluded(zipURL:)` and `importBackup(from:includeSettings:)` reject v1 backups with `BackupManagerError.unsupportedSchemaVersion(found:expected:)`.

## Schema v7 Backup & Restore Compatibility

- `BackupSQLiteImportTable` restores both Schema v7 backups (merging `workContent` directly) and Schema v6 backups (extracting legacy inline `works.contentHTML` / `works.pendingUpdateContentHTML` into `workContent` and computing `contentBytes` / `pendingUpdateBytes` via `length(...)`).
- Restoring a v6 backup into a fresh v7 install is the supported upgrade path:
  - Tick **Include Settings** when creating the v6 backup so `savedLibrarySearches` (`AppDefaults.swift:574, 628`) and other preferences are preserved.
  - AO3 login credentials are not included in backups and must be re-entered after restore.
  - Full-text search and tag indexes rebuild in the background after restore.
- A Schema v7 backup cannot be restored onto an older v6 build.
- `scripts/nectar_backup_to_epub.py` detects whether `workContent` exists in the backup database and supports both v7 (`LEFT JOIN workContent`) and v6 (`works.contentHTML`) layouts.

### Legacy Text `workContent` Normalization on Restore

- After merging `workContent` from either a Schema v6 or Schema v7 backup, `BackupSQLiteImportTable.normalizeLegacyTextWorkContent` checks for any rows where `typeof(contentHTML) = 'text'` or `typeof(pendingUpdateContentHTML) = 'text'`, re-compresses them into raw LZFSE `BLOB`s, recalculates `contentBytes` / `pendingUpdateBytes`, and removes empty `workContent` rows.
- `BackupSQLiteIntegrityTests` verifies both Schema v7 round-trip restore (including FTS5 rebuild) and legacy Schema v6 text/Base64 restore normalization against `DatabaseIntegrityVerifier`.

## Automatic Backups (`AutomaticBackupManager`)

- **`AutomaticBackupManager`** (`iOS/Import/AutomaticBackupManager.swift`) registers its `BGTaskScheduler` launch handler synchronously inside `application(_:didFinishLaunchingWithOptions:)` via `AutomaticBackupManager.registerBackgroundTask()`, schedules background backups via `BGProcessingTaskRequest` (`com.kyrielie.nectar.auto-backup`, `requiresNetworkConnectivity = false`, `requiresExternalPower` when `DB.sqlite3` > 100 MB), reschedules on app backgrounding (`AppDelegate.prepareAccountsForBackground()`) and after foreground catch-up (`runForegroundCatchUpIfNeeded()`).
- **Destination & retention:** Writes to a security-scoped folder bookmark chosen in **`AutomaticBackupSettingsView`** (`iOS/Settings/AutomaticBackupSettingsView.swift`, reached via `SettingsRow.automaticBackups`). Copy, zip header validation, atomic replacement, and retention pruning run off `@MainActor` in `finalizeBackupFile(...)`, removing both the exported temp directory and any partial `.tmp` file on failure or cancellation.
- **Open-In cleanup:** When `.zip`, `.opml`, or `.nnwtheme` files arrive via "Open in Nectar" (`LSSupportsOpeningDocumentsInPlace = false`), `SceneDelegate` copies them off the main thread into `tmp/OpenIn-...` and deletes the `Documents/Inbox/` copy immediately after copying so large backup archives do not accumulate in app storage.
- **Settings & state:** Persisted in `UserDefaults.standard` (`automaticBackupEnabled`, `automaticBackupFolderBookmark`, `automaticBackupFolderName`, `automaticBackupSchedule`, `automaticBackupRetention`, `automaticBackupIncludeSettings`, `automaticBackupLastDate`, `automaticBackupLastSize`, `automaticBackupLastFailure`). Failures post to `ErrorLogNotification` under `"Backup & Restore"`. `runSerializedBackup()` propagates the `Bool` outcome of `performBackup()` (and forwards task cancellation to the in-flight backup task) so an expired `BGProcessingTask` reports `false` to `setTaskCompleted(success:)` even when `lastFailureReason` remains `nil`.

## Optional Full-Text Search (`fullTextSearchEnabled`)

- `"fullTextSearchEnabled"` (`FullTextSearchPreference`) is included in `AppDefaults.appGroupBackupEligibleKeys` and backed up in `Settings.plist`.
- `BackupManager.importBackup(from:includeSettings:onSettingsRestored:)` invokes `onSettingsRestored` only when `shouldApplySettings == true`, right after applying `Settings.plist` and before merging accounts.
- `BackupRestoreCoordinator` passes `AccountManager.shared.reconcileFullTextSearchSettingAsync()`, handling both ON→OFF (`disableFullTextSearchAsync(vacuum: false)`) and OFF→ON (`enableAndRebuildFullTextSearchAsync(runRebuild: false)`, so post-merge `indexUnindexedArticles()` indexes all works in one pass).
- `AppDefaults.postBackupRestoreNotifications()` posts `.fullTextSearchSettingDidChange` so open Timeline and Library Search views refresh placeholders and sort options.
## Single-Account Restore Fallback (Ambrosia `.zip` Compatibility)

- Nectar operates with a single local account (`AccountType.onMyMac`). When `BackupManager.importBackup(from:includeSettings:)` encounters a backup archive whose `manifest.json` `accountFolderNames` entry (such as `OnMyMac` from an Ambrosia backup export) does not exactly match the local account folder name on disk, it falls back to the sole local account whenever `AccountManager.shared.accounts.count == 1`.
- Multi-account configurations preserve exact folder-name matching and continue to report unmatched folders without cross-importing.
- `BackupSQLiteImportTable.workColumns` includes `ambrosiaContentURL`, `ambrosiaContentHash`, and `ambrosiaCalibreID` so Schema v7 backup exports and restores preserve Ambrosia v3 book-fetch pointers cleanly.
