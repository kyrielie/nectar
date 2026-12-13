#!/usr/bin/env python3
"""Build a dated, gzipped MediaWiki title and redirect triage index for Nectar Look Up.

Designed to be run manually whenever you want to refresh the bundled Fanlore
(or any other MediaWiki site) title snapshot. Uses only the Python 3 standard
library, respects MediaWiki maxlag/Retry-After, and supports resuming from a
checkpoint if interrupted.

Example:
    python3 build_fanlore_index.py --output-dir ./lookup_snapshots
    python3 build_fanlore_index.py --api-url https://bulbapedia.bulbagarden.net/w/api.php --source-name Bulbapedia
"""

from __future__ import annotations

import argparse
import datetime as dt
import gzip
import json
import re
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path
from typing import Dict, List, Optional, Tuple

DEFAULT_API_URL = "https://fanlore.org/w/api.php"
DEFAULT_USER_AGENT = (
    "NectarLookupIndexBuilder/1.0 (manual snapshot; +https://github.com/nectar-app)"
)

PAREN_SUFFIX_RE = re.compile(r"\s*\([^()]{1,60}\)\s*$")
OUTER_PUNCT_RE = re.compile(r"^[\s\"'“”‘’.,;:!?()\[\]{}<>—–-]+|[\s\"'“”‘’.,;:!?()\[\]{}<>—–-]+$")
WHITESPACE_RE = re.compile(r"\s+")


def normalize_key(text: str) -> str:
    """Normalize a title or lookup query for fast case/punctuation-insensitive matching."""
    s = text.replace("_", " ").replace("’", "'").replace("‘", "'")
    s = s.replace("“", '"').replace("”", '"')
    s = WHITESPACE_RE.sub(" ", s).strip().lower()
    s = OUTER_PUNCT_RE.sub("", s)
    if s.endswith("'s") and len(s) > 3:
        s = s[:-2]
    return s.strip()


def extract_bare_alias(title: str) -> Optional[str]:
    """Extract a bare lookup key from a disambiguated title like 'Kintsugi (Metaphor in Fic)'."""
    if not PAREN_SUFFIX_RE.search(title):
        return None
    bare = PAREN_SUFFIX_RE.sub("", title).strip()
    norm = normalize_key(bare)
    return norm if len(norm) >= 2 else None


def slugify_source(name: str) -> str:
    slug = re.sub(r"[^a-z0-9]+", "_", name.lower()).strip("_")
    return slug or "wiki"


def fetch_json_with_backoff(
    url: str,
    user_agent: str,
    timeout: float = 20.0,
    max_retries: int = 5,
) -> dict:
    """Fetch JSON from MediaWiki API with polite Retry-After and maxlag backoff."""
    req = urllib.request.Request(
        url,
        headers={
            "User-Agent": user_agent,
            "Accept": "application/json",
            "Accept-Encoding": "gzip",
        },
    )
    for attempt in range(1, max_retries + 1):
        try:
            with urllib.request.urlopen(req, timeout=timeout) as resp:
                raw = resp.read()
                if resp.headers.get("Content-Encoding", "").lower() == "gzip":
                    raw = gzip.decompress(raw)
                payload = json.loads(raw.decode("utf-8"))
        except urllib.error.HTTPError as exc:
            if exc.code in (429, 503, 502, 504) and attempt < max_retries:
                retry_after = exc.headers.get("Retry-After")
                wait = float(retry_after) if retry_after and retry_after.isdigit() else min(30.0, 2.0 ** attempt)
                print(f"[retry {attempt}/{max_retries}] HTTP {exc.code}; sleeping {wait:.1f}s...", file=sys.stderr)
                time.sleep(wait)
                continue
            raise
        except (urllib.error.URLError, TimeoutError) as exc:
            if attempt < max_retries:
                wait = min(30.0, 2.0 ** attempt)
                print(f"[retry {attempt}/{max_retries}] Network error ({exc}); sleeping {wait:.1f}s...", file=sys.stderr)
                time.sleep(wait)
                continue
            raise

        error_info = payload.get("error")
        if isinstance(error_info, dict) and error_info.get("code") == "maxlag":
            if attempt < max_retries:
                wait = min(30.0, 5.0 * attempt)
                print(f"[maxlag {attempt}/{max_retries}] Server lagged; sleeping {wait:.1f}s...", file=sys.stderr)
                time.sleep(wait)
                continue
            raise RuntimeError(f"MediaWiki maxlag exceeded after {max_retries} attempts: {error_info}")

        if error_info:
            raise RuntimeError(f"MediaWiki API error: {error_info}")

        return payload

    raise RuntimeError("Exhausted retries fetching MediaWiki API")


