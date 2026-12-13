#!/usr/bin/env python3
"""Tiny build tool for the static ePhone docs.

Usage:
  python3 scripts/docs-tool.py index
  python3 scripts/docs-tool.py check
"""

from __future__ import annotations

import hashlib
import json
import sys
from html.parser import HTMLParser
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DOCS = ROOT / "docs"
IPA = DOCS / "download" / "ePhone-1.4.7-adhoc.ipa"
IPA_SIZE = 10_551_913
IPA_SHA256 = "ba0ccdb06bac74db3dad6aa2ffa109d17532f2fd682d85c8e498eaa1cfe06ec3"

PAGES = [
    "index.html",
    "getting-started.html",
    "installation.html",
    "download.html",
    "linux.html",
    "brands.html",
    "data.html",
    "troubleshooting.html",
    "faq.html",
    "core.html",
    "engine.html",
    "images.html",
    "build.html",
    "credits.html",
]

# Elements whose text is not part of the readable page.
SKIP_TEXT = {"script", "style", "nav", "aside", "footer", "button", "svg"}
BLOCK_TAGS = {"p", "li", "td", "th", "pre", "div", "section", "h1", "h2", "h3", "br"}


class PageParser(HTMLParser):
    def __init__(self) -> None:
        super().__init__(convert_charrefs=True)
        self.in_main = False
        self.current_file = ""
        self.skip_depth = 0
        self.page_title = ""
        self.h1 = ""
        self.h1_parts: list[str] = []
        self.in_h1 = False
        self.capture_section = False
        self.section_parts: list[str] = []
        self.section = ""
        self.section_id = ""
        self.buffer: list[str] = []
        self.entries: list[dict[str, str]] = []

    def handle_starttag(self, tag: str, attrs: list[tuple[str, str | None]]) -> None:
        attributes = dict(attrs)
        if tag == "main":
            self.in_main = True
        if not self.in_main:
            if tag == "title":
                self.capture_section = True
                self.section_parts = []
            return
        if tag in SKIP_TEXT:
            self.skip_depth += 1
        if tag == "h1":
            self.in_h1 = True
            self.h1_parts = []
        if tag == "h2":
            self.flush()
            self.section = ""
            self.section_parts = []
            self.section_id = attributes.get("id") or ""
            self.capture_section = True
        if tag in BLOCK_TAGS and self.buffer:
            self.buffer.append(" ")

    def handle_endtag(self, tag: str) -> None:
        if tag == "main":
            self.flush()
            self.in_main = False
        if not self.in_main and tag == "title" and self.capture_section:
            self.capture_section = False
            self.page_title = "".join(self.section_parts).strip()
            return
        if not self.in_main:
            return
        if tag in SKIP_TEXT and self.skip_depth > 0:
            self.skip_depth -= 1
        if tag == "h1" and self.in_h1:
            self.in_h1 = False
            self.h1 = " ".join("".join(self.h1_parts).split())
        if tag == "h2" and self.capture_section:
            self.capture_section = False
            self.section = " ".join("".join(self.section_parts).split())
        if tag in BLOCK_TAGS and self.buffer:
            self.buffer.append(" ")

    def handle_data(self, data: str) -> None:
        if not self.in_main:
            if self.capture_section:
                self.section_parts.append(data)
            return
        if self.skip_depth > 0:
            return
        if self.in_h1:
            self.h1_parts.append(data)
            return
        if self.capture_section:
            self.section_parts.append(data)
            return
        self.buffer.append(data)

    def flush(self) -> None:
        text = " ".join("".join(self.buffer).split())
        self.buffer = []
        if len(text) < 24:
            return
        if len(text) > 240:
            text = text[:240].rsplit(" ", 1)[0] + "…"
        page = self.page_title.split(" · ")[0].strip() or "ePhone Docs"
        if page.startswith("ePhone Docs"):
            page = "Overview"
        if self.section:
            title = self.section
            url = self.current_file + ("#" + self.section_id if self.section_id else "")
        else:
            title = page
            url = self.current_file
        self.entries.append(
            {
                "title": title,
                "section": page,
                "text": text,
                "url": url,
            }
        )


