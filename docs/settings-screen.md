# Settings screen structure

This covers `SettingsView`/`SettingsModel` (`iOS/Settings/`) specifically —
the app-wide Settings screen. The per-shelf **shelf inspector**
(`ShelfInspectorView`/`ShelfInspectorViewModel`, `iOS/Inspector/`, replacing
the retired `FeedInspectorViewController`/`Inspector.storyboard`)
is a separate screen entirely; its AO3-search-specific "AO3 Pages" section is
covered in `ao3-arbitrary-page-fetch.md`, not here.

`SettingsView` (`iOS/Settings/SettingsView.swift`, with sections in `SettingsView+Sections.swift` and destinations/row helpers in `SettingsView+Destinations.swift`) is a SwiftUI
`NavigationStack`-based `Form` presented inside `SettingsHostingController`
with `SurfacePaletteAware` applied at the root. It replaces the former
`SettingsViewController` and `Settings.storyboard` (retired), using a typed
`SettingsDestination` enum for navigation across 9 sections ordered by
usage frequency (`.timeline`, **Reading Activity**, `.articles`/Reader,
`.appearance`, `.ao3Account`, `.backup` / Storage & Backup, `.feeds`/Import &
Export, `.troubleshooting`, `.help`) plus `.searchable` (backed by
`SettingsSearchIndex`) and a selectable build-version footer. Library Stats and Manage Storage are merged into `AccountStatsView` ("Library Stats & Storage").

## Row inventory by section

- **`.feeds`** (`FeedsRow`): import subscriptions, export subscriptions
  (renamed "Export Feeds" — re-importing a feed you already have, for
  example after its network address changed, updates it automatically;
  you don't need to delete the old feed first), export articles (CSV or
  SQLite), and Feed Transfer Format — a disclosure row presenting a
  JSON/SQLite picker, backed by `AmbrosiaTransferFormatPreference.current`
  and read by `LocalAccountRefresher.url(for:)` on every refresh (see
  `sqlite-transfer.md`). This row only affects feeds that support the
  SQLite transfer protocol; most feeds are unaffected, which is why the
  explanation lives in the picker's own action-sheet message rather than
  the section footer (the footer already covers what exporting includes,
  and the two settings are otherwise unrelated).
- **`.timeline`** (`TimelineRow`): sort field, sort direction, Timeline Layout
  (pushes `TimelineCustomizerView`, below), show-last-updated label.
  Upstream's "Group by Shelf" toggle (`AppDefaults.Key.timelineGroupByFeed`,
  default `false`) is hidden from Settings because the timeline renders as a
  flat list without shelf headers, making alphabetical shelf clustering look
  like broken date sorting. Upstream's "Clear Read Works on Refresh" toggle
  (`AppDefaults.Key.refreshClearsReadArticles`) is also intentionally hidden
  from Settings and defaulted to `true` in `AppDefaults.registerDefaults()`:
  because Nectar marks works read manually or at 90% completion rather than
  on open (and users rarely manually refresh), exposing a per-refresh
  read-clearing toggle was confusing; when Hide Read is active, manual
  refreshes clear read rows automatically via
  `SceneCoordinator.cleanUp(conditional: true)`.
- **`.articles`** (`ArticlesRow`): theme picker, "open links in
  Nectar," disable article links, **Import AO3 Links in Works** (`AppDefaults.Key.ao3WorkLinkTapBehavior`,
  backed up in `backupEligibleKeys`, defaulting to `.openAddLinks` with
  `.importToShelf` and `.openInBrowser` options), feed-name-in-reader, **Full Screen
  Reading** — a disclosure row pushing `FullScreenReadingViewController`
  (below) -- **All Highlights** (`SettingsDestination.allHighlights`, a
  top-level row in `Reading Activity` pushing `AnnotationsListView` with
  `.everything` scope and indexed in `SettingsSearchIndex`), **Highlights &
  Notes** (`SettingsDestination.annotations`), a disclosure row pushing
  `AnnotationsSettingsView` (see `annotations.md`), and **Text
  Replacement**, a disclosure row pushing `TextReplacementSettingsView`,
  **Reading Time**, a disclosure row pushing `ReadingTimeSettingsView`, and
  **Reading Stats**, a disclosure row pushing `ReadingStatsView`. Screen
  Time enforcement is independent of Reading Stats tracking.
  `ReadingTimeSettingsView` also has its own "Show indicator while
  reading" toggle (`readingTimeIndicatorDisplayMode`), independent of the
  Page Counter toggle below — see `reading-time.md` for the full
  interaction.
  The Daily Limits, Bedtime and Take a Break sections stay editable while
  "Enable Reading Time" is off.
  (also `annotations.md`: master auto-apply toggle, reader-insert names
  — with a per-work override `NavigationLink` into
  `TextReplacementPerWorkOverrideView` when a "current work" is
  resolvable behind Settings — style corrections, custom rules, edit
  history count/link into the combined "This Book"/"All" viewer). The
  first four rows affect the normal, non-fullscreen reading view;
  everything that only matters once you're actually in fullscreen
  reading mode lives on the pushed Full Screen Reading screen instead of
  mixed into this list.
