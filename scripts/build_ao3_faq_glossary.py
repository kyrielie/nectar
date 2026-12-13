#!/usr/bin/env python3
"""Build a dated offline JSON bundle of AO3's Glossary and FAQ entries for Nectar Look Up.

Designed to be run manually whenever you want to refresh the bundled AO3
reference snapshot. Uses only the Python 3 standard library, throttles requests
politely, and caches HTTP ETag/Last-Modified responses locally so reruns skip
unchanged pages.

Example:
    python3 build_ao3_faq_glossary.py --output-dir ./lookup_snapshots
    python3 build_ao3_faq_glossary.py --glossary-only
"""

from __future__ import annotations

import argparse
import datetime as dt
import gzip
import hashlib
import json
import re
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from html.parser import HTMLParser
from pathlib import Path
from typing import Dict, List, Optional, Set, Tuple

AO3_BASE_URL = "https://archiveofourown.org"
AO3_FAQ_INDEX_URL = f"{AO3_BASE_URL}/faq?language_id=en"
AO3_GLOSSARY_URL = f"{AO3_BASE_URL}/faq/glossary?language_id=en"
DEFAULT_USER_AGENT = (
    "NectarLookupIndexBuilder/1.0 (manual snapshot; +https://github.com/nectar-app)"
)

WHITESPACE_RE = re.compile(r"\s+")
PAREN_RE = re.compile(r"\(([^()]{2,40})\)")
FAQ_HREF_RE = re.compile(r"^/faq/([a-z0-9-]+)(?:\?.*)?$")


def clean_text(text: str) -> str:
    return WHITESPACE_RE.sub(" ", text).strip()


def trim_summary(text: str, max_chars: int) -> str:
    s = clean_text(text)
    if len(s) <= max_chars:
        return s
    cut = s[:max_chars].rsplit(" ", 1)[0].rstrip(" ,;:-")
    return cut + "..."


def normalize_alias(text: str) -> str:
    s = text.replace("’", "'").replace("‘", "'")
    s = WHITESPACE_RE.sub(" ", s).strip().lower()
    return s.strip(".,;:!?\"'()[]{}")


def derive_aliases(term: str) -> List[str]:
    """Derive helpful lowercase lookup aliases from a glossary term or FAQ heading."""
    aliases: List[str] = []
    seen: Set[str] = set()

    def add(val: str) -> None:
        norm = normalize_alias(val)
        if norm and norm not in seen:
            seen.add(norm)
            aliases.append(norm)

    add(term)

    # Extract parenthetical synonyms, e.g. "Pseud (Pseudonym)" -> "pseud", "pseudonym"
    for match in PAREN_RE.findall(term):
        add(match)
    without_parens = PAREN_RE.sub("", term).strip()
    if without_parens:
        add(without_parens)

    # For FAQ questions like "What is orphaning?" -> also add "orphaning"
    m = re.match(r"^(?:what is|what are|what does)\s+(?:a |an |the )?(.+?)\??$", term.strip(), re.I)
    if m:
        core = m.group(1).strip()
        if 2 <= len(core) <= 60:
            add(core)

    return aliases


