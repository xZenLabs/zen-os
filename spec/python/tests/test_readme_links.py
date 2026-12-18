import json
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
README = (ROOT / "README.md").read_text(encoding="utf-8")
TEXT = re.sub(r"^```.*?^```", "", README, flags=re.S | re.M)  # code samples hold no links

TARGETS = [
    *re.findall(r"\]\(([^)\s]+)\)", TEXT),
    *re.findall(r"\b(?:src|href)=\"([^\"]+)\"", TEXT),
    *(url.split()[0] for srcset in re.findall(r"\bsrcset=\"([^\"]+)\"", TEXT) for url in srcset.split(",")),
]


def _anchor(heading: str) -> str:
    return re.sub(r"[^\w\- ]", "", heading.strip().lower()).replace(" ", "-")


def test_relative_links_and_images_resolve() -> None:
    local = [target for target in TARGETS if not re.match(r"[a-z]+:", target) and not target.startswith("#")]
    assert local
    missing = [target for target in local if not (ROOT / re.split(r"[#?]", target)[0]).exists()]
    assert not missing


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