- **`.appearance`** (`AppearanceRow`): color palette (pushes
  `ColorPaletteSettingsView` — see `app-chrome-palette.md`), accent
  color (pushes `AccentColorSettingsView`).
- **`.troubleshooting`** (`TroubleshootingRow`): error log, current activity,
  activity log,
  account stats, **library cleanup** (`LibraryCleanupView` — same-shelf duplicate
  removal, cross-shelf count, anthologies, unfetchable works; see `library-health.md`),
  "dinosaurs" (`DinosaursView` — stale Shelves & Stalled Works modes; see `library-health.md`),
  manage storage.
  **Current Activity** shows in-progress requests and briefly lingers completed
  items; **Activity Log** is the separate history view. Current Activity is
  available from Settings rather than a refresh-progress toolbar indicator.
- **`.help`** (`HelpRow`): About, Guide. Guide is presented
  `.overFullScreen` (not pushed, unlike every other row here) so the
  real Settings screen stays visible-but-inert behind
  `GuideOverlayView`'s scrim; see `guide.md`.
- **`.ao3Account`**: single row, pushes `AO3AccountSettingsView` — a
  SwiftUI screen covering AO3 sign-in, kudos-on-like, refetch cadence, and
  the Ambrosia local-only-reader toggle. **Not covered by the row
  inventory above at all** — see `ao3-authenticated-reading.md` for its
  full contents. Anyone auditing "every setting Nectar has" needs both
  this file and that one.
- **`.backup`** (`BackupRow`, 2 cases): "Backup" (triggers
  `exportBackupDocumentPicker(sourceView:sourceRect:)` directly, no
  options screen) and "Restore from Backup…" (opens a `.zip` document
  picker via `BackupRestoreCoordinator.begin`). Not a preference the way
  every other section's rows are — both rows trigger an action rather
  than reading/writing an `AppDefaults` key directly. See
  `backup-restore.md` for the full export/import/merge behavior; this
  entry is only about the row's presence and wiring, same scope as every
  other bullet above.
- **`.automaticBackups`**: pushes `AutomaticBackupSettingsView`
  (`iOS/Settings/AutomaticBackupSettingsView.swift`), which configures
  `AutomaticBackupManager` (destination folder bookmark, schedule,
  retention mode, include-settings toggle, and manual/last-run status;
  see `backup-restore.md`).
- **`.historyPrivacy`**: pushes `HistoryPrivacySettingsView`
  (`iOS/Settings/HistoryPrivacySettingsView.swift`), which links to
  `ActivityHistoryView`, toggles activity/search recording, and exposes
  search/90-day/all-history clear actions (see `activity-history.md`).
- **`.widgets`**: pushes `WidgetSettingsView`
  (`iOS/Settings/WidgetSettingsView.swift`) for Home Screen & Lock
  Screen widget preferences and App Group sync diagnostics (see
  `widgets.md`).

## Settings living entirely outside this screen

Two storage tiers exist beyond `SettingsView`'s top-level rows:

- **`AppDefaults`** (`iOS/AppDefaults.swift`) backs everything listed
  above, plus some flags with no UI row at all (state like
  `articleWindowScrollY` — restoration bookkeeping, not a person-facing
  setting). It is split by feature where a feature has its own directory:
  the Reading Time and Reading Stats keys, properties, and mode enums
  (`TakeABreakMode`, `ReadingTimeIndicatorDisplayMode`) live in
  `iOS/ReadingTime/AppDefaults+ReadingTime.swift` and
  `iOS/ReadingStats/AppDefaults+ReadingStats.swift` as
  `extension AppDefaults` / `extension AppDefaults.Key` blocks. Everything
  else is still in `AppDefaults.swift`, now grouped with `// MARK:` banners
  (the `Key` struct, then the property groups: reader, toolbar, annotations,
  text replacement, timeline layout, state restoration). The
  `backupEligibleKeys` allowlist and `registerDefaults()` stay central and
  reference the moved keys by name, so a new key still needs an explicit
  decision in both places wherever its property lives. The Codable-in-
  `UserDefaults` helpers (`AppDefaults.decode`/`encode`) are internal, not
  private, so feature files can use them. To add a setting for a feature that
  has a directory, put its key and property in an `AppDefaults+<Feature>.swift`
  next to that feature rather than growing `AppDefaults.swift`.