class AO3GlossaryParser(HTMLParser):
    """Parse AO3's /faq/glossary HTML (<dt id=...>/<dd> pairs)."""

    def __init__(self, base_url: str, max_summary_chars: int = 280) -> None:
        super().__init__(convert_charrefs=True)
        self.base_url = base_url
        self.max_summary_chars = max_summary_chars
        self.entries: List[dict] = []

        self._in_dt = False
        self._in_dd = False
        self._dt_depth = 0
        self._dd_depth = 0
        self._current_id: Optional[str] = None
        self._current_term_parts: List[str] = []
        self._current_def_parts: List[str] = []
        self._pending_term: Optional[Tuple[Optional[str], str]] = None

    def handle_starttag(self, tag: str, attrs: List[Tuple[str, Optional[str]]]) -> None:
        attr_map = dict(attrs)
        if tag == "dt":
            self._in_dt = True
            self._dt_depth = 1
            self._current_id = attr_map.get("id")
            self._current_term_parts = []
        elif self._in_dt:
            self._dt_depth += 1
            if not self._current_id and (attr_map.get("id") or attr_map.get("name")):
                self._current_id = attr_map.get("id") or attr_map.get("name")
        elif tag == "dd" and self._pending_term is not None:
            self._in_dd = True
            self._dd_depth = 1
            self._current_def_parts = []
        elif self._in_dd:
            self._dd_depth += 1
            if tag in ("p", "br", "li"):
                self._current_def_parts.append(" ")

    def handle_endtag(self, tag: str) -> None:
        if self._in_dt:
            self._dt_depth -= 1
            if tag == "dt" and self._dt_depth <= 0:
                self._in_dt = False
                term = clean_text("".join(self._current_term_parts))
                if term:
                    self._pending_term = (self._current_id, term)
        elif self._in_dd:
            self._dd_depth -= 1
            if tag == "dd" and self._dd_depth <= 0:
                self._in_dd = False
                if self._pending_term is not None:
                    anchor_id, term = self._pending_term
                    summary = trim_summary("".join(self._current_def_parts), self.max_summary_chars)
                    if summary:
                        url = f"{self.base_url}#{anchor_id}" if anchor_id else self.base_url
                        entry_id = f"glossary:{anchor_id or normalize_alias(term).replace(' ', '-')}"
                        self.entries.append(
                            {
                                "id": entry_id,
                                "term": term,
                                "aliases": derive_aliases(term),
                                "summary": summary,
                                "url": url,
                                "category": "Glossary",
                                "kind": "glossary",
                            }
                        )
                    self._pending_term = None

    def handle_data(self, data: str) -> None:
        if self._in_dt:
            self._current_term_parts.append(data)
        elif self._in_dd:
            self._current_def_parts.append(data)


class AO3FAQIndexParser(HTMLParser):
    """Discover individual /faq/<slug> category links from AO3's main FAQ index page."""

    def __init__(self) -> None:
        super().__init__(convert_charrefs=True)
        self.slugs: List[str] = []
        self._seen: Set[str] = set()

    def handle_starttag(self, tag: str, attrs: List[Tuple[str, Optional[str]]]) -> None:
        if tag != "a":
            return
        href = dict(attrs).get("href") or ""
        match = FAQ_HREF_RE.match(href)
        if not match:
            return
        slug = match.group(1)
        if slug == "glossary" or slug in self._seen:
            return
        self._seen.add(slug)
        self.slugs.append(slug)


class AO3FAQPageParser(HTMLParser):
    """Parse an AO3 FAQ category page (h3 question headings with IDs + first answer paragraph)."""

    def __init__(self, page_url: str, slug: str, max_summary_chars: int = 280) -> None:
        super().__init__(convert_charrefs=True)
        self.page_url = page_url
        self.slug = slug
        self.max_summary_chars = max_summary_chars
        self.category_title: str = slug.replace("-", " ").title()
        self.entries: List[dict] = []

        self._in_h2 = False
        self._h2_parts: List[str] = []
        self._in_h3 = False
        self._h3_id: Optional[str] = None
        self._h3_parts: List[str] = []
        self._awaiting_answer_for: Optional[Tuple[str, str]] = None
        self._in_p = False
        self._p_parts: List[str] = []

    def handle_starttag(self, tag: str, attrs: List[Tuple[str, Optional[str]]]) -> None:
        attr_map = dict(attrs)
        if tag == "h2" and not self._h2_parts:
            self._in_h2 = True
        elif tag == "h3":
            self._in_h3 = True
            self._h3_id = attr_map.get("id")
            self._h3_parts = []
            self._awaiting_answer_for = None
        elif self._in_h3 and not self._h3_id and (attr_map.get("id") or attr_map.get("name")):
            self._h3_id = attr_map.get("id") or attr_map.get("name")
        elif tag == "p" and self._awaiting_answer_for is not None:
            self._in_p = True
            self._p_parts = []

    def handle_endtag(self, tag: str) -> None:
        if tag == "h2" and self._in_h2:
            self._in_h2 = False
            title = clean_text("".join(self._h2_parts))
            if title:
                self.category_title = title
        elif tag == "h3" and self._in_h3:
            self._in_h3 = False
            heading = clean_text("".join(self._h3_parts))
            if heading and self._h3_id:
                self._awaiting_answer_for = (self._h3_id, heading)
        elif tag == "p" and self._in_p:
            self._in_p = False
            if self._awaiting_answer_for is not None:
                anchor_id, question = self._awaiting_answer_for
                summary = trim_summary("".join(self._p_parts), self.max_summary_chars)
                if len(summary) >= 20:
                    self.entries.append(
                        {
                            "id": f"faq:{self.slug}:{anchor_id}",
                            "term": question,
                            "aliases": derive_aliases(question),
                            "summary": summary,
                            "url": f"{self.page_url}#{anchor_id}",
                            "category": self.category_title,
                            "kind": "faq",
                        }
                    )
                    self._awaiting_answer_for = None

    def handle_data(self, data: str) -> None:
        if self._in_h2:
            self._h2_parts.append(data)
        elif self._in_h3:
            self._h3_parts.append(data)
        elif self._in_p:
            self._p_parts.append(data)


