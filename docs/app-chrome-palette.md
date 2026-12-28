# App chrome color pipeline (Accent Color / Surface Palette / OKLCH)

> **OKLCH appearance system (current):** The Settings UI consolidates the
> legacy `AccentColorSettingsView` and `ColorPaletteSettingsView` into
> `AppearanceSettingsView` + `OKLCHColorWheelView`, backed by
> `Modules/AppChrome/Sources/AppChrome/OKLCHColorEngine.swift`. Live surface
> tokens in `Assets.Colors` (`barBackground`, `vibrantText`,
> `navigationBarBackground`, `navigationBarTint`, `fullScreenBackground`,
> `settingsCellBackground`, `listBackground`) and bar tinting in
> `SurfacePaletteNavigationBarAware` are gated on
> `AppDefaults.shared.hasCustomOKLCHSurface` (driven by `surfaceSeedHue` and
> `surfaceTintStrength`), with `accentMode` (`.harmony` / `.custom`),
> `accentHarmony`, and `customAccentHex` selecting WCAG-adapted accents.
> Badge colors add `BadgePillStyle` (`.solid` / `.translucent` / `.outline`),
> `BadgeColorPalette.editorial` (raw value `6`) and `.harmony` (raw value `7`),
> and `OKLCHBadgeResolver` (used by `MainTimelineCell`, `AO3WorkInfoSheet`,
> `BadgeColorTable`, and `WidgetSnapshotWriter`). The one-time migration flag
> `AppDefaults.Key.didMigrateOKLCHAppearance` is excluded from backups.
> The sections below preserve the underlying `SurfacePalette` / `ToolbarStyle`
> mechanics that remain relevant.

How native UIKit chrome (icons, bars, list/settings backgrounds) gets
tinted, independent of the article-reader theme pipeline documented in
`article-color-pipeline.md` — a "Slate" surface palette and a light
article theme can legitimately show different chrome colors at the same
time, that's intended, not a bug to reconcile.

- **Accent Color** (`Assets.Colors.primaryAccent`/`.secondaryAccent`) tints
  icons and progress indicators.
- **Surface Palette** (`SurfacePalette`, `AppDefaults.shared.surfaceTint`)
  tints chrome surface backgrounds as a coordinated set. The Swift type is
  `SurfacePalette`; the `AppDefaults` property, `UserDefaults` key, and
  notification name are still spelled `surfaceTint`/`.surfaceTintDidChange`
  — that's a deliberate leftover from before the type was renamed from
  `SurfaceTint`, kept to avoid a defaults migration, not an inconsistency to
  "fix." `.default` falls back to the existing asset-catalog colorset value
  for each field, same contract `AccentColor.default` uses. Five cases ship
  today: `.default`, `.slate`, `.sepia`, `.forest`, `.berry`.
- **Toolbar Style is a separate, three-way choice layered on top of Surface
  Palette** — see the dedicated section below (`ToolbarStyle`). A
  non-default Surface Palette does not, by itself, guarantee a tinted top
  nav bar or bottom toolbar; check that setting too before assuming the
  palette alone controls it.

## SurfacePalette.HexSet: one struct, two appearances, eight fields

Each non-default `SurfacePalette` case supplies a `lightHexSet` and a
`darkHexSet` (both `nil` for `.default`), each a complete `HexSet` of eight
hex-string fields. Every field has a matching `Assets.Colors` accessor that
takes an explicit `UITraitCollection` and branches light/dark off
`traitCollection.userInterfaceStyle`, falling back to the pre-existing
asset-catalog colorset of the same base name when the resolved hex is `nil`
(the `.default` case) or fails to parse:

| `HexSet` field | `Assets.Colors` accessor | Used for |
| --- | --- | --- |
| `barBackground` | `barBackground(for:)` | `ArticleSearchBar`'s bar fill |
| `vibrantText` | `vibrantText(for:)` | Text drawn on top of a tinted bar/surface |
| `fullScreenBackground` | `fullScreenBackground(for:)` | Full-screen transition backdrop (`ImageTransition`) |
| `navigationBarBackground` | — (consumed directly by `SurfacePaletteNavigationBarAware`) | `UINavigationBarAppearance.backgroundColor` |
| `navigationBarTint` | — (consumed directly by `SurfacePaletteNavigationBarAware`) | Nav bar title/back-button/large-title tint |
| `settingsBackground` | `settingsBackground(for:)` | Backdrop behind settings/list table and collection views |
| `settingsCellBackground` | `settingsCellBackground(for:)` | Individual cell fill *inside* that backdrop |
| `listBackground` | `listBackground(for:)` | Feed list + timeline container backdrop |

`navigationBarBackground`/`navigationBarTint` are only actually applied
when `AppDefaults.shared.toolbarStyle == .tinted` — see below; the other
six fields are unconditional. The same two fields are also reused, as-is,
for the bottom `UIToolbar`'s fill/tint under `.tinted` — see "The bottom
`UIToolbar`" below.

The `settingsBackground`/`settingsCellBackground` pair (and the
`listBackground`/`settingsCellBackground` pair) exist specifically so a
palette can keep a **container** and the **cells drawn on top of it**
visually distinct — the cell color is always the lighter, more-legible one
of the pair in both appearances, e.g. Slate dark's `listBackground` is
`#16191E` against a `settingsCellBackground` of `#262B33`. Any new
card/cell/row that sits on top of a `listBackground` or `settingsBackground`
surface should read `settingsCellBackground`, not re-use the container's
own color — using the same color for both makes the row visually disappear
into its container instead of standing out, and reads as broken (not merely
flat) once a non-default palette is active. `MainTimelineCell` establishes
this pattern for timeline cards; `MainFeedCollectionViewCell`/
`MainFeedCollectionViewFolderCell` follow it for feed-list rows.

## Live-update pipeline shape

Setting `AppDefaults.shared.accentColor`/`.surfaceTint` posts
`.accentColorDidChange`/`.surfaceTintDidChange` **synchronously** (the
setter calls `NotificationCenter.default.post` directly, on the same
thread, before the setter returns), an observer forces a repaint, and the
repaint reads `Assets.Colors.*` fresh — these are deliberately non-cached,
live per-read properties, not resolved once and stored. Setting
`AppDefaults.shared.toolbarStyle` also posts `.surfaceTintDidChange` (not a
separate notification — see below), so it reuses the exact same observer
list and synchronous-post behavior as a Surface Palette change. Unlike
Accent Color/Surface Palette, though, `toolbarStyle`'s `.blend` state also
depends on the current article theme and any per-theme override, neither
of which `.surfaceTintDidChange`/`.accentColorDidChange` cover — see
"Live-update for `.blend`" below.

The synchronous-post detail matters for any screen that changes the
palette from inside a `UITableViewDelegate`/`UICollectionViewDelegate`
selection callback (`didSelectRowAt:`, etc.): setting
`AppDefaults.shared.surfaceTint` there re-enters the same view controller's
own `.surfaceTintDidChange` observer *before* `didSelectRowAt:` reaches any
code after the assignment. If that observer and the selection handler's own
follow-up code both call `reloadSections`/`reloadData` on the section
containing the just-tapped row, UIKit's post-selection bookkeeping
(restoring the checkmark/highlight after the delegate call returns) can run
against a section that was torn down and rebuilt twice underneath it,
leaving the checkmark on the previously-selected row instead of the one
just tapped. `ColorPaletteTableViewController` and
`AccentColorTableViewController` both guard against this the same way: a
`isHandling*Selection` flag suppresses the notification-driven reload while
the selection handler's own (single, combined) `reloadSections` call is in
flight, so the row's own section is only ever rebuilt once per tap. Any new
screen that both listens for `.surfaceTintDidChange`/`.accentColorDidChange`
*and* changes that same default from its own selection handling needs the
same guard, not just a same-section double-reload "coincidentally working."

Current observer list for each notification, kept here explicitly so the
next person adding a Surface-Palette-consuming view knows to add an
observer too:

**Accent Color** (`.accentColorDidChange`): `SceneDelegate`,
`MainFeedCollectionViewController`, `MainTimelineModernViewController`,
`AccentColorTableViewController`, `ArticleViewController` (repaints both its
nav bar and bottom toolbar via `applyToolbarStyle()` — added along with its
`.surfaceTintDidChange` observer below; previously this screen relied only
on the generic, non-synchronous `UserDefaults.didChangeNotification`, which
produced stale top-nav-bar colors on a live in-app palette switch, fixed
only by a full `viewDidLoad` re-run from exiting and re-entering the
article).

**Surface Palette** (`.surfaceTintDidChange`): `ArticleSearchBar`, which
bakes `barBackground` into a `CGColor` once in `didMoveToSuperview()` and so
needs its own observer to repaint on a live change (added as part of the
same fix that gave the article pipeline (`article-color-pipeline.md`) its
own live-invalidation hook — same underlying shape, "new machinery added
without the free live-update behavior a dynamic system color would have
given it"); `MainFeedCollectionViewController`, which repaints
`listBackground` and reloads the collection view so each row's
`settingsCellBackground` fill gets recomputed; `MainTimelineModernViewController`,
same reasoning; `ColorPaletteTableViewController`, `AccentColorTableViewController`,
and `SettingsBackgroundPalette`/`SurfacePaletteAware` (SwiftUI-facing), which
repaint the Settings screens' own `settingsBackground`/
`settingsCellBackground` fills; `SettingsHostingController` / `SettingsView`;
`TimelineCustomizerCollectionViewController`,
and `ArticleToolbarCustomizerViewController` (each repainting its own
`paletteBackgroundView`/collection background, same reasoning as the other
Settings screens above); `ArticleViewController`,
which repaints both its nav bar and bottom toolbar the same way the two
screens above do (`toolbarStyle`'s setter reuses this exact notification,
not a dedicated one — see below). `Vibrant*` views
(`VibrantLabel`/`VibrantButton`/`VibrantTableViewCell`) deliberately don't
observe it, since they already re-read `.vibrantText` on every
highlight/selection state toggle, which happens far more often than a
Surface Palette change — the staleness window is bounded by the next
interaction, not indefinite the way `ArticleSearchBar`'s baked `CGColor`
was. `ImageTransition` deliberately doesn't observe it either, since it
reads `.fullScreenBackground` fresh at the start of each transition, which
is already "live" for practical purposes.

**Live-update for `.blend`:** `toolbarStyle == .blend` sources its color
from `ArticleResolvedColors.current(isDark:)` — the current article theme
plus any per-theme override — inputs the `.surfaceTintDidChange`/
`.accentColorDidChange`/trait-change observers above don't cover.
`ArticleViewController` additionally observes
`.CurrentArticleThemeDidChangeNotification` (fires when the selected
`.nnwtheme` changes) and `.articleThemeOverridesDidChange` (fires when a
per-theme/override background color changes in Settings), both calling
`applyToolbarStyle()`, so switching themes or editing an override color
with an article already open repaints `.blend`'s toolbar color immediately
instead of leaving it stale until the article is re-entered.
`MainFeedCollectionViewController`/`MainTimelineModernViewController` don't
observe either notification — they have no article/theme concept and don't
support `.blend` at all (see "Toolbar Style" below), so there's nothing on
those screens for these notifications to invalidate.

**Live repaint audit (code reading; not confirmed on a device).** The earlier theory, that
one adopting screen lacks an observer, is not supported by the code. All three adopting screens
observe `.surfaceTintDidChange` and call `applySurfacePaletteNavigationBarAppearance()`
(Article through `applyToolbarStyle()`), and all three repaint on a live appearance change through
`registerForTraitChanges`. Accent Color changes do not affect the palette nav bar paths (tinted
reads `surfaceTint`, blend reads article colors); the screens re-tint their own controls in
`accentColorDidChange`. `applyOpaqueNavigationBarAppearance` assigns the standard, compact and
scroll-edge appearances and tints the bar button items that exist at the time of the call, so one
code-level risk remains: bar button items assigned after an apply do not receive the explicit tint
until the next apply.

**Device matrix still open.** For each screen (Feed, Timeline, Article) and each toolbar style
(System, Tinted, Blend), change Surface Palette once at scroll top and once mid-scroll; on Article
only, also change the article theme with the article open; toggle appearance with each screen open.
Pass: the top bar and, on Article, the bottom toolbar repaint immediately, including bar button icon
colors, with no re-entry needed. Then trigger a state that swaps bar items on each screen (for
example the filter or activity button on Feed and Timeline) and confirm their tint matches. If it
fails, suspect the late-assigned bar items first, then scroll-edge appearance caching.

`SurfacePalette.HexSet` originally also carried `controlBackground` and
`sectionHeader` fields; both were removed (along with the corresponding
`Assets.Colors` properties) once grep confirmed zero non-definition call
sites for either — dead fields from early in Surface Palette's design, never
wired to an actual consumer. If a future engineer finds this file compared
against an old planning doc and wonders why `HexSet` looks incomplete,
that's why.

## Toolbar Style: `ToolbarStyle`

Whether `SurfacePaletteNavigationBarAware` screens apply any of the
palette's or the article's colors at all — and, on `ArticleViewController`,
whether its bottom `UIToolbar` does too — is controlled by
`AppDefaults.shared.toolbarStyle` (`ToolbarStyle`, `Key.toolbarStyle`,
default `.system`), picked via a three-row checkmark section in
`ColorPaletteTableViewController` (the same screen as the Surface Palette
picker). This is a separate concern from *which* palette is active, and
from the article theme:

- **`.system`** (the fresh-install default): every `SurfacePaletteNavigationBarAware`
  screen calls `resetToSystemNavigationBarAppearance()` — clears
  `standardAppearance`/`compactAppearance`/`scrollEdgeAppearance` and any
  explicit tint colors back to `nil`, so the nav bar falls back to the
  normal system cascade/dynamic color regardless of which Surface Palette
  is selected. This is deliberately the same reset path used for the
  `.default` palette case, not a second copy of similar logic. See "The
  scroll-edge/standard split" below for the one place this isn't simply
  "everything nil."
- **`.tinted`**: the normal tinted-appearance path runs, reading
  `navigationBarBackground`/`navigationBarTint` from the active palette's
  `HexSet` as described in the table above.
- **`.blend`**: a new path, only meaningful on a screen with an actual
  article on it (see "supportsBlendToolbarStyle" below) — fills the bar
  with the article's own resolved background/text color
  (`ArticleResolvedColors.current(isDark:)`, "Live-update for `.blend`"
  above) instead of a palette hex. Palette-independent: switching Surface
  Palette while `.blend` is active doesn't change the bar at all.

`ToolbarStyle`'s internal case names (`system`/`blend`/`tinted`) don't
match their UI labels ("Default"/"Blend"/"Tinted") verbatim — `system` is
used instead of `default` only because `default` collides with Swift's
`switch`/`case` keyword.

Setting `toolbarStyle` posts `.surfaceTintDidChange` (not a dedicated
notification), so it's picked up by the exact same observer list as an
ordinary Surface Palette change, listed above.

**One-time migration on existing installs:**
`AppDefaults.migrateToolbarStyleDefaultIfNeeded()`, called once from
`AppDelegate` at launch after `registerDefaults()`, exists because shipping
`toolbarStyle`'s `.system` default would otherwise silently strip the
tinted top bar from anyone who'd already turned the old
`useTintedNavigationBar` switch on (or who predates that switch but had
already chosen a non-`.default` Surface Palette) — that would read as a
regression, not a new opt-in. The migration is gated by its own one-shot
flag (`Key.hasMigratedToolbarStyleDefault`, distinct from the older,
now-unused `Key.hasMigratedNavigationBarTintingDefault`) and, the first
time it runs, sets `toolbarStyle = .tinted` if either the legacy
`useTintedNavigationBar` Bool key reads `true` or the person's current
`surfaceTint != .default`; a fresh install with neither legacy signal gets
the new `.system` default untouched. `useTintedNavigationBar` itself is no
longer backed by a live property — the key is renamed rather than reused
under a new type, since a `Bool` and a `String` sharing one
`UserDefaults` key would crash or silently fail to decode depending on
read order — but the raw key is still read directly here for upgraders.
The migration writes `Key.toolbarStyle` directly via `AppDefaults.store`
rather than through the `toolbarStyle` property setter, specifically to
avoid posting `.surfaceTintDidChange` to a view hierarchy that doesn't
exist yet this early in launch.

## Nav bar appearance: `SurfacePaletteNavigationBarAware`

`ArticleViewController`, `MainFeedCollectionViewController`, and
`MainTimelineModernViewController` all adopt
`SurfacePaletteNavigationBarAware` (`Shared/Extensions/`) and call
`applySurfacePaletteNavigationBarAppearance()` once from `viewDidLoad()`
and again from their own `.surfaceTintDidChange`/trait-change handlers
(`ArticleViewController` calls it, alongside its own bottom-toolbar
equivalent, via a combined `applyToolbarStyle()` — see "The bottom
`UIToolbar`" below). Under `.tinted`, the shared method builds an opaque
`standardAppearance`/`compactAppearance` from
`navigationBarBackground`/`navigationBarTint` (the bar once a large title
has collapsed, or in compact height), but branches on a protocol property,
`wantsTransparentScrollEdgeAppearance` (default `false`), for
`scrollEdgeAppearance` — the bar shown at the *top* of the content, before
any scrolling:

- `ArticleViewController` leaves it `false`: there's no card/list content
  behind the bar for it to blend with, so it wants the same opaque fill in
  every scroll state.
- `MainFeedCollectionViewController` and `MainTimelineModernViewController`
  override it to `true`: both sit on top of a scrolling list of cards/rows,
  and want the system's normal large-title behavior where the bar is
  transparent at the top and only opaque once content has scrolled
  underneath it, so the bar matches whatever's drawn there (the transparent
  sidebar "glass," or a timeline card's own `settingsCellBackground`,
  visible through it) instead of imposing a flat `navigationBarBackground`
  fill that reads as a mismatched strip at the top of the screen.

This split exists because `applySurfacePaletteNavigationBarAppearance()`
was extracted from `ArticleViewController`'s own (correct, always-opaque)
implementation and reused as-is by the other two screens; unconditionally
setting `scrollEdgeAppearance` to the same opaque `appearance` object as
`standardAppearance` regressed both of their previously-transparent top
edges. Any *future* screen adopting this protocol should think about which
side of that split it's on before assuming the default (`false`, opaque) is
correct — the wrong choice is silent (nothing crashes) and only shows up as
a color mismatch at the very top of the content.

**The scroll-edge/standard split, and the `.system`-state bugfix it
needed:** `resetToSystemNavigationBarAppearance()` (the `.system` path)
also branches on `wantsTransparentScrollEdgeAppearance`, mirroring the
`.tinted`/`.blend` paths' own split, rather than unconditionally nil-ing
`standardAppearance`/`compactAppearance`/`scrollEdgeAppearance` the way it
used to. The old unconditional-nil version had a real bug on
`ArticleViewController`: nil-ing `scrollEdgeAppearance` falls through to
`UINavigationBar`'s own OS default, which since iOS 15 is fully
*transparent* at scroll-offset-zero — exactly the state an article opens
into — distinct from `standardAppearance`'s opaque-blur OS default.
`ArticleViewController` wants a permanently opaque bar in every scroll
state (it has no card/list content behind the bar to blend with, the same
reasoning that gives it `wantsTransparentScrollEdgeAppearance == false`),
so this reset path now rebuilds the same opaque baseline
`configureWithDefaultBackground()` appearance for adopters with that
property `false`, and only nils everything for adopters (`MainFeed`/
`MainTimeline`) that actually want the transparent-until-scrolled system
look. `UIToolbar` has no standard/scroll-edge split, so this specific
failure mode doesn't have a toolbar equivalent — see "The bottom
`UIToolbar`" below for how its own `.system` state is defined instead.

**`supportsBlendToolbarStyle`:** a second protocol property (default
`false`) scoping `.blend` to screens that actually have an article to
blend with. `ArticleViewController` overrides it to `true`;
`MainFeedCollectionViewController`/`MainTimelineModernViewController` don't
override it, so `toolbarStyle == .blend` on those two screens falls back
to the same `.system` reset described above rather than painting from
`ArticleResolvedColors.current(isDark:)` — which would otherwise read a
color describing whichever article happened to be open elsewhere (or was
last open), not anything meaningfully tied to the feed list or timeline
itself. `.tinted` has no equivalent restriction and applies to all three
screens, matching its behavior from before `toolbarStyle` existed.

**`SurfacePalettePreviewCell`** (`iOS/Settings/SurfacePalettePreviewCell.swift`):
a live-rendered preview of the currently-selected `SurfacePalette`, built
in code rather than a storyboard prototype cell, registered and reloaded
by `ColorPaletteTableViewController` on the palette-change notification.
Reads `Assets.Colors.barBackground(for:)`/`vibrantText(for:)`/
`fullScreenBackground(for:)`/`settingsBackground(for:)`/
`settingsCellBackground(for:)`/`listBackground(for:)` directly rather
than re-deriving hex values from `AppDefaults.shared.surfaceTint` itself,
since those accessors already encode the fallback contract (`.default`
→ asset catalog) the preview needs.

## The bottom `UIToolbar`

`ArticleViewController`'s bottom toolbar (`navigationController?.toolbar`,
shown/hidden via `setToolbarHidden(_:animated:)`) had no appearance
customization at all before `toolbarStyle` — it only ever set
`toolbarItems` (the buttons). `SurfacePaletteNavigationBarAware` has no
bottom-toolbar equivalent (`MainFeedCollectionViewController`/
`MainTimelineModernViewController` don't have a bottom toolbar), so this is
new code on `ArticleViewController` itself, not an extension of the shared
protocol: `applyToolbarStyle()` calls both
`applySurfacePaletteNavigationBarAppearance()` (nav bar) and
`applyBottomToolbarStyle()` (this toolbar) together, from every place
either one used to be called alone, so the two bars can't drift out of
sync with each other. `UIToolbar` has no standard/scroll-edge split the
way `UINavigationBar` does — only `standardAppearance`/`compactAppearance`
to set, mirroring the nav bar's `.tinted`/`.blend` handling exactly (same
`navigationBarBackground`/`navigationBarTint` fields for `.tinted`, same
`ArticleResolvedColors.current(isDark:)` call — not a second one — for
`.blend`, so the two bars can never disagree on the article's resolved
color). Its `.system` state resets `compactAppearance` to `nil` (an
optional property, same as the nav bar's own reset) but reassigns
`standardAppearance` a fresh `UIToolbarAppearance()` rather than `nil`:
unlike `UINavigationItem.standardAppearance`, `UIToolbar.standardAppearance`
is **not optional** — `nil` doesn't type-check there at all, not a style
choice. A fresh, unconfigured `UIToolbarAppearance()` is that property's
own implicit default value on a toolbar nothing has ever touched (confirmed
by grep: zero `UIToolbarAppearance`/`standardAppearance` references
anywhere in the tree before this feature), so reassigning a new one is
what reproduces the untouched look.

`Assets.Colors`'s existing dark/light-branching properties
(`barBackground`, `vibrantText`, `fullScreenBackground`) resolve their
branch via `UITraitCollection.current`, which Apple documents as valid only
inside specific framework-invoked callbacks (drawing methods,
dynamic-color/image resolution, trait-change handlers) — undefined
elsewhere, and `Assets.Colors` is a bare `static var` namespace with no
view/window reference, called from places like
`ArticleSearchBar.didMoveToSuperview()` that aren't among those blessed
contexts. This is flagged as theoretical fragility in a doc comment on
`barBackground`, not yet confirmed as a reproducing bug on-device. The
article-background pipeline (`article-color-pipeline.md`) avoids the same
trap by reading a real view's `.traitCollection`
(`WebViewController.applyResolvedBackgroundColors`
reads `webView.traitCollection`) rather than the ambient current one — any
*new* `Assets.Colors` property should follow that pattern, taking an
explicit trait collection parameter, rather than copying the existing
three properties' pattern.

## Badge Colors (`BadgeColorPalette`) and per-`AccentColor` icon tinting

A third, separate palette concept alongside Accent Color and Surface
Palette: whether/how the rating/category/warning pills in `.badges` mode
timeline rows render with their own tint. Fandom pills stay neutral in
every palette (see `BadgeCategory`'s doc comment in
`MainTimelineCellData.swift`).

- **`BadgeColorPalette`** (`Modules/AppChrome/Sources/AppChrome/Palettes.swift`) — renamed from
  `BadgeColorMode`, growing from a plain on/off into a real five-case
  palette the same incremental way `AccentColor`/`SurfacePalette` did:
  `.monochrome` (renamed from `.neutral`, same behavior — no-hue
  `tertiarySystemFill`/`secondaryLabel`, not "no color"), `.default`,
  `.semantic`, `.transparent` (new), `.accent` (new). Two tiers:
  fixed-palette cases bake their hue/no-hue choice into the case itself;
  `.accent` instead follows whatever `AccentColor` is currently active.
  `.monochrome` kept raw value `1` deliberately, so no `UserDefaults`
  migration was needed for a person with a previously-saved
  `badgeColorMode == 1` — see
  `Tests/NetNewsWire-iOSTests/BadgeColorPaletteMigrationTests.swift` for
  the regression guard on that raw value specifically.
- **`BadgeColorTable`** (`iOS/MainTimeline/Cell/BadgeColorTable.swift`) —
  literal-string lookup tables (rating/category/warning → hex) per
  `BadgeColorPalette` case, one set per case rather than a single
  hardcoded set. Built from hex via `UIColor(cssHex:)`
  (`Modules/HexColor`) rather than `Assets.xcassets`
  colorset entries, since these are per-value lookup tables (five
  ratings, six categories, six warnings, per palette) that don't map
  cleanly onto one colorset per swatch — migrating to real colorset
  entries later is a mechanical follow-up, not a behavior change.
- **Where the picker lives:** Badge Colors selection moved off
  `TimelineCustomizerCollectionViewController` (which used to have its
  own toggle section) onto `AccentColorTableViewController`, which now
  hosts three sections — Accent Colors, Badge Colors, Preview — instead
  of a flat single-section list. Accent Color selection no longer pops
  the screen on tap once it also hosted Badge Colors and Preview
  (popping would kick the person back to the main Settings menu before
  they could reach those); both sections now reload in place instead,
  matching `ColorPaletteTableViewController`'s guard-and-reload shape.
  `BadgeColorPalette`'s raw values are 1-based (`.monochrome == 1`) while
  `indexPath.row` is 0-based — `BadgeColorPalette(rawValue: indexPath.row)`
  is an off-by-one to watch for at any future selection-handling call
  site.
- **`AccentColor.IconHexSet`** — icon tinting independently assignable
  per `AccentColor` case, delivered by adding more complete `AccentColor`
  cases (`.ocean`, `.sunset`, ...) rather than building a per-icon
  override UI; see
  `Modules/AppChrome/Tests/AppChromeTests/AccentColorIconHexSetTests.swift` for the
  `.default`-must-be-unchanged and every-case-has-a-complete-hex-set
  guards.
- **`BadgeColorPalettePreviewCell`** — live preview of the selected
  `BadgeColorPalette`, shown on `AccentColorTableViewController` below
  the badge-palette picker rows, reusing
  `TimelineCustomizerCollectionViewController.previewArticle`. Uses a
  single-cell `UICollectionView` (same `UICollectionLayoutListConfiguration`
  Timeline Layout's own preview uses) rather than a bare
  `MainTimelineCell(frame:)` inside a `UITableViewCell`, since a bare
  instantiation might not reliably drive `updateConfiguration(using:)`
  outside a live `UICollectionView`'s configuration-state cycle — see
  `docs/console-warnings.md` for the transient-height console warning
  this cell's layout is expected to produce.

## Highlight Palette (`HighlightPalette`)

A fourth axis alongside Accent Color/Surface Palette/Badge Colors, living
in the same `AccentColorTableViewController` screen rather than a new
picker screen — see `annotations.md`'s "Color palette" section for the
full type shape (`HighlightPalette`, `Modules/AppChrome/Sources/AppChrome/Palettes.swift`) and how it
resolves an `Annotation.Color` key to a hex value. Summary of what's
specific to this screen and to the article-rendering pipeline (as opposed
to the annotation UI proper, covered in `annotations.md`):

- **Section**: `AccentColorTableViewController.Section.highlightPalette`,
  a fourth section (Accent Colors / Badge Colors / Highlight Palette /
  Preview) added the same incremental way Badge Colors itself grew this
  screen from one section to three. Selection follows the exact
  guard-and-reload-in-place shape `.badgePalette` already established:
  `didSelectRowAt` sets `AppDefaults.shared.highlightPalette` and
  explicitly reloads `[.highlightPalette, .preview]`; the
  `.highlightPaletteDidChange` notification handler reloads `.preview`
  only, for the same reentrancy reason `accentColorDidChange`'s own
  handler does (the property's setter posts synchronously, so a second
  reload of `.highlightPalette` from the notification handler would race
  the selection handler's own explicit reload — see "Reentrancy guards"
  above).
- **Preview row**: the `.preview` section now holds two rows instead of
  one (`AccentColorTableViewController.PreviewRow`) — the pre-existing
  `BadgeColorPalettePreviewCell` first, then a new
  `HighlightPalettePreviewCell` (`iOS/Settings/HighlightPalettePreviewCell.swift`)
  showing five colored chips, one per `Annotation.Color` case, filled from
  `AppDefaults.shared.highlightPalette.hexSet(isDark:)`. Deliberately
  simpler than the badge preview: no `MainTimelineCell`/`UICollectionView`
  reuse, since a highlight chip has no timeline-row chrome to reproduce —
  a `UIStackView` of five fixed-height `UILabel`s reports a correct
  intrinsic size on its own, so this cell needs none of
  `BadgeColorPalettePreviewCell`'s self-measurement/height-constraint
  dance.
- **Live update on an open article**: unlike Accent Color/Surface
  Palette/Badge Colors, which only affect native UIKit chrome, Highlight
  Palette also affects `WKWebView` content already on screen. There is no
  pre-existing "set a CSS custom property at render time" mechanism in
  `WebViewController` to hook into (confirmed by grep — this is new
  plumbing, not a reuse of `applyResolvedBackgroundColors()`'s pattern,
  which only ever touches native `UIColor` properties, never webview
  content). `WebViewController.applyHighlightPaletteColors()` runs
  `document.documentElement.style.setProperty(...)` for all ten
  `--nnw-highlight-*`/`-dark` custom properties, called both from
  `webView(_:didFinish:)` (every render) and from a
  `.highlightPaletteDidChange` observer (added in `viewDidLoad`,
  alongside the existing five `MessageName` observer-registration
  additions) — since an already-rendered `<mark>` reads the custom
  property rather than a baked-in color, a live in-app palette switch
  repaints it for free, no re-render or JS-side re-render call needed.
  See `annotations.md` for why the dark-mode `@media` block needs its own
  `-dark`-suffixed custom property rather than reusing the light one —
  a custom property has one resolved value per element regardless of
  which `@media` block references it, so reusing the same variable name
  in both blocks would leave dark mode permanently reading whatever the
  light rule last set it to.
- **Settings background wiring** (`SettingsBackgroundPalette.swift`,
  `SurfacePaletteAware.swift`): every pushed Settings screen paints its
  table/collection background from `Assets.Colors.settingsBackground(for:)`
  via shared `SettingsPaletteBackgroundHosting` (UIKit) /
  `SurfacePaletteAware` (SwiftUI) wiring, factored out once rather than
  repeated per controller. The SwiftUI variant exists because
  `SettingsPaletteBackgroundHosting` assigns `.backgroundColor` on a
  `UIView` outlet, which doesn't apply to a SwiftUI `View` — it covers
  the six `UIHostingController`-wrapped settings screens (`AboutView`,
  `AO3AccountSettingsView`, `ErrorLogView`, `AccountStatsView`,
  `ActivityLogView`, `ArticleThemeListView`), plus the Add Links sheet
  (`SmartAddSheetView` via `SmartAddHostingController`), giving them the same
  live palette/accent tracking every UIKit settings screen has.
  `ArticleThemeListView` is the one exception with its own internal
  color-picking UI (a `ColorPicker` bound to article-theme colors,
  unrelated to `Assets.Colors`) — confirmed not to bleed the wrapper's
  `.tint(observer.accentColor)` into that picker.
- **Reentrancy guards:** `AppDefaults.shared.surfaceTint`/`.accentColor`
  post their `.surfaceTintDidChange`/`.accentColorDidChange` notifications
  synchronously from their own setters, so a screen's own notification
  handler can run *during* the `didSelectRowAt` call that triggered it,
  before that call reaches its own `reloadSections`.
  `ColorPaletteTableViewController` and `AccentColorTableViewController`
  both guard against acting twice on the same change because of this.
  Related: `AccentColorTableViewController`'s row-tap highlight sets an
  explicit `selectedBackgroundView` sourced from the tapped row's own
  color before changing `accentColor`, rather than relying on the
  ambient `window.tintColor` — `SceneDelegate.handleAccentColorDidChange`
  reassigns that ambient tint synchronously on the same notification, so
  relying on it produced a truncated flash of the stale color mid-tap-animation.

## SwiftUI Settings & Sheet Unification

- `SurfacePaletteObserver` (`iOS/Settings/SurfacePaletteAware.swift`) publishes `settingsBackground`, `settingsCellBackground`, `navigationBarBackground`, and `navigationBarTint`, updating live on `.surfaceTintDidChange` and trait collection changes.
- Shared modifiers `.surfacePaletteListBackground()`, `.surfacePaletteRowBackground()`, `.surfacePaletteNavigationBar()`, `.settingsSurfaceList()`, `.settingsSurfaceSection()`, and `.surfacePaletteModalSheet()` keep Settings sub-screens, Reading Stats, Library Search, Shelf/Folder pickers, and standalone modal sheets consistent with the active `SurfacePalette`.
- `SettingsSelectionRow` (`iOS/Settings/SurfacePaletteAware.swift`) unifies checkmark selection rows across `AccentColorSettingsView`, `ArticleThemePickerView`, and `FolderPickerSheetView`.
- `AccountInspectorViewController` adopts `SurfacePaletteNavigationBarAware` and applies `settingsBackground` and `settingsCellBackground`.