- **`NectarAppGroupUserDefaults`**-backed preferences, living in
  `Modules/Account` rather than `AppDefaults` specifically so
  Account-module code (`AO3ChapterFetcher`, `AO3KudosManager`) can read
  them without depending on the iOS app target: `AO3PrefaceRefetchPreference`,
  `AO3KudosOnLikePreference`, `AmbrosiaAO3NetworkPreference`,
  `AmbrosiaTransferFormatPreference`. The three AO3-related ones are
  exposed via `AO3AccountSettingsView`, per above; `AmbrosiaTransferFormatPreference`
  has its own UI too, but on this screen rather than that one — the "Feed
  Transfer Format" row in `.feeds`, see above.

## Timeline Layout screen

`TimelineCustomizerView` (`iOS/Settings/TimelineCustomizerView.swift`, backed
by `TimelineCustomizerModel`) is a SwiftUI `Form` with a `Stepper` for Title &
Summary Lines (1–6, with a footer explaining it caps combined title and summary
lines), a segmented `Picker` for Tag Display, a `Toggle` for Show Stats, and
a synchronous live `MainTimelineCell` preview (`TimelinePreviewRepresentable`
hosting `TimelinePreviewContainerView`).

## Full Screen Reading screen

`FullScreenReadingView` (`iOS/Settings/FullScreenReadingView.swift`, backed
by `FullScreenReadingModel`) is a SwiftUI `Form`, pushed from Works's
"Full Screen Reading" row, grouping every setting that only does
anything once you're actually in fullscreen reading mode: two sections —
Gestures (enable full screen works, swipe back, paging swipe, long-press
context menu, work scrollbar picker) and a second section holding
Page Counter and Hide Notch in Full Screen. (Toolbars is accessed directly
from the main Works section.)

The Gestures section's Long-Press Context Menu switch
(`AppDefaults.articleFullscreenContextMenuEnabled`, default on) controls
whether `WebViewController.configureContextMenuInteraction()` attaches
Nectar's own `UIContextMenuInteraction` (prev/next article, read/star/
loved, next-unread, check-for-updates, Ignore This Work / Ignore Author for
an AO3 work, share) while fullscreen, or leaves
it detached so WKWebView's native long-press-to-select-text gesture is
reachable instead -- the two are mutually exclusive on a long-press, so
this is framed as a single on/off tradeoff rather than two separate
settings.

Hide Notch and Page Counter interact: `WebViewController` forces
notch-hiding whenever Page Counter is anything other than Off, independent
of Hide Notch's own stored `AppDefaults` value. Rather than let the Hide
Notch switch keep showing its raw stored state while silently disagreeing
with what's actually on screen, `updateHideNotchAvailability()` disables
the switch outright (fixing it to "on") whenever Page Counter is active —
the same disabled-control pattern `AO3AccountSettingsView` already uses
for "Check for Updates" when its own prerequisite toggle is off, rather
than an inline per-row reason label. The "why" lives in this section's
footer instead. Hide Notch's own `AppDefaults` value is never touched by
this — only what the switch displays and whether it's interactive.

## Toolbars screen

`ToolbarsCustomizerViewController` replaces the two formerly-separate
`ArticleToolbarCustomizerViewController` (top bar only) and
`BottomToolbarCustomizerViewController` (bottom bar only) screens with
one screen holding a `UISegmentedControl` (Top / Bottom) above a
3-section `UICollectionViewCompositionalLayout` list: Preview (0),
Functions (1), Overflow (2). Switching the segmented control sets
`activeBar: ToolbarBar` (`.top`/`.bottom`) and reloads the collection
view in place — no animation, since row counts themselves change
between bars (Overflow's candidate set depends on which functions are
inline on the active bar). A trailing `navigationItem.rightBarButtonItem`
"Reset" button resets whichever bar is active back to shipped defaults
(see "Reset" below).

The overflow-toggle row (Overflow section, item 0) greys out the same
way a Functions row does when flipping it on would push `slotsUsed()`
past `maxSlots(for:)` — it costs one slot once on (`slotsUsed(excluding:)`'s
`overflowCost`), so it's subject to the same cap the inline function rows
already visibly enforce.