def fetch_html_cached(
    url: str,
    cache_dir: Path,
    user_agent: str,
    delay: float,
    timeout: float = 20.0,
) -> str:
    """Fetch HTML using conditional ETag/Last-Modified caching on disk."""
    cache_dir.mkdir(parents=True, exist_ok=True)
    key = hashlib.sha256(url.encode("utf-8")).hexdigest()[:16]
    meta_path = cache_dir / f"{key}.meta.json"
    body_path = cache_dir / f"{key}.html"

    headers = {
        "User-Agent": user_agent,
        "Accept": "text/html,application/xhtml+xml",
        "Accept-Encoding": "gzip",
    }

    cached_meta: Dict[str, str] = {}
    if meta_path.exists() and body_path.exists():
        cached_meta = json.loads(meta_path.read_text(encoding="utf-8"))
        if cached_meta.get("etag"):
            headers["If-None-Match"] = cached_meta["etag"]
        if cached_meta.get("last_modified"):
            headers["If-Modified-Since"] = cached_meta["last_modified"]

    req = urllib.request.Request(url, headers=headers)
    try:
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            raw = resp.read()
            if resp.headers.get("Content-Encoding", "").lower() == "gzip":
                raw = gzip.decompress(raw)
            html_text = raw.decode("utf-8", errors="replace")
            body_path.write_text(html_text, encoding="utf-8")
            meta_path.write_text(
                json.dumps(
                    {
                        "url": url,
                        "etag": resp.headers.get("ETag", ""),
                        "last_modified": resp.headers.get("Last-Modified", ""),
                    },
                    indent=2,
                ),
                encoding="utf-8",
            )
    except urllib.error.HTTPError as exc:
        if exc.code == 304 and body_path.exists():
            return body_path.read_text(encoding="utf-8")
        raise

    if delay > 0:
        time.sleep(delay)
    return html_text


