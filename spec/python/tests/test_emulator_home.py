# SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
# Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

import json
import os
import re
import shutil
import sqlite3
import tempfile
import time
from pathlib import Path

import pytest
from PIL import Image

from fixtures import build_library
from zen_driver import (
    GOLDEN_CLOCK, ZenDriver, golden_dir, launch, normalize_visible_text, stop, wait_for_socket,
)


pytestmark = pytest.mark.skipif(
    os.environ.get("ZEN_UI_RUN_EMULATOR") != "1",
    reason="set ZEN_UI_RUN_EMULATOR=1 to run a real KOReader emulator",
)


def _seed_history_books(ko_home: Path, books: list[Path]) -> None:
    ko_home.joinpath("history.lua").write_text(
        "return {\n"
        + "\n".join(
            "  { time = " + str(1704067200 - index)
            + ", file = " + json.dumps(str(book.resolve())) + " },"
            for index, book in enumerate(books)
        )
        + "\n}\n",
        encoding="utf-8",
    )


def _seed_history(ko_home: Path, book: Path) -> None:
    _seed_history_books(ko_home, [book])


def _seed_home_settings(
    ko_home: Path, *, show_strip_titles: bool = True, two_row_strip: bool = False
) -> None:
    settings = ko_home / "settings" / "ZenOS"
    settings.mkdir(parents=True, exist_ok=True)
    source = """return {
  version = 1,
  presets = {},
  settings = {
    show_status_bar = false,
    rows = {
      capacity_units = 10,
      layout_schema_version = 2,
      order = { "featured", "strip", "quotes", "reading_goals", "stats_triplet" },
      enabled = {
        featured = true, strip = true, quotes = true,
        reading_goals = true, stats_triplet = true,
      },
    },
    modules = {
      featured = {
        default_source = { kind = "recent" },
        interactive = true, show_description = true,
        show_status_bar = false,
        progress_meta = { left = "percent", right = "total_pages" },
      },
      stats_triplet = {},
      reading_goals = {},
      strip = {
        count = 4, interactive = true, order = "default",
        show_strip_titles = true, two_rows = false,
        default_source = { kind = "recent" },
        sources = {
          recent = {
            filter_unread = false, filter_tbr = false, filter_finished = false,
          },
          custom = { paths = {} }, tag = { tag = nil },
        },
        controls = {
          enabled = true,
          order = { "recent", "to_be_read", "tags" },
          show_buttons = { recent = true, to_be_read = true, tags = true },
          labels = { tags = "Tags" }, custom_buttons = {}, next_custom_id = 0,
        },
      },
      quotes = {},
    },
    quotes = {
      rotation = "daily", show_author = true, show_title = true,
      sources = { default = true },
    },
  },
}
"""
    source = source.replace(
        "show_strip_titles = true",
        f"show_strip_titles = {str(show_strip_titles).lower()}",
    )
    if two_row_strip:
        source = source.replace(
            "featured = true, strip = true, quotes = true,\n"
            "        reading_goals = true, stats_triplet = true,",
            "featured = true, strip = true, quotes = false,\n"
            "        reading_goals = false, stats_triplet = false,",
        )
        source = source.replace(
            "count = 4, interactive = true, order = \"default\",",
            "count = 8, interactive = true, order = \"default\",",
        )
        source = source.replace("two_rows = false", "two_rows = true")
    settings.joinpath("home.lua").write_text(
        source,
        encoding="utf-8",
    )


_BOOKINFO_SCHEMA = """
            PRAGMA user_version=20201210;
            CREATE TABLE bookinfo (
                bcid INTEGER PRIMARY KEY AUTOINCREMENT,
                directory TEXT NOT NULL, filename TEXT NOT NULL,
                filesize INTEGER, filemtime INTEGER, in_progress INTEGER,
                unsupported TEXT, cover_fetched TEXT, has_meta TEXT,
                has_cover TEXT, cover_sizetag TEXT, ignore_meta TEXT,
                ignore_cover TEXT, pages INTEGER, title TEXT, authors TEXT,
                series TEXT, series_index REAL, language TEXT, keywords TEXT,
                description TEXT, cover_w INTEGER, cover_h INTEGER,
                cover_bb_type INTEGER, cover_bb_stride INTEGER, cover_bb_data BLOB
            );
            CREATE UNIQUE INDEX dir_filename ON bookinfo(directory, filename);
            CREATE TABLE config (key TEXT PRIMARY KEY, value TEXT);
        """


def _seed_library_index(ko_home: Path, books: list[tuple[Path, str]]) -> None:
    """The cover browser's index with these books and titles, the first the newest file."""
    database = ko_home / "settings" / "bookinfo_cache.sqlite3"
    database.parent.mkdir(parents=True, exist_ok=True)
    with sqlite3.connect(database) as connection:
        connection.executescript(_BOOKINFO_SCHEMA)
        for age, (book, title) in enumerate(books):
            canonical = book.resolve()
            connection.execute(
                """INSERT INTO bookinfo (
                    directory, filename, filesize, filemtime, in_progress, cover_fetched, has_meta, title, authors
                ) VALUES (?, ?, ?, ?, 0, 'Y', 'Y', ?, 'Zen Author')""",
                (str(canonical.parent) + "/", canonical.name, canonical.stat().st_size, 1_700_000_000 - age, title),
            )


def _seed_bookinfo(
    ko_home: Path,
    book: Path,
    description: str = "A deterministic featured-book description.",
) -> None:
    database = ko_home / "settings" / "bookinfo_cache.sqlite3"
    database.parent.mkdir(parents=True, exist_ok=True)
    canonical = book.resolve()
    stat = canonical.stat()
    with sqlite3.connect(database) as connection:
        connection.executescript(_BOOKINFO_SCHEMA)
        connection.execute(
            """INSERT INTO bookinfo (
                directory, filename, filesize, filemtime, in_progress,
                cover_fetched, has_meta, title, authors, description,
                series, series_index, keywords
            ) VALUES (?, ?, ?, ?, 0, 'Y', 'Y', ?, ?, ?, ?, ?, ?)""",
            (
                str(canonical.parent) + "/",
                canonical.name,
                stat.st_size,
                int(stat.st_mtime),
                "Alpha Home",
                "Zen Author",
                description,
                "Zen Series",
                1,
                "Focus, Testing",
            ),
        )


def _seed_reading_days(ko_home: Path, day_offsets: list[int]) -> None:
    """A statistics database with ten minutes read on each of these days before the pinned clock."""
    database = ko_home / "settings" / "statistics.sqlite3"
    database.parent.mkdir(parents=True, exist_ok=True)
    with sqlite3.connect(database) as connection:
        connection.executescript("""
            PRAGMA user_version=20221111;
            CREATE TABLE book (
                id INTEGER PRIMARY KEY AUTOINCREMENT, title TEXT, authors TEXT,
                notes INTEGER, last_open INTEGER, highlights INTEGER, pages INTEGER,
                series TEXT, language TEXT, md5 TEXT, total_read_time INTEGER,
                total_read_pages INTEGER
            );
            CREATE UNIQUE INDEX book_title_authors_md5 ON book(title, authors, md5);
            CREATE TABLE page_stat_data (
                id_book INTEGER, page INTEGER NOT NULL DEFAULT 0,
                start_time INTEGER NOT NULL DEFAULT 0, duration INTEGER NOT NULL DEFAULT 0,
                total_pages INTEGER NOT NULL DEFAULT 0,
                UNIQUE (id_book, page, start_time)
            );
            CREATE INDEX page_stat_data_start_time ON page_stat_data(start_time);
            CREATE TABLE numbers (number INTEGER PRIMARY KEY);
            CREATE VIEW page_stat AS
                SELECT id_book, first_page + idx - 1 AS page, start_time,
                       duration / (last_page - first_page + 1) AS duration
                FROM (
                    SELECT id_book, page, total_pages, pages, start_time, duration,
                        ((page - 1) * pages) / total_pages + 1 AS first_page,
                        max(((page - 1) * pages) / total_pages + 1,
                            (page * pages) / total_pages) AS last_page,
                        idx
                    FROM page_stat_data
                    JOIN book ON book.id = id_book
                    JOIN (SELECT number AS idx FROM numbers) AS N
                      ON idx <= (last_page - first_page + 1)
                );
            INSERT INTO book VALUES (1, 'Alpha', 'Ada', 0, 0, 0, 300, NULL, 'en', 'a', 6000, 100);
        """)
        connection.executemany("INSERT INTO numbers(number) VALUES (?)", ((n,) for n in range(1, 1001)))
        connection.executemany(
            "INSERT INTO page_stat_data VALUES (1, ?, ?, 60, 300)",
            ((offset * 10 + page, GOLDEN_CLOCK - offset * 86400 - 3600 + page * 60)
             for offset in day_offsets for page in range(1, 11)),
        )


def _seed_page_count_sidecar(book: Path) -> None:
    sidecar = book.with_suffix(".sdr")
    sidecar.mkdir()
    sidecar.joinpath("metadata.epub.lua").write_text(
        "return { doc_pages = 120, pagemap_use_page_labels = true, "
        "pagemap_doc_pages = 85 }\n",
        encoding="utf-8",
    )


def _wait_for_home(
    driver: ZenDriver,
    required_texts: set[str] | None = None,
    required_book_paths: set[str] | None = None,
    minimum_widget_count: int = 5,
    required_state_keys: set[str] | None = None,
) -> dict[str, object]:
    deadline = time.monotonic() + 30
    latest: dict[str, object] = {}
    while time.monotonic() < deadline:
        response = driver.command("home_state")
        latest = response.get("home", {})
        visible_texts = {
            normalize_visible_text(str(value))
            for value in latest.get("visible_texts", [])
        }
        latest["visible_texts"] = sorted(visible_texts)
        book_paths = set(latest.get("book_paths", []))
        if latest.get("active") \
                and len(latest.get("widget_ids", [])) >= minimum_widget_count \
                and (not required_texts or required_texts <= visible_texts) \
                and (not required_book_paths or required_book_paths <= book_paths) \
                and (not required_state_keys or required_state_keys <= latest.keys()):
            return latest
        time.sleep(0.25)
    raise AssertionError(f"Home widgets did not become ready: {latest}")


def test_two_row_strip_matches_top_and_bottom_spacing() -> None:
    runtime = Path(os.environ["KOREADER_DIR"])
    with tempfile.TemporaryDirectory(prefix="zen-ui-home-two-row-strip-") as temporary:
        root = Path(temporary)
        ko_home = root / "home"
        ko_home.mkdir()
        library = root / "library"
        fixture = build_library(library)
        books = [fixture["epub"]]
        for index in range(2, 9):
            book = library / f"Two Row Strip {index}.epub"
            book.write_bytes(fixture["epub"].read_bytes())
            books.append(book)
        _seed_home_settings(ko_home, show_strip_titles=False, two_row_strip=True)
        _seed_bookinfo(ko_home, fixture["epub"])
        _seed_history_books(ko_home, books)
        socket_path = root / "driver.sock"
        process = launch(
            runtime,
            ko_home,
            socket_path,
            library.resolve(),
            env_overrides={
                "EMULATE_READER_W": "562",
                "EMULATE_READER_H": "725",
            },
        )
        try:
            wait_for_socket(socket_path)
            driver = ZenDriver(socket_path)
            assert driver.command("activate_navbar_tab", id="home")["ok"] is True
            home = _wait_for_home(
                driver,
                required_book_paths={str(book.resolve()) for book in books[1:]},
                minimum_widget_count=2,
                required_state_keys={"bottom_visual_inset"},
            )
            assert abs(
                int(home["bottom_visual_inset"])
                - int(home["top_visual_inset"])
            ) <= 2, home
            assert int(home["top_visual_inset"]) == max(
                int(home["page_padding"]), int(home["row_gap"]) * 2
            ), home
            assert int(home["visual_gaps"][0]) > int(home["top_visual_inset"]), home
        finally:
            stop(process)