The unification is driven by `ToolbarFunction`, a
`String`-rawValue `CaseIterable` enum (originally `theme`/`tableOfContents`/
`find`/`prevNext`/`lock`/`annotations`/`settings`/`checkForUpdates`/`read`/
`star`/`heart`/`nextUnread`/`action`, since extended with the scroll
functions, `readingTimeRemaining`, `readingStats`, `ignore` and `workInfo`; the enum
in `iOS/Settings/AppearancePreferences.swift` is the source of truth for the current list) that replaces the formerly-disjoint
`ArticleToolbarToggle` (top-only, first 8 cases) and `BottomToolbarToggle`
(bottom-only, last 5 cases). The `String` rawValue lets a person's chosen
per-bar display order persist as an array of stable identifiers
independent of the enum's declaration order (see "Reordering" below) —
renaming an existing case's rawValue after shipping would orphan it from
any already-persisted order array, the same way renaming a
`UserDefaults` key would. Every function has an independent
inline/overflow placement *per bar* — a function can be inline on
`.top`, inline on `.bottom`, in either bar's overflow menu, or off
entirely — rather than a function's identity implying which single bar
it could ever appear on. Each `(function, bar)` pair also has an
independent `UIBarButtonItem` instance in `ArticleViewController` (see
"Cross-bar duplicates are now fully supported" below), so placing the
same function inline on both bars at once renders correctly on both,
not just whichever bar happened to build its items last.

- **Preview**: `ToolbarPreviewView` (pure SwiftUI in `ToolbarsSettingsView.swift`,
  replacing the legacy `ToolbarPreviewCell` `UICollectionViewListCell` wrapper
  whose live `UINavigationBar`/`UIToolbar` triggered an iOS 26
  `ToolbarModel.ToolbarMetrics` observation feedback loop inside SwiftUI `Form`).
  Draws the exact same icons, order, and layout (right-aligned on `.top`,
  evenly spaced on `.bottom`) as `ArticleViewController.toolbarItems(for:overflowItem:)`
  / `displayOrder(for:)`, reading `AppDefaults.toolbarFunctionOrder(for:)`.
  When that bar's overflow switch (`AppDefaults.isToolbarOverflowMenuEnabled(on:)`)
  is on and at least one function is overflow-flagged there, `ToolbarPreviewView`
  adds a single command-glyph (⌘) item alongside the bar icons (at the
  leading edge on `.top` and trailing edge on `.bottom`).
- **Buttons grouped by placement**: `ToolbarsSettingsView` partitions
  `orderedFunctions` into **On Bar (`X of Y slots`)** (drag-to-reorder),
  **In Overflow Menu** (shown when Overflow Menu is enabled, drag-to-reorder),
  and **Available** (not reorderable, `.moveDisabled(true)`), with a placement
  menu (`Bar`, `Overflow`, `Off`) on each row. Reordering within **On Bar** or
  **In Overflow Menu** updates those items' relative slots inside
  `AppDefaults.toolbarFunctionOrder(for:)`.

(Legacy detail from the prior UIKit preview: on `.top` the overflow icon sits at the front because
  `UINavigationItem.rightBarButtonItems` renders index 0 closest to the
  trailing screen edge and each later element further left — the
  opposite of `UIToolbar.toolbarItems`, which lays its array out
  left-to-right as written. Appending on both bars, as this used to do,
  therefore put the overflow button screen-rightmost on `.bottom` but
  screen-leftmost of the button cluster on `.top`; inserting at index 0
  on `.top` only is what makes it screen-rightmost on both, matching
  `ArticleViewController`'s identical per-bar branch.
- **Functions (1)**: exactly one `ToolbarFunctionCell` per
  `ToolbarFunction.allCases` (one row per case), in this bar's persisted display
  order (`AppDefaults.toolbarFunctionOrder(for:)`), configured via
  `configure(function:bar:isOn:isEnabled:)` — no master-switch row in
  this section (that moved to Overflow, item 0, below). Rows support
  drag-to-reorder: `collectionView.dragInteractionEnabled = true`,
  `canMoveItemAt(_:)` restricted to this section, and
  `moveItemAt(_:to:)` reads the current order, moves the dragged
  function, and writes it back via
  `AppDefaults.setToolbarFunctionOrder(_:for:)` — no custom
  `UICollectionViewDragDelegate`/`DropDelegate` pair needed, since this
  is same-section reordering rather than the cross-container drop
  `MainFeedCollectionViewController+Drag.swift` handles for the
  sidebar's folders. Each row carries a trailing `.reorder()`
  `UICellAccessory` as its drag handle. All rows are independent and
  freely combinable up to a per-bar icon cap
  (`ToolbarsCustomizerViewController.maxSlots(for:)`: 4 on `.top`, 5 on
  `.bottom` — top's is one lower to leave room for the navigation back
  button, which shares the top `UINavigationBar`'s width but isn't
  itself a `ToolbarFunction`; `AppDefaults.toolbarFunctionSlotCost(_:)`
  counts Previous & Next Article as 2 slots, everything else 1). The cap
  always applies, including when that bar's overflow switch is on:
  overflow is additive (the ⌘ item renders alongside inline icons, not
  instead of them — see Preview above), so it occupies one slot in the
  same fixed-width cluster the cap protects (`slotsUsed(excluding:)`
  adds 1 when the overflow switch is on). A row already on stays
  interactive (so it can be turned back off); an off row past the cap
  becomes non-interactive, disabled (`capReached` in
  `collectionView(_:cellForItemAt:)`) — existing over-cap configurations
  aren't trimmed, they just can't add further icons. The section header
  shows a "`used`/`cap`" badge (`TimelineHeaderView.detailLabel`, added
  purely additively to that shared header type so the Timeline
  customizer screen's single-centered-label usage is untouched),
  colored `.systemRed` when `used > cap`. Flipping a switch here writes
  through `AppDefaults.setToolbarFunctionEnabled(_:on:_:)`, which also
  clears that same function's overflow flag on that same bar (mutual
  exclusion enforced at the model layer, not just by which rows this
  screen chooses to show).
- **Overflow (2)**: `ToolbarOverflowToggleCell` at item 0
  (`AppDefaults.isToolbarOverflowMenuEnabled(on:)`/
  `setToolbarOverflowMenuEnabled(on:_:)` for the active bar; the row
  shows the same command-glyph icon as the collapsed preview/real
  toolbar item, not a distinct icon of its own), followed by either one
  `ToolbarFunctionCell` per function not currently inline on the active
  bar (`functionOrder.filter { !isToolbarFunctionEnabled($0, on:
  activeBar) }`, rendered indented via
  `configure(overflowFunction:bar:isOn:isEnabled:)`), or, when that
  filtered set is empty (every function is already placed inline on
  this bar), a single `ToolbarOverflowEmptyStateCell` explaining there's
  nothing left to pick from. These candidate rows are now *always*
  rendered, not conditioned on the master switch's own state — passed
  `isEnabled: overflowSectionIsShown`, so they render visible-but-greyed
  (label/toggle both disabled) when the switch is off, rather than
  disappearing from the section entirely the way the pre-split single
  table did. `numberOfItemsInSection` for this section is therefore
  always `1 + max(overflowCandidates.count, 1)`, independent of the
  master switch's state. Flipping a membership switch writes through
  `setToolbarFunctionInOverflow(_:on:_:)`, which clears the inline flag
  symmetrically to the Functions-section invariant above. There's no
  row-tap handling on this screen — selection is driven entirely by each
  cell's own `UISwitch.valueChanged` target, not
  `didSelectItemAt`/`shouldSelectItemAt`.

All three sections reload on the generic
`UserDefaults.didChangeNotification` — the toggle setters don't post a
dedicated notification, and `ArticleViewController` itself already
relies on this same generic notification to repaint its real bars (see
`ArticleViewController.userDefaultsDidChange(_:)`), so this screen's
preview and the real reader deliberately stay on the same live-update
path rather than gaining a second, parallel one. This screen's own
`userDefaultsDidChange()` skips the `reloadData()` while
`collectionView.hasActiveDrag`/`hasActiveDrop` is true, so a
drag-reorder's own write to `AppDefaults` (which posts this same
notification) doesn't stomp the interactive move animation mid-gesture.

54 `Bool` properties on `AppDefaults`, one per (`ToolbarFunction`,
`ToolbarBar`, inline-or-overflow) triple, are the source of truth
`ArticleViewController.toolbarItems(for:)` /
`isToolbarFunctionInOverflow(_:on:)` read — see
`AppDefaults.toolbarFunctionKeys`, a private `[ToolbarFunction:
[ToolbarBar: (inline: String, overflow: String)]]` table, for the single
place that maps a (function, bar) pair onto its two on-disk key names,
rather than a 52-case hand-written switch. `isToolbarFunctionEnabled(_:on:)`/
`setToolbarFunctionEnabled(_:on:_:)` and
`isToolbarFunctionInOverflow(_:on:)`/`setToolbarFunctionInOverflow(_:on:_:)`
are the read/write dispatch pairs every call site (this screen's row
loop, the preview cell, `ArticleViewController`, the Settings summary
label) uses instead of a per-function switch of their own.

The former `ArticleToolbarToggle`/`BottomToolbarToggle` enums and their
eight/five backing `articleToolbarShowX`/`bottomToolbarShowX` `Bool`
properties, plus the single top-only `articleToolbarUseOverflowMenu`
`Bool`, are all still present on `AppDefaults` (read/write, backing the
same on-disk keys as before) but are no longer read by
`ArticleViewController` or this screen directly — they exist now only so
`AppDefaults.migrateUnifiedToolbarsIfNeeded()` (called once from
`AppDelegate`, *after* the pre-existing
`migrateArticleToolbarTogglesIfNeeded()` since it reads that migration's
own output properties rather than the raw legacy keys underneath them,
guarded by `Key.hasMigratedUnifiedToolbars`) can derive the unified
model's initial placement from whatever was already on disk: every
legacy top toggle that was on becomes that function placed inline on
`.top`; every legacy bottom toggle that was on becomes that function
placed inline on `.bottom`; nothing is placed on the *other* bar just
because cross-bar duplication is now possible — migration preserves
prior behavior exactly, it doesn't opt anyone into the new feature. The
legacy `articleToolbarUseOverflowMenu` Bool becomes
`toolbarTopUseOverflowMenu`; since the pre-unification switch had no
concept of *which* functions were "in" the collapsed menu (it collapsed
whatever was already enabled, with no separate per-function membership),
migration does not populate any function's overflow flag — an upgrader
who had it on keeps seeing the same functions the same way, until they
visit this screen and explicitly move something into overflow.
`toolbarBottomUseOverflowMenu` has no legacy counterpart at all (the
bottom bar never had an overflow concept before unification) and stays
at its registered-default `false`.

