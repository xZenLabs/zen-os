"""The website-screenshot catalog as screenshot-net frames, on committed fixture books only."""

import os
import re
import time
import zipfile
from pathlib import Path
from xml.sax.saxutils import escape

import pytest

from fixtures import EPUB_LIBRARY_FIXTURES, _write_zip
from website_screenshots import CaptureWorkflow, ResolvedBook, load_catalog, load_profile
from zen_driver import golden_dir, record_golden


pytestmark = pytest.mark.skipif(
    os.environ.get("ZEN_UI_RUN_EMULATOR") != "1" or golden_dir() is None,
    reason="set ZEN_UI_RUN_EMULATOR=1 and ZEN_UI_GOLDEN_DIR to run the screenshot net",
)

PROFILE = Path(__file__).parents[1] / "website_screenshot_books.example.json"
SOURCES = ("figure-gallery-bindings", "trees")  # with covers: placeholder covers get their title late
READER_SOURCE = "wasteland"  # long enough for the reader scenarios' page 10
# The Launcher no longer has a book-details page, so these two cannot be produced.
STALE = frozenset(("reader_launcher_book_details", "reader_book_details"))


@pytest.fixture
def showcase_timezone(monkeypatch):
    # The workflow turns its fixed local time into timestamps in this process's zone.
    monkeypatch.setenv("TZ", "America/New_York")
    time.tzset()
    yield
    monkeypatch.undo()
    time.tzset()


def _retitled(source: Path, target: Path, title: str, authors: str) -> Path:
    """Copy a fixture EPUB under the profile's title: the scenarios find books by embedded title."""
    with zipfile.ZipFile(source) as archive:
        members = {name: archive.read(name) for name in archive.namelist() if not name.endswith("/")}
    package = next(name for name in members if name.endswith(".opf"))
    opf = re.sub(r"<dc:creator.*?</dc:creator>", "", members[package].decode(), flags=re.S)
    members[package] = re.sub(
        r"<dc:title.*?</dc:title>",
        lambda _match: f"<dc:title>{escape(title)}</dc:title><dc:creator>{escape(authors)}</dc:creator>",
        opf, count=1, flags=re.S,
    ).encode()
    _write_zip(target, members)
    return target


def _fixture_books(root: Path) -> tuple[list[ResolvedBook], str | None]:
    _calibre_root, requests, quote = load_profile(PROFILE)
    root.mkdir()
    books = []
    for index, request in enumerate(requests):
        stem = READER_SOURCE if request.role == "reader" else SOURCES[index % len(SOURCES)]
        authors = request.authors or (
            "Andy Weir" if "Novel" in request.expected_title else "Showcase Author"
        )
        source = _retitled(
            EPUB_LIBRARY_FIXTURES / f"{stem}123456789011.epub", root / f"{index:02d}.epub",
            request.expected_title, authors,
        )
        books.append(ResolvedBook(
            None, request.expected_title, authors, None, source, request.role, "EPUB",
        ))
    return books, quote


# The icon-pack sessions need packs installed under KOREADER_DIR/icons/zen and stay out of the net.
# end_book opens its book from the Library, so it cannot follow the reader scenarios in one emulator.
@pytest.mark.parametrize("group", ["general", "reader", "end_book"])
def test_catalog_renders_net_frames(group: str, tmp_path: Path, showcase_timezone) -> None:
    books, quote = _fixture_books(tmp_path / "books")
    scenarios = [
        scenario for scenario in load_catalog()
        if scenario.id not in STALE
        and (scenario.id if scenario.id == "end_book" else scenario.session) == group
    ]
    run_dir = tmp_path / "frames"
    report = CaptureWorkflow(
        Path(os.environ["KOREADER_DIR"]), scenarios, books, run_dir, None,
        quote=quote, inherit_settings=False, frame_interval=2,
    ).run()
    failed = {
        result["id"]: result["error"] for result in report["results"] if result["status"] != "passed"
    }
    assert not failed, failed
    for scenario in scenarios:
        record_golden(run_dir / scenario.filename)
