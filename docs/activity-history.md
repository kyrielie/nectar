# Activity History & Privacy

Persistent per-account timeline of reading, status, annotation, shelf, search, and import events, separate from the transient `ActivityLog` (in-progress request/operation log).

## Storage (`ActivityEventsTable`)

- **Table:** `activityEvents` in `ArticlesDatabase` (`Modules/ArticlesDatabase/Sources/ArticlesDatabase/ActivityEventsTable.swift`).
- **Event kinds (`ActivityEventKind`):** `.session`, `.statusChange`, `.annotation`, `.shelfChange`, `.search`, `.import`.
- **Recording toggles (`UserDefaults`):**
  - `ActivityEventsTable.recordActivityKey` (controls all activity recording; `ActivityEventsTable.isRecordingEnabled`).
  - `ActivityEventsTable.recordSearchKey` (controls `.search` recording; `ActivityEventsTable.isSearchRecordingEnabled`).
- **Search retention:** `insertSearchEvent(_:keepingNewest:)` caps stored search history (called with `keepingNewest: 500` by `ActivityHistoryRecorder`).
- **Session coalescing:** `upsertOrCoalesceSessionEvent(...)` coalesces reading session deltas (`wordsReadDelta`, `activeSecondsDelta`) for a work when `activeSecondsDelta > 0 || wordsReadDelta > 0`.

## Recording (`ActivityHistoryRecorder`)

`ActivityHistoryRecorder` (`iOS/ActivityHistory/ActivityHistoryRecorder.swift`) is `@MainActor` and routes writes through `AccountManager.shared.defaultAccount.activityHistory` (`ActivityHistoryStore` / `ActivityHistoryStoring` in `ArticlesDatabase`):
- `recordSession(...)` — called when reading sessions flush.
- `recordAnnotation(...)` — records annotation create/edit/delete actions.
- `recordSearch(query:filterSummary:resultCount:)` — records non-empty library searches.
- `recordImport(source:workID:bookKey:title:author:)` — records shelf/link imports.

## UI & Settings (`ActivityHistoryView` & `HistoryPrivacySettingsView`)

- **`ActivityHistoryView`** (`iOS/ActivityHistory/ActivityHistoryView.swift`, reached via Reading Activity in `SettingsView.swift`) provides:
  - All 7 horizontal filter chips (**All**, **Reading**, **Status**, **Annotations**, **Shelves**, **Searches**, **Imports**) and tap actions to open a recorded work, jump to an annotation, or re-run a search.
  - Trailing **Privacy** toolbar button pushing **`HistoryPrivacySettingsView`** (`iOS/Settings/HistoryPrivacySettingsView.swift`, also reachable via Settings Search).
- **`HistoryPrivacySettingsView`** provides:
  - Toggles for **Record Activity History** and **Record Search History** (disabled when activity recording is off).
  - Confirmed clear actions: **Clear Search History**, **Clear History Older Than 90 Days**, and **Clear All Activity History**.
