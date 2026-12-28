# Home Screen & Lock Screen Widgets

Nectar ships an iOS WidgetKit extension (`NectarWidgets`) ported from Ambrosia's desktop widget suite. The host app (`Nectar-iOS`) remains on iOS 16.0, while the embedded `NectarWidgets` extension targets iOS 17.0 so it can use `AppIntentConfiguration`, interactive widget `Button(intent:)`, and `containerBackground(for: .widget)` without raising the host app's minimum OS version.

## Widget Suite

`NectarWidgetsBundle` registers seven widgets:

1. **Currently Reading** (`com.kyrielie.nectar.widgets.currently-reading`): In-progress works sorted by last opened, with progress bars and direct deep links into the reader.
2. **Daily Reading** (`com.kyrielie.nectar.widgets.daily-reading`): Today's active reading time, words read, streak, annual reading goal progress (`WidgetReadingGoalKind` + `ReadingGoalMath` with compact `WordCountFormatting.compactGoal` formatting and an explicit "No Goal" empty state), and optional Reading Time remaining allowance / lockout status (daily limit, bedtime, or recurring break).
3. **Reading Insights** (`com.kyrielie.nectar.widgets.reading-insights`): Top fandoms, top tags, completion ratio, and romantic vs. platonic ship breakdown.
4. **Plain Sentence** (`com.kyrielie.nectar.widgets.plain-sentence`): Rotates through highlights, summaries, or reader quotes with configurable paper style, font, alignment, text size, and interactive Next/Shuffle/Like/Star controls.
5. **Read Later** (`com.kyrielie.nectar.widgets.read-later`): Rotates through starred/read-later works with interactive Next/Shuffle and Star toggle controls.
6. **Random Book** (`com.kyrielie.nectar.widgets.random-book`): Rotates through the configured discovery pool (Starred, Loved, Unread, Complete Only, or Entire Library) with optional On This Day anniversary filtering and interactive Next/Shuffle/Like/Star controls.
7. **Random Freeform Tag** (`com.kyrielie.nectar.widgets.random-tag`): Surfaces a random freeform tag (Any, Single-Work, or Fewer Than N Works) and deep-links to library search.

## Shared Data & App Group Resolution

- **Shared snapshot file:** `widget_snapshot.json` inside the App Group container, read and written via `WidgetSnapshotStore` (`Shared/Widgets/WidgetSnapshotStore.swift`). The shared widget layer in `Shared/Widgets/` is split into `WidgetAppGroup.swift`, `WidgetSnapshotModels.swift`, `WidgetSelectionMath.swift`, `WidgetSnapshotStore.swift`, `WidgetStylePalette.swift`, and `WordCountFormatting.swift`, included as a folder source by `NectarWidgets` in `project.yml`.
- **Dynamic sideloading resolution:** Both `iOS/Resources/Info.plist` and `NectarWidgets/Info.plist` declare `ALTAppGroups` containing `group.com.kyrielie.nectar`. `WidgetAppGroup.resolvedGroupIdentifier` reads `Bundle.main.object(forInfoDictionaryKey: "ALTAppGroups")` first and falls back to `group.com.kyrielie.nectar`, so AltStore and SideStore re-signing works without hardcoded team prefixes.
- **No `UserDefaults` migration:** `NectarAppGroupUserDefaults.store` remains `UserDefaults.standard`, and `ShareExtensionHandoff` is unchanged. Only widget snapshots, cursors, and pending actions use the App Group container.

## Snapshot Writer & Privacy Filtering

`WidgetSnapshotWriter` (`iOS/Widgets/WidgetSnapshotWriter.swift`) runs on `@MainActor` inside the host app as a debounce/IO coordinator and delegates snapshot slice construction to four focused builders: `WidgetSnapshotBuilder` (`iOS/Widgets/WidgetSnapshotBuilder.swift`) for deterministic filtering, sampling, author diversification, tags, and anniversaries; `WidgetThemeBuilder` (`iOS/Widgets/WidgetThemeBuilder.swift`) for theme/palette snapshots; `WidgetReadingStatsBuilder` (`iOS/Widgets/WidgetReadingStatsBuilder.swift`) for today stats, goals, reading time, and heatmaps; and `WidgetQuoteBuilder` (`iOS/Widgets/WidgetQuoteBuilder.swift`) for highlight, summary, and fulltext sentences:

- **Debouncing:** 8-second debounce for library data changes (`.AccountDidDownloadArticles`, `.TagIgnoreRulesDidChange`, `.StatusesDidChange`, `.ReadingProgressDidChange`, `.BookOpenedDidChange`, `.AnnotationsDidChange`, and `.NSCalendarDayChanged`), 300ms debounce for style-only changes (`.accentColorDidChange`, `.highlightPaletteDidChange`, `.badgeColorModeDidChange`), zero-SQLite stats-only refreshes (`flushTodayStatsOnly`, reusing the cached annual completed-works count) debounced at 8 seconds for `.readingStatsDidChange` / `.readingTimeUsageDidChange` and 500ms for `.readingGoalDidChange`, `.readingTimeSettingsDidChange`, `.readingTimeLimitReached`, and `.readingTimeEnforcementDidClear`, plus immediate flush on `.appDidGoToBackground` and day-rollover catch-up on foreground.
- **Hash deduplication & diffed reloads:** Computes a SHA-256 hash of the canonical snapshot ignoring `generatedAt`, skips redundant disk writes, and uses `changedWidgetKinds(from:to:)` to reload only widget kinds whose slice actually changed. A monotonic `writeGeneration` counter drops stale async builds.
- **Discovery pool & midnight rollover:** `anniversaryWorksByMonthDay` is populated only when `WidgetPreferences.onThisDayOnly` is enabled. Discovery pools and sentences are deterministically sampled with `manualRefreshNonce` support (bumped by "Refresh Widgets Now") and author-diversified (`maxPerAuthor: 2`). `WidgetTodayStats.resolvedForDate(_:generatedAt:)` zeroes stale daily counters and daily-limit lockouts at local midnight before the host app reopens.
- **Rating ceiling & blocklist enforcement:** `WidgetRatingCeiling` (General, Teen, Mature, Explicit) and tag blocklist rules are enforced at snapshot build time before writing to disk, so filtered works never reach widget timelines.

## Interactive Widget Actions (Pending Action Queue)

Because iOS widget extensions cannot run a loopback HTTP server or open the main app's SQLite database concurrently, interactive `AppIntent` buttons (`NectarWidgets/Intents/WidgetIntents.swift`) use a file-backed queue:

1. `ToggleWorkLikeIntent` and `ToggleWorkReadLaterIntent` call `WidgetSnapshotStore.enqueuePendingAction(_:)`, appending a `WidgetPendingAction` to `widget_pending_actions.json`, optimistically patching `widget_snapshot.json`, and reloading work-displaying widget timelines so all instances update immediately.
2. When the host app launches or returns to the foreground (`SceneDelegate`), `WidgetSnapshotWriter.shared.drainPendingActionsAndRefreshIfNeeded()` drains `widget_pending_actions.json`, applies `.loved` and `.starred` updates through `Account.markArticles`, and writes a fresh canonical snapshot.

## Deep Links

`WidgetDeepLinkRouter` (`iOS/Widgets/WidgetDeepLinkRouter.swift`) handles `nectar://` URLs from `SceneDelegate`:

- `nectar://article/<articleID>` (with optional `?annotation=<id>`) opens the work and navigates to the annotation via `SceneCoordinator.openArticleAndNavigateToAnnotation(...)`.
- `nectar://stats` opens Reading Stats via `SceneCoordinator.showReadingStats()`.
- `nectar://search` and `nectar://search?tag=<encoded>` open Library Search / Tag Search via `SceneCoordinator.showSearch(...)` / `showTagSearch(...)`.
- `nectar://random-tbr` opens a random starred work (or the Read Later shelf if none exist).

## Settings & Backup

- **Settings UI:** `iOS/Settings/WidgetSettingsView.swift` (reachable via Settings -> Appearance -> Widgets and indexed in `SettingsSearchIndex`) configures discovery pool, On This Day mode, Plain Sentence source/styling, Random Freeform Tag mode, rotation cadence, default widget style (with live 4-style preview grid), rating ceiling, manual refresh, and App Group diagnostics.
- **BackupRestore:** All 12 `widget.*` preference keys live in `AppDefaults.widgetBackupEligibleKeys` (`iOS/Backup/BackupSettingsStore.swift`) and are exported/restored alongside `AppDefaults.backupEligibleKeys` (which also includes `readingGoalTargetWorks` and `readingGoalTargetWords`).

## Tests

- `Tests/NetNewsWire-iOSTests/Widgets/WidgetSnapshotTests.swift`: Codable round-trip, `WidgetRatingCeiling`, `WidgetSelectionMath`, `WidgetHeatmapLayout`, and pending action queue/optimistic patch tests.
- `Tests/NetNewsWire-iOSTests/Widgets/WidgetStylePaletteTests.swift`: Style palette resolution across all 4 `WidgetStyle` presets, light/dark modes, and accented/vibrant render modes.
- `Tests/NetNewsWire-iOSTests/Widgets/WidgetDeepLinkRouterTests.swift`: `nectar://` widget URL parsing and percent-decoding tests.
- `Tests/NetNewsWire-iOSTests/AppDefaultsBackupTests.swift`: Verifies annual reading goal keys and all 12 widget preference keys are included in backups.
