# Theme testing

How the theme color probe, store and check matrix are tested. Cross-references: `theme-system.md`
(what the probe, store and gate do), `nnwtheme-format.md`.

The probe's own fixture themes (`Tests/NetNewsWire-iOSTests/Fixtures/ThemeColorProbe/`)
are not described here yet; the check matrix, the article fixtures and the lldb
capture command are below.

## Where tests live

- Anything that needs a `WKWebView` or `Bundle.main` resources (`core.css`,
  the bundled themes) is in `Tests/NetNewsWire-iOSTests`.
  The package test target cannot see `Bundle.main`.
- Pure logic (cache key hashing, store lookup order, the persisted file,
  staleness, probe sanity math) is in
  `Modules/ArticleTheming/Tests/ArticleThemingTests`.
- Suites use Swift Testing. Suites in the app target were written without being
  run in Xcode; treat a first failure as possibly a test problem as well as a
  code problem.
- Swift Testing may run different suites in parallel even when each suite is
  marked `.serialized`. All simulator theme renderers therefore share one
  WebKit permit across the probe and the check matrix. This prevents parallel
  suites from creating and tearing down multiple WebContent processes at once.
- The check matrix keeps one light and one dark `WKWebView` alive for its
  entire run and reloads those views for each page. This avoids launching a
  separate WebContent process for every matrix cell while preserving a stable
  appearance for each pass.
- The color probe also reuses one view per appearance across measurements. If
  a WebContent process exits or returns an undecodable message, that runner is
  discarded so the probe's retry starts with a fresh view. Both runners are
  released after 30 seconds without a measurement.

Relevant suites: `ArticleThemeColorProbeTests` (rendering),
`ArticleThemeSmokeTests` (every bundle passes the probe's sanity check),
`ArticleThemeColorStoreAppTests` and the package's `ArticleThemeColorStoreTests`
(store), `ArticleThemesManagerGateTests` (gate and prewarm),
`ArticleThemeCheckMatrixTests` (overflow, image and footnote checks over every theme),
`ArticleThemeRenderDiffTests` (report against upstream `core.css`),
`ArticleThemeCheckFixtureTests` (the article fixtures' macro keys).

## When to bump `ArticleThemeColorProbe.version`

Bump `ArticleThemeColorProbe.version` when the probe's own logic changes (what it
reads, how it normalizes, the sanity rules) or when `core.css` changes base
`body`/`.articleBody`/`a` colors in a way that alters measured theme colors.
Do not bump it for layout/component edits in `core.css` or for individual theme
edits (each theme's `colorCacheKey` already hashes its own `stylesheet.css` and
`template.html`). Bumping `version` triggers background re-measurement of
persisted `ThemeColors.json` entries on next launch without flashing.

## Smoke test over all themes

`ArticleThemeSmokeTests.everyShippedThemePassesTheSanityCheck` probes every
`Themes/` and `gallery-themes/` bundle, stores nothing, fails if any measurement
is rejected, and prints a median probe time. It lives in its own suite so CI can skip it, see "CI scope". Measurements go
through `ThemeProbeMeasurementCache` (keyed by `ArticleTheme.colorCacheKey`, declared in
`ArticleThemeColorProbeTests.swift`), so suites in the same test process load a bundle once. The old warm-timing loop was deleted; the printed median now mixes real loads and
cache hits.

## CI scope

The Nectar-CI plan runs everything except the theme suites and the performance tests:

- **Theme suites, skipped in CI by default**: `ArticleThemeCheckMatrixTests`,
  `ArticleThemeSmokeTests`, `ArticleThemeRenderDiffTests`, and `ArticleThemeColorProbeTests`.
  The `ios-simulator-test` job in `ci.yml` passes `-skip-testing:Nectar-iOSTests/<Suite>` for
  all four unless the `theme_suites` input is true.
  The input defaults to false for both `release.yml`'s call and a manual `workflow_dispatch`, so the
  release gate never runs them. They take 10+ minutes, so run them locally before a release that
  touches themes. The old "did a theme file change since the last tag" decision step was removed.
- **Theme suites that stay in the gate**: `ArticleThemeColorStoreAppTests`,
  `ArticleThemesManagerGateTests`, `ArticleThemeCheckFixtureTests` and the other theme tests,
  plus the package's `ArticleThemingTests`.
- **Performance tests**: the 31 XCTest `measure` tests in RSParser (26) and RSCore (5) are
  listed under `skippedTests` for `RSParserTests` and `RSCoreTests` in `Nectar-CI.xctestplan`
  and are the `selectedTests` of `Nectar-Performance.xctestplan`. Run them with
  `./test.sh performance` or by choosing that plan in Xcode. Nothing runs them
  automatically. If a performance test is added or renamed, update both plans.

Locally, `./test.sh` skips the four heavy theme suites by default (pass `--theme-suites` to include them). To run
only them: `-only-testing:Nectar-iOSTests/ArticleThemeCheckMatrixTests` (and the others).
Whether Xcode 26.3 accepts a Swift Testing suite name in `-skip-testing:` and
`-only-testing:` in the `Nectar-iOSTests/<Suite>` form has not been confirmed in a CI run;
if a suite still runs, check the log for its name.

Both heavy suites also have time limits (`.timeLimit(.minutes(n))`: matrix 15, footnotes
10, smoke 10, render diff 5) and a circuit breaker
(`ConsecutiveNilBreaker`, 5 pages or themes in a row that did not report back) so a
systemic failure ends the run early instead of costing one timeout per page. A tripped
breaker fails the test with a message pointing at the harness.

## Article fixtures

`Tests/NetNewsWire-iOSTests/Fixtures/ThemeCheck/` holds the article content the
check matrix renders:

- `article.json` and `kitchen-sink.json` are converted verbatim from `nnw-theme`'s
  `assets/fixtures/article.toml` and `kitchen-sink.toml` (every value is a string,
  so the conversion is lossless). Their keys are the macros
  `ArticleRenderer.articleSubstitutions()` fills, minus `dateline_style`, which the
  test loader adds (`articleDatelineTitle`). `upstreamFixturesCarryTheReaderMacroKeys`
  fails if the keys drift from `ArticleThemeSampleContent.substitutions()`.
- The third fixture, `ao3-preface`, is not a file: it is the app's own sample
  (`ArticleThemeSampleContent`), so the AO3 preface markup stays covered.
- `upstream-core.css` is NetNewsWire's `core.css` at the pin `mac-7.2b4`
  (`b7f4d8c7d273e4247c5d033ee47014805072297b`), SHA-256
  `d67552259cb45261e1aacf0c1af6bc39b560b084c7b9e3943191907e0977cd4d`, used only by
  the render-diff report. The test checks the hash. Refresh it only when moving
  the pin, together with the divergence list in `nnwtheme-format.md`.

To add a fixture, convert a captured `.toml` the same way and add a case to
`ThemeCheckFixture`.

## Check matrix (`ArticleThemeCheckMatrixTests`)

Renders each bundle in `Themes/` and `gallery-themes/` (a suite CI skips by default, see
"CI scope") through `ArticlePageComposer` with the reader's page preferences (content JavaScript
off), for each fixture, light and dark, at the default and the largest
accessibility body size (`.accessibilityExtraExtraExtraLarge`, fed to the
theme's `font-size` macro the way the reader feeds it). The page reports back
through a `WKUserScript` and a message handler, as the color probe does; nothing
uses `evaluateJavaScript`. The columns per bundle are chosen by
`ThemeCheckColumns`:

- `Themes/` (shipped bundles): all 12 (3 fixtures x 2 sizes x light and dark), 168 pages.
- `gallery-themes/`: the largest size only, light, 3 fixtures; plus a dark page when the
  bundle's `ownStylesheet` contains `prefers-color-scheme`, `color-scheme` or `light-dark(`.
  The test prints the total page count. The basis for dropping the default-size and dark columns is two
  recorded runs in which every overflow also appeared at the largest size and none appeared
  only in dark; re-check against one full run of the old 1,980-page matrix before treating
  the reduction as permanent.

Each run prints a `ThemeCheckMatrix <folder>: N pages in <time>` line.

- `noOverflowAndNoBrokenImagesAcrossMatrix` (one run per folder) fails on
  horizontal document overflow (`scrollWidth` or the body's `scrollWidth` above
  `clientWidth`, no tolerance) and on any `.articleBody img` that failed to load
  or renders at zero size (images with an empty `src` or `display: none` are
  skipped). It also fails if a page did not get the requested
  `prefers-color-scheme`, which would make the dark column meaningless.
- `footnoteMarkersAreLegibleForThemesThatStyleThem` (`ArticleThemeCheckMatrixTests`) ports the numeral checks of
  `nnw-theme`'s `assets/footnotes.js` for themes whose own stylesheet mentions
  `footnote`: each marker resolves to a
  non-empty note, the numeral differs from its flattened backdrop by more than 60
  summed channel units (white when nothing is painted), it stays inside its
  marker, and all markers share height, baseline seat and font size. Not ported:
  the popover click (newsfoot is an app script and never runs here) and
  `keep_with_word` (opt-in upstream). Because `main.js` adds `a.footnote` at
  runtime, the selector also accepts `sup > a[href*="#fn"]`.
- `ArticleThemeRenderDiffTests.renderDiffAgainstUpstreamCoreCSS` is a report, not a gate. It renders the
  starter-style fixture theme and the six bundles that pass the upstream
  validator (Biblioteca, NewsFax, Promenade, Sepia, Tiqoe Dark, Verdana Revival)
  once with Nectar's `core.css` and once with `upstream-core.css`, and prints
  `RenderDiff ...` lines where overflow or image sizes differ. It asserts only
  that the upstream copy is the pinned file and that every page rendered. The
  upstream variant is `upstream-core.css` plus the theme's `ownStylesheet`.

There is no "scripts on" column: the reader never runs theme scripts.

## Capturing a real article (`nnwdump`)

`nnw-theme`'s `lldb/nnwdump.py` writes the substitution dictionary of the
selected article as a TOML fixture. It expects to be stopped at the final
`return d` of `ArticleRenderer.articleSubstitutions()`
(`Shared/Article Rendering/ArticleRenderer.swift`). In this repo that function
declares `var d = [String: String]()`, takes the article from
`guard let article = article`, and ends with `return d`, so the command's
defaults (`--var d`, `--article article`) match. The icon option relies on
`article.iconImage()?.image.dataRepresentation()`, which exists
(`Shared/Extensions/ArticleUtilities.swift`, `RSImage.dataRepresentation()`).
These names were confirmed by reading; the command itself has not been run
against Nectar.

1. Set a breakpoint on the final `return d` and select the article in the
   running app.
2. `command script import <path>/nnw-theme/lldb/nnwdump.py` (`npx nnw-theme@2
   capture` prints the exact path and an absolute output path; Xcode's lldb
   working directory is `/`).
3. At the breakpoint: `nnwdump /absolute/path/captured.toml` (`--no-icon` keeps
   the generated avatar).
4. Convert the TOML to JSON as above if it should join the matrix.

## Nectar state hooks

`#nectarState` is hidden and `data-kind` adds no CSS, so the check matrix and the color probe are unaffected by the hooks themselves. Swift coverage: `ArticleRendererNectarStateTests`, the `data-kind` cases in `AO3PrefaceRendererTests` and `AO3ChapterHTMLExtractorTests`. JS coverage: `Tests/JS/nectar-state/`. `ArticleThemeSampleContent` does not yet carry the marker or `data-kind` rows.

Rosé Pine Main, Moon and Dawn were redesigned against the approved mockup and verified only by `gallery/build.py` and `python3 -m unittest discover -s gallery`; the Xcode theme suites and a device pass for the ribbons are still to run.