class LinkParser(HTMLParser):
    def __init__(self) -> None:
        super().__init__(convert_charrefs=True)
        self.refs: list[tuple[str, str]] = []
        self.ids: set[str] = set()
        self.duplicate_ids: set[str] = set()
        self.meta: dict[str, str] = {}
        self.canonical = ""

    def handle_starttag(self, tag: str, attrs: list[tuple[str, str | None]]) -> None:
        attributes = dict(attrs)
        element_id = attributes.get("id")
        if element_id:
            if element_id in self.ids:
                self.duplicate_ids.add(element_id)
            self.ids.add(element_id)
        if tag == "meta":
            key = attributes.get("name") or attributes.get("property")
            if key and attributes.get("content") is not None:
                self.meta[key] = attributes["content"]
        if tag == "link" and attributes.get("rel") == "canonical":
            self.canonical = attributes.get("href") or ""
        for name in ("href", "src"):
            value = attributes.get(name)
            if value:
                self.refs.append((name, value))


def parse_page(path: Path) -> PageParser:
    parser = PageParser()
    parser.current_file = path.name
    parser.feed(path.read_text(encoding="utf-8"))
    parser.close()
    parser.flush()
    return parser


def build_index() -> None:
    entries: list[dict[str, str]] = []
    for name in PAGES:
        path = DOCS / name
        if not path.exists():
            raise SystemExit(f"missing page: {name}")
        parser = parse_page(path)
        if not parser.h1:
            raise SystemExit(f"missing h1: {name}")
        entries.extend(parser.entries)

    output = DOCS / "assets" / "search-index.json"
    output.write_text(
        json.dumps(entries, ensure_ascii=False, separators=(",", ":")) + "\n",
        encoding="utf-8",
    )
    print(f"wrote {output.relative_to(ROOT)} ({len(entries)} entries)")


def check_links() -> int:
    problems: list[str] = []
    files = [DOCS / name for name in PAGES] + [DOCS / "404.html"]
    parsed: dict[Path, LinkParser] = {}
    for path in files:
        parser = LinkParser()
        parser.feed(path.read_text(encoding="utf-8"))
        parser.close()
        parsed[path] = parser

    for path, parser in parsed.items():
        if path.name == "404.html":
            continue
        if parser.duplicate_ids:
            problems.append(f"{path.name}: duplicate ids {sorted(parser.duplicate_ids)}")
        for key in ("description", "og:image", "og:url"):
            if not parser.meta.get(key):
                problems.append(f"{path.name}: missing meta {key}")
        if not parser.canonical:
            problems.append(f"{path.name}: missing canonical link")
        for attr, value in parser.refs:
            if value.startswith(("http://", "https://", "mailto:", "data:", "tel:")):
                continue
            if value.startswith("#"):
                if value[1:] and value[1:] not in parser.ids:
                    problems.append(f"{path.name}: missing anchor {value}")
                continue
            target_name, _, anchor = value.partition("#")
            target = (path.parent / target_name).resolve()
            if not target.exists():
                problems.append(f"{path.name}: missing {attr} target {value}")
                continue
            if anchor:
                target_parser = parsed.get(target)
                if target_parser is None:
                    check = LinkParser()
                    check.feed(target.read_text(encoding="utf-8"))
                    check.close()
                    target_parser = check
                if anchor not in target_parser.ids:
                    problems.append(f"{path.name}: missing anchor {value}")

    if not IPA.exists():
        problems.append(f"missing IPA: {IPA.relative_to(ROOT)}")
    else:
        size = IPA.stat().st_size
        if size != IPA_SIZE:
            problems.append(f"IPA size is {size}, expected {IPA_SIZE}")
        digest = hashlib.sha256(IPA.read_bytes()).hexdigest()
        if digest != IPA_SHA256:
            problems.append(f"IPA SHA-256 is {digest}, expected {IPA_SHA256}")

    sha_file = DOCS / "download" / "SHA256.txt"
    if not sha_file.exists():
        problems.append("missing download/SHA256.txt")
    else:
        sha_text = sha_file.read_text(encoding="utf-8")
        if IPA_SHA256 not in sha_text or IPA.name not in sha_text:
            problems.append("download/SHA256.txt does not match the IPA")

    sitemap = (DOCS / "sitemap.xml").read_text(encoding="utf-8")
    for name in PAGES:
        expected = "https://runcontainer-7.github.io/ePhone/"
        if name != "index.html":
            expected += name
        if expected not in sitemap:
            problems.append(f"sitemap.xml is missing {name}")

    if not (DOCS / "assets" / "search-index.json").exists():
        problems.append("missing assets/search-index.json")

    if problems:
        print("docs check failed:")
        for problem in problems:
            print("  -", problem)
        return 1
    print(f"docs check ok: {len(files)} pages, local links and IPA verified")
    return 0


def main() -> int:
    if len(sys.argv) != 2 or sys.argv[1] not in {"index", "check"}:
        print(__doc__.strip())
        return 2
    if sys.argv[1] == "index":
        build_index()
        return 0
    return check_links()


if __name__ == "__main__":
    raise SystemExit(main())