Current migration (verified against `AppDefaults+Toolbars.swift`): the live
source of truth is `toolbarTopConfiguration`/`toolbarBottomConfiguration`
(JSON `ToolbarBarConfiguration`, read by `toolbarConfiguration(for:)`).
`migrateLegacyToolbarConfigurationIfNeeded(isFirstRun:)` builds them once from
the legacy per-function Bool keys, overflow flags and function order, guarded
by `Key.toolbarConfigurationMigratedV1`. `AppDelegate.application(_:didFinishLaunchingWithOptions:)`
calls it right after reading `isFirstRun`, before any scene reads a toolbar
configuration. `isFirstRun` is a stored value fixed when `AppDefaults.shared`
is created, so the call does not race the `firstRunDate` write. On a first run
or with no legacy key on disk it writes only the migrated flag. The paragraphs
above that name `migrateUnifiedToolbarsIfNeeded()`, `hasMigratedUnifiedToolbars`
and the per-function Bools as the source of truth predate this model and no
longer match the code.

The Toolbars row's detail label (`updateToolbarsModeLabel()`, on
`FullScreenReadingViewController`) shows "Off" when no function is
inline on either bar, or "N Shown" for the count of distinct functions
inline on `.top` and/or `.bottom` (a function placed on both bars counts
once). This replaces the two separate pre-unification per-bar labels
(`updateArticleTopToolbarModeLabel()`/`updateArticleBottomToolbarModeLabel()`)
now that one row covers both bars.

### Cross-bar duplicates are now fully supported

Placing the same `ToolbarFunction` inline on both `.top` and `.bottom`
at once is fully supported end to end — this is no longer a
settings-screen-only state that the real toolbars could only partially
honor. `ArticleViewController` gives every `(function, bar)` pair its
own `UIBarButtonItem` instance (`barButtonItemInstances(for:on:)`,
alongside the six `@IBOutlet`-backed items retained for their
storyboard-only `userDefinedRuntimeAttributes`/action wiring), so a
`UIBarButtonItem` never has to sit in both
`navigationItem.rightBarButtonItems` and `toolbarItems` simultaneously
the way the pre-fix single-shared-instance model required. Anywhere a
mutation (image, `accLabelText`, `isEnabled`) needs to stay in sync
across whichever bar(s) currently show a function —
`updateUI()`, `toggleLoved(_:)`, `toggleGesturesLocked(_:)` — sweeps
`allBarButtonItemInstances(for:)`, which deduplicates the functions
whose top/bottom instance is actually the same object. `.prevNext`'s
two per-bar instances have independent `isEnabled` state
(`coordinator.isPrevArticleAvailable`/`isNextArticleAvailable` aren't
the same value), so `allPrevArticleBarButtonItems`/
`allNextArticleBarButtonItems` pick out just the prev- or just the
next-labeled item per bar rather than sweeping the whole pair together.
`showActivityDialog(_:)` anchors the share popover to whichever
`UIBarButtonItem` was actually tapped (`sender as? UIBarButtonItem`),
since `.action` can now be showing on either bar or both and only
`sender` reliably identifies which one the person touched.
`applyBottomToolbarStyle()` styles whatever `bottomToolbarItems()`
currently returns rather than a hardcoded native-bottom-function list,
so it no longer misses a non-native function placed on `.bottom` or
tints the wrong bar's instance for a function placed on both.

### Reordering