def test_wrapped_featured_absorbs_space_above_compact_stats() -> None:
    runtime = Path(os.environ["KOREADER_DIR"])
    with tempfile.TemporaryDirectory(prefix="zen-ui-home-wrapped-featured-") as temporary:
        root = Path(temporary)
        ko_home = root / "home"
        ko_home.mkdir()
        library = root / "library"
        fixture = build_library(library)
        _seed_home_settings(ko_home)
        settings_path = ko_home / "settings" / "ZenOS" / "home.lua"
        settings_source = settings_path.read_text(encoding="utf-8")
        settings_source = settings_source.replace(
            'order = { "featured", "strip", "quotes", "reading_goals", "stats_triplet" },',
            'order = { "featured", "stats_triplet" },',
        ).replace(
            "featured = true, strip = true, quotes = true,\n"
            "        reading_goals = true, stats_triplet = true,",
            "featured = true, strip = false, quotes = false,\n"
            "        reading_goals = false, stats_triplet = true,",
        ).replace(
            "interactive = true, show_description = true,",
            "interactive = true, show_description = true,\n"
            "        wrap_description_text = true,",
        )
        settings_path.write_text(settings_source, encoding="utf-8")
        _seed_bookinfo(
            ko_home,
            fixture["epub"],
            "A long description that should claim all space not needed by stats. " * 30,
        )
        _seed_history(ko_home, fixture["epub"])
        sidecar = fixture["epub"].with_suffix(".sdr")
        sidecar.mkdir()
        sidecar.joinpath("metadata.epub.lua").write_text(
            'return { percent_finished = 0.4, summary = { status = "reading" }, '
            'stats = { pages = 120 } }\n',
            encoding="utf-8",
        )
        socket_path = root / "driver.sock"
        process = launch(
            runtime,
            ko_home,
            socket_path,
            library.resolve(),
            env_overrides={
                "EMULATE_READER_W": "600",
                "EMULATE_READER_H": "800",
            },
        )
        try:
            wait_for_socket(socket_path)
            driver = ZenDriver(socket_path)
            assert driver.command("activate_navbar_tab", id="home")["ok"] is True
            home = _wait_for_home(
                driver,
                required_texts={"Alpha Home", "40%"},
                minimum_widget_count=2,
            )
            assert home["widget_ids"] == ["featured", "stats_triplet"]
            heights = home["widget_heights"]
            assert int(heights["featured"]) > int(heights["stats_triplet"]) * 6, home
        finally:
            stop(process)


@pytest.mark.parametrize(
    ("middle_widget", "last_widget", "wrap_description"),
    [
        ("stats_triplet", "quotes", False),
        ("stats_triplet", "reading_goals", True),
        ("strip", "quotes", False),
        ("featured", "stats_triplet", False),
    ],
    ids=[
        "quote", "wrapped-reading-goal", "capped-strip-and-quote",
        "datetime-featured-stats",
    ],
)
def test_three_widget_home_evenly_spaces_rows_to_the_bottom(
    middle_widget: str, last_widget: str, wrap_description: bool
) -> None:
    runtime = Path(os.environ["KOREADER_DIR"])
    with tempfile.TemporaryDirectory(prefix="zen-ui-home-three-widget-") as temporary:
        root = Path(temporary)
        ko_home = root / "home"
        ko_home.mkdir()
        library = root / "library"
        fixture = build_library(library)
        _seed_home_settings(ko_home)
        settings_path = ko_home / "settings" / "ZenOS" / "home.lua"
        settings_source = settings_path.read_text(encoding="utf-8")
        first_widget = "datetime" if middle_widget == "featured" else "featured"
        settings_source = settings_source.replace(
            'order = { "featured", "strip", "quotes", "reading_goals", "stats_triplet" },',
            f'order = {{ "{first_widget}", "{middle_widget}", "{last_widget}" }},',
        )
        if first_widget == "datetime":
            settings_source = settings_source.replace(
                "featured = true, strip = true, quotes = true,\n"
                "        reading_goals = true, stats_triplet = true,",
                "datetime = true, featured = true, strip = false, quotes = false,\n"
                "        reading_goals = false, stats_triplet = true,",
            )
        elif middle_widget == "strip":
            settings_source = settings_source.replace(
                "featured = true, strip = true, quotes = true,\n"
                "        reading_goals = true, stats_triplet = true,",
                "featured = true, strip = true, quotes = true,\n"
                "        reading_goals = false, stats_triplet = false,",
            )
        elif last_widget == "quotes":
            settings_source = settings_source.replace(
                "featured = true, strip = true, quotes = true,\n"
                "        reading_goals = true, stats_triplet = true,",
                "featured = true, strip = false, quotes = true,\n"
                "        reading_goals = false, stats_triplet = true,",
            )
        else:
            settings_source = settings_source.replace(
                "featured = true, strip = true, quotes = true,\n"
                "        reading_goals = true, stats_triplet = true,",
                "featured = true, strip = false, quotes = false,\n"
                "        reading_goals = true, stats_triplet = true,",
            )
        if wrap_description:
            settings_source = settings_source.replace(
                "interactive = true, show_description = true,",
                "interactive = true, show_description = true,\n"
                "        wrap_description_text = true,",
            )
        settings_path.write_text(settings_source, encoding="utf-8")
        description = "A deterministic featured-book description."
        if wrap_description:
            description = (
                "A long featured description that must continue below the cover "
                "while preserving enough space for the stats and reading goal. " * 8
            )
        _seed_bookinfo(ko_home, fixture["epub"], description)
        _seed_history(ko_home, fixture["epub"])
        if first_widget == "datetime":
            sidecar = fixture["epub"].with_suffix(".sdr")
            sidecar.mkdir()
            sidecar.joinpath("metadata.epub.lua").write_text(
                'return { percent_finished = 0.4, summary = { status = "reading" }, '
                'stats = { pages = 120 } }\n',
                encoding="utf-8",
            )
        socket_path = root / "driver.sock"
        process = launch(runtime, ko_home, socket_path, library.resolve())
        try:
            wait_for_socket(socket_path)
            driver = ZenDriver(socket_path)
            assert driver.command("activate_navbar_tab", id="home")["ok"] is True
            home = _wait_for_home(
                driver,
                required_texts={"Alpha Home", "40%"}
                if first_widget == "datetime" else {"Alpha Home"},
                minimum_widget_count=3,
            )
            assert home["widget_ids"] == [first_widget, middle_widget, last_widget]
            visual_gaps = home["visual_gaps"]
            assert len(visual_gaps) == 2
            assert max(visual_gaps) - min(visual_gaps) <= 1, home
            if last_widget == "quotes":
                assert int(home["bottom_visual_inset"]) \
                    == max(int(home["page_padding"]), int(home["row_gap"]) * 2), home
            else:
                assert abs(
                    int(home["bottom_visual_inset"])
                    - int(home["top_visual_inset"])
                ) <= 2, home
            if first_widget == "datetime":
                heights = home["widget_heights"]
                assert int(heights["featured"]) \
                    > int(heights["stats_triplet"]) * 5, home
        finally:
            stop(process)


@pytest.mark.parametrize("with_history", [True, False], ids=["history", "empty-history"])
def test_home_renders_all_core_widgets_with_and_without_history(with_history: bool) -> None:
    runtime = Path(os.environ["KOREADER_DIR"])
    with tempfile.TemporaryDirectory(prefix="zen-ui-home-") as temporary:
        root = Path(temporary)
        ko_home = root / "home"
        ko_home.mkdir()
        library = root / "library"
        fixture = build_library(library)
        book = library / "Alpha Home.epub"
        fixture["epub"].replace(book)
        fixture["epub"] = book
        _seed_home_settings(ko_home)
        _seed_bookinfo(ko_home, fixture["epub"])
        if with_history:
            _seed_history(ko_home, fixture["epub"])
        socket_path = root / "driver.sock"
        process = launch(runtime, ko_home, socket_path, library.resolve())
        try:
            wait_for_socket(socket_path)
            driver = ZenDriver(socket_path)
            assert driver.command("activate_navbar_tab", id="home")["ok"] is True
            home = _wait_for_home(driver)
            assert home["active_tab_id"] == "home"
            assert set(home["widget_ids"]) >= {
                "featured", "strip", "quotes", "reading_goals", "stats_triplet",
            }
            assert {"Recent", "To Be Read", "Tags"} <= set(home["visible_texts"])
            assert home["page_padding"] > 0
            visual_gaps = home["visual_gaps"]
            assert len(visual_gaps) == 4
            # The fixed quote row splits spacing into two constrained groups.
            assert all(
                max(gaps) - min(gaps) <= 1
                for gaps in (visual_gaps[:2], visual_gaps[2:])
            ), visual_gaps
            screenshot = root / "home.png"
            driver.screenshot(screenshot)
            assert screenshot.stat().st_size > 0
            if with_history:
                assert "Alpha Home" in home["visible_texts"]
            else:
                assert "Alpha Home" not in home["visible_texts"]
                assert "Start reading a book to fill this space." in home["visible_texts"]
        finally:
            stop(process)


