# SPDX-License-Identifier: AGPL-3.0-only
# Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

import json
import os
import re
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parents[3]
README = (ROOT / "README.md").read_text(encoding="utf-8")
TEXT = re.sub(r"^```.*?^```", "", README, flags=re.S | re.M)  # code samples hold no links
WEBSITE = Path(os.environ.get("ZEN_UI_WEBSITE_DIR", ROOT.parent / "website"))
DOCS_URL = "https://zen-labs.org/zen-os/docs/"
BLOB_URL = "https://github.com/xZenLabs/zen-os/blob/main/"

TARGETS = [
    *re.findall(r"\]\(([^)\s]+)\)", TEXT),
    *re.findall(r"\b(?:src|href)=\"([^\"]+)\"", TEXT),
    *(url.split()[0] for srcset in re.findall(r"\bsrcset=\"([^\"]+)\"", TEXT) for url in srcset.split(",")),
]
DOC_SLUGS = [target.removeprefix(DOCS_URL) for target in TARGETS if target.startswith(DOCS_URL)]
BLOB_PATHS = [target.removeprefix(BLOB_URL) for target in TARGETS if target.startswith(BLOB_URL)]


def _anchor(heading: str) -> str:
    return re.sub(r"[^\w\- ]", "", heading.strip().lower()).replace(" ", "-")


def _deployed(path: str) -> bool:
    # What .github/workflows/deploy-pages.yml copies to the site.
    return re.fullmatch(r"[^/]+\.md", path) is not None or path.startswith(("images/", "icons/")) \
        or path == "locales/README.md"


def test_relative_links_and_images_resolve_on_the_site() -> None:
    local = [re.split(r"[#?]", target)[0].removeprefix("./") for target in TARGETS
             if not re.match(r"[a-z]+:", target) and not target.startswith("#")]
    assert local
    assert not [path for path in local if not (ROOT / path).exists()]
    assert not [path for path in local if not _deployed(path)]


def test_repository_links_name_files_in_the_tree() -> None:
    assert BLOB_PATHS
    assert not [path for path in BLOB_PATHS if not (ROOT / path).is_file()]


def test_website_docs_links_name_repository_docs() -> None:
    assert DOC_SLUGS
    assert not [slug for slug in DOC_SLUGS if not (ROOT / "docs" / f"{slug}.md").is_file()]


def test_website_docs_links_name_website_pages() -> None:
    pages = WEBSITE / "src" / "content" / "zen-os" / "docs"
    if not pages.is_dir():
        pytest.skip("no website checkout; set ZEN_UI_WEBSITE_DIR")
    assert not [slug for slug in DOC_SLUGS if not (pages / f"{slug}.md").is_file()]
    # A guide the website gained should link there instead of to GitHub.
    assert not [path for path in BLOB_PATHS if path.startswith("docs/") and (pages / Path(path).name).is_file()]


def test_anchors_name_headings() -> None:
    anchors = {_anchor(heading) for heading in re.findall(r"^#+ (.+)$", TEXT, flags=re.M)}
    missing = [target for target in TARGETS if target.startswith("#") and target[1:] not in anchors]
    assert not missing


def test_koreader_versions_match_the_test_pins() -> None:
    pins = json.loads((ROOT / "spec" / "koreader-lock.json").read_text(encoding="utf-8"))
    for runtime in ("stable", "compat"):
        assert pins[runtime]["tag"].removeprefix("v") in README


def test_readme_stays_the_pages_index() -> None:
    # Jekyll renders README.md as the index only while the site has no index page of its own.
    assert not any((ROOT / name).exists() for name in ("index.md", "index.html"))