def write_bundle(
    entries: List[dict],
    output_dir: Path,
    now_utc: Optional[dt.datetime] = None,
) -> Tuple[Path, Path]:
    """Write the dated AO3 FAQ & Glossary JSON bundle and companion manifest."""
    output_dir.mkdir(parents=True, exist_ok=True)
    now = now_utc or dt.datetime.now(dt.timezone.utc)
    snapshot_date = now.strftime("%Y-%m-%d")
    generated_at = now.strftime("%Y-%m-%dT%H:%M:%SZ")

    glossary_count = sum(1 for e in entries if e.get("kind") == "glossary")
    faq_count = sum(1 for e in entries if e.get("kind") == "faq")

    bundle_filename = f"ao3_faq_glossary_{snapshot_date}.json"
    bundle_path = output_dir / bundle_filename
    manifest_path = output_dir / "ao3_faq_glossary_manifest.json"

    bundle = {
        "schema_version": 1,
        "source": "Archive of Our Own FAQ & Glossary",
        "snapshot_date": snapshot_date,
        "generated_at": generated_at,
        "glossary_count": glossary_count,
        "faq_count": faq_count,
        "entries": entries,
    }
    bundle_path.write_text(json.dumps(bundle, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")

    manifest = {
        "schema_version": 1,
        "source": "Archive of Our Own FAQ & Glossary",
        "snapshot_date": snapshot_date,
        "generated_at": generated_at,
        "filename": bundle_filename,
        "glossary_count": glossary_count,
        "faq_count": faq_count,
        "total_entries": len(entries),
        "bytes": bundle_path.stat().st_size,
    }
    manifest_path.write_text(json.dumps(manifest, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
    return bundle_path, manifest_path


def parse_args(argv: Optional[List[str]] = None) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Build a dated offline JSON bundle of AO3 Glossary and FAQ entries for Nectar Look Up."
    )
    parser.add_argument("--output-dir", type=Path, default=Path("lookup_snapshots"), help="Output directory")
    parser.add_argument("--cache-dir", type=Path, default=None, help="HTTP cache directory (default: <output-dir>/.ao3_http_cache)")
    parser.add_argument("--delay", type=float, default=2.5, help="Seconds to wait between live HTTP fetches (default: 2.5)")
    parser.add_argument("--max-summary-chars", type=int, default=280, help="Max characters per entry summary (default: 280)")
    parser.add_argument("--glossary-only", action="store_true", help="Fetch only the AO3 Glossary page (skip FAQ category pages)")
    parser.add_argument("--user-agent", default=DEFAULT_USER_AGENT, help="Polite User-Agent header")
    return parser.parse_args(argv)


def main(argv: Optional[List[str]] = None) -> int:
    args = parse_args(argv)
    cache_dir = args.cache_dir or (args.output_dir / ".ao3_http_cache")
    entries: List[dict] = []

    print(f"Fetching AO3 Glossary: {AO3_GLOSSARY_URL}")
    glossary_html = fetch_html_cached(
        AO3_GLOSSARY_URL,
        cache_dir=cache_dir,
        user_agent=args.user_agent,
        delay=args.delay,
    )
    glossary_parser = AO3GlossaryParser(AO3_GLOSSARY_URL, max_summary_chars=args.max_summary_chars)
    glossary_parser.feed(glossary_html)
    entries.extend(glossary_parser.entries)
    print(f"  Parsed {len(glossary_parser.entries)} glossary terms")

    if not args.glossary_only:
        print(f"Fetching AO3 FAQ index: {AO3_FAQ_INDEX_URL}")
        index_html = fetch_html_cached(
            AO3_FAQ_INDEX_URL,
            cache_dir=cache_dir,
            user_agent=args.user_agent,
            delay=args.delay,
        )
        index_parser = AO3FAQIndexParser()
        index_parser.feed(index_html)
        print(f"  Discovered {len(index_parser.slugs)} FAQ category pages")

        for i, slug in enumerate(index_parser.slugs, start=1):
            page_url = f"{AO3_BASE_URL}/faq/{slug}?language_id=en"
            print(f"  [{i}/{len(index_parser.slugs)}] Fetching {slug}...")
            page_html = fetch_html_cached(
                page_url,
                cache_dir=cache_dir,
                user_agent=args.user_agent,
                delay=args.delay,
            )
            page_parser = AO3FAQPageParser(page_url, slug=slug, max_summary_chars=args.max_summary_chars)
            page_parser.feed(page_html)
            entries.extend(page_parser.entries)

    bundle_path, manifest_path = write_bundle(entries, output_dir=args.output_dir)
    size_kb = bundle_path.stat().st_size / 1024.0
    print(f"Done! Wrote {len(entries)} entries ({size_kb:.1f} KB) to {bundle_path}")
    print(f"Manifest written to {manifest_path}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())