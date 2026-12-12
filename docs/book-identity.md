# Book identity (`workID`, `bookKey`) and `workState`

How Nectar recognizes "the same book" across re-imports, re-extractions, and
multiple shelves, and where that identity's state lives. See
`reading-progress.md` for how scroll position and reading progress flow
during article open/close.

Ambrosia items can be re-imported (Calibre re-exports), re-extracted (AO3
metadata arriving later than the initial import), or appear on more than one
shelf at once.

- **`workID`** (primary key on `works`, `workContent`, `workState`, and
  `shelfMemberships.workID`) is computed deterministically by `WorkIdentity`
  (see "Canonical `workID`" below). In Schema v6/v7, a work present on two
  shelves has a single `works` row and a single `workState` row, linked to
  each shelf via `shelfMemberships(feedID, workID, dateAdded)`.
- **`bookKey`** is retained on `works` and `annotations` for cross-import
  identity parity (e.g., anthologies and legacy annotation matching).
  Precedence, mirrored between `ParsedItem.bookKey` (Swift) and the SQL
  `CASE` expression in `AmbrosiaSQLiteImportTable`: an anthology's AO3 series
  id, else its Calibre-derived series name, else the item's own AO3 work id,
  else the bare `uniqueID` as a last resort. Covered by `BookKeySQLParityTests`.

### `workState` (single source of truth)

Schema v6/v7 retired the dual-write `statuses` + `bookState` split
(`StatusesTable` and `BookStateTable`). `workState` stores one row per
`workID` with `read`, `starred`, `loved`, `scrollPosition`, `readingProgress`,
`lastOpenedAt`, `updatedAt`, `kudosAttemptedAt`, and
`kudosAttemptedAuthenticated`:

- Toggling read, starred, or loved updates `workState` directly for `workID`,
  so every shelf showing that work sees the change immediately without
  sibling-row propagation.
- `saveScrollPosition` / `fetchScrollPosition` and `saveReadingProgress` read
  and write `workState` directly; `ArticleStatus.readingProgress` is joined
  from `workState` in bulk fetches.
- `lastOpenedAt` is written by `Account.recordBookOpened(articleID:)` and
  backs the Last Opened smart feed (see `refresh-throttling.md`).
- `kudosAttemptedAt` / `kudosAttemptedAuthenticated` back `AO3KudosManager`'s
  kudos dedup and retry-once-signed-in logic (see
  `ao3-authenticated-reading.md`).


## Canonical `workID` (`WorkIdentity`)

`WorkIdentity.workID(feedID:uniqueID:ao3WorkID:bookKey:isAmbrosiaItem:)` derives `works.workID` deterministically:
1. AO3 work (`ao3WorkID` non-empty, or `bookKey` starts with `ao3-work:`): `"ao3-work:<id>"`
2. Unfetched series placeholder (`uniqueID.hasPrefix("series-placeholder-")`): `uniqueID`
3. Ambrosia non-AO3 book (`isAmbrosiaItem == true` and no `ao3WorkID`): `"ambrosia:<uniqueID>"`
4. Generic RSS/Atom/JSON feed item: `"feed-item:\(Article.calculatedArticleID(feedID: feedID, uniqueID: uniqueID))"`