@pytest.mark.parametrize("scheduled_dark_mode", [False, True])
@pytest.mark.skipif(shutil.which("zstd") is None, reason="zstd is needed to seed color covers")
def test_scheduled_dark_mode_preserves_home_cover_colors(scheduled_dark_mode: bool) -> None:
    from website_screenshots import StagedBook, _seed_bookinfo as seed_color_bookinfo

    runtime = Path(os.environ["KOREADER_DIR"])
    with tempfile.TemporaryDirectory(prefix="zen-night-") as temporary:
        root = Path(temporary)
        ko_home, library = root / "home", root / "library"
        ko_home.mkdir()
        book = build_library(library)["epub"]
        _seed_home_settings(ko_home)
        _seed_history(ko_home, book)
        seed_color_bookinfo(ko_home, [
            StagedBook(None, "Alpha", "Zen Author", "Series A", book, book, "featured", "EPUB"),
        ])
        # The screenshot net pins the emulator clock, so schedule around that instant.
        now = time.gmtime(GOLDEN_CLOCK) if golden_dir() else time.localtime()
        config = (
            "return { updater = { update_auto_check = false }, "
            "features = { night_mode_schedule = " + str(scheduled_dark_mode).lower() + " }, "
            "night_mode_schedule = { night_on_h = " + str((now.tm_hour - 6) % 24)
            + ", night_on_m = " + str(now.tm_min)
            + ", night_off_h = " + str((now.tm_hour + 6) % 24)
            + ", night_off_m = " + str(now.tm_min) + " } }\n"
        )
        socket_path = root / "driver.sock"
        # Zen's schedule auto-disables autowarmth and halts init until restart.
        process = launch(runtime, ko_home, socket_path, library, zen_config_source=config,
                         plugins_disabled=("autowarmth",))
        try:
            wait_for_socket(socket_path)
            driver = ZenDriver(socket_path)
            assert driver.command("activate_navbar_tab", id="home")["ok"]
            _wait_for_home(driver, required_texts={"Alpha"})
            screenshot = Path(__file__).resolve().parents[2] / ".artifacts" / (
                "home-scheduled-dark.png" if scheduled_dark_mode else "home-light.png"
            )
            deadline = time.monotonic() + 10
            while True:
                driver.screenshot(screenshot)
                with Image.open(screenshot) as image:
                    image = image.convert("RGB")
                colors = {color: count for count, color in image.getcolors(image.width * image.height)}
                if colors.get((32, 96, 192), 0) > 100 or time.monotonic() >= deadline:
                    break
                time.sleep(0.2)
            background = (0, 0, 0) if scheduled_dark_mode else (255, 255, 255)
            assert image.getpixel((0, image.height // 2)) == background
            assert colors.get((32, 96, 192), 0) > 100
        finally:
            stop(process)


def test_colorsoft_home_uses_equal_inner_gaps_and_smaller_edge_spacing() -> None:
    runtime = Path(os.environ["KOREADER_DIR"])
    with tempfile.TemporaryDirectory(prefix="zen-ui-home-spacing-") as temporary:
        root = Path(temporary)
        ko_home = root / "home"
        ko_home.mkdir()
        library = root / "library"
        fixture = build_library(library)
        books = [fixture["epub"]]
        for index in range(2, 6):
            book = library / f"Home Strip {index}.epub"
            book.write_bytes(fixture["epub"].read_bytes())
            books.append(book)
        _seed_home_settings(ko_home)
        settings_path = ko_home / "settings" / "ZenOS" / "home.lua"
        settings_source = settings_path.read_text(encoding="utf-8").replace(
            'order = { "featured", "strip", "quotes", "reading_goals", "stats_triplet" },',
            'order = { "featured", "stats_triplet", "reading_goals", "strip" },',
        ).replace(
            "featured = true, strip = true, quotes = true,\n"
            "        reading_goals = true, stats_triplet = true,",
            "featured = true, strip = true, quotes = false,\n"
            "        reading_goals = true, stats_triplet = true,",
        )
        settings_path.write_text(settings_source, encoding="utf-8")
        _seed_bookinfo(ko_home, fixture["epub"])
        _seed_history_books(ko_home, books)
        socket_path = root / "driver.sock"
        process = launch(
            runtime,
            ko_home,
            socket_path,
            library.resolve(),
            env_overrides={"EMULATE_READER_W": "632", "EMULATE_READER_H": "840"},
        )
        try:
            wait_for_socket(socket_path)
            driver = ZenDriver(socket_path)
            assert driver.command("activate_navbar_tab", id="home")["ok"] is True
            home = _wait_for_home(
                driver,
                required_book_paths={str(book.resolve()) for book in books[1:]},
                minimum_widget_count=4,
                required_state_keys={"bottom_visual_inset"},
            )

            assert home["widget_ids"] == [
                "featured", "stats_triplet", "reading_goals", "strip",
            ]
            heights = {
                name: int(height)
                for name, height in home["widget_heights"].items()
            }
            height_tolerance = max(2, int(home["row_gap"]) // 2)
            assert abs(heights["featured"] - heights["strip"]) \
                <= height_tolerance, home
            assert abs(heights["stats_triplet"] - heights["reading_goals"]) \
                <= height_tolerance, home
            edge_spaces = [
                int(home["top_visual_inset"]),
                int(home["bottom_visual_inset"]),
            ]
            inner_spaces = [int(gap) for gap in home["visual_gaps"]]
            assert max(edge_spaces) - min(edge_spaces) <= 2, home
            assert edge_spaces[0] == max(
                int(home["page_padding"]), int(home["row_gap"]) * 2
            ), home
            assert max(inner_spaces) - min(inner_spaces) <= 2, home
            assert max(edge_spaces) < min(inner_spaces), home
        finally:
            stop(process)


def test_compact_home_with_three_goals_never_overlaps() -> None:
    runtime = Path(os.environ["KOREADER_DIR"])
    with tempfile.TemporaryDirectory(prefix="zen-ui-home-default-spacing-") as temporary:
        root = Path(temporary)
        ko_home = root / "home"
        ko_home.mkdir()
        library = root / "library"
        fixture = build_library(library)
        books = [fixture["epub"]]
        for index in range(2, 6):
            book = library / f"Home Strip {index}.epub"
            book.write_bytes(fixture["epub"].read_bytes())
            books.append(book)
        _seed_home_settings(ko_home)
        settings_path = ko_home / "settings" / "ZenOS" / "home.lua"
        settings_source = settings_path.read_text(encoding="utf-8").replace(
            'order = { "featured", "strip", "quotes", "reading_goals", "stats_triplet" },',
            'order = { "featured", "stats_triplet", "reading_goals", "strip" },',
        ).replace(
            "featured = true, strip = true, quotes = true,\n"
            "        reading_goals = true, stats_triplet = true,",
            "featured = true, strip = true, quotes = false,\n"
            "        reading_goals = true, stats_triplet = true,",
        ).replace(
            "show_status_bar = false,\n        progress_meta",
            "show_status_bar = true,\n        progress_meta",
        ).replace(
            "show_status_bar = false,\n    rows = {",
            'show_status_bar = false,\n    goals = { periods = { "daily", "weekly", "monthly" } },\n    rows = {',
        )
        settings_path.write_text(settings_source, encoding="utf-8")
        _seed_bookinfo(ko_home, fixture["epub"])
        _seed_history_books(ko_home, books)
        socket_path = root / "driver.sock"
        process = launch(
            runtime,
            ko_home,
            socket_path,
            library.resolve(),
            env_overrides={"EMULATE_READER_W": "536", "EMULATE_READER_H": "718"},
        )
        try:
            wait_for_socket(socket_path)
            driver = ZenDriver(socket_path)
            assert driver.command("activate_navbar_tab", id="home")["ok"] is True
            home = _wait_for_home(
                driver,
                required_book_paths={str(book.resolve()) for book in books[1:]},
                minimum_widget_count=4,
                required_state_keys={"bottom_visual_inset"},
            )
            assert home["widget_ids"] == [
                "featured", "stats_triplet", "reading_goals", "strip",
            ]
            assert int(home["widget_heights"]["reading_goals"]) \
                > int(home["widget_heights"]["stats_triplet"]), home
            assert abs(
                int(home["top_visual_inset"])
                - int(home["bottom_visual_inset"])
            ) <= 2, home
            assert int(home["top_visual_inset"]) == max(
                int(home["page_padding"]), int(home["row_gap"]) * 2
            ), home
            assert min(home["visual_gaps"]) >= 0, home
            assert max(home["visual_gaps"]) - min(home["visual_gaps"]) <= 2, home
        finally:
            stop(process)


def _intersects(a: dict[str, int], b: dict[str, int]) -> bool:
    return a["x"] < b["x"] + b["w"] and b["x"] < a["x"] + a["w"] \
        and a["y"] < b["y"] + b["h"] and b["y"] < a["y"] + a["h"]


def _painted_home_texts(driver: ZenDriver, required: set[str]) -> dict[str, dict[str, int]]:
    """Text boxes of one fresh paint of the screen, once `required` texts are among them."""
    assert driver.command("repaint_texts")["ok"] is True
    deadline = time.monotonic() + 10
    rects: dict[str, dict[str, int]] = {}
    while time.monotonic() < deadline:
        rects = driver.command("home_state")["home"]["text_rects"]
        if required <= rects.keys():
            return rects
        time.sleep(0.25)
    raise AssertionError(f"texts not painted: {required - rects.keys()} in {rects}")


def _text_collisions(
    rects: dict[str, dict[str, int]], own_texts: set[str]
) -> list[tuple[str, str]]:
    """Pairs of (own, other) painted texts whose boxes intersect."""
    own = {text: rect for text, rect in rects.items() if text in own_texts}
    others = {text: rect for text, rect in rects.items() if text not in own_texts}
    return [
        (mine, other) for mine, own_rect in own.items()
        for other, other_rect in others.items() if _intersects(own_rect, other_rect)
    ]


def test_fixed_stats_font_too_big_for_its_row_never_overlaps_neighbours() -> None:
    runtime = Path(os.environ["KOREADER_DIR"])
    with tempfile.TemporaryDirectory(prefix="zen-ui-home-fixed-stats-") as temporary:
        root = Path(temporary)
        ko_home = root / "home"
        ko_home.mkdir()
        library = root / "library"
        fixture = build_library(library)
        _seed_home_settings(ko_home)
        settings_path = ko_home / "settings" / "ZenOS" / "home.lua"
        settings_path.write_text(settings_path.read_text(encoding="utf-8").replace(
            'order = { "featured", "strip", "quotes", "reading_goals", "stats_triplet" },',
            'order = { "datetime", "stats_triplet", "featured", "strip" },',
        ).replace(
            "featured = true, strip = true, quotes = true,\n"
            "        reading_goals = true, stats_triplet = true,",
            "featured = true, strip = true, quotes = false, datetime = true,\n"
            "        reading_goals = false, stats_triplet = true,",
        ).replace(
            "stats_triplet = {},",
            "stats_triplet = { automatic_font_size = false, font_size = 30, font_size_override = true },",
        ), encoding="utf-8")
        _seed_bookinfo(ko_home, fixture["epub"])
        _seed_history(ko_home, fixture["epub"])
        socket_path = root / "driver.sock"
        process = launch(
            runtime, ko_home, socket_path, library.resolve(),
            env_overrides={
                "EMULATE_READER_W": "1264", "EMULATE_READER_H": "1680", "EMULATE_READER_DPI": "300",
            },
        )
        try:
            wait_for_socket(socket_path)
            driver = ZenDriver(socket_path)
            assert driver.command("activate_navbar_tab", id="home")["ok"] is True
            _wait_for_home(driver, required_texts={"Alpha Home"}, minimum_widget_count=4)
            stats = {"0", "0m", "Pages today", "Read today", "Day streak"}
            rects = _painted_home_texts(driver, stats)
            assert _text_collisions(rects, stats) == [], rects
        finally:
            stop(process)


def test_home_pages_switch_from_the_home_button_and_free_swipes() -> None:
    runtime = Path(os.environ["KOREADER_DIR"])
    with tempfile.TemporaryDirectory(prefix="zen-ui-home-pages-") as temporary:
        root = Path(temporary)
        ko_home = root / "home"
        ko_home.mkdir()
        library = root / "library"
        fixture = build_library(library)
        _seed_home_settings(ko_home)
        settings_path = ko_home / "settings" / "ZenOS" / "home.lua"
        settings_path.write_text(settings_path.read_text(encoding="utf-8").replace(
            "featured = true, strip = true, quotes = true,\n"
            "        reading_goals = true, stats_triplet = true,",
            "featured = true, strip = true, quotes = false,\n"
            "        reading_goals = false, stats_triplet = false,",
        ).replace(
            "    modules = {\n",
            "    pages = {\n"
            "      { title = \"Main\" },\n"
            "      { title = \"Numbers\", rows = { order = { \"stats_triplet\", \"quotes\" },\n"
            "        enabled = { stats_triplet = true, quotes = true } } },\n"
            "    },\n"
            "    modules = {\n",
            1,
        ), encoding="utf-8")
        _seed_bookinfo(ko_home, fixture["epub"])
        _seed_history(ko_home, fixture["epub"])
        socket_path = root / "driver.sock"
        process = launch(runtime, ko_home, socket_path, library.resolve())
        try:
            wait_for_socket(socket_path)
            driver = ZenDriver(socket_path)
            assert driver.command("activate_navbar_tab", id="home")["ok"] is True
            home = _wait_for_home(driver, required_texts={"Alpha Home"}, minimum_widget_count=2)
            assert home.get("home_page") == 1
            # No tab bar: the page names aren't painted and the widgets start at the top margin.
            painted = _painted_home_texts(driver, {"Home"})
            assert "Main" not in painted and "Numbers" not in painted
            assert min(rect["y"] for rect in home["widget_rects"].values()) < 80, home["widget_rects"]

            def press_home(ges: str = "tap") -> None:
                assert driver.command("tap_navbar_tab", id="home", ges=ges)["ok"] is True

            # Home pressed on Home: the next page, wrapping round.
            press_home()
            home = _home_until(driver, lambda h: h.get("home_page") == 2 and "stats_triplet" in h["widget_ids"],
                               "page 2")
            assert set(home["widget_ids"]) == {"stats_triplet", "quotes"}, home["widget_ids"]
            def swipe_on(widget_id: str, direction: str) -> None:
                rect = home["widget_rects"][widget_id]
                assert driver.command("send_gesture", ges="swipe", direction=direction,
                                      x=rect["x"] + rect["w"] // 2, y=rect["y"] + rect["h"] // 2)["ok"] is True

            # A swipe on a widget without one of its own turns the page; the strip keeps its own.
            swipe_on("stats_triplet", "east")
            home = _home_until(driver, lambda h: h.get("home_page") == 1 and "strip" in h["widget_ids"], "swiped")
            swipe_on("strip", "west")
            time.sleep(1)
            assert driver.command("home_state")["home"].get("home_page") == 1
            press_home()
            _home_until(driver, lambda h: h.get("home_page") == 2, "page 2 again")
            # Opening Home from elsewhere in code leaves the page as it is.
            assert driver.command("activate_navbar_tab", id="home")["ok"] is True
            time.sleep(1)
            assert driver.command("home_state")["home"].get("home_page") == 2
            press_home()
            _home_until(driver, lambda h: h.get("home_page") == 1 and "stats_triplet" not in h["widget_ids"],
                        "back to page 1")
            # Holding it lists the pages by name.
            press_home("hold")
            driver.tap_id("home_page_2")
            _home_until(driver, lambda h: h.get("home_page") == 2, "page 2 from the list")
        finally:
            stop(process)


@pytest.mark.parametrize("two_row_strip,width,height", [
    (False, 800, 600), (False, 562, 725), (True, 562, 725),
])
def test_home_tags_drill_from_tag_folders_into_books(
    two_row_strip: bool, width: int, height: int
) -> None:
    runtime = Path(os.environ["KOREADER_DIR"])
    with tempfile.TemporaryDirectory(prefix="zen-ui-home-tags-") as temporary:
        root = Path(temporary)
        ko_home = root / "home"
        ko_home.mkdir()
        library = root / "library"
        fixture = build_library(library)
        _seed_home_settings(
            ko_home, show_strip_titles=False, two_row_strip=two_row_strip
        )
        _seed_bookinfo(ko_home, fixture["epub"])
        recent_books = [fixture["epub"]]
        for index in range(2, 9):
            book = library / f"Recent {index}.epub"
            book.write_bytes(fixture["epub"].read_bytes())
            recent_books.append(book)
        _seed_history_books(ko_home, recent_books)
        with sqlite3.connect(ko_home / "settings" / "bookinfo_cache.sqlite3") as connection:
            connection.execute(
                "UPDATE bookinfo SET keywords = ?",
                ("Focus, Testing" if two_row_strip else "Focus, Testing, Z1, Z2, Z3",),
            )
        socket_path = root / "driver.sock"
        process = launch(
            runtime, ko_home, socket_path, library.resolve(),
            env_overrides={"EMULATE_READER_W": str(width), "EMULATE_READER_H": str(height)},
        )
        minimum_widgets = 2 if two_row_strip else 5
        try:
            wait_for_socket(socket_path)
            driver = ZenDriver(socket_path)
            assert driver.command("activate_navbar_tab", id="home")["ok"] is True
            reading = _wait_for_home(
                driver, minimum_widget_count=minimum_widgets,
                required_state_keys={"strip_control_top"},
            )
            reading_top = int(reading["strip_control_top"])

            assert driver.command(
                "activate_home_target", key="strip-control:tags"
            )["ok"] is True
            groups = _wait_for_home(
                driver, {"Focus", "Testing"}, minimum_widget_count=minimum_widgets,
                required_state_keys={"strip_control_top"},
            )
            controls_top = int(groups["strip_control_top"])
            assert abs(controls_top - reading_top) <= 1, groups
            assert groups["widget_heights"]["strip"] == reading["widget_heights"]["strip"]
            assert {"Focus", "Testing"} <= set(groups["visible_texts"])
            assert {"Focus (1)", "Testing (1)"}.isdisjoint(groups["visible_texts"])
            screenshot = root / "home-tag-folders.png"
            driver.screenshot(screenshot)
            assert screenshot.stat().st_size > 0

            assert driver.command(
                "activate_home_target", key="group:Focus"
            )["ok"] is True
            book_path = str(fixture["epub"].resolve())
            books = _wait_for_home(
                driver, {"Focus"}, required_book_paths={book_path},
                minimum_widget_count=minimum_widgets,
                required_state_keys={"strip_control_top"},
            )
            assert abs(int(books["strip_control_top"]) - controls_top) <= 1, books
            assert book_path in books["book_paths"]
            assert {"Recent", "To Be Read", "Focus"} <= set(books["visible_texts"])

            assert driver.command(
                "activate_home_target", key="strip-control:tags"
            )["ok"] is True
            _wait_for_home(driver, minimum_widget_count=minimum_widgets)
            assert driver.command(
                "activate_home_target", key="group:Focus", action="context"
            )["ok"] is True
        finally:
            stop(process)


def _arrange(driver: ZenDriver, title: str) -> dict[str, object]:
    deadline = time.monotonic() + 5
    state: dict[str, object] = {}
    while time.monotonic() < deadline:
        response = driver.command("arrange_page_state")
        state = response.get("arrange", {}) if response.get("ok") else {}
        if state.get("title") == title:
            return state
        time.sleep(0.1)
    raise AssertionError(f"arrange page {title!r} not shown: {state}")


def test_home_page_spacing_sets_margin_gap_and_box_padding() -> None:
    runtime = Path(os.environ["KOREADER_DIR"])
    with tempfile.TemporaryDirectory(prefix="zen-ui-home-spacing-") as temporary:
        root = Path(temporary)
        ko_home = root / "home"
        ko_home.mkdir()
        library = root / "library"
        fixture = build_library(library)
        _seed_home_settings(ko_home)
        settings_path = ko_home / "settings" / "ZenOS" / "home.lua"
        settings_path.write_text(settings_path.read_text(encoding="utf-8").replace(
            "    rows = {\n      capacity_units = 10,",
            "    rows = {\n      spacing = { margin = 30, gap = 20, padding = 4 },\n"
            "      box = { border = true },\n      capacity_units = 10,", 1,
        ), encoding="utf-8")
        _seed_bookinfo(ko_home, fixture["epub"])
        _seed_history(ko_home, fixture["epub"])
        socket_path = root / "driver.sock"
        process = launch(runtime, ko_home, socket_path, library.resolve())
        try:
            wait_for_socket(socket_path)
            driver = ZenDriver(socket_path)
            assert driver.command("activate_navbar_tab", id="home")["ok"] is True
            home = _wait_for_home(driver, required_texts={"Alpha Home"}, minimum_widget_count=4)
            scale = home["row_gap"] / 20
            assert scale > 0 and abs(home["page_padding"] - 30 * scale) <= 1, home
            # Boxed widgets build inside the box, its padding in from the page margin.
            left = min(rect["x"] for rect in home["widget_rects"].values())
            assert abs(left - 34 * scale) <= 2, home["widget_rects"]
        finally:
            stop(process)


def test_home_pages_add_and_show_a_widget_on_two_pages() -> None:
    runtime = Path(os.environ["KOREADER_DIR"])
    with tempfile.TemporaryDirectory(prefix="zen-ui-home-pages-settings-") as temporary:
        root = Path(temporary)
        ko_home = root / "home"
        ko_home.mkdir()
        build_library(root / "library")
        _seed_home_settings(ko_home)
        settings_path = ko_home / "settings" / "ZenOS" / "home.lua"
        settings_path.write_text(settings_path.read_text(encoding="utf-8").replace(
            "show_status_bar = false,\n    rows =", "show_status_bar = true,\n    rows =", 1), encoding="utf-8")
        socket_path = root / "driver.sock"
        process = launch(runtime, ko_home, socket_path, root / "library")
        try:
            wait_for_socket(socket_path)
            driver = ZenDriver(socket_path)
            assert driver.command("activate_navbar_tab", id="home")["ok"] is True
            _wait_for_home(driver)

            assert driver.command("open_home_pages")["ok"] is True
            assert _arrange(driver, "Pages")["labels"] == ["Home"]
            assert driver.command("arrange_page_action")["ok"] is True
            driver.tap_id("blank_page")
            assert driver.command("native_settings_input", text="Reading", submit=True)["ok"] is True

            # A blank page opens in edit mode, with Add widget and Done in the navbar's place.
            _home_until(driver, lambda h: h.get("on_top") and h.get("home_page") == 2
                        and h.get("edit_mode") and not h["widget_ids"], "blank page editing")
            driver.wait_ids("home_done", "home_add")
            # Leaving Home ends edit mode and gives the navbar back.
            assert driver.command("activate_navbar_tab", id="books")["ok"] is True
            _home_until(driver, lambda h: not h.get("on_top"), "library on top")
            assert driver.command("activate_navbar_tab", id="home")["ok"] is True
            _home_until(driver, lambda h: h.get("on_top") and not h.get("edit_mode")
                        and not h["widget_ids"] and h.get("home_page") == 2, "blank page after leaving")
            driver.wait_ids(gone=("home_done",))
            # Edit layout, then Add widget lists what fits.
            _open_edit_layout(driver)
            _home_until(driver, lambda h: h.get("edit_mode") and h.get("on_top"), "edit mode again")
            driver.tap_id("home_add")
            driver.tap_id("home_add_quotes")
            # Adding keeps edit mode with the new widget selected.
            home = _home_until(driver, lambda h: h["widget_ids"][:1] == ["quotes"], "quotes added")
            assert home["edit_mode"] and home["editing"] == "quotes"
            editing_quotes = home["widget_rects"]["quotes"]
            painted = driver.wait_ids("home_done", "home_add")
            done = painted["home_done"]["bounds"]
            assert done["y"] > editing_quotes["y"] + editing_quotes["h"]
            assert home["edit_mode"]
            # Add widget in the navbar lists what fits.
            _tap_rect(driver, painted["home_add"]["bounds"])
            driver.tap_id("home_add_datetime")
            home = _home_until(driver, lambda h: "datetime" in h["widget_ids"], "clock added")
            assert home["edit_mode"]
            # A spacer is outlined and labelled only in edit mode. It is last in a list long enough to go two
            # to a row, which keeps it above the Done bar.
            driver.tap_id("home_add")
            offered = driver.wait_ids("home_add_spacer", "home_add_featured", "home_add_stats_triplet")
            assert offered["home_add_featured"]["bounds"]["y"] == offered["home_add_stats_triplet"]["bounds"]["y"]
            assert offered["home_add_spacer"]["bounds"]["y"] < done["y"]
            driver.screenshot(Path(__file__).resolve().parents[2] / ".artifacts" / "home-add-widget.png")
            driver.tap_id("home_add_spacer")
            home = _home_until(driver, lambda h: "spacer" in h["widget_ids"], "spacer added")
            spacer_label = driver.wait_ids("spacer_label")["spacer_label"]["bounds"]
            spacer_rect = home["widget_rects"]["spacer"]
            assert spacer_rect["y"] <= spacer_label["y"] < spacer_rect["y"] + spacer_rect["h"]
            # A tap beside the Done label still ends edit mode instead of switching tabs.
            done = driver.wait_ids("home_done")["home_done"]["bounds"]
            edit_rects = home["widget_rects"]
            tapped = driver.command("send_gesture", ges="tap", x=done["x"] + done["w"] // 4, y=done["y"] + done["h"] // 2)
            assert tapped["ok"] is True and tapped["menu_open"] is False, tapped
            home = _home_until(driver, lambda h: not h.get("edit_mode"), "done")
            assert set(home["widget_ids"]) == {"quotes", "datetime", "spacer"}
            # Widgets keep their size in and out of edit mode.
            assert home["widget_rects"] == edit_rects
            driver.wait_ids(gone=("spacer_label",))

            # Each page shows its own copy; Home keeps its quotes. Home pressed again wraps to page 1.
            assert driver.command("tap_navbar_tab", id="home")["ok"] is True
            home = _home_until(driver, lambda h: h.get("home_page") == 1 and len(h["widget_ids"]) >= 4, "page 1")
            assert "quotes" in home["widget_ids"]

            # A page from a preset opens with the preset's widgets.
            assert driver.command("open_home_pages")["ok"] is True
            assert driver.command("arrange_page_action")["ok"] is True
            driver.tap_id("preset_Dashboard")
            assert driver.command("native_settings_input", text="Stats", submit=True)["ok"] is True
            pages = _arrange(driver, "Pages")
            deadline = time.monotonic() + 5
            while pages["labels"] != ["Home", "Reading", "Stats"] and time.monotonic() < deadline:
                time.sleep(0.1)
                pages = _arrange(driver, "Pages")
            assert pages["labels"] == ["Home", "Reading", "Stats"], pages
            for _attempt in range(3):
                if not driver.command("arrange_page_state").get("ok"):
                    break
                driver.command("close_arrange_page")
            assert driver.command("tap_navbar_tab", id="home", ges="hold")["ok"] is True
            driver.tap_id("home_page_3")
            _home_until(driver, lambda h: h.get("home_page") == 3 and "stat" in h["widget_ids"], "preset page")
        finally:
            stop(process)


def _tap_rect(driver: ZenDriver, rect: dict[str, int]) -> None:
    assert driver.command("send_gesture", ges="tap", x=rect["x"] + rect["w"] // 2, y=rect["y"] + rect["h"] // 2)["ok"]


def _open_edit_layout(driver: ZenDriver) -> None:
    assert driver.command("open_settings_page", direct=True)["ok"] is True
    driver.select("home", "edit_layout")


def _home_until(driver: ZenDriver, check, what: str) -> dict[str, object]:
    deadline = time.monotonic() + 10
    home: dict[str, object] = {}
    while time.monotonic() < deadline:
        home = driver.command("home_state")["home"]
        if check(home):
            return home
        time.sleep(0.2)
    raise AssertionError(f"{what}: {home}")


def test_home_edit_mode_shows_its_bar_without_the_navbar() -> None:
    runtime = Path(os.environ["KOREADER_DIR"])
    with tempfile.TemporaryDirectory(prefix="zen-ui-home-edit-no-navbar-") as temporary:
        root = Path(temporary)
        ko_home = root / "home"
        ko_home.mkdir()
        build_library(root / "library")
        _seed_home_settings(ko_home)
        socket_path = root / "driver.sock"
        process = launch(runtime, ko_home, socket_path, root / "library", zen_config_source="""return {
  updater = { update_auto_check = false },
  features = { navbar = false },
}
""")
        try:
            wait_for_socket(socket_path)
            driver = ZenDriver(socket_path)
            assert driver.command("show_home")["ok"] is True
            _wait_for_home(driver)
            assert "Library" not in driver.command("home_state")["home"]["visible_texts"]
            _open_edit_layout(driver)
            home = _home_until(driver, lambda h: h.get("edit_mode") and h.get("on_top"), "edit mode")
            # Add widget and Done get a bar of their own under the widgets.
            painted = driver.wait_ids("home_done", "home_add")
            bottom = max(rect["y"] + rect["h"] for rect in home["widget_rects"].values())
            assert painted["home_done"]["bounds"]["y"] > bottom and painted["home_add"]["bounds"]["y"] > bottom
            _tap_rect(driver, painted["home_done"]["bounds"])
            home = _home_until(driver, lambda h: not h.get("edit_mode"), "done")
            driver.wait_ids(gone=("home_done",))
        finally:
            stop(process)


def test_home_landscape_packs_wide_widgets_in_two_columns() -> None:
    runtime = Path(os.environ["KOREADER_DIR"])
    with tempfile.TemporaryDirectory(prefix="zen-ui-home-landscape-") as temporary:
        root = Path(temporary)
        ko_home = root / "home"
        ko_home.mkdir()
        build_library(root / "library")
        _seed_home_settings(ko_home)
        socket_path = root / "driver.sock"
        process = launch(runtime, ko_home, socket_path, root / "library")
        try:
            wait_for_socket(socket_path)
            driver = ZenDriver(socket_path)
            assert driver.command("activate_navbar_tab", id="home")["ok"] is True
            portrait = _wait_for_home(driver)["widget_rects"]
            assert driver.command("set_orientation", orientation="landscape")["ok"] is True

            # Quotes and goals share a row; featured, the strip and the stats keep it to themselves.
            def paired(h):
                rects = h.get("widget_rects", {})
                return "quotes" in rects and "reading_goals" in rects \
                    and rects["quotes"]["y"] == rects["reading_goals"]["y"]
            rects = _home_until(driver, paired, "landscape two columns")["widget_rects"]
            quotes, goals = rects["quotes"], rects["reading_goals"]
            assert quotes["x"] + quotes["w"] < goals["x"]
            for wide in ("featured", "strip", "stats_triplet"):
                assert rects[wide]["w"] > quotes["w"] + goals["w"], wide

            # Dragging quotes' corner to the right edge widens it in landscape only.
            _open_edit_layout(driver)
            _home_until(driver, lambda h: h.get("edit_mode") and h.get("on_top"), "edit mode")
            for ges in ("hold", "hold_release"):  # selects it, showing its grip
                assert driver.command("send_gesture", ges=ges, x=quotes["x"] + 20, y=quotes["y"] + 20)["ok"]
            _home_until(driver, lambda h: h.get("editing") == "quotes", "quotes selected")
            y = quotes["y"] + quotes["h"] - 4
            for ges, x in (("hold", quotes["x"] + quotes["w"] - 4), ("hold_pan", goals["x"] + 40),
                           ("hold_pan", goals["x"] + goals["w"]), ("hold_release", goals["x"] + goals["w"])):
                assert driver.command("send_gesture", ges=ges, x=x, y=y)["ok"]
            rects = _home_until(driver, lambda h: h["widget_rects"]["quotes"]["w"] > goals["w"] * 1.5,
                                "quotes widened")["widget_rects"]
            assert rects["reading_goals"]["y"] > rects["quotes"]["y"]

            assert driver.command("set_orientation", orientation="portrait")["ok"] is True
            _home_until(driver, lambda h: h.get("widget_rects") == portrait, "portrait again")
            # Landscape keeps its own layout.
            assert driver.command("set_orientation", orientation="landscape")["ok"] is True
            _home_until(driver, lambda h: h["widget_rects"]["quotes"]["w"] > goals["w"] * 1.5, "landscape kept")
        finally:
            stop(process)


def test_home_stacks_short_widgets_beside_a_tall_one() -> None:
    runtime = Path(os.environ["KOREADER_DIR"])
    with tempfile.TemporaryDirectory(prefix="zen-ui-home-mosaic-") as temporary:
        root = Path(temporary)
        ko_home = root / "home"
        ko_home.mkdir()
        build_library(root / "library")
        _seed_home_settings(ko_home)
        settings_path = ko_home / "settings" / "ZenOS" / "home.lua"
        settings_path.write_text(settings_path.read_text(encoding="utf-8").replace(
            'order = { "featured", "strip", "quotes", "reading_goals", "stats_triplet" },',
            'order = { "tbr", "stat", "stat_2", "quotes" },',
        ).replace(
            "featured = true, strip = true, quotes = true,\n"
            "        reading_goals = true, stats_triplet = true,",
            "tbr = true, stat = true, stat_2 = true, quotes = true,",
        ).replace(
            "    modules = {\n",
            "    modules = {\n"
            "      tbr = { width = 4, height = 4 },\n"
            '      stat = { width = 2, height = 2, field = "library_books" },\n'
            '      stat_2 = { width = 2, height = 2, field = "library_authors" },\n',
            1,
        ), encoding="utf-8")
        socket_path = root / "driver.sock"
        process = launch(runtime, ko_home, socket_path, root / "library")
        try:
            wait_for_socket(socket_path)
            driver = ZenDriver(socket_path)
            assert driver.command("activate_navbar_tab", id="home")["ok"] is True
            rects = _wait_for_home(driver, minimum_widget_count=4)["widget_rects"]
            tbr, first, second = rects["tbr"], rects["stat"], rects["stat_2"]
            # Both stats keep their two steps, one under the other beside To be read, filling its height.
            assert first["x"] == second["x"] > tbr["x"] + tbr["w"]
            assert first["y"] == tbr["y"] and second["y"] > first["y"] + first["h"]
            assert abs(second["y"] + second["h"] - (tbr["y"] + tbr["h"])) <= 1
            assert abs(first["h"] - second["h"]) <= 1 and first["h"] < tbr["h"] / 2
            assert rects["quotes"]["y"] > tbr["y"] + tbr["h"]
            artifacts = Path(__file__).resolve().parents[2] / ".artifacts"
            artifacts.mkdir(parents=True, exist_ok=True)
            driver.screenshot(artifacts / "home-mosaic.png")
            # A library count opens its view.
            _tap_rect(driver, second)
            _wait_for_navbar(driver, "authors")
        finally:
            stop(process)


@pytest.mark.parametrize(("height", "dark"), [(1, False), (2, False), (2, True), (3, False)])
def test_home_featured_book_set_short_is_a_banner_that_opens_the_book(height: int, dark: bool) -> None:
    runtime = Path(os.environ["KOREADER_DIR"])
    with tempfile.TemporaryDirectory(prefix="zen-ui-home-banner-") as temporary:
        root = Path(temporary)
        ko_home = root / "home"
        ko_home.mkdir()
        fixture = build_library(root / "library")
        _seed_home_settings(ko_home)
        settings_path = ko_home / "settings" / "ZenOS" / "home.lua"
        settings_path.write_text(settings_path.read_text(encoding="utf-8").replace(
            'order = { "featured", "strip", "quotes", "reading_goals", "stats_triplet" },',
            'order = { "quotes", "featured", "reading" },',
        ).replace(
            "featured = true, strip = true, quotes = true,\n"
            "        reading_goals = true, stats_triplet = true,",
            "featured = true, reading = true, quotes = true,",
        ).replace(
            "      featured = {\n",
            f"      featured = {{\n        height = {height}, banner_dark = {str(dark).lower()},\n",
            1,
        ), encoding="utf-8")
        books = [fixture["epub"], fixture["finale"]]
        _seed_history_books(ko_home, books)
        _seed_bookinfo(ko_home, fixture["epub"])
        for book in books:
            sidecar = book.with_suffix(".sdr")
            sidecar.mkdir()
            sidecar.joinpath("metadata.epub.lua").write_text(
                'return { percent_finished = 0.4, summary = { status = "reading" }, '
                'stats = { pages = 120 } }\n',
                encoding="utf-8",
            )
        socket_path = root / "driver.sock"
        process = launch(runtime, ko_home, socket_path, root / "library")
        try:
            wait_for_socket(socket_path)
            driver = ZenDriver(socket_path)
            assert driver.command("activate_navbar_tab", id="home")["ok"] is True
            home = _wait_for_home(driver, minimum_widget_count=3)
            artifacts = Path(__file__).resolve().parents[2] / ".artifacts"
            artifacts.mkdir(parents=True, exist_ok=True)
            driver.screenshot(artifacts / f"home-featured-banner-{height}{'-dark' if dark else ''}.png")
            texts = set(home["visible_texts"])
            if height == 3:
                # From three steps it is the featured book as before.
                assert "Alpha Home" in texts and "featured_banner" not in driver.ids(), sorted(texts)
                return
            ids = driver.wait_ids("featured_banner", "featured_banner_title", "featured_banner_play")
            assert ids["featured_banner_title"]["text"] == "Alpha Home"
            assert "40%" in texts, sorted(texts)
            # One step has room for the title and progress; two add the label and author.
            assert ("Currently reading \u00b7 1 of 2" in texts) == (height == 2), sorted(texts)
            assert ("Zen Author" in texts) == (height == 2), sorted(texts)
            banner, play = home["widget_rects"]["featured"], ids["featured_banner_play"]["bounds"]
            assert banner["y"] <= play["y"] and play["y"] + play["h"] <= banner["y"] + banner["h"]
            assert play["x"] > ids["featured_banner_title"]["bounds"]["x"]
            # Under the quote: a tap at the top of Home opens the menu instead.
            assert banner["y"] > home["widget_rects"]["quotes"]["y"]
            # The list of the other books leaves the banner's book out.
            assert "Continue reading" in texts and "03 - Finale" in texts, texts
            driver.tap_id("featured_banner_play")
            deadline = time.monotonic() + 15
            reader: dict[str, object] = {}
            while time.monotonic() < deadline:
                reader = driver.reader_state().get("reader", {})
                if reader.get("file") and Path(str(reader["file"])).resolve() == fixture["epub"].resolve():
                    break
                time.sleep(0.25)
            else:
                raise AssertionError(f"the banner's book did not open: {reader}")
        finally:
            stop(process)


@pytest.mark.parametrize("width", [2, 3])
def test_home_quote_card_fills_a_narrow_tile_from_the_left(width: int) -> None:
    runtime = Path(os.environ["KOREADER_DIR"])
    with tempfile.TemporaryDirectory(prefix="zen-ui-home-quote-card-") as temporary:
        root = Path(temporary)
        ko_home = root / "home"
        ko_home.mkdir()
        build_library(root / "library")
        _seed_home_settings(ko_home)
        settings_path = ko_home / "settings" / "ZenOS" / "home.lua"
        settings_path.write_text(settings_path.read_text(encoding="utf-8").replace(
            'order = { "featured", "strip", "quotes", "reading_goals", "stats_triplet" },',
            'order = { "tbr", "quotes" },',
        ).replace(
            "featured = true, strip = true, quotes = true,\n"
            "        reading_goals = true, stats_triplet = true,",
            "tbr = true, quotes = true,",
        ).replace(
            "    modules = {\n",
            "    modules = {\n"
            f"      tbr = {{ width = {6 - width}, height = 3 }},\n",
            1,
        ).replace(
            "      quotes = {},\n",
            f"      quotes = {{ width = {width}, height = 3 }},\n",
        ).replace(
            'rotation = "daily", show_author = true, show_title = true,',
            'rotation = "daily", show_author = true, show_title = true, style = "card",',
        ), encoding="utf-8")
        socket_path = root / "driver.sock"
        process = launch(runtime, ko_home, socket_path, root / "library")
        try:
            wait_for_socket(socket_path)
            driver = ZenDriver(socket_path)
            assert driver.command("activate_navbar_tab", id="home")["ok"] is True
            home = _wait_for_home(driver, minimum_widget_count=2)
            rects = home["widget_rects"]
            tile, book_list = rects["quotes"], rects["tbr"]
            # Beside the book list, in its row.
            assert tile["y"] == book_list["y"] and tile["x"] > book_list["x"] + book_list["w"]
            assert abs(tile["w"] * (6 - width) - book_list["w"] * width) < book_list["w"] * 0.2
            artifacts = Path(__file__).resolve().parents[2] / ".artifacts"
            artifacts.mkdir(parents=True, exist_ok=True)
            driver.screenshot(artifacts / f"home-quote-card-{width}.png")
            painted = _painted_home_texts(driver, {"Quote of the day"})
            label = painted["Quote of the day"]
            # The label sits at the tile's top left; the author is the last line at its bottom left.
            assert tile["x"] < label["x"] < tile["x"] + tile["w"] * 0.3
            assert tile["y"] < label["y"] < tile["y"] + tile["h"] * 0.2
            inside = [rect for text, rect in painted.items() if text != "Quote of the day"
                      and tile["x"] <= rect["x"] and rect["x"] + rect["w"] <= tile["x"] + tile["w"]
                      and tile["y"] <= rect["y"] and rect["y"] + rect["h"] <= tile["y"] + tile["h"]]
            assert inside, painted  # who said it
            assert all(rect["x"] < tile["x"] + tile["w"] * 0.2 for rect in inside), inside
            assert max(rect["y"] + rect["h"] for rect in inside) > tile["y"] + tile["h"] * 0.8, inside
        finally:
            stop(process)


@pytest.mark.parametrize("height", [1, 2])
def test_home_streak_tile_shows_the_week_as_dots(height: int) -> None:
    runtime = Path(os.environ["KOREADER_DIR"])
    with tempfile.TemporaryDirectory(prefix="zen-ui-home-streak-") as temporary:
        root = Path(temporary)
        ko_home = root / "home"
        ko_home.mkdir()
        build_library(root / "library")
        _seed_home_settings(ko_home)
        # Today, the two days before and one further back, which breaks the run.
        _seed_reading_days(ko_home, [0, 1, 2, 5])
        settings_path = ko_home / "settings" / "ZenOS" / "home.lua"
        settings_path.write_text(settings_path.read_text(encoding="utf-8").replace(
            'order = { "featured", "strip", "quotes", "reading_goals", "stats_triplet" },',
            'order = { "quotes", "streak" },',
        ).replace(
            "featured = true, strip = true, quotes = true,\n"
            "        reading_goals = true, stats_triplet = true,",
            "quotes = true, streak = true,",
        ).replace(
            "      quotes = {},\n",
            f"      quotes = {{ width = 3, height = {height} }},\n"
            f"      streak = {{ width = 3, height = {height} }},\n",
        ), encoding="utf-8")
        socket_path = root / "driver.sock"
        process = launch(runtime, ko_home, socket_path, root / "library",
                         env_overrides={"ZEN_UI_TEST_CLOCK": str(GOLDEN_CLOCK), "TZ": "UTC"})
        try:
            wait_for_socket(socket_path)
            driver = ZenDriver(socket_path)
            assert driver.command("activate_navbar_tab", id="home")["ok"] is True
            home = _wait_for_home(driver, minimum_widget_count=2)
            tile = home["widget_rects"]["streak"]
            artifacts = Path(__file__).resolve().parents[2] / ".artifacts"
            artifacts.mkdir(parents=True, exist_ok=True)
            driver.screenshot(artifacts / f"home-streak-{height}.png")
            painted = _painted_home_texts(driver, {"3 days"})
            count = painted["3 days"]
            assert tile["x"] <= count["x"] and count["x"] + count["w"] <= tile["x"] + tile["w"], (tile, count)
            assert tile["y"] <= count["y"] and count["y"] + count["h"] <= tile["y"] + tile["h"], (tile, count)
            # The label takes a line only when tall; short, the count fills the height at the left.
            assert ("Streak" in painted) == (height == 2)
            assert count["x"] < tile["x"] + tile["w"] * 0.3
        finally:
            stop(process)


@pytest.mark.parametrize(("kind", "titles"), [
    ("recently_added", ["No Cover", "Finale", "Alpha"]),  # newest file first
    ("discover", ["No Cover"]),  # the one not started
    ("finished_year", ["Finale"]),
    ("pick_back_up", ["Alpha"]),
])
def test_home_book_list_shows_its_books(kind: str, titles: list[str]) -> None:
    runtime = Path(os.environ["KOREADER_DIR"])
    with tempfile.TemporaryDirectory(prefix="zen-ui-home-book-list-") as temporary:
        root = Path(temporary)
        ko_home = root / "home"
        ko_home.mkdir()
        fixture = build_library(root / "library")
        _seed_home_settings(ko_home)
        settings_path = ko_home / "settings" / "ZenOS" / "home.lua"
        settings_path.write_text(settings_path.read_text(encoding="utf-8").replace(
            'order = { "featured", "strip", "quotes", "reading_goals", "stats_triplet" },',
            f'order = {{ "quotes", "{kind}" }},',
        ).replace(
            "featured = true, strip = true, quotes = true,\n"
            "        reading_goals = true, stats_triplet = true,",
            f"quotes = true, {kind} = true,",
        ), encoding="utf-8")
        _seed_library_index(ko_home, [
            (fixture["no_cover"], "No Cover"), (fixture["finale"], "Finale"), (fixture["epub"], "Alpha"),
        ])
        # Alpha in progress and untouched for a month; Finale finished this year.
        ko_home.joinpath("history.lua").write_text(
            "return {\n"
            f"  {{ time = {GOLDEN_CLOCK - 30 * 86400}, file = {json.dumps(str(fixture['epub'].resolve()))} }},\n"
            f"  {{ time = {GOLDEN_CLOCK - 60 * 86400}, file = {json.dumps(str(fixture['finale'].resolve()))} }},\n"
            "}\n", encoding="utf-8")
        for book, sidecar_source in (
            (fixture["epub"], 'return { percent_finished = 0.4, summary = { status = "reading" } }\n'),
            (fixture["finale"], 'return { percent_finished = 1, '
                                'summary = { status = "complete", modified = "2026-03-01" } }\n'),
        ):
            sidecar = book.with_suffix(".sdr")
            sidecar.mkdir()
            sidecar.joinpath("metadata.epub.lua").write_text(sidecar_source, encoding="utf-8")
        socket_path = root / "driver.sock"
        process = launch(runtime, ko_home, socket_path, root / "library",
                         env_overrides={"ZEN_UI_TEST_CLOCK": str(GOLDEN_CLOCK), "TZ": "UTC"})
        try:
            wait_for_socket(socket_path)
            driver = ZenDriver(socket_path)
            assert driver.command("activate_navbar_tab", id="home")["ok"] is True
            home = _wait_for_home(driver, minimum_widget_count=2)
            tile = home["widget_rects"][kind]

            def shown() -> list[str]:
                painted = _painted_home_texts(driver, set(titles))
                inside = [(rect["x"], text) for text, rect in painted.items()
                          if text in {"No Cover", "Finale", "Alpha"}
                          and tile["y"] <= rect["y"] and rect["y"] + rect["h"] <= tile["y"] + tile["h"]]
                return [text for _x, text in sorted(inside)]

            artifacts = Path(__file__).resolve().parents[2] / ".artifacts"
            artifacts.mkdir(parents=True, exist_ok=True)
            driver.screenshot(artifacts / f"home-book-list-{kind}.png")
            if kind == "discover":
                assert shown() == titles
                # The shuffle button deals again without opening a book.
                driver.tap_id("discover_action")
                assert shown() == titles
                assert not driver.reader_state().get("reader", {}).get("file")
            else:
                assert shown() == titles
                assert f"{kind}_action" not in driver.ids()
        finally:
            stop(process)


def test_home_edit_layout_drops_a_widget_on_blank_room() -> None:
    runtime = Path(os.environ["KOREADER_DIR"])
    with tempfile.TemporaryDirectory(prefix="zen-ui-home-blank-") as temporary:
        root = Path(temporary)
        ko_home = root / "home"
        ko_home.mkdir()
        build_library(root / "library")
        _seed_home_settings(ko_home)
        settings_path = ko_home / "settings" / "ZenOS" / "home.lua"
        settings_path.write_text(settings_path.read_text(encoding="utf-8").replace(
            'order = { "featured", "strip", "quotes", "reading_goals", "stats_triplet" },',
            'order = { "stat", "stat_2", "quotes" },',
        ).replace(
            "featured = true, strip = true, quotes = true,\n"
            "        reading_goals = true, stats_triplet = true,",
            "stat = true, stat_2 = true, quotes = true,",
        ).replace(
            "    modules = {\n",
            "    modules = {\n"
            '      stat = { width = 2, field = "library_books" },\n'
            '      stat_2 = { width = 2, field = "library_authors" },\n',
            1,
        ), encoding="utf-8")
        socket_path = root / "driver.sock"
        process = launch(runtime, ko_home, socket_path, root / "library")
        try:
            wait_for_socket(socket_path)
            driver = ZenDriver(socket_path)
            assert driver.command("activate_navbar_tab", id="home")["ok"] is True
            rects = _wait_for_home(driver, minimum_widget_count=3)["widget_rects"]
            first, second = rects["stat"], rects["stat_2"]
            assert first["y"] == second["y"] and first["x"] < second["x"]
            # Holding blank room starts edit mode.
            blank = (second["x"] + second["w"] * 2, second["y"] + second["h"] // 2)
            assert driver.command("send_gesture", ges="hold", x=blank[0], y=blank[1])["ok"]
            assert driver.command("send_gesture", ges="hold_release", x=blank[0], y=blank[1])["ok"]
            _home_until(driver, lambda h: h.get("edit_mode") and h.get("on_top"), "edit mode")

            # Hold the first stat and drag it onto the blank third right of the second: an outline shows there.
            assert driver.command("send_gesture", ges="hold", x=first["x"] + 20, y=blank[1])["ok"]
            assert driver.command("send_gesture", ges="hold_pan", x=blank[0], y=blank[1])["ok"]
            time.sleep(0.5)  # the outline waits for the finger to slow
            artifacts = Path(__file__).resolve().parents[2] / ".artifacts"
            artifacts.mkdir(parents=True, exist_ok=True)
            driver.screenshot(artifacts / "home-blank-drop-outline.png")
            assert driver.command("send_gesture", ges="hold_release", x=blank[0], y=blank[1])["ok"]
            rects = _home_until(driver, lambda h: h["widget_rects"]["stat"]["x"] > second["x"],
                                "dropped on blank")["widget_rects"]
            # The second stat stays put, the room the first left blank, and both keep their row.
            assert rects["stat_2"] == second
            assert rects["stat"]["y"] == second["y"] and rects["stat"]["x"] > second["x"] + second["w"]
            assert rects["quotes"]["y"] > second["y"] + second["h"]
            # Full-width Quotes lands on the vacant third and pushes both stats below it.
            quotes = rects["quotes"]
            assert driver.command("send_gesture", ges="hold", x=quotes["x"] + 20, y=quotes["y"] + 20)["ok"]
            for gesture in ("hold_pan", "hold_release"):
                assert driver.command("send_gesture", ges=gesture, x=first["x"] + 20, y=blank[1])["ok"]
            moved = _home_until(driver, lambda h: h["widget_rects"]["quotes"]["y"] < h["widget_rects"]["stat"]["y"],
                               "pushed stats")["widget_rects"]
            assert moved["quotes"]["w"] == quotes["w"]
            for key in ("stat", "stat_2"):
                assert moved[key]["x"] == rects[key]["x"]
                assert moved[key]["y"] >= moved["quotes"]["y"] + moved["quotes"]["h"]
        finally:
            stop(process)

        saved = settings_path.read_text(encoding="utf-8")
        assert "place" in saved


def test_home_edit_mode_swipes_move_widgets_and_keep_the_page() -> None:
    runtime = Path(os.environ["KOREADER_DIR"])
    with tempfile.TemporaryDirectory(prefix="zen-ui-home-edit-swipe-") as temporary:
        root = Path(temporary)
        ko_home = root / "home"
        ko_home.mkdir()
        build_library(root / "library")
        _seed_home_settings(ko_home)
        settings_path = ko_home / "settings" / "ZenOS" / "home.lua"
        settings_path.write_text(settings_path.read_text(encoding="utf-8").replace(
            'order = { "featured", "strip", "quotes", "reading_goals", "stats_triplet" },',
            'order = { "datetime", "stats_triplet", "quotes", "strip" },',
        ).replace(
            "featured = true, strip = true, quotes = true,\n"
            "        reading_goals = true, stats_triplet = true,",
            "datetime = true, stats_triplet = true, quotes = true, strip = true,",
        ).replace(
            "    modules = {\n",
            '    pages = { {}, { title = "Two", rows = { order = { "quotes" }, enabled = { quotes = true } } } },\n'
            "    modules = {\n",
            1,
        ), encoding="utf-8")
        socket_path = root / "driver.sock"
        process = launch(runtime, ko_home, socket_path, root / "library")
        try:
            wait_for_socket(socket_path)
            driver = ZenDriver(socket_path)
            assert driver.command("activate_navbar_tab", id="home")["ok"] is True
            _wait_for_home(driver, minimum_widget_count=4)
            _open_edit_layout(driver)
            home = _home_until(driver, lambda h: h.get("editing") and h.get("on_top"), "edit mode")
            assert home["widget_ids"] == ["datetime", "stats_triplet", "quotes", "strip"]

            def center(widget_id: str) -> tuple[int, int]:
                rect = driver.command("home_state")["home"]["widget_rects"][widget_id]
                return rect["x"] + rect["w"] // 2, rect["y"] + rect["h"] // 2

            def swipe(start: tuple[int, int], end: tuple[int, int], direction: str) -> None:
                # As KOReader sends it: pans while the finger moves, then the swipe, placed where it started.
                for part in (0.6, 1):
                    x, y = (round(a + (b - a) * part) for a, b in zip(start, end))
                    assert driver.command("send_gesture", ges="pan", x=x, y=y,
                                          start_x=start[0], start_y=start[1])["ok"]
                assert driver.command("send_gesture", ges="swipe", direction=direction, x=start[0], y=start[1],
                                      end_x=end[0], end_y=end[1])["ok"]

            def order(expected: list[str], what: str) -> None:
                home = _home_until(driver, lambda h: h["widget_ids"] == expected, what)
                assert home["page"] == 1

            # A short swipe, lifted on the widget it started on, steps it past the next row.
            rects = driver.command("home_state")["home"]["widget_rects"]
            x, y = center("strip")
            swipe((x, y), (x, y - rects["strip"]["h"] // 3), "north")
            order(["datetime", "stats_triplet", "strip", "quotes"], "stepped up")
            assert driver.command("home_state")["home"]["editing"] == "strip"
            # A long one lands where the finger lifts.
            swipe(center("quotes"), center("datetime"), "north")
            order(["quotes", "datetime", "stats_triplet", "strip"], "swiped to the top")
            # A short hold, then a swipe: no pause needed over the outline.
            x, y = center("strip")
            for ges, to in (("hold", y), ("hold_pan", y - 40), ("hold_pan", y - rects["strip"]["h"] // 3),
                            ("hold_release", y - rects["strip"]["h"] // 3)):
                assert driver.command("send_gesture", ges=ges, x=x, y=to)["ok"]
            order(["quotes", "datetime", "strip", "stats_triplet"], "held and swiped")

            # Sideways swipes don't turn the page: on the book strip, with nowhere to go, or over the status bar.
            x, y = center("strip")
            swipe((x, y), (x - 150, y), "west")
            assert driver.command("send_gesture", ges="swipe", direction="west", x=x, y=3, end_x=x - 150, end_y=3)["ok"]
            time.sleep(0.5)
            home = driver.command("home_state")["home"]
            assert home["page"] == 1 and home["home_page"] == 1
            assert home["widget_ids"] == ["quotes", "datetime", "strip", "stats_triplet"]

            # Out of edit mode they turn it again.
            driver.tap_id("home_done")
            _home_until(driver, lambda h: h.get("editing") is None, "done")
            x, y = center("datetime")
            assert driver.command("send_gesture", ges="swipe", direction="west", x=x, y=y, end_x=x - 150, end_y=y)["ok"]
            _home_until(driver, lambda h: h.get("home_page") == 2, "turned the page")
        finally:
            stop(process)


def test_home_edit_layout_taps_drags_resizes_and_removes_widgets() -> None:
    runtime = Path(os.environ["KOREADER_DIR"])
    with tempfile.TemporaryDirectory(prefix="zen-ui-home-edit-layout-") as temporary:
        root = Path(temporary)
        ko_home = root / "home"
        ko_home.mkdir()
        library = root / "library"
        fixture = build_library(library)
        _seed_home_settings(ko_home)
        settings_path = ko_home / "settings" / "ZenOS" / "home.lua"
        settings_path.write_text(settings_path.read_text(encoding="utf-8").replace(
            'order = { "featured", "strip", "quotes", "reading_goals", "stats_triplet" },',
            'order = { "datetime", "stats_triplet", "featured", "quotes" },',
        ).replace(
            "featured = true, strip = true, quotes = true,\n"
            "        reading_goals = true, stats_triplet = true,",
            "featured = true, strip = false, quotes = true, datetime = true,\n"
            "        reading_goals = false, stats_triplet = true,",
        ), encoding="utf-8")
        _seed_bookinfo(ko_home, fixture["epub"])
        _seed_history(ko_home, fixture["epub"])
        socket_path = root / "driver.sock"
        process = launch(runtime, ko_home, socket_path, library.resolve())
        try:
            wait_for_socket(socket_path)
            driver = ZenDriver(socket_path)
            assert driver.command("activate_navbar_tab", id="home")["ok"] is True
            _wait_for_home(driver, required_texts={"Alpha Home"}, minimum_widget_count=4)
            before = driver.command("home_state")["home"]["widget_rects"]
            # From another tab, Edit layout switches to Home first.
            assert driver.command("activate_navbar_tab", id="books")["ok"] is True
            _home_until(driver, lambda h: not h.get("on_top"), "library on top")

            _open_edit_layout(driver)
            home = _home_until(driver, lambda h: h.get("editing") == "datetime" and h.get("on_top"), "edit mode")

            rects = home["widget_rects"]
            stats, clock = rects["stats_triplet"], rects["datetime"]

            def center(rect: dict[str, int]) -> tuple[int, int]:
                return rect["x"] + rect["w"] // 2, rect["y"] + rect["h"] // 2

            def gesture(ges: str, x: int, y: int) -> None:
                assert driver.command("send_gesture", ges=ges, x=x, y=y)["ok"]

            # Done replaces the navbar under the widgets, which keep their size.
            painted = driver.wait_ids("home_done")
            assert painted["home_done"]["bounds"]["y"] > max(rect["y"] + rect["h"] for rect in rects.values())
            assert rects == before

            # Tap only selects; the selected widget has an X at its top left and a gear at its top right.
            gesture("tap", *center(stats))
            _home_until(driver, lambda h: h.get("editing") == "stats_triplet", "tap selects")
            assert driver.command("home_state")["home"]["menu_name"] == "home"
            buttons = driver.wait_ids("home_widget_remove", "home_widget_settings")
            remove, settings = (buttons[f"home_widget_{action}"]["bounds"] for action in ("remove", "settings"))
            middle_x = center(stats)[0]
            for button in (remove, settings):
                assert button["y"] < stats["y"] + stats["h"] // 2
            assert remove["x"] + remove["w"] < middle_x < settings["x"]
            driver.screenshot(Path(__file__).resolve().parents[2] / ".artifacts" / "home-edit-buttons.png")
            # Dragging the corner handle narrows it.
            corner = (stats["x"] + stats["w"] - 4, stats["y"] + stats["h"] - 4)
            middle = stats["x"] + stats["w"] // 2
            gesture("hold", *corner)
            gesture("hold_pan", middle, corner[1])
            gesture("hold_release", middle, corner[1])
            home = _home_until(
                driver, lambda h: h["widget_rects"]["stats_triplet"]["w"] < stats["w"] * 0.8, "narrower")
            assert home["editing"] == "stats_triplet"

            # Hold and drag onto the clock: it takes the clock's place.
            stats = home["widget_rects"]["stats_triplet"]
            clock = home["widget_rects"]["datetime"]
            gesture("hold", *center(stats))
            gesture("hold_pan", *center(clock))
            gesture("hold_release", *center(clock))
            home = _home_until(driver, lambda h: h["widget_ids"][:2] == ["stats_triplet", "datetime"], "dropped")

            # Drag the corner grip to the right edge: the outline snaps to full width.
            stats = home["widget_rects"]["stats_triplet"]
            corner = (stats["x"] + stats["w"] - 4, stats["y"] + stats["h"] - 4)
            right_edge = stats["x"] + stats["w"] * 2
            gesture("hold", *corner)
            gesture("hold_pan", stats["x"] + stats["w"] + 40, corner[1])
            gesture("hold_pan", right_edge, corner[1])
            gesture("hold_release", right_edge, corner[1])
            home = _home_until(
                driver, lambda h: h["widget_rects"]["stats_triplet"]["w"] > stats["w"] * 1.5, "full width")

            # A quick corner drag is a pan ending in a swipe (pos where it started), and pages don't switch.
            stats = home["widget_rects"]["stats_triplet"]
            corner = (stats["x"] + stats["w"] - 4, stats["y"] + stats["h"] - 4)
            middle = stats["x"] + stats["w"] // 2
            assert driver.command("send_gesture", ges="pan", x=middle, y=corner[1],
                                  start_x=corner[0], start_y=corner[1])["ok"]
            assert driver.command("send_gesture", ges="swipe", direction="west", x=corner[0], y=corner[1],
                                  end_x=middle, end_y=corner[1])["ok"]
            home = _home_until(
                driver, lambda h: h["widget_rects"]["stats_triplet"]["w"] < stats["w"] * 0.8, "narrowed by pan")
            assert home["editing"] == "stats_triplet" and home["page"] == 1

            # Dragging the corner down sets a height in whole steps.
            stats = home["widget_rects"]["stats_triplet"]
            corner = (stats["x"] + stats["w"] - 4, stats["y"] + stats["h"] - 4)
            gesture("hold", *corner)
            gesture("hold_pan", corner[0], corner[1] + 60)
            gesture("hold_pan", corner[0], corner[1] + 160)
            gesture("hold_release", corner[0], corner[1] + 160)
            home = _home_until(
                driver, lambda h: h["widget_rects"]["stats_triplet"]["h"] > stats["h"] + 60, "taller")
            # A tap on the selected widget leaves it selected; its X removes it.
            gesture("tap", *center(home["widget_rects"]["stats_triplet"]))
            home = driver.command("home_state")["home"]
            assert home["on_top"] and home["editing"] == "stats_triplet" and "stats_triplet" in home["widget_ids"]
            driver.tap_id("home_widget_remove")
            home = _home_until(driver, lambda h: "stats_triplet" not in h["widget_ids"], "removed")
            assert home["editing"] == "datetime"

            driver.tap_id("home_done")
            home = _home_until(driver, lambda h: h.get("editing") is None, "done")
            driver.wait_ids(gone=("home_done",))
        finally:
            stop(process)

        saved = settings_path.read_text(encoding="utf-8")
        assert "stats_triplet = false" in saved.replace("\n", " ") or '["stats_triplet"] = false' in saved


def test_home_edit_mode_reopens_widget_settings_after_close() -> None:
    runtime = Path(os.environ["KOREADER_DIR"])
    with tempfile.TemporaryDirectory(prefix="zen-ui-home-edit-") as temporary:
        root = Path(temporary)
        ko_home = root / "home"
        ko_home.mkdir()
        build_library(root / "library")
        _seed_home_settings(ko_home)
        socket_path = root / "driver.sock"
        process = launch(runtime, ko_home, socket_path, root / "library")
        try:
            wait_for_socket(socket_path)
            driver = ZenDriver(socket_path)
            assert driver.command("activate_navbar_tab", id="home")["ok"] is True
            _wait_for_home(driver)
            assert driver.command("repaint_texts")["ok"] is True
            home_texts = set(_home_until(driver, lambda h: h["text_rects"], "Home not painted")["text_rects"])

            quotes_rect = driver.command("home_state")["home"]["widget_rects"]["quotes"]
            assert driver.command("send_gesture", ges="hold", x=quotes_rect["x"] + quotes_rect["w"] // 2,
                                  y=quotes_rect["y"] + quotes_rect["h"] // 2)["ok"]
            _home_until(driver, lambda h: h.get("editing") == "quotes", "edit mode from a hold")
            driver.tap_id("home_done")
            _home_until(driver, lambda h: h.get("editing") is None, "done")

            held = driver.command(
                "activate_home_target", key="strip-control:recent", action="context"
            )
            assert held["ok"] is True, held
            # A hold goes straight to Edit layout; the widget's gear there opens its settings.
            _home_until(driver, lambda h: h.get("editing") == "strip", "edit mode")
            home_texts = {"Add widget", "Done", "Daily", "Pages today"}  # edit mode's Home, under the settings
            driver.wait_ids("home_widget_settings")
            driver.tap_id("home_widget_settings")
            deadline = time.monotonic() + 5
            strip: dict[str, object] = {}
            while time.monotonic() < deadline:
                response = driver.command("arrange_page_state")
                if response.get("ok"):
                    strip = response["arrange"]
                    break
                time.sleep(0.1)
            assert strip.get("title") == "Book strip"
            assert strip.get("status_visible") is True
            # The X closes the hidden lists under the settings too, and Home is painted again.
            assert driver.command("close_arrange_page", button=True)["ok"] is True
            _home_until(driver, lambda h: home_texts <= h["text_rects"].keys(), "Home not repainted after close")
            assert driver.command("arrange_page_state")["ok"] is False

            first = driver.command("open_widget_settings", page="home", id="quotes")
            assert first["opened"] is True, first
            deadline = time.monotonic() + 5
            quotes: dict[str, object] = {}
            while time.monotonic() < deadline:
                response = driver.command("arrange_page_state")
                if response.get("ok"):
                    quotes = response["arrange"]
                    break
                time.sleep(0.1)
            assert quotes.get("title") == "Quotes"
            assert quotes.get("status_visible") is True
            assert quotes.get("row_style") == quotes.get("standard_style")
            assert driver.command("close_arrange_page")["ok"] is True

            second = driver.command("open_widget_settings", page="home", id="quotes")
            assert second["opened"] is True, second
            assert driver.command("close_arrange_page")["ok"] is True

            assert driver.command("open_settings_page")["ok"] is True
            deadline = time.monotonic() + 5
            settings: dict[str, object] = {}
            while time.monotonic() < deadline:
                response = driver.command("settings_page_state")
                if response.get("ok"):
                    settings = response["settings"]
                    break
                time.sleep(0.1)
            assert settings.get("status_visible") is True

            reopened = driver.command("arrange_page_state")
            assert reopened.get("ok") is True, reopened
            assert reopened["arrange"].get("status_visible") is True
        finally:
            stop(process)


def _wait_for_navbar(driver: ZenDriver, tab_id: str, check_view: bool = True) -> dict[str, object]:
    deadline = time.monotonic() + 20
    latest: dict[str, object] = {}
    while time.monotonic() < deadline:
        response = driver.command("navbar_state")
        latest = response.get("navbar", {})
        if latest.get("active_tab_id") == tab_id:
            if not check_view or latest.get("top_tab_id") == tab_id or latest.get("top_name") == tab_id:
                return latest
        time.sleep(0.2)
    raise AssertionError(f"navbar did not reach {tab_id}: {latest}")


def test_navbar_tabs_navigate_to_real_library_views() -> None:
    runtime = Path(os.environ["KOREADER_DIR"])
    with tempfile.TemporaryDirectory(prefix="zen-ui-navbar-") as temporary:
        root = Path(temporary)
        ko_home = root / "home"
        ko_home.mkdir()
        fixture = build_library(root / "library")
        _seed_home_settings(ko_home)
        _seed_bookinfo(ko_home, fixture["epub"])
        socket_path = root / "driver.sock"
        process = launch(
            runtime, ko_home, socket_path, root / "library",
            zen_config_source="""return {
  updater = { update_auto_check = false },
  navbar = { default_tab = "home" },
}
""",
        )
        try:
            wait_for_socket(socket_path)
            driver = ZenDriver(socket_path)
            home = _wait_for_home(driver)
            assert home["active_tab_id"] == "home"

            assert driver.command("activate_navbar_tab", id="books")["ok"] is True
            books = _wait_for_navbar(driver, "books", check_view=False)
            assert Path(str(books["path"])).resolve() == (root / "library").resolve()
            assert books.get("top_tab_id") is None

            for tab_id in ("home", "authors", "series", "tags", "to_be_read"):
                assert driver.command("activate_navbar_tab", id=tab_id)["ok"] is True
                state = _wait_for_navbar(driver, tab_id)
                if tab_id == "home":
                    assert state["top_name"] == "home"
                else:
                    assert state.get("top_tab_id") == tab_id or state.get("top_name") == tab_id
        finally:
            stop(process)


@pytest.mark.parametrize("show_labels", [True, False], ids=["labels", "icons"])
def test_navbar_outlined_radio_refreshes_home(show_labels: bool) -> None:
    runtime = Path(os.environ["KOREADER_DIR"])
    artifacts = Path(__file__).resolve().parents[2] / ".artifacts" / "navbar-style" / ("labels" if show_labels else "icons")
    artifacts.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="zen-ui-navbar-style-") as temporary:
        root = Path(temporary)
        ko_home = root / "home"
        ko_home.mkdir()
        fixture = build_library(root / "library")
        _seed_home_settings(ko_home)
        _seed_bookinfo(ko_home, fixture["epub"])
        socket_path = root / "driver.sock"
        process = launch(
            runtime, ko_home, socket_path, root / "library",
            zen_config_source=f"""return {{
  updater = {{ update_auto_check = false }},
  navbar = {{
    default_tab = "home", active_tab_filled = true,
    show_labels = {str(show_labels).lower()},
    active_tab_underline = false, filled_background_opacity = 100,
    filled_background_color = {{ 0, 0, 0 }}, outlined_color = {{ 0, 0, 0 }},
  }},
}}
""",
        )
        try:
            wait_for_socket(socket_path)
            driver = ZenDriver(socket_path)
            _wait_for_home(driver)
            filled = artifacts / "filled.png"
            driver.screenshot(filled)

            assert driver.command("open_settings_page")["ok"] is True
            driver.select("interface", "navbar", "styling", "active_tab")
            settings = driver.command("settings_page_state")["settings"]
            assert settings["ids"] == ["underline", "underline_above", "filled", "outlined", "active_tab_use_accent"]
            assert driver.command("settings_page_select", id="outlined", control=True)["ok"]
            items = driver.command("settings_page_state")["settings"]["items"]
            assert next(item for item in items if item["id"] == "outlined")["checked"]
            assert not next(item for item in items if item["id"] == "filled")["checked"]
            driver.screenshot(artifacts / "selected.png")
            driver.select("underline")
            labels = driver.command("settings_page_state")["settings"]["labels"]
            assert labels == ["Outline color: #000000"]
            driver.screenshot(artifacts / "underline-settings.png")
            assert driver.command("close_settings_page")["ok"] is True
            _wait_for_home(driver)
            time.sleep(0.5)
            outlined = artifacts / "outlined.png"
            driver.screenshot(outlined)

            dark_pixels = []
            for path in (filled, outlined):
                with Image.open(path) as frame:
                    navbar = frame.convert("L").crop((0, frame.height - 100, frame.width, frame.height))
                    dark_pixels.append(sum(navbar.histogram()[:128]))
            assert dark_pixels[0] - dark_pixels[1] > 500, dark_pixels
        finally:
            stop(process)


def test_navbar_press_activates_keyboard_focused_tab() -> None:
    runtime = Path(os.environ["KOREADER_DIR"])
    with tempfile.TemporaryDirectory(prefix="zen-ui-navbar-press-") as temporary:
        root = Path(temporary)
        ko_home = root / "home"
        ko_home.mkdir()
        fixture = build_library(root / "library")
        _seed_home_settings(ko_home)
        _seed_bookinfo(ko_home, fixture["epub"])
        home_settings = ko_home / "settings" / "ZenOS" / "home.lua"
        home_settings.write_text(
            home_settings.read_text(encoding="utf-8").replace(
                "show_status_bar = false,\n    rows =",
                "show_status_bar = false, edit_mode = true,\n    rows =",
            ).replace(
                'default_source = { kind = "recent" },\n'
                "        interactive = true, show_description = true,",
                'default_source = { kind = "custom" },\n'
                f"        path = {json.dumps(str(fixture['epub'].resolve()))},\n"
                "        interactive = true, show_description = true,",
            ).replace(
                "interactive = true, show_description = true,\n"
                "        show_status_bar = false,",
                "interactive = true, show_description = true,\n"
                "        show_status_bar = true,",
            ),
            encoding="utf-8",
        )
        socket_path = root / "driver.sock"
        process = launch(
            runtime, ko_home, socket_path, root / "library",
            zen_config_source="""return {
  updater = { update_auto_check = false },
  navbar = {
    default_tab = "books",
    tab_order = { "books", "home" },
    show_tabs = { books = true, home = true },
  },
}
""",
        )
        try:
            wait_for_socket(socket_path)
            driver = ZenDriver(socket_path)
            _wait_for_navbar(driver, "books", check_view=False)

            assert driver.command("navbar_key", key="Down", count=64)["ok"] is True
            assert driver.command("navbar_key", key="Right")["ok"] is True
            assert driver.command("navbar_key", key="Press")["ok"] is True
            home = _wait_for_navbar(driver, "home")
            assert home["top_name"] == "home"

            focused = driver.command("navbar_key", key="Down", count=64)
            assert focused["target"] == "standalone"
            menu = driver.command("navbar_key", key="Menu", close_menu=True)
            assert menu["target"] == "standalone"
            assert menu["menu_open"] is True
            assert driver.command("navbar_key", key="Right")["ok"] is True
            assert driver.command("navbar_key", key="Press")["ok"] is True
            library = _wait_for_navbar(driver, "books", check_view=False)
            assert Path(str(library["path"])).resolve() == (root / "library").resolve()

            assert driver.command("activate_navbar_tab", id="home")["ok"] is True
            _wait_for_navbar(driver, "home")
            home_focus = driver.command("navbar_key", key="Down")
            assert home_focus["ok"] is True
            assert home_focus["home_focus_key"] == "widget:featured"
            assert driver.command("navbar_key", key="Enter")["ok"] is True
            deadline = time.monotonic() + 5
            while time.monotonic() < deadline:
                context = driver.command("navbar_state")["navbar"]
                if any(
                    "Edit layout" in normalize_visible_text(str(text))
                    for text in context.get("visible_texts", [])
                ):
                    break
                time.sleep(0.1)
            else:
                raise AssertionError("holding Enter did not open focused widget options")
        finally:
            stop(process)


@pytest.mark.parametrize("display_mode", ["list_image_meta", "mosaic_image"])
def test_navbar_restores_library_and_group_item_focus(display_mode: str) -> None:
    runtime = Path(os.environ["KOREADER_DIR"])
    with tempfile.TemporaryDirectory(prefix="zen-ui-navbar-content-focus-") as temporary:
        root = Path(temporary)
        ko_home = root / "home"
        ko_home.mkdir()
        fixture = build_library(root / "library")
        _seed_bookinfo(ko_home, fixture["epub"])
        with sqlite3.connect(ko_home / "settings" / "bookinfo_cache.sqlite3") as connection:
            connection.execute(
                "INSERT INTO config (key, value) VALUES (?, ?)",
                ("filemanager_display_mode", display_mode),
            )
        socket_path = root / "driver.sock"
        process = launch(
            runtime, ko_home, socket_path, root / "library",
            zen_config_source="""return {
  updater = { update_auto_check = false },
  navbar = {
    default_tab = "books",
    tab_order = { "books", "authors", "series" },
    show_tabs = { books = true, authors = true, series = true },
  },
}
""",
        )
        try:
            wait_for_socket(socket_path)
            driver = ZenDriver(socket_path)
            _wait_for_navbar(driver, "books", check_view=False)

            assert driver.command("navbar_key", key="Down", count=64)["ok"] is True
            library_focus = driver.command("navbar_key", key="Up")
            assert library_focus["target"] == "file_chooser"
            assert library_focus["content_focused"] is True, library_focus

            for tab_id in ("authors", "series"):
                assert driver.command("activate_navbar_tab", id=tab_id)["ok"] is True
                root_view = _wait_for_navbar(driver, tab_id)
                assert root_view["top_name"] == tab_id
                assert driver.command("navbar_key", key="Down", count=64)["ok"] is True
                item_focus = driver.command("navbar_key", key="Up")
                assert item_focus["target"] == "standalone"
                assert item_focus["content_focused"] is True, item_focus
                assert driver.command("navbar_key", key="Press")["ok"] is True
                detail = _wait_for_navbar(driver, tab_id)
                assert detail["top_name"] == tab_id + "_detail"
        finally:
            stop(process)


def test_navbar_tabs_remain_tappable_with_library_background() -> None:
    runtime = Path(os.environ["KOREADER_DIR"])
    with tempfile.TemporaryDirectory(prefix="zen-ui-background-tabs-") as temporary:
        root = Path(temporary)
        ko_home = root / "home"
        ko_home.mkdir()
        library = root / "library"
        fixture = build_library(library)
        _seed_home_settings(ko_home)
        _seed_bookinfo(ko_home, fixture["epub"])
        background = root / "background.jpg"
        Image.new("RGB", (600, 800), "gray").save(background)
        socket_path = root / "driver.sock"
        process = launch(
            runtime, ko_home, socket_path, library,
            zen_config_source=f"""return {{
  updater = {{ update_auto_check = false }},
  navbar = {{
    default_tab = "home", show_icons = true, show_labels = true,
    show_tabs = {{
      books = true, home = false, authors = true, series = true,
      stats = true, to_be_read = true, collections = true,
    }},
    tab_order = {{
      "books", "series", "authors", "stats", "to_be_read", "collections",
    }},
  }},
  library_background = {{ enabled = true, path = {json.dumps(str(background))} }},
}}
""",
        )
        try:
            wait_for_socket(socket_path)
            driver = ZenDriver(socket_path)
            _wait_for_home(driver)

            for tap_id in ("books", "series", "authors", "stats", "to_be_read", "collections", "books", "series"):
                response = driver.command(
                    "tap_navbar_tab", id=tap_id, y_ratio=1384 / 1440,
                )
                assert response["ok"] is True, response
                _wait_for_navbar(driver, tap_id, check_view=tap_id not in ("books", "collections"))
        finally:
            stop(process)


def test_navbar_recovers_when_the_library_background_disappears() -> None:
    runtime = Path(os.environ["KOREADER_DIR"])
    with tempfile.TemporaryDirectory(prefix="zen-ui-missing-background-") as temporary:
        root = Path(temporary)
        ko_home = root / "home"
        ko_home.mkdir()
        library = root / "library"
        fixture = build_library(library)
        _seed_home_settings(ko_home)
        _seed_bookinfo(ko_home, fixture["epub"])
        background = root / "background.jpg"
        Image.new("RGB", (600, 800), "gray").save(background)
        socket_path = root / "driver.sock"
        process = launch(
            runtime, ko_home, socket_path, library,
            zen_config_source=f"""return {{
  updater = {{ update_auto_check = false }},
  navbar = {{ default_tab = "home" }},
  library_background = {{ enabled = true, path = {json.dumps(str(background))} }},
}}
""",
        )
        try:
            wait_for_socket(socket_path)
            driver = ZenDriver(socket_path)
            _wait_for_home(driver)

            background.rename(root / "renamed.jpg")

            assert driver.command("activate_navbar_tab", id="books")["ok"] is True
            _wait_for_navbar(driver, "books", check_view=False)
            assert driver.command("activate_navbar_tab", id="authors")["ok"] is True
            _wait_for_navbar(driver, "authors")
            assert driver.command("activate_navbar_tab", id="home")["ok"] is True
            _wait_for_navbar(driver, "home", check_view=False)
        finally:
            stop(process)


def test_mosaic_title_strip_renders_metadata_and_cover_cells() -> None:
    runtime = Path(os.environ["KOREADER_DIR"])
    with tempfile.TemporaryDirectory(prefix="zen-ui-mosaic-strip-") as temporary:
        root = Path(temporary)
        ko_home = root / "home"
        ko_home.mkdir()
        fixture = build_library(root / "library")
        book = root / "library" / "Alpha Home.epub"
        fixture["epub"].replace(book)
        _seed_bookinfo(ko_home, book)
        _seed_page_count_sidecar(book)
        with sqlite3.connect(ko_home / "settings" / "bookinfo_cache.sqlite3") as connection:
            connection.execute(
                "INSERT INTO config (key, value) VALUES (?, ?)",
                ("filemanager_display_mode", "mosaic_image"),
            )
        socket_path = root / "driver.sock"
        screenshot = root / "mosaic-title-strip.png"
        zen_config = """return {
  updater = { update_auto_check = false },
  features = { automatic_series_grouping = false },
  navbar = { default_tab = "books" },
  mosaic_title_strip = { show_title = true, show_author = true },
  browser_page_count = { show_page_count = true },
}
"""
        process = launch(
            runtime, ko_home, socket_path, root / "library",
            zen_config_source=zen_config,
        )
        try:
            wait_for_socket(socket_path)
            driver = ZenDriver(socket_path)
            deadline = time.monotonic() + 30
            chooser: dict[str, object] = {}
            visible: set[str] = set()
            while time.monotonic() < deadline:
                response = driver.command("file_chooser_items")
                chooser = response.get("file_chooser", {})
                visible = {
                    normalize_visible_text(value)
                    for value in chooser.get("visible_texts", [])
                    if isinstance(value, str)
                }
                if (
                    chooser.get("display_mode_type") == "mosaic"
                    and {"Alpha Home", "Zen Author"} <= visible
                    and "85\N{NO-BREAK SPACE}p." in chooser.get("page_badges", [])
                    and chooser.get("item_widget_count", 0) > 0
                    and chooser.get("image_widget_count", 0) > 0
                ):
                    break
                time.sleep(0.25)

            assert chooser["display_mode_type"] == "mosaic"
            assert {"Alpha Home", "Zen Author"} <= visible
            assert "85\N{NO-BREAK SPACE}p." in chooser["page_badges"]
            assert chooser["item_widget_count"] > 0
            assert chooser["image_widget_count"] > 0
            driver.screenshot(screenshot)
            assert screenshot.exists()
            assert screenshot.stat().st_size > 0
        finally:
            stop(process)