Display order is now persisted per bar, not hardcoded.
`AppDefaults.toolbarFunctionOrder(for:)`/`setToolbarFunctionOrder(_:for:)`
back two `[String]` keys (`toolbarTopFunctionOrder`/
`toolbarBottomFunctionOrder`, an array of `ToolbarFunction.rawValue`),
registered in `registerDefaults()` from
`AppDefaults.defaultToolbarFunctionOrder(for:)` — `[theme,
tableOfContents, find, prevNext, lock, annotations, settings,
checkForUpdates]` on `.top`, `[read, star, heart, nextUnread, action]`
on `.bottom`, each followed by any remaining case not in that native
list — so a fresh install's rendering is unchanged from before this key
existed. `toolbarFunctionOrder(for:)` decodes the stored rawValue array
back into `ToolbarFunction`, silently dropping any string that no
longer maps to a case, and appends (in `defaultToolbarFunctionOrder(for:)`
order) any `ToolbarFunction` missing from the stored array — covering a
case added after someone already saved a custom order, and a first run
before `registerDefaults()` has populated the key.
`ArticleViewController.displayOrder(for:)`, `ToolbarPreviewCell.configure(bar:)`,
and this screen's Functions-section row lookup all call this one
property now, replacing what were three independent hardcoded-array
copies (two of which had already drifted into separate literals with no
shared source) with a single source of truth. Reorder handles
(`.reorder()` `UICellAccessory`) exist only on the Functions section —
the Overflow section's candidate list has no rendering-order meaning of
its own, since the overflow *menu* itself is built by filtering the
Functions section's order down to overflow-flagged functions, so
reordering Functions already reorders the overflow menu for free.