def build_index_map(titles: List[str]) -> Dict[str, str]:
    """Build normalized_key -> canonical title map with safe bare-title aliases."""
    primary: Dict[str, str] = {}
    secondary_candidates: List[Tuple[str, str]] = []

    for title in titles:
        clean_title = WHITESPACE_RE.sub(" ", title).strip()
        if not clean_title:
            continue
        key = normalize_key(clean_title)
        if not key:
            continue
        # Prefer the first/shorter title if two titles normalize identically.
        if key not in primary or len(clean_title) < len(primary[key]):
            primary[key] = clean_title

        bare = extract_bare_alias(clean_title)
        if bare and bare != key:
            secondary_candidates.append((bare, clean_title))

    for bare_key, canonical in secondary_candidates:
        if bare_key not in primary:
            primary[bare_key] = canonical

    return primary


def write_snapshot(
    index_map: Dict[str, str],
    raw_page_count: int,
    output_dir: Path,
    source_name: str,
    api_url: str,
    now_utc: Optional[dt.datetime] = None,
) -> Tuple[Path, Path]:
    """Write the dated gzipped TSV index and its companion manifest JSON."""
    output_dir.mkdir(parents=True, exist_ok=True)
    now = now_utc or dt.datetime.now(dt.timezone.utc)
    snapshot_date = now.strftime("%Y-%m-%d")
    generated_at = now.strftime("%Y-%m-%dT%H:%M:%SZ")
    slug = slugify_source(source_name)

    tsv_filename = f"{slug}_titles_{snapshot_date}.tsv.gz"
    tsv_path = output_dir / tsv_filename
    manifest_path = output_dir / f"{slug}_titles_manifest.json"

    sorted_items = sorted(index_map.items(), key=lambda kv: kv[0])

    with gzip.open(tsv_path, "wt", encoding="utf-8", compresslevel=9) as gz:
        gz.write(f"# source: {source_name}\n")
        gz.write(f"# api_url: {api_url}\n")
        gz.write(f"# snapshot_date: {snapshot_date}\n")
        gz.write(f"# generated_at: {generated_at}\n")
        gz.write(f"# raw_page_count: {raw_page_count}\n")
        gz.write(f"# index_entry_count: {len(sorted_items)}\n")
        for key, canonical in sorted_items:
            safe_key = key.replace("\t", " ").replace("\n", " ")
            safe_canonical = canonical.replace("\t", " ").replace("\n", " ")
            gz.write(f"{safe_key}\t{safe_canonical}\n")

    manifest = {
        "schema_version": 1,
        "source": source_name,
        "api_url": api_url,
        "snapshot_date": snapshot_date,
        "generated_at": generated_at,
        "filename": tsv_filename,
        "raw_page_count": raw_page_count,
        "index_entry_count": len(sorted_items),
        "compressed_bytes": tsv_path.stat().st_size,
    }
    manifest_path.write_text(json.dumps(manifest, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
    return tsv_path, manifest_path


def load_checkpoint(path: Path) -> Tuple[Optional[str], List[str]]:
    if not path.exists():
        return None, []
    data = json.loads(path.read_text(encoding="utf-8"))
    return data.get("apcontinue"), list(data.get("titles", []))


def save_checkpoint(path: Path, apcontinue: Optional[str], titles: List[str]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_suffix(".tmp")
    tmp.write_text(
        json.dumps({"apcontinue": apcontinue, "titles": titles}, ensure_ascii=False),
        encoding="utf-8",
    )
    tmp.replace(path)


def fetch_all_titles(
    api_url: str,
    user_agent: str,
    delay: float,
    maxlag: int,
    checkpoint_path: Path,
    limit: Optional[int] = None,
    keep_checkpoint: bool = False,
) -> List[str]:
    apcontinue, titles = load_checkpoint(checkpoint_path)
    if titles:
        print(f"Resuming from checkpoint: {len(titles)} titles already fetched (apcontinue={apcontinue!r})")

    batch_num = 0
    while True:
        params = {
            "action": "query",
            "list": "allpages",
            "apnamespace": "0",
            "apfilterredir": "all",
            "aplimit": "500",
            "format": "json",
            "formatversion": "2",
            "maxlag": str(maxlag),
        }
        if apcontinue:
            params["apcontinue"] = apcontinue

        url = f"{api_url}?{urllib.parse.urlencode(params)}"
        payload = fetch_json_with_backoff(url, user_agent=user_agent)
        pages = payload.get("query", {}).get("allpages", [])
        for page in pages:
            title = page.get("title")
            if isinstance(title, str):
                titles.append(title)

        batch_num += 1
        next_continue = payload.get("continue", {}).get("apcontinue")
        print(f"Batch {batch_num}: +{len(pages)} titles (total: {len(titles)})")

        if limit and len(titles) >= limit:
            titles = titles[:limit]
            break

        if not next_continue:
            break

        apcontinue = next_continue
        if batch_num % 5 == 0:
            save_checkpoint(checkpoint_path, apcontinue, titles)

        if delay > 0:
            time.sleep(delay)

    if not keep_checkpoint and checkpoint_path.exists():
        checkpoint_path.unlink()

    return titles


def parse_args(argv: Optional[List[str]] = None) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Generate a dated, gzipped MediaWiki title & redirect triage index for Nectar Look Up."
    )
    parser.add_argument("--api-url", default=DEFAULT_API_URL, help=f"MediaWiki api.php URL (default: {DEFAULT_API_URL})")
    parser.add_argument("--source-name", default="Fanlore", help="Display name for this wiki (default: Fanlore)")
    parser.add_argument("--output-dir", type=Path, default=Path("lookup_snapshots"), help="Output directory")
    parser.add_argument("--delay", type=float, default=1.0, help="Seconds to wait between API pages (default: 1.0)")
    parser.add_argument("--maxlag", type=int, default=5, help="MediaWiki maxlag parameter in seconds (default: 5)")
    parser.add_argument("--user-agent", default=DEFAULT_USER_AGENT, help="Polite User-Agent header")
    parser.add_argument("--checkpoint", type=Path, default=None, help="Optional checkpoint file path for resuming")
    parser.add_argument("--limit", type=int, default=None, help="Optional max titles to fetch (for test runs)")
    parser.add_argument("--keep-checkpoint", action="store_true", help="Keep checkpoint file after completion")
    return parser.parse_args(argv)


def main(argv: Optional[List[str]] = None) -> int:
    args = parse_args(argv)
    slug = slugify_source(args.source_name)
    checkpoint_path = args.checkpoint or (args.output_dir / f".{slug}_checkpoint.json")

    titles = fetch_all_titles(
        api_url=args.api_url,
        user_agent=args.user_agent,
        delay=args.delay,
        maxlag=args.maxlag,
        checkpoint_path=checkpoint_path,
        limit=args.limit,
        keep_checkpoint=args.keep_checkpoint,
    )
    index_map = build_index_map(titles)
    tsv_path, manifest_path = write_snapshot(
        index_map=index_map,
        raw_page_count=len(titles),
        output_dir=args.output_dir,
        source_name=args.source_name,
        api_url=args.api_url,
    )
    size_kb = tsv_path.stat().st_size / 1024.0
    print(f"Done! Wrote {len(index_map)} index entries ({size_kb:.1f} KB) to {tsv_path}")
    print(f"Manifest written to {manifest_path}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())