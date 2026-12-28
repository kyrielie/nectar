# EPUB 3.3 Export (`EPUB3Generator`)

Nectar exports individual works as EPUB 3.3 archives directly to the iOS Share Sheet (`UIActivityViewController`) via [ShareEPUBActivity.swift](file:///Users/ethanchan/Documents/Applications/nectar/iOS/Article/ShareEPUBActivity.swift) and [EPUB3Generator.swift](file:///Users/ethanchan/Documents/Applications/nectar/Shared/Exporters/EPUB3Generator.swift).

For full-backup-to-EPUB conversion (`scripts/nectar_backup_to_epub.py`), see `backup-restore.md`.

## Entry Points

* `WebViewController.showActivityDialog()` (reader Share button)
* `MainTimelineModernViewController.shareEPUBAction()` (timeline context menu)

## Generation Pipeline (`EPUB3Generator.generateEPUB(for:account:includeAnnotations:)`)

1. **Decompress story HTML:** Calls `ContentHTMLCompression.decompress(_:)` on `article.contentHTML` and validates body text via `hasStoryContent(_:)` (`String.strippingHTML()`).
2. **Fetch annotations (opt-in):** Off by default (`AppDefaults.shared.includeAnnotationsInEPUBExport`, toggled in **Settings → Highlights & Notes**). When enabled, queries `account.fetchAnnotations(forBookKey:)`, filters out un-noted edit-only rows via `EPUB3Generator.exportableAnnotations(from:)`, sorts chronologically by `createdAt`, and includes `text/reader-notes.xhtml` (with chapter titles when available) and `css/annotations.css`.
3. **DOM extraction (`SwiftSoup`):** `extractWorkskinAndChapters(from:workTitle:)` parses the HTML once with `SwiftSoup.parse(_:)`:
   * Extracts `#ao3Preface, #ao3SyntheticPreface` for `<dl class="tags tags-dl">` preservation.
   * Collects and removes `<style>` blocks into `css/workskin.css` (with dark-mode contrast guards).
   * Extracts `#afterword` for `text/afterword.xhtml`.
   * Splits `div.chapter[id^=chapter-]` elements, reading `h3.title` for chapter titles and stripping it from chapter bodies. Falls back to `#chapters` or `body` for single-chapter works.
4. **Normalized AO3 preface & XHTML serialization (`SwiftSoup`):** Both `EPUB3Generator` and `scripts/nectar_backup_to_epub.py` emit `<dl class="tags tags-dl">`, canonical AO3 `Posted originally on...` work links, `*s*`/`*a*`/`*d*`-escaped tag links (`AO3Link.tagURL(for:)`), all series memberships (`Part N of <a ...>`), `<dt>Language:</dt>`, and `<dt>Stats:</dt>` (including WIP `N/?` chapters). `ensureXHTML(_:)` serializes HTML fragments using `.syntax(.xml)` and `.escapeMode(.xhtml)` so void tags and entities conform to XHTML/EPUB 3.3. XML text escaping delegates to `RSCore`'s `String.escapingSpecialXMLCharacters`.
5. **Canonical AO3 URLs:** Tag, series, collection, and author links use `AO3Link.canonicalHost` rather than hardcoded host strings.
6. **Container packaging (`ZIPFoundation`):** `packageEPUB(from:to:)` creates the archive with `Archive(url:accessMode: .create)` and writes `mimetype` **first** with `compressionMethod: .none` (required by EPUB 3.3 §3.3), followed by sorted `META-INF/` and `EPUB/` entries with `.deflate`.


## Off-Main-Actor Generation & XHTML Fixes (Plan 1)
- `EPUB3Generator` runs parsing, XHTML generation, and ZIP packaging off `@MainActor`, emits `&#160;` instead of `&nbsp;`, XML-escapes interpolated IDs/attributes (including `canonicalID` in NCX/OPF and `ch.chapterID` in chapter `<section>` elements), declares the `nectar:` OPF prefix, avoids duplicate `#afterword` IDs, prefers `author.url`, and preserves drabbles/short endnotes (`!textOnly.isEmpty`).

## DOM Sanitization, Afterword & Per-Chapter Comment Links
- **DOM sanitization (`sanitizeEPUBDOM(_:)`):** Strips Nectar-only navigation (`.ao3SeriesPrefaceLinks`, `#ao3SeriesFooter`, `a[href^="nectar-series:"]`, `#nectarState`, `.ao3StubNotice`), active/form elements (`script`, `iframe`, `object`, `embed`, `form`, `input`, `button`) and `on*` event attributes, deprecated HTML4 `align` attributes, and empty `.chapter.preface.group` wrappers, while resolving root-relative AO3 links (`/tags/...`, `/series/...`, `/works/...`) to `https://archiveofourown.org/...`.
- **Preface deduplication & UTC dates:** Removes `#ao3Preface`/`#ao3SyntheticPreface` from the parsed document after extraction, suppresses `.stats-block` whenever the extracted `<dl class="tags">` already includes stats (`Stats:`, `Published:`, `Words:`, or `class="stats"`), and formats `yyyy-MM-dd` dates in UTC across `preface.xhtml` and `content.opf`.
- **Afterword & Archive comment link:** Extracts `#afterword` and AO3's `div.afterword` (preserving `#work_endnotes` and `#children` while stripping duplicate `#series` nav) and always appends an EPUB-only *"Please drop by the Archive and comment to let the creator know if you enjoyed their work!"* link (`https://archiveofourown.org/works/<id>#comments`) for AO3 works.
- **Optional per-chapter comment links (`AppDefaults.shared.includeChapterCommentLinksInEPUB`, default off):** Extracts `a[href*="/chapters/"]` from each chapter heading before stripping it and renders a boxed `"Leave a comment on Chapter N"` link (`#comments`) at the end of each chapter when enabled.

## Series Omnibus Export (`SeriesOmnibusEPUBGenerator`)

- **Entry point:** `AO3WorkInfoSheet` adds an **Export Series Omnibus** button (`books.vertical`) next to each series entry, presenting `SeriesOmnibusExportSheet` (`SeriesOmnibusExportViewModel`).
- **Packaging:** `SeriesOmnibusEPUBGenerator.generateOmnibusEPUB(seriesName:parts:account:onProgress:)` runs off `@MainActor`, orders selected downloaded parts by `partIndex`, and sanitizes each part's HTML through `EPUB3Generator.sanitizedBodyXHTML(from:)`, and packages them into a single EPUB 3.3 archive without inserting placeholders for unselected or missing parts.

## File Layout

- `Shared/Exporters/EPUB3Generator.swift`: Public export API, workskin/chapter parsing, HTML/XML helpers, and ZIP packaging.
- `Shared/Exporters/EPUB3XMLBuilders.swift`: Preface, annotations, NAV, NCX, and OPF partition builders.
- `Shared/Exporters/EPUB3Stylesheets.swift`: Embedded EPUB page, core, Standard Ebooks, and annotations CSS stylesheets.
- `Shared/Exporters/SeriesOmnibusEPUBGenerator.swift`: Multi-part AO3 series EPUB 3.3 omnibus packager.
- `iOS/Article/SeriesOmnibusExportSheet.swift`: Series omnibus part-selection, missing-part fetch, progress, and share sheet UI.