The drag itself is driven by `UICollectionViewDragDelegate`/`DropDelegate`
(`ToolbarsCustomizerViewController+Drag.swift`/`+Drop.swift`), not the
older long-press `installsStandardGestureForInteractiveMovement` system
— a `.reorder()` accessory is a handle for the former, and only starts a
drag once `itemsForBeginning` hands back a `UIDragItem`;
`collectionView.dragInteractionEnabled = true` on its own, with no drag
delegate, never begins a drag at all. An earlier version of this screen
set `dragInteractionEnabled` without implementing either delegate and
relied on the data source's `canMoveItemAt`/`moveItemAt` instead, which
belongs to the long-press-only system `dragInteractionEnabled`
supersedes rather than composes with — those two overrides were dead
code (never called), and reordering silently did not work as a result.
`+Drop.swift`'s `performDropWith` now writes the reordered array through
`AppDefaults.setToolbarFunctionOrder(_:for:)` directly and drives the
visual move via `performBatchUpdates`, rather than relying on
`moveItemAt` to do either. It also refreshes the Preview cell directly
(`ToolbarPreviewCell.configure(bar:)` on whatever cell is currently
visible at Preview's index path) rather than counting on the generic
`UserDefaults.didChangeNotification` reload to do it: that notification
fires while `hasActiveDrop` is still true (the drop's own animation
hasn't finished), which `userDefaultsDidChange()` deliberately ignores
to avoid stomping the drop, and `performDropWith`'s own
`performBatchUpdates` only touches the two reindexed Functions rows —
so without this explicit refresh the Preview section silently held the
pre-drop order until some unrelated reload happened to touch it later.

### Reset

A trailing "Reset" button, scoped to whichever bar the segmented control
currently has active — this screen already frames everything
per-`activeBar`, so "Reset" reads as "reset the bar I'm looking at," not
both at once.

Shipped defaults (`AppDefaults.registerDefaults()`):
- **Top bar (4 of 4 slots):** `workInfo`, `tableOfContents`, `lock` inline (3 slots) plus `toolbarTopUseOverflowMenu = true` (1 slot) with `theme`, `find`, `checkForUpdates`, `annotations`, `ignore`, `readingStats`, `scrollBack`, `scrollToTop`, `scrollToBottom`, and `settings` in the overflow menu.
- **Bottom bar (4 of 5 slots):** `read`, `star`, `heart`, `action` inline (`nextUnread` hidden by default), `toolbarBottomUseOverflowMenu = false`.
`AppDefaults.resetToolbarDefaults(for:)` removes (not overwrites) that
bar's on-disk keys — every `toolbarFunctionKeys[fn][bar]` inline/overflow
pair for all 13 functions, that bar's `toolbarTopUseOverflowMenu`/
`toolbarBottomUseOverflowMenu` key, and that bar's
`toolbarTopFunctionOrder`/`toolbarBottomFunctionOrder` key — so the
default only has to be correct in `registerDefaults()` (placement/overflow)
and `defaultToolbarFunctionOrder(for:)` (order), not duplicated a third
time. `UserDefaults.removeObject(forKey:)` posts
`.didChangeNotification` on `.standard`, so this screen's existing
generic-notification reload picks the reset up with no additional
wiring.


## Tag Blocklist (`TagBlocklistView`)

`TagBlocklistView` (`iOS/Settings/TagBlacklistView.swift`) is a SwiftUI `List`
pushed from the **Tag Blocklist** row inside the `.articles` (Reader) section.
It is backed by the local account's `TagIgnoreEvaluator` and
`ArticlesDatabase` `ignoreRules`, `hiddenArticles`, and `allowlistRules` tables.

### Summary section

- **Hidden Works** — a tappable `Button` showing the current hidden-works
  count. Tapping it dismisses Settings and opens a "Hidden Works" smart-feed
  timeline (`HiddenArticlesFeedDelegate`) via
  `SceneCoordinator.showHiddenWorksTimeline()`. The feed lists every article
  currently in `hiddenArticles`, so users can inspect what the blocklist is
  hiding.
- **Keep Works You’ve Interacted with Visible** — a `Toggle`
  backed by `Account.keepProtectedWorksVisible` (stored in `UserDefaults`
  under `tagBlacklistKeepProtectedWorksVisible`, propagated via
  `.TagIgnoreRulesDidChange`). When `true`, works with any of
  those four protection conditions are excluded from `hiddenArticles`
  regardless of matching ignore rules. When `false` (default), all matching
  works are hidden without exception. The confirmation impact count follows
  this setting, so protected matches are omitted when the toggle is enabled.
- **Clear All** — clears both ignore rules and all Crossover Allowlist rules,
  then rebuilds the `hiddenArticles` table.

### Categories section

Shows one `NavigationLink` per tag category (fandom, relationship, character,
freeform, rating, warning, category, author, and `.title` "Title Keywords" for
case-insensitive title substring rules such as `podfic` or `[art]`). The `.work` kind is excluded from this section —
individually-ignored works appear instead in the **Ignored Works** section.
Each link pushes `TagBlocklistPickerView` in ignore mode.

### Crossover Allowlist section ("Crossover Allowlist")

Shows one `NavigationLink` per allowlistable category (fandom, relationship,
character, freeform, author). Each link pushes `TagBlocklistPickerView` in
allowlist mode (`isAllowlist = true`). Works matching *any* allowlist rule are
removed from `hiddenArticles` when hidden by a tag rule, allowing specific
crossover fandoms to stay visible while blocking the general tag. Explicit
per-work ignore rules remain effective.

Chips for already-allowlisted tags appear in green; "Load More" appears in the
picker when suggestions hit the current `suggestionLimit` (increments by 60).

### Ignored Works section

A `NavigationLink` to `IgnoredWorksListView`, which shows all `.work`-kind
ignore rules (individually-ignored works) in a `.searchable` list. Each row
shows the work's title and can be swiped to delete the ignore rule.

### Persistence

- Ignore rules: `ignoreRules` table, `TagIgnoreEvaluator.ignoreRules` /
  `ArticlesDatabase.fetchTagIgnoreRulesAsync`.
- Allowlist rules: `allowlistRules` table, `TagIgnoreEvaluator.addAllowlistRule`
  / `ArticlesDatabase.addTagAllowlistRuleAsync` etc.
- Protected-works toggle: `UserDefaults` key
  `tagBlacklistKeepProtectedWorksVisible`,
  readable via `Account.keepProtectedWorksVisible`.
- Rebuilding hidden articles: `TagIgnoreEvaluator.rebuildAllHiddenArticles(in:)`
  runs in-process; a `.TagIgnoreRulesDidChange` notification triggers timeline
  reload.


## Recent Updates (Plans 1 & 3)
- `AO3AccountSettingsView` uses an inline `HStack` for the "Signed In" status value so SwiftUI `Form` does not inflate row height.
- Toolbar customization uses `ToolbarBarConfiguration` (`toolbarTopConfiguration`, `toolbarBottomConfiguration`) and `.toolbarConfigurationDidChange`, replacing the 84 legacy keys and unfiltered `UserDefaults.didChangeNotification` observers.
- `AppDefaults` adds `folderCustomIcons` (backup-eligible) and `lastImportManualShelfFeedID`.

## Library Stats & Storage — Full-Text Search Index (`AccountStatsView`)

- **Full-Text Search Index** section sits above **Storage Breakdown** with the **Index Work Body Text** toggle (`FullTextSearchPreference.isEnabled`, disabled while `DatabaseMaintenanceCoordinator.shared.isMaintenanceInProgress`).
- Turning FTS off prompts with **Remove & Compact** (`vacuum: true`), **Remove Without Compacting** (`vacuum: false`, leaving freed pages visible in the existing **Vacuum Databases** flow), and **Cancel**. Insufficient free space for compaction surfaces an alert with required vs. available bytes and a **Remove Without Compacting** fallback.
- Turning FTS on runs inside `DatabaseMaintenanceCoordinator` (`.ftsRebuild`) with an inline `ProgressView`, **Pause**, and **Resume Indexing** controls.
- **Storage Breakdown** displays an approximate `"Full-Text Search Index"` row (`about <size>`) when FTS is enabled and labels the remaining catch-all row `"Metadata & Other DBs"`.
- Settings search (`SettingsSearchIndex`) maps `"full-text"`, `"fts"`, and `"search index"` to **Library Stats & Storage**.
