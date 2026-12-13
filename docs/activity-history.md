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

`ActivityHistoryRecorder` (`iOS/ActivityHistory/ActivityHistoryRecorder.swift`) is `@MainActor` and routes writes to `AccountManager.shared.defaultAccount`:
- `recordSession(...)` — called when reading sessions flush.
- `recordAnnotation(...)` — records annotation create/edit/delete actions.
- `recordSearch(query:filterSummary:resultCount:)` — records non-empty library searches.
- `recordImport(source:workID:bookKey:title:author:)` — records shelf/link imports.

## UI & Settings (`ActivityHistoryView` & `HistoryPrivacySettingsView`)

- **`HistoryPrivacySettingsView`** (`iOS/Settings/HistoryPrivacySettingsView.swift`, reached via `SettingsRow.historyPrivacy` in `SettingsView.swift`) provides:
  - Navigation to **`ActivityHistoryView`** (`iOS/ActivityHistory/ActivityHistoryView.swift`), which supports opening a recorded work, jumping to a recorded annotation, or re-running a recorded search.
  - Toggles for **Record Activity History** and **Record Search History** (disabled when activity recording is off).
  - Clear actions: **Clear Search History**, **Clear History Older Than 90 Days**, and **Clear All Activity History**.
