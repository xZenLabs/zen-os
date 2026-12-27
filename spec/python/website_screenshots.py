# SPDX-License-Identifier: AGPL-3.0-only
# Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

"""Generate deterministic ZenOS website screenshot review artifacts."""

from __future__ import annotations

import argparse
import hashlib
import io
import json
import os
import posixpath
import re
import shutil
import sqlite3
import subprocess
import tempfile
import time
from dataclasses import asdict, dataclass
from datetime import datetime, timedelta
from pathlib import Path
from typing import Sequence
from xml.etree import ElementTree
from zipfile import BadZipFile, ZipFile

from PIL import Image

from zen_driver import ZenDriver, launch, stop, wait_for_socket, window_scale


REPO_ROOT = Path(__file__).resolve().parents[2]
CATALOG_PATH = Path(__file__).with_name("website_screenshot_scenarios.json")
DEFAULT_PROFILE = REPO_ROOT / ".website-screenshot-books.json"
DOCS_IMAGES = REPO_ROOT / "images" / "docs"  # the README's and the website's images
ARTIFACT_ROOT = REPO_ROOT / "spec" / ".artifacts" / "screenshots"
SHOWCASE_BACKGROUND = (
    REPO_ROOT / "spec" / "fixtures" / "mountain_gray.jpg"
)
SCREEN_SIZE = (1272, 1696)
BB_TYPE_RGB32 = 5
READER_SHOWCASE_PAGE = 10
READER_SHOWCASE_PRESET = "(ZenOS) L/C/R: Chapter Time | Page | %"
READER_FOOTER_PRESETS = {
    "default": READER_SHOWCASE_PRESET,
    "pages_bar_percent": "(ZenOS) Pages | Bar | %",
}
FIXED_LOCAL_TIME = datetime(2026, 6, 18, 10, 9, 0)
FORMAT_PREFERENCE = ("EPUB", "KEPUB", "AZW3", "MOBI")
GROUPS = frozenset(("home", "library", "menus", "reader"))
ICON_PACK_SESSIONS = {
    "solar_icons": "zen-solar-colour",
    "solar_navbar": "zen-solar-colour",
    "mono_icons": "zen-solar-mono",
    "gradient_icons": "zen-streamline-flex-gradient",
    "fluent_icons": "zen-fluent-color",
}
# "stock" runs KOReader with ZenOS disabled; "accent" adds an accent color to the default icons.
# "plugin" adds the plugin API guide's example plugin, with its timer running.
SESSIONS = ("general", "reader", "accent", "stock", "plugin", *ICON_PACK_SESSIONS)
# Optional profile books outside the twelve, staged apart from the Library.
EXTRA_ROLES = ("map", "footnotes")
EXPECTED_IDS = frozenset((
    "zen_home", "home_bookshelf", "home_simple",
    "library_covers_full", "library_list_full", "context_menu", "metadata_editor", "stats",
    "launcher", "quicksettings", "quicksettings_minimal", "network_switcher",
    "icons_solar", "icons_mono", "icons_gradient", "icons_fluent",
    "launcher_solar", "launcher_mono", "launcher_gradient", "launcher_fluent",
    "navbar_underline_above", "navbar_underline_below", "navbar_filled", "navbar_outlined",
    "bluetooth_switcher", "quickstart", "zen_settings",
    "launcher_add_plugin_menu", "launcher_add_koreader_menu",
    "controls_buttons_settings", "navbar_buttons_settings",
    "reader", "reader_book_switcher", "reader_book_details", "page_browser_grid",
    "page_browser_carousel", "reader_dict", "reader_highlight", "end_book",
    "koreader_full_menu", "reader_controls", "reader_font_settings",
    "koreader_stock_menu", "quicksettings_sliders",
    "reader_highlight_colors", "reader_highlight_saved", "reader_pin_map", "reader_footnote",
    "navbar_crop_labels", "navbar_crop_icons", "navbar_crop_text",
    "navbar_crop_filled", "navbar_crop_underline", "navbar_crop_text_filled",
    "plugin_controls", "plugin_home", "plugin_reader_panel", "plugin_reader_clock", "plugin_page_browser",
))
EXAMPLE_PLUGIN = REPO_ROOT / "docs" / "examples" / "exampletimer.koplugin"
PLUGIN_ITEMS = {
    name: f"{kind}:exampletimer.{name}"
    for name, kind in (
        ("toggle", "action"), ("extend", "action"), ("settings", "panel"), ("clock", "panel"),
        ("card", "home"), ("left", "status"),
    )
}
SHOWCASE_BOOK_COUNT = 12
SHOWCASE_PLACEHOLDER_COUNT = SHOWCASE_BOOK_COUNT
SHOWCASE_NAVBAR_STATES = {
    "default": {
        "tab_order": ["home"],
        "show_icons": True,
        "show_labels": False,
    },
    "library_home_icons": {
        "tab_order": ["books", "home"],
        "show_icons": True,
        "show_labels": False,
    },
    "icon_pack_tabs": {
        "tab_order": ["books", "authors", "tags", "history", "favorites", "series", "home"],
        "show_icons": True,
        "show_labels": False,
    },
    "regular": {
        "tab_order": ["books", "authors", "series", "stats", "to_be_read", "home"],
        "show_icons": True,
        "show_labels": True,
    },
    "zen_home_icons": {
        "tab_order": ["books", "authors", "series", "stats", "to_be_read", "home"],
        "show_icons": True,
        "show_labels": False,
    },
    "navbar_settings": {
        "tab_order": [
            "books", "home", "to_be_read", "authors", "tags", "ct_showcase_folder",
        ],
        "show_icons": True,
        "show_labels": False,
    },
    "library_home_text": {
        "tab_order": ["books", "home"],
        "show_icons": False,
        "show_labels": True,
    },
    "icons_only": {
        "tab_order": ["books", "authors", "series", "stats", "to_be_read", "home"],
        "show_icons": True,
        "show_labels": False,
    },
    "text_only": {
        "tab_order": ["books", "authors", "series", "stats", "to_be_read", "home"],
        "show_icons": False,
        "show_labels": True,
    },
    "few_items": {
        "tab_order": ["books", "stats", "home"],
        "show_icons": True,
        "show_labels": True,
    },
}
for style, show_labels in (
    ("underline_above", False), ("underline_below", True), ("filled", True), ("outlined", False),
):
    SHOWCASE_NAVBAR_STATES[f"navbar_{style}"] = {
        **SHOWCASE_NAVBAR_STATES["icon_pack_tabs"],
        "show_labels": show_labels,
        "active_tab_use_accent": True,
        "active_tab_underline": style in ("underline_above", "underline_below"),
        "underline_above": style == "underline_above",
        "active_tab_filled": style == "filled",
        "active_tab_outlined": style == "outlined",
        "filled_background_opacity": 100,
    }
for name, show_icons, show_labels, style in (
    ("accent_filled", True, True, "filled"), ("accent_underline", True, False, "underline"),
    ("accent_text", False, True, "filled"),
):
    SHOWCASE_NAVBAR_STATES[name] = {
        **SHOWCASE_NAVBAR_STATES["regular"],
        "show_icons": show_icons,
        "show_labels": show_labels,
        "active_tab_use_accent": True,
        "active_tab_underline": style == "underline",
        "underline_above": False,
        "active_tab_filled": style == "filled",
        "active_tab_outlined": False,
        "filled_background_opacity": 100,
    }
# Reader controls driven through the driver's highlight tools: a real selection, not a stub.
HIGHLIGHT_CONTROLS = {
    "highlight_selection": ({"action": "seed", "paint": True},),
    "highlight_colors": ({"action": "seed", "paint": True}, {"action": "save"}),  # choose_color opens the picker
    "highlight_saved": ({"action": "seed", "saved": True},),
    "dictionary_lookup": ({"action": "lookup"},),
}
NON_EMULATOR_ASSETS = frozenset((
    "plugins_folder.png", "zen_update.svg", "banner.png", "social.png",
    "og-zen.png", "zenos-banner.png",
))
# Hand-made crops the docs keep; the catalog does not capture them.
MANUAL_SCREENSHOT_ASSETS = frozenset((
    "opds.png", "opds_context.png", "navbar.png", "zen_mode.png", "lockdown_mode.png", "reader_menu.png",
))
READER_BASELINE_SETTING_KEYS = (
    "alt_status_bar",
    "color_rendering",
    "cre_font",
    "footer",
    "page_overlap_style",
    "reader_footer_custom_text",
    "reader_footer_custom_text_repetitions",
    "reader_footer_mode",
    "rotation_mode",
    "view_mode",
)


@dataclass(frozen=True)
class Scenario:
    id: str
    group: str
    session: str
    action: str
    docs: tuple[str, ...]
    options: dict[str, object]

    @property
    def filename(self) -> str:
        return f"{self.id}.png"


@dataclass(frozen=True)
class BookRequest:
    calibre_id: int | None
    expected_title: str
    direct_path: str | None
    role: str
    keywords: str | None = None
    authors: str | None = None


@dataclass(frozen=True)
class ResolvedBook:
    calibre_id: int | None
    title: str
    authors: str
    series: str | None
    source: Path
    role: str
    format: str
    keywords: str | None = None


@dataclass(frozen=True)
class StagedBook:
    calibre_id: int | None
    title: str
    authors: str
    series: str | None
    source: Path
    path: Path
    role: str
    format: str
    keywords: str | None = None


class CaptureError(RuntimeError):
    pass


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as source:
        for chunk in iter(lambda: source.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def snapshot_files(paths: Sequence[Path]) -> dict[str, str]:
    return {
        str(path.resolve()): sha256_file(path)
        for path in sorted({path.resolve() for path in paths})
        if path.is_file()
    }


def snapshot_tree(root: Path | None) -> dict[str, str]:
    if root is None or not root.is_dir():
        return {}
    return snapshot_files([path for path in root.rglob("*") if path.is_file()])


def load_catalog(path: Path = CATALOG_PATH) -> list[Scenario]:
    raw = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(raw, list):
        raise ValueError("scenario catalog must be a JSON list")
    scenarios: list[Scenario] = []
    for record in raw:
        if not isinstance(record, dict):
            raise ValueError("each scenario must be a JSON object")
        required = {"id", "group", "session", "action", "docs"}
        missing = required - record.keys()
        if missing:
            raise ValueError(f"scenario is missing fields: {sorted(missing)}")
        options = {key: value for key, value in record.items() if key not in required}
        scenarios.append(Scenario(
            id=str(record["id"]),
            group=str(record["group"]),
            session=str(record["session"]),
            action=str(record["action"]),
            docs=tuple(str(value) for value in record["docs"]),
            options=options,
        ))
    validate_catalog(scenarios)
    return scenarios


def validate_catalog(scenarios: Sequence[Scenario]) -> None:
    ids = [scenario.id for scenario in scenarios]
    if len(ids) != len(set(ids)):
        raise ValueError("scenario IDs must be unique")
    if set(ids) != EXPECTED_IDS or len(ids) != len(EXPECTED_IDS):
        missing = sorted(EXPECTED_IDS - set(ids))
        extra = sorted(set(ids) - EXPECTED_IDS)
        raise ValueError(
            f"catalog must contain the canonical {len(EXPECTED_IDS)} scenarios; "
            f"missing={missing}, extra={extra}"
        )
    for scenario in scenarios:
        if not re.fullmatch(r"[a-z][a-z0-9_]*", scenario.id):
            raise ValueError(f"invalid scenario ID: {scenario.id}")
        if scenario.group not in GROUPS:
            raise ValueError(f"invalid scenario group: {scenario.group}")
        if scenario.session not in SESSIONS:
            raise ValueError(f"invalid scenario session: {scenario.session}")
        navbar = scenario.options.get("navbar", "default")
        if navbar not in SHOWCASE_NAVBAR_STATES:
            raise ValueError(f"invalid navbar fixture for {scenario.id}: {navbar}")
        crop = scenario.options.get("crop")
        if crop is not None and (
            not isinstance(crop, dict)
            or crop.get("target") not in ("navbar", "panel_button")
        ):
            raise ValueError(f"invalid crop declaration for {scenario.id}")
        crop_bottom = scenario.options.get("crop_bottom")
        if crop_bottom is not None and not (
            isinstance(crop_bottom, (int, float)) and 0 < crop_bottom < 1
        ):
            raise ValueError(f"invalid crop_bottom for {scenario.id}")
    page_browser_ids = [value for value in ids if value.startswith("page_browser")]
    if page_browser_ids != ["page_browser_grid", "page_browser_carousel"]:
        raise ValueError("Page Browser scenarios must be grid then carousel")
    if "update_available" in ids:
        raise ValueError("update_available is intentionally outside the capture catalog")


def load_profile(path: Path) -> tuple[Path, list[BookRequest], str | None]:
    raw = json.loads(path.read_text(encoding="utf-8"))
    calibre_root = Path(str(raw.get("calibre_root", "~/Calibre Library"))).expanduser()
    raw_quote = raw.get("quote")
    if raw_quote is not None and not isinstance(raw_quote, str):
        raise ValueError("book profile quote must be a string")
    quote = (raw_quote.strip() or None) if raw_quote is not None else None
    records = raw.get("books")
    if not isinstance(records, list) or not records:
        raise ValueError("book profile must contain a non-empty books list")
    books: list[BookRequest] = []
    for record in records:
        if not isinstance(record, dict):
            raise ValueError("book profile entries must be objects")
        calibre_id = record.get("calibre_id")
        raw_keywords = record.get("keywords")
        if isinstance(raw_keywords, list):
            keywords = ", ".join(
                str(value).strip() for value in raw_keywords if str(value).strip()
            ) or None
        elif isinstance(raw_keywords, str):
            keywords = raw_keywords.strip() or None
        elif raw_keywords is None:
            keywords = None
        else:
            raise ValueError("book profile keywords must be a string or list")
        raw_authors = record.get("authors")
        if raw_authors is not None and not isinstance(raw_authors, str):
            raise ValueError("book profile authors must be a string")
        authors = (raw_authors.strip() or None) if raw_authors is not None else None
        books.append(BookRequest(
            calibre_id=int(calibre_id) if calibre_id is not None else None,
            expected_title=str(record.get("expected_title", "")).strip(),
            direct_path=str(record["direct_path"]) if record.get("direct_path") else None,
            role=str(record.get("role", "library")),
            keywords=keywords,
            authors=authors,
        ))
    main_count = sum(book.role not in EXTRA_ROLES for book in books)
    if main_count != SHOWCASE_BOOK_COUNT:
        raise ValueError(
            f"the showcase profile must resolve exactly {SHOWCASE_BOOK_COUNT} books, "
            f"found {main_count}"
        )
    for role in EXTRA_ROLES:
        if sum(book.role == role for book in books) > 1:
            raise ValueError(f"the showcase profile allows one {role} book")
    if sum(book.role == "featured" for book in books) != 1:
        raise ValueError("the showcase profile needs exactly one featured book")
    if sum(book.role == "reader" for book in books) != 1:
        raise ValueError("the showcase profile needs exactly one reader book")
    return calibre_root, books, quote


def _calibre_authors(connection: sqlite3.Connection, book_id: int) -> str:
    rows = connection.execute(
        """SELECT authors.name FROM authors
           JOIN books_authors_link ON books_authors_link.author = authors.id
           WHERE books_authors_link.book = ? ORDER BY books_authors_link.id""",
        (book_id,),
    ).fetchall()
    return " & ".join(str(row[0]) for row in rows) or "Unknown author"


def _calibre_series(connection: sqlite3.Connection, book_id: int) -> str | None:
    row = connection.execute(
        """SELECT series.name FROM series
           JOIN books_series_link ON books_series_link.series = series.id
           WHERE books_series_link.book = ? LIMIT 1""",
        (book_id,),
    ).fetchone()
    return str(row[0]) if row else None


def _calibre_keywords(connection: sqlite3.Connection, book_id: int) -> str | None:
    rows = connection.execute(
        """SELECT tags.name FROM tags
           JOIN books_tags_link ON books_tags_link.tag = tags.id
           WHERE books_tags_link.book = ? ORDER BY books_tags_link.id""",
        (book_id,),
    ).fetchall()
    return ", ".join(str(row[0]) for row in rows) or None


def resolve_calibre_books(calibre_root: Path, requests: Sequence[BookRequest]) -> list[ResolvedBook]:
    root = calibre_root.expanduser().resolve()
    database = root / "metadata.db"
    if not database.is_file():
        raise FileNotFoundError(f"Calibre metadata database not found: {database}")
    resolved: list[ResolvedBook] = []
    with sqlite3.connect(f"file:{database}?mode=ro", uri=True) as connection:
        for request in requests:
            title = request.expected_title
            authors = "Unknown author"
            series = None
            keywords = request.keywords
            selected_path: Path | None = None
            selected_format = ""
            if request.calibre_id is not None:
                book = connection.execute(
                    "SELECT title, path FROM books WHERE id = ?",
                    (request.calibre_id,),
                ).fetchone()
                if book is None:
                    raise ValueError(f"Calibre ID {request.calibre_id} does not exist")
                calibre_title, relative_dir = str(book[0]), str(book[1])
                if calibre_title.casefold() != title.casefold():
                    raise ValueError(
                        f"Calibre ID {request.calibre_id} title mismatch: "
                        f"expected {title!r}, found {calibre_title!r}"
                    )
                formats = {
                    str(fmt).upper(): str(name)
                    for fmt, name in connection.execute(
                        "SELECT format, name FROM data WHERE book = ?",
                        (request.calibre_id,),
                    )
                }
                for preferred in FORMAT_PREFERENCE:
                    if preferred in formats:
                        selected_format = preferred
                        selected_path = root / relative_dir / f"{formats[preferred]}.{preferred.lower()}"
                        break
                if selected_path is None:
                    raise ValueError(
                        f"Calibre ID {request.calibre_id} has none of {FORMAT_PREFERENCE}"
                    )
                authors = _calibre_authors(connection, request.calibre_id)
                series = _calibre_series(connection, request.calibre_id)
                keywords = keywords or _calibre_keywords(connection, request.calibre_id)
            if request.direct_path:
                direct_path = Path(request.direct_path).expanduser()
                if not direct_path.is_absolute():
                    direct_path = root / direct_path
                direct_path = direct_path.resolve()
                selected_path = direct_path
                selected_format = direct_path.suffix.lstrip(".").upper()
                if authors == "Unknown author" and " - " in direct_path.stem:
                    authors = direct_path.stem.rsplit(" - ", 1)[1]
                if keywords is None:
                    row = connection.execute(
                        "SELECT id FROM books WHERE title = ? COLLATE NOCASE LIMIT 1",
                        (title,),
                    ).fetchone()
                    if row is not None:
                        keywords = _calibre_keywords(connection, int(row[0]))
            if selected_path is None:
                raise ValueError(f"{title!r} needs calibre_id or direct_path")
            selected_path = selected_path.resolve()
            if not selected_path.is_file():
                raise FileNotFoundError(f"showcase book file not found: {selected_path}")
            if root not in selected_path.parents:
                raise ValueError(f"book path escapes the Calibre root: {selected_path}")
            keywords = keywords or _embedded_keywords(selected_path)
            authors = request.authors or authors
            resolved.append(ResolvedBook(
                calibre_id=request.calibre_id,
                title=title,
                authors=authors,
                series=series,
                source=selected_path,
                role=request.role,
                format=selected_format,
                keywords=keywords,
            ))
    return resolved


def stage_books(books: Sequence[ResolvedBook], destination: Path) -> list[StagedBook]:
    destination.mkdir(parents=True, exist_ok=True)
    staged: list[StagedBook] = []
    names: set[str] = set()
    newest_access = int(time.mktime(FIXED_LOCAL_TIME.timetuple()))
    for index, book in enumerate(books, start=1):
        safe_stem = re.sub(r"[^A-Za-z0-9 ._'()-]+", "", book.title).strip() or f"Book {index}"
        filename = f"{index:02d} {safe_stem}{book.source.suffix.lower()}"
        if filename.casefold() in names:
            raise ValueError(f"staged filename collision: {filename}")
        names.add(filename.casefold())
        target = destination / filename
        shutil.copyfile(book.source, target)
        os.utime(target, (newest_access - (index - 1) * 600, newest_access))
        staged.append(StagedBook(**asdict(book), path=target))
    staged_names = {book.path.name for book in staged}
    if {path.name for path in destination.iterdir()} != staged_names:
        raise CaptureError("staging produced files other than the selected book copies")
    return staged


def stage_placeholder_texts(destination: Path) -> None:
    newest_access = int(time.mktime(FIXED_LOCAL_TIME.timetuple()))
    for index in range(1, SHOWCASE_PLACEHOLDER_COUNT + 1):
        target = destination / f"{SHOWCASE_BOOK_COUNT + index:02d} Placeholder {index:02d}.txt"
        target.write_text("Placeholder for library pagination screenshots.\n", encoding="utf-8")
        timestamp = newest_access - (SHOWCASE_BOOK_COUNT + index - 1) * 600
        os.utime(target, (timestamp, timestamp))


def _lua(value: object, indent: int = 0) -> str:
    if value is None:
        return "nil"
    if value is True:
        return "true"
    if value is False:
        return "false"
    if isinstance(value, (int, float)):
        return str(value)
    if isinstance(value, (str, Path)):
        return json.dumps(str(value), ensure_ascii=False)
    if isinstance(value, (list, tuple)):
        if not value:
            return "{}"
        inner = ",\n".join(" " * (indent + 2) + _lua(item, indent + 2) for item in value)
        return "{\n" + inner + "\n" + " " * indent + "}"
    if isinstance(value, dict):
        if not value:
            return "{}"
        rows = []
        for key, item in value.items():
            rows.append(" " * (indent + 2) + f"[{_lua(str(key))}] = {_lua(item, indent + 2)}")
        return "{\n" + ",\n".join(rows) + "\n" + " " * indent + "}"
    raise TypeError(f"cannot serialize {type(value).__name__} to Lua")


def _write_lua(path: Path, value: object) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text("return " + _lua(value) + "\n", encoding="utf-8")


def _lua_merge_override(value: object) -> object:
    if isinstance(value, dict):
        return {key: _lua_merge_override(item) for key, item in value.items()}
    if isinstance(value, (list, tuple)):
        return {
            "__zen_replace": True,
            "value": [_lua_merge_override(item) for item in value],
        }
    return value


def _write_merged_lua(
    runtime: Path,
    baseline: Path,
    destination: Path,
    overrides: dict[str, object],
    baseline_keys: Sequence[str] | None = None,
    baseline_prefixes: Sequence[str] = (),
) -> None:
    if not baseline.is_file():
        _write_lua(destination, overrides)
        return
    destination.parent.mkdir(parents=True, exist_ok=True)
    override_path = destination.with_name(f".{destination.name}.website-overrides.lua")
    merge_overrides = _lua_merge_override(overrides)
    if not isinstance(merge_overrides, dict):
        raise TypeError("Lua merge overrides must be a table")
    if baseline_keys is not None:
        merge_overrides["__zen_baseline_keys"] = list(baseline_keys)
        merge_overrides["__zen_baseline_prefixes"] = list(baseline_prefixes)
    _write_lua(override_path, merge_overrides)
    script = """
local base = assert(dofile(arg[0]))
local overrides = assert(dofile(arg[1]))
local baseline_keys = overrides.__zen_baseline_keys
local baseline_prefixes = overrides.__zen_baseline_prefixes
overrides.__zen_baseline_keys = nil
overrides.__zen_baseline_prefixes = nil
if type(baseline_keys) == "table" then
    local selected = {}
    for key_i, key in ipairs(baseline_keys) do
        selected[key] = base[key]
    end
    for key, value in pairs(base) do
        if type(key) == "string" then
            for prefix_i, prefix in ipairs(baseline_prefixes or {}) do
                if key:sub(1, #prefix) == prefix then selected[key] = value end
            end
        end
    end
    base = selected
end
local function merge(target, source)
    for key, value in pairs(source) do
        if type(value) == "table" and value.__zen_replace == true then
            target[key] = value.value
        elseif type(value) == "table" and type(target[key]) == "table" then
            merge(target[key], value)
        else
            target[key] = value
        end
    end
end
merge(base, overrides)
io.write("return ", require("dump")(base), "\\n")
"""
    environment = os.environ.copy()
    environment["LUA_PATH"] = "frontend/?.lua;;"
    try:
        completed = subprocess.run(
            [str(runtime / "luajit"), "-e", script, str(baseline), str(override_path)],
            cwd=runtime,
            env=environment,
            check=True,
            capture_output=True,
            text=True,
        )
        destination.write_text(completed.stdout, encoding="utf-8")
    except (OSError, subprocess.CalledProcessError) as error:
        detail = error.stderr.strip() if isinstance(error, subprocess.CalledProcessError) else str(error)
        raise CaptureError(f"could not seed KOReader settings from {baseline}: {detail}") from error
    finally:
        override_path.unlink(missing_ok=True)


def _settings_baseline_files(runtime: Path) -> list[Path]:
    return [
        runtime / "settings.reader.lua",
        runtime / "settings" / "ZenOS" / "config.lua",
        runtime / "settings" / "ZenOS" / "reader.lua",
    ]


def _zen_config(background_path: Path = SHOWCASE_BACKGROUND) -> dict[str, object]:
    return {
        "_meta": {
            "quickstart_completed": True,
            "quickstart_shown_for_version": True,
            "quickstart_menu_tour_pending": False,
            # ReaderDefaults applies Hyperreadable SemiBold to both reader bars.
            "reader_defaults_apply_on_next_open": True,
        },
        "updater": {"update_auto_check": False, "update_available": False},
        "features": {
            "navbar": True,
            "quick_settings": True,
            "app_launcher": True,
            "zen_mode": True,
            "lockdown_mode": False,
            "status_bar": True,
            "page_browser": True,
            "highlight_lookup": True,
            "dict_quick_lookup": True,
            "zen_opds": True,
            "automatic_series_grouping": False,
        },
        "navbar": {
            "default_tab": "home",
            "show_icons": True,
            "show_labels": False,
            "show_tabs": {
                "books": True,
                "authors": True,
                "series": True,
                "home": True,
                "stats": True,
                "to_be_read": True,
            },
            "tab_order": ["home"],
        },
        "quick_settings": {
            "button_order": [
                "wifi", "night", "rotate", "zen", "lockdown", "incognito",
                "usb", "search", "restart", "exit", "sleep",
            ],
            "show_buttons": {
                "wifi": True,
                "bluetooth": False,
                "night": True,
                "frontlight": False,
                "gyro": False,
                "rotate": True,
                "zen": True,
                "lockdown": False,
                "incognito": False,
                "usb": False,
                "search": False,
                "quickrss": False,
                "cloud": False,
                "zlibrary": False,
                "calibre": False,
                "restart": True,
                "exit": False,
                "sleep": True,
                "notion": False,
                "streak": False,
                "opds": False,
                "launcher": False,
                "tailscale": False,
                "zenfm": False,
                "filebrowser": False,
            },
            "show_labels": True,
            "show_frontlight": True,
            "show_warmth": True,
            "rotate_action": "90",
            "screenshot_timer_seconds": 3,
            "zen_settings_label": "",
            "launcher_label": "",
            "custom_buttons": [],
            "next_custom_id": 0,
            "layout_version": 2,
        },
        "status_bar": {
            "left_order": ["time"],
            "center_order": [],
            "right_order": ["wifi", "battery"],
            "time_12h": True,
            "hide_browser_bar": True,
        },
        "reader_top_status_bar": {
            "left_order": ["book_title"],
            "center_order": [],
            "right_order": ["chapter"],
            "show_bottom_border": False,
            "bottom_border_progress": False,
        },
        "opds": {"display_mode": "mosaic"},
        "browser_cover_badges": {
            "show_mosaic_progress": True,
            "show_native_progress_bar": False,
            "show_new_banner": True,
            "badge_size": "compact",
        },
        "browser_page_count": {"show_page_count": True},
        "mosaic_title_strip": {"show_title": False, "show_author": False},
        "group_view": {"include_new_in_tbr": False},
        "rakuyomi": {"exclude_from_home": True},
        "dict_quick_lookup": {"bottom_sheet": True},
        "highlight_lookup": {
            "choose_color": True,
            "color_names": {
                "yellow": "Key idea", "green": "Quote", "blue": "Revisit",
                "red": "Disagree", "purple": "Vocabulary",
            },
        },
        "end_book": {
            "modules": {
                "stats_triplet": {"show_label": False},
                "strip": {
                    "count": 4,
                    "controls": {
                        "order": ["author", "series", "continue"],
                        "show_buttons": {
                            "author": True, "series": True, "continue": True,
                            "next_series": False, "other_series": False,
                        },
                    },
                },
            },
        },
        "library_background": {
            "enabled": True,
            "path": str(background_path.resolve()),
        },
    }


def _embedded_cover(source: Path) -> tuple[Image.Image, str] | None:
    if source.suffix.lower() not in (".epub", ".kepub"):
        return None
    try:
        with ZipFile(source) as archive:
            names = archive.namelist()
            opf_name: str | None = None
            if "META-INF/container.xml" in names:
                container = ElementTree.fromstring(archive.read("META-INF/container.xml"))
                rootfile = container.find(".//{*}rootfile")
                if rootfile is not None:
                    opf_name = rootfile.attrib.get("full-path")
            if not opf_name:
                opf_name = next((name for name in names if name.lower().endswith(".opf")), None)
            candidates: list[str] = []
            if opf_name and opf_name in names:
                package = ElementTree.fromstring(archive.read(opf_name))
                cover_ids = {
                    element.attrib.get("content")
                    for element in package.findall(".//{*}meta")
                    if element.attrib.get("name", "").casefold() == "cover"
                }
                base = posixpath.dirname(opf_name)
                for item in package.findall(".//{*}manifest/{*}item"):
                    properties = item.attrib.get("properties", "").split()
                    if item.attrib.get("id") in cover_ids or "cover-image" in properties:
                        href = item.attrib.get("href")
                        if href:
                            candidates.append(posixpath.normpath(posixpath.join(base, href)))
            candidates.extend(
                name for name in names
                if re.search(r"(^|[/_.-])cover([/_.-]|$)", name, re.IGNORECASE)
                and name.lower().endswith((".jpg", ".jpeg", ".png", ".webp"))
            )
            candidates.extend(
                name for name in names
                if name.lower().endswith((".jpg", ".jpeg", ".png", ".webp"))
            )
            for name in dict.fromkeys(candidates):
                if name not in names:
                    continue
                try:
                    with Image.open(io.BytesIO(archive.read(name))) as image:
                        if image.width < 100 or image.height < 100:
                            continue
                        return image.convert("RGB"), f"{image.width}x{image.height}"
                except (OSError, ValueError):
                    continue
    except (BadZipFile, KeyError, ElementTree.ParseError):
        return None
    return None


def epub_spine_fragment(source: Path, pattern: str) -> int:
    """1-based spine position (CRE DocFragment) of the first document matching pattern."""
    with ZipFile(source) as archive:
        container = ElementTree.fromstring(archive.read("META-INF/container.xml"))
        rootfile = container.find(".//{*}rootfile")
        opf_name = rootfile.attrib["full-path"] if rootfile is not None else ""
        package = ElementTree.fromstring(archive.read(opf_name))
        base = posixpath.dirname(opf_name)
        hrefs = {
            item.attrib.get("id"): item.attrib.get("href", "")
            for item in package.findall(".//{*}manifest/{*}item")
        }
        for index, itemref in enumerate(package.findall(".//{*}spine/{*}itemref"), start=1):
            name = posixpath.normpath(posixpath.join(base, hrefs.get(itemref.attrib.get("idref"), "")))
            if re.search(pattern, archive.read(name).decode("utf-8", "replace")):
                return index
    raise CaptureError(f"no spine document in {source.name} matches {pattern!r}")


def _embedded_description(source: Path) -> str | None:
    if source.suffix.lower() not in (".epub", ".kepub"):
        return None
    try:
        with ZipFile(source) as archive:
            names = archive.namelist()
            opf_name: str | None = None
            if "META-INF/container.xml" in names:
                container = ElementTree.fromstring(archive.read("META-INF/container.xml"))
                rootfile = container.find(".//{*}rootfile")
                if rootfile is not None:
                    opf_name = rootfile.attrib.get("full-path")
            if not opf_name:
                opf_name = next((name for name in names if name.lower().endswith(".opf")), None)
            if not opf_name or opf_name not in names:
                return None
            package = ElementTree.fromstring(archive.read(opf_name))
            metadata = package.find(".//{*}metadata")
            if metadata is None:
                return None
            description = metadata.find("{*}description")
            if description is None:
                description = next((
                    item for item in metadata.findall("{*}meta")
                    if item.attrib.get("name", "").casefold() == "description"
                ), None)
            if description is None:
                return None
            text = description.attrib.get("content") or "".join(description.itertext())
            text = text.strip()
            return text or None
    except (BadZipFile, KeyError, ElementTree.ParseError):
        return None


def _embedded_keywords(source: Path) -> str | None:
    if source.suffix.lower() not in (".epub", ".kepub"):
        return None
    try:
        with ZipFile(source) as archive:
            names = archive.namelist()
            opf_name: str | None = None
            if "META-INF/container.xml" in names:
                container = ElementTree.fromstring(archive.read("META-INF/container.xml"))
                rootfile = container.find(".//{*}rootfile")
                if rootfile is not None:
                    opf_name = rootfile.attrib.get("full-path")
            if not opf_name:
                opf_name = next((name for name in names if name.lower().endswith(".opf")), None)
            if not opf_name or opf_name not in names:
                return None
            package = ElementTree.fromstring(archive.read(opf_name))
            metadata = package.find(".//{*}metadata")
            if metadata is None:
                return None
            subjects = ["".join(item.itertext()).strip() for item in metadata.findall("{*}subject")]
            return ", ".join(subject for subject in subjects if subject) or None
    except (BadZipFile, KeyError, ElementTree.ParseError):
        return None


def _cover_blob(source: Path) -> tuple[int, int, str, bytes] | None:
    cover = _embedded_cover(source)
    zstd = shutil.which("zstd")
    if cover is None or zstd is None:
        return None
    image, size_tag = cover
    # Home re-extracts in the background any cover smaller than a third of the screen.
    image.thumbnail((SCREEN_SIZE[0] // 3, SCREEN_SIZE[1] // 3), Image.Resampling.LANCZOS)
    image = image.convert("RGBA")
    raw = image.tobytes()
    compressed = subprocess.run(
        [zstd, "-q", "-c", f"--stream-size={len(raw)}", "-"],
        input=raw,
        capture_output=True,
        check=True,
    ).stdout
    return image.width, image.height, size_tag, compressed


def _seed_bookinfo(ko_home: Path, books: Sequence[StagedBook]) -> None:
    database = ko_home / "settings" / "bookinfo_cache.sqlite3"
    database.parent.mkdir(parents=True, exist_ok=True)
    with sqlite3.connect(database) as connection:
        connection.executescript("""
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
        """)
        connection.executemany(
            "INSERT INTO config (key, value) VALUES (?, ?)",
            (
                ("filemanager_display_mode", "mosaic_image"),
                ("no_hint_description", "Y"),
                ("files_per_page", "5"),
                ("nb_cols_portrait", "4"),
                ("nb_rows_portrait", "3"),
            ),
        )
        for index, book in enumerate(books):
            stat = book.path.stat()
            cover = _cover_blob(book.source)
            description = _embedded_description(book.source)
            connection.execute(
                """INSERT INTO bookinfo (
                    directory, filename, filesize, filemtime, in_progress,
                    cover_fetched, has_meta, has_cover, cover_sizetag,
                    pages, title, authors, series, series_index, language,
                    keywords, description, cover_w, cover_h, cover_bb_type,
                    cover_bb_stride, cover_bb_data
                ) VALUES (?, ?, ?, ?, ?, ?, 'Y', ?, ?, ?, ?, ?, ?, ?, 'en', ?, ?, ?, ?, ?, ?, ?)""",
                (
                    str(book.path.parent.resolve()) + "/",
                    book.path.name,
                    stat.st_size,
                    int(stat.st_mtime),
                    0,
                    "Y" if cover else None,
                    "Y" if cover else None,
                    cover[2] if cover else None,
                    384 + index * 17,
                    book.title,
                    book.authors,
                    book.series,
                    index + 1,
                    book.keywords,
                    description,
                    cover[0] if cover else None,
                    cover[1] if cover else None,
                    BB_TYPE_RGB32 if cover else None,
                    cover[0] * 4 if cover else None,
                    cover[3] if cover else None,
                ),
            )


def _seed_statistics(ko_home: Path, books: Sequence[StagedBook]) -> None:
    database = ko_home / "settings" / "statistics.sqlite3"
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
        """)
        connection.executemany(
            "INSERT INTO numbers(number) VALUES (?)",
            ((value,) for value in range(1, 1001)),
        )
        fixed_ts = int(time.mktime(FIXED_LOCAL_TIME.timetuple()))
        for index, book in enumerate(books, start=1):
            connection.execute(
                """INSERT INTO book (
                    id, title, authors, notes, last_open, highlights, pages,
                    series, language, md5, total_read_time, total_read_pages
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, 'en', ?, ?, ?)""",
                (
                    index, book.title, book.authors, index % 3,
                    fixed_ts - index * 600, index % 4, 384 + (index - 1) * 17,
                    book.series, hashlib.md5(str(book.path).encode()).hexdigest(),
                    7200 + index * 300, 80 + index * 5,
                ),
            )
        active_offsets = list(range(0, 9)) + list(range(10, 15))
        for day_offset in active_offsets:
            day = FIXED_LOCAL_TIME - timedelta(days=day_offset)
            page_count = 24 if day_offset == 0 else 8 + (day_offset % 7)
            total_duration = 38 * 60 if day_offset == 0 else page_count * (70 + day_offset)
            for page_index in range(page_count):
                book_id = day_offset % len(books) + 1
                stamp = int(time.mktime(day.replace(
                    hour=8 + page_index % 3,
                    minute=(page_index * 7) % 60,
                    second=0,
                ).timetuple()))
                duration = total_duration // page_count
                if page_index == page_count - 1:
                    duration += total_duration - duration * page_count
                connection.execute(
                    "INSERT INTO page_stat_data VALUES (?, ?, ?, ?, ?)",
                    (book_id, page_index + 1, stamp, duration, 384 + (book_id - 1) * 17),
                )


def _seed_sidecars(books: Sequence[StagedBook]) -> None:
    progress = (
        0.62, 0.18, 0.45, 1.0, 0.0, 0.77,
        0.31, 0.54, 0.12, 0.28, 0.69, 0.08,
    )
    statuses = (
        "reading", "reading", "tbr", "complete", None, "reading",
        None, "reading", "tbr", "reading", "complete", "tbr",
    )
    for index, book in enumerate(books):
        sidecar = book.path.with_suffix(".sdr") / f"metadata.{book.path.suffix.lstrip('.').lower()}.lua"
        metadata = {
            "doc_pages": 384 + index * 17,
            "percent_finished": progress[index],
            "partial_md5_checksum": hashlib.md5(str(book.path).encode()).hexdigest(),
            "summary": {"status": statuses[index]},
        }
        if book.role == "reader":
            # ReaderDefaults turns book CSS off once this book is open: a DOM built with it on
            # goes stale and KOReader's reload prompt covers every reader frame.
            metadata["copt_embedded_css"] = 0
        else:
            metadata["bookmarks"] = [{
                "page": 3 + index,
                "datetime": "2026-06-17 21:14:00",
                "text": "A deterministic showcase bookmark.",
            }]
        _write_lua(sidecar, metadata)


def stage_showcase_background(ko_home: Path) -> Path:
    destination = ko_home / SHOWCASE_BACKGROUND.name
    shutil.copyfile(SHOWCASE_BACKGROUND, destination)
    return destination.resolve()


def third_party_plugins(runtime: Path) -> list[str]:
    """Plugin names in the runtime that KOReader's own checkout does not track; ZenOS at least."""
    plugins = runtime / "plugins"
    names = {path.name.removesuffix(".koplugin") for path in plugins.glob("*.koplugin")}
    try:
        tracked = subprocess.run(
            # The staged runtime links each plugin; CoverBrowser leads back to KOReader's checkout.
            ["git", "-C", str((plugins / "coverbrowser.koplugin").resolve().parent), "ls-files", "."],
            check=True, capture_output=True, text=True,
        ).stdout.split()
    except (OSError, subprocess.CalledProcessError):
        return ["zenos"]
    stock = {Path(path).parts[0].removesuffix(".koplugin") for path in tracked}
    return sorted((names - stock - {"zen_ui_test_driver"}) | {"zenos"}) if stock else ["zenos"]


def _seed_example_plugin(ko_home: Path, zen_config: dict[str, object]) -> None:
    """Installs the example plugin and turns its items on, as a user would."""
    item = PLUGIN_ITEMS
    shutil.copytree(EXAMPLE_PLUGIN, ko_home / "plugins" / EXAMPLE_PLUGIN.name)
    zen_config["features"]["reader_controls"] = True
    controls = zen_config["quick_settings"]
    controls["button_order"] = ["wifi", "night", item["toggle"], item["extend"], "zen", "restart", "sleep"]
    controls["show_buttons"].update({item["toggle"]: True, item["extend"]: True, "rotate": False})
    zen_config["navbar"].update({
        "show_labels": True, "next_custom_id": 1, "tab_order": ["books", "home", "ct_1"],
        "show_tabs": {"books": True, "home": True, "ct_1": True},
        "custom_tabs": [{"id": "ct_1", "type": "quick_setting", "label": "Timer", "quick_setting_id": item["toggle"]}],
    })
    zen_config["status_bar"]["right_order"] = [item["left"], "wifi", "battery"]
    entries = [
        {"id": f"reader_{name}", "type": "reader_control", "control": name}
        for name in ("book_info", "font")
    ] + [
        {"id": f"app_{name}", "type": "quick_setting", "label": "", "label_auto": True, "quick_setting_id": item[name]}
        for name in ("toggle", "extend", "settings", "clock")
    ]
    zen_config["reader_controls"] = {
        "buttons_initialized": True, "annotations_merged": True, "contrast_split": True, "menu_buttons_added": True,
        "book_switcher_added": True, "book_info_actions": True, "entries": entries, "next_id": 5,
    }
    tabs = [item[name] for name in ("toggle", "extend", "settings", "clock")]
    zen_config["page_browser"] = {
        "tab_order": ["browser", "toc", *tabs], "tabs": {"highlights": False, **dict.fromkeys(tabs, True)},
    }
    _write_lua(ko_home / "settings" / "ZenOS" / "home.lua", {"version": 1, "presets": {}, "settings": {
        "show_status_bar": True,
        "rows": {
            "capacity_units": 10, "layout_schema_version": 2, "order": ["featured", item["card"], "strip"],
            "enabled": {"featured": True, item["card"]: True, "strip": True},
        },
        "modules": {"featured": {"show_status_bar": False}, "strip": {"count": 4, "interactive": True, "controls": {
            "enabled": True, "order": ["recent", "search", "ct_1"], "labels": {}, "next_custom_id": 1,
            "show_buttons": {"recent": True, "search": True, "ct_1": True},
            "custom_buttons": [
                {"id": "ct_1", "type": "quick_setting", "label": "Timer", "quick_setting_id": item["toggle"]},
            ],
        }}},
    }})


def seed_showcase(
    ko_home: Path,
    books: Sequence[StagedBook],
    runtime: Path,
    icon_pack: str | None = None,
    accent_color: str | None = None,
    inherit_settings: bool = True,
    stock: bool = False,
    example_plugin: bool = False,
) -> None:
    # Without inheritance the baseline files do not exist, so only the overrides are written.
    baseline = runtime if inherit_settings else ko_home / "no-baseline"
    if icon_pack is not None:
        source = runtime / "icons" / "zen" / icon_pack
        if not source.is_dir():
            raise ValueError(f"icon pack not installed in runtime: {icon_pack}")
        shutil.copytree(source, ko_home / "icons" / "zen" / icon_pack)
    settings = ko_home / "settings"
    zen_settings = settings / "ZenOS"
    settings.mkdir(parents=True, exist_ok=True)
    zen_settings.mkdir(parents=True, exist_ok=True)
    background_path = stage_showcase_background(ko_home)
    zen_config = _zen_config(background_path)
    if icon_pack is not None:
        zen_config["features"]["custom_icons_enabled"] = True
        zen_config["custom_icons"] = {
            "active_pack": icon_pack, "invert_with_dark_mode": False,
        }
        controls = zen_config["quick_settings"]
        controls.update({
            "background_hatching": False, "flip_lh_rh_icon": False,
            "zen_settings_icon": "appbar.settings",
        })
        controls["show_buttons"].update({
            "zen_settings": True, "library_home": False,
            "zen": icon_pack != "zen-streamline-flex-gradient",
        })
        controls["button_order"].insert(4, "zen_settings")
    if accent_color is not None:
        zen_config.update({
            "accent_enabled": True, "accent_color": accent_color, "accent_opacity": 100,
        })
        zen_config["navbar"]["active_tab_use_accent"] = True
    if example_plugin:
        _seed_example_plugin(ko_home, zen_config)
    _write_merged_lua(
        runtime,
        baseline / "settings.reader.lua",
        ko_home / "settings.reader.lua",
        {
            "home_dir": str(books[0].path.parent.resolve()),
            "lastdir": str(books[0].path.parent.resolve()),
            "language": "en",
            "night_mode": False,
            "collate": "access",
            "reverse_collate": False,
            "collate_mixed": False,
            "file_ask_to_open": False,
            "statistics": {"is_enabled": True, "max_sec": 120},
            **({"plugins_disabled": dict.fromkeys(third_party_plugins(runtime), True)} if stock else {}),
        },
        baseline_keys=READER_BASELINE_SETTING_KEYS,
        baseline_prefixes=("copt_",),
    )
    _write_merged_lua(
        runtime,
        baseline / "settings" / "ZenOS" / "config.lua",
        zen_settings / "config.lua",
        zen_config,
    )
    reader_baseline = baseline / "settings" / "ZenOS" / "reader.lua"
    if reader_baseline.is_file():
        shutil.copyfile(reader_baseline, zen_settings / "reader.lua")
    _write_lua(zen_settings / "stats.lua", {
        "settings": {
            "widgets": {
                "order": [
                    "this_year", "trend_graph", "goal_progress", "calendar", "library",
                    "today", "this_week", "this_month", "all_time", "personal_records",
                    "current_book",
                ],
                "enabled": {
                    "this_year": True,
                    "trend_graph": True,
                    "goal_progress": True,
                    "calendar": True,
                },
                "options": {
                    "trend_graph": {"id": "trend_graph", "metric": "pages", "range_days": 14},
                },
            },
            "font_size": 15,
            "stat_style": "divider",
        },
        "presets": {},
        "version": 1,
    })
    _write_lua(zen_settings / "app_launcher.lua", {
        "entries": [
            {
                "id": "showcase_vocabulary", "type": "plugin",
                "label": "Vocabulary builder", "icon": "tab_translate",
                "plugin": {"key": "vocabbuilder", "method": "__menu_callback"},
            },
            {
                "id": "showcase_rakuyomi", "type": "plugin",
                "label": "Rakuyomi", "icon": "tab_manga",
                "plugin": {"key": "rakuyomi", "method": "__menu_callback"},
            },
            {
                "id": "showcase_opds", "type": "quick_setting",
                "label": "OPDS", "icon": "book_open", "quick_setting_id": "opds",
            },
            {
                "id": "showcase_calibre", "type": "plugin",
                "label": "Calibre", "icon": "quick_calibre",
                "plugin": {"key": "calibre", "method": "__menu_submenu"},
            },
            {
                "id": "showcase_battery", "type": "plugin",
                "label": "Battery", "icon": "quick_battery",
                "plugin": {"key": "batterystat", "method": "__menu_callback"},
            },
            {
                "id": "showcase_terminal", "type": "plugin",
                "label": "Terminal", "icon": "terminal",
                "plugin": {"key": "terminal", "method": "__menu_submenu"},
            },
            {
                "id": "showcase_zenfm", "type": "action",
                "label": "ZenFM", "icon": "zenfm", "action": {"gesture_overview": True},
            },
            {
                "id": "showcase_games", "type": "folder",
                "label": "Games", "icon": "folder_open", "children": [],
            },
            {
                "id": "showcase_network", "type": "koreader_menu",
                "label": "Network", "icon": "quick_wifi" if icon_pack == "zen-fluent-color" else "network",
                "koreader_menu": {"id": "network", "title": "Network"},
            },
            {
                "id": "showcase_zenpm", "type": "plugin",
                "label": "ZenPM", "icon": "zenpm",
                "plugin": {"key": "zenpm", "method": "open"},
            },
        ],
        "next_id": 10,
        "show_labels": True,
        "open_first": False,
        "page_order": ["buttons", "book_switcher", "book_details"],
        "show_book_switcher": True,
        "book_switcher_reader_only": False,
        "show_book_details": True,
        "book_details_enabled": {
            "read_time": True,
            "time_remaining": True,
            "pages_today": True,
            "time_today": True,
            "pages": True,
            "progress": True,
        },
        "zenpm_launcher_added": True,
    })
    fixed_ts = int(time.mktime(FIXED_LOCAL_TIME.timetuple()))
    _write_lua(ko_home / "history.lua", [
        {"time": fixed_ts - index * 600, "file": str(book.path.resolve())}
        for index, book in enumerate(books)
    ])
    _write_lua(settings / "collection.lua", {
        "favorites": [
            *({"file": str(book.path.resolve()), "order": index + 1}
              for index, book in enumerate(books[:3])),
        ],
        "To Be Read": [
            *({"file": str(book.path.resolve()), "order": index + 1}
              for index, book in enumerate((books[2], books[8]))),
        ],
    })
    _seed_bookinfo(ko_home, books)
    _seed_statistics(ko_home, books)
    _seed_sidecars(books)


def extract_docs_inventory(docs_root: Path) -> dict[str, list[str]]:
    pattern = re.compile(r"/images/zen_os/([A-Za-z0-9_.-]+)")
    inventory: dict[str, list[str]] = {}
    for document in sorted(docs_root.glob("*.md")):
        try:
            display_path = document.relative_to(REPO_ROOT)
        except ValueError:
            display_path = document.relative_to(docs_root.parent)
        for filename in pattern.findall(document.read_text(encoding="utf-8")):
            inventory.setdefault(filename, []).append(str(display_path))
    return inventory


def extract_gallery_inventory(source: Path | None) -> list[str]:
    if source is None or not source.is_file():
        return []
    pattern = re.compile(r"/images/zen_os/([A-Za-z0-9_.-]+)")
    return sorted(set(pattern.findall(source.read_text(encoding="utf-8"))))


def catalog_filename(filename: str) -> str:
    # The website converts each catalog PNG to a lossless WebP of the same name (scripts/convert-images.mjs).
    stem, _dot, suffix = filename.rpartition(".")
    return f"{stem}.png" if suffix == "webp" else filename


def audit_inventory(
    scenarios: Sequence[Scenario],
    docs_root: Path = REPO_ROOT / "docs",
    website_source: Path | None = None,
) -> dict[str, object]:
    catalog_files = {scenario.filename for scenario in scenarios}
    docs = extract_docs_inventory(docs_root)
    gallery = extract_gallery_inventory(website_source)
    current_page_browser = ("page_browser_grid.png", "page_browser_carousel.png")
    errors: list[str] = []
    warnings: list[str] = []

    def non_emulator(filename: str) -> bool:
        return catalog_filename(filename) in NON_EMULATOR_ASSETS or filename.endswith(".svg")

    def manual(filename: str) -> bool:
        return catalog_filename(filename) in MANUAL_SCREENSHOT_ASSETS

    for filename, references in sorted(docs.items()):
        if non_emulator(filename) or manual(filename):
            continue
        name = catalog_filename(filename)
        if name not in catalog_files:
            errors.append(f"untracked emulator image {filename}: {', '.join(references)}")
        if name.startswith("page_browser") and name not in current_page_browser:
            errors.append(f"retired Page Browser image remains in docs: {filename}")
        if name == "update_available.png":
            errors.append(f"{filename} remains in docs")
    for filename in gallery:
        if non_emulator(filename) or manual(filename):
            continue
        name = catalog_filename(filename)
        if name.startswith("page_browser") and name not in current_page_browser:
            warnings.append(
                f"website carousel still contains retired {filename}; remove it when the website source is next updated"
            )
        elif name not in catalog_files:
            warnings.append(f"website carousel contains non-catalog image {filename}")
    documented = {catalog_filename(filename) for filename in docs} & catalog_files
    return {
        "ok": not errors,
        "catalog_count": len(catalog_files),
        "docs": docs,
        "gallery": gallery,
        "documented_catalog_images": sorted(documented),
        "undocumented_catalog_images": sorted(catalog_files - documented),
        "excluded_non_emulator_assets": sorted(filter(non_emulator, docs)),
        "excluded_manual_screenshot_assets": sorted(filter(manual, docs)),
        "errors": errors,
        "warnings": warnings,
    }


def runtime_version(runtime: Path) -> dict[str, str]:
    result = {"path": str(runtime.resolve()), "directory": runtime.parent.name}
    for name in ("git-rev", "version.log"):
        path = runtime / name
        if path.is_file():
            result[name.replace(".", "_")] = path.read_text(encoding="utf-8", errors="replace").strip()
    return result


def write_report(path: Path, report: dict[str, object]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(report, indent=2, sort_keys=True) + "\n", encoding="utf-8")


def export_screenshots(source: Path, destination: Path, filenames: Sequence[str]) -> Path:
    requested = sorted(set(filenames))
    missing = [filename for filename in requested if not (source / filename).is_file()]
    if missing:
        raise ValueError(f"website-ready source images are missing: {', '.join(missing)}")
    if destination.exists():
        if not destination.is_dir():
            raise ValueError(f"output path is not a folder: {destination}")
        if any(destination.iterdir()):
            raise ValueError(f"output folder must be empty: {destination}")
    else:
        destination.mkdir(parents=True)
    for filename in requested:
        shutil.copyfile(source / filename, destination / filename)
    return destination


def update_docs_images(source: Path, filenames: Sequence[str], destination: Path = DOCS_IMAGES) -> list[str]:
    """Replaces the images the README, docs or website use; returns their names."""
    used = {path.name for path in destination.glob("*.webp")} | set(extract_docs_inventory(REPO_ROOT / "docs"))
    updated = []
    for filename in filenames:
        name = f"{Path(filename).stem}.webp"
        if name not in used:
            continue
        with Image.open(source / filename) as image:
            encoded = []
            for options in ({"lossless": True}, {"quality": 85}):  # text pages are smaller lossless, covers lossy
                buffer = io.BytesIO()
                image.convert("RGB").save(buffer, "WEBP", method=6, **options)
                encoded.append(buffer.getvalue())
        (destination / name).write_bytes(min(encoded, key=len))
        updated.append(name)
    return updated


def _require_ok(response: dict[str, object], action: str) -> dict[str, object]:
    if response.get("ok") is not True:
        raise CaptureError(f"{action} failed: {response.get('error', response)}")
    return response


def _wait_for(
    callback: object,
    predicate: object,
    description: str,
    timeout: float = 30,
) -> dict[str, object]:
    deadline = time.monotonic() + timeout
    latest: dict[str, object] = {}
    while time.monotonic() < deadline:
        latest = callback()  # type: ignore[operator]
        if predicate(latest):  # type: ignore[operator]
            return latest
        time.sleep(0.25)
    raise CaptureError(f"timed out waiting for {description}: {latest}")


def stable_frame(driver: ZenDriver, raw_output: Path, timeout: float = 30, interval: float = 0.3) -> str:
    raw_output.parent.mkdir(parents=True, exist_ok=True)
    first = raw_output.with_suffix(".first.png")
    second = raw_output.with_suffix(".second.png")
    deadline = time.monotonic() + timeout
    previous_hash: str | None = None
    try:
        while time.monotonic() < deadline:
            driver.screenshot(first, golden=False)
            first_hash = sha256_file(first)
            time.sleep(interval)
            driver.screenshot(second, golden=False)
            second_hash = sha256_file(second)
            if first_hash == second_hash and (previous_hash is None or previous_hash == second_hash):
                shutil.copyfile(second, raw_output)
                with Image.open(raw_output) as image:
                    if image.size != SCREEN_SIZE:
                        raise CaptureError(
                            f"raw framebuffer has {image.size}, expected {SCREEN_SIZE}"
                        )
                    image.verify()
                return second_hash
            previous_hash = second_hash if first_hash == second_hash else None
        raise CaptureError("framebuffer did not produce two matching hashes")
    finally:
        first.unlink(missing_ok=True)
        second.unlink(missing_ok=True)


def crop_from_bounds(raw: Path, output: Path, bounds: dict[str, object], padding: int = 0) -> tuple[int, int]:
    required = ("x", "y", "w", "h")
    if any(not isinstance(bounds.get(key), (int, float)) for key in required):
        raise ValueError(f"invalid semantic crop bounds: {bounds}")
    with Image.open(raw) as source:
        x = max(0, int(bounds["x"]) - padding)
        y = max(0, int(bounds["y"]) - padding)
        right = min(source.width, int(bounds["x"]) + int(bounds["w"]) + padding)
        bottom = min(source.height, int(bounds["y"]) + int(bounds["h"]) + padding)
        if right <= x or bottom <= y:
            raise ValueError(f"empty semantic crop bounds: {bounds}")
        cropped = source.crop((x, y, right, bottom))
        output.parent.mkdir(parents=True, exist_ok=True)
        cropped.save(output, format="PNG", optimize=True)
        return cropped.size


class CaptureWorkflow:
    def __init__(
        self,
        runtime: Path,
        scenarios: Sequence[Scenario],
        books: Sequence[ResolvedBook],
        run_dir: Path,
        website_root: Path | None,
        calibre_root: Path | None = None,
        quote: str | None = None,
        inherit_settings: bool = True,
        frame_interval: float = 0.3,
    ):
        self.runtime = runtime
        self.scenarios = list(scenarios)
        self.books = list(books)
        self.run_dir = run_dir
        self.raw_dir = run_dir / "raw"
        self.output_dir = run_dir
        self.website_root = website_root
        self.calibre_root = calibre_root
        self.quote = quote
        self.inherit_settings = inherit_settings  # False: ignore the runtime's own settings files
        self.frame_interval = frame_interval  # how long a frame must hold still to be captured
        self.results: list[dict[str, object]] = []
        self.extras: list[StagedBook] = []

    def _role(self, books: Sequence[StagedBook], role: str) -> StagedBook:
        matches = [book for book in [*books, *self.extras] if book.role == role]
        if len(matches) != 1:
            raise CaptureError(f"expected one {role} book, found {len(matches)}")
        return matches[0]

    def _reset(self, driver: ZenDriver, session: str) -> None:
        if session == "stock":
            return
        if session == "plugin" and driver.reader_state().get("reader", {}).get("open"):
            session = "reader"
        _require_ok(driver.command("reset_showcase_ui", session=session), "reset showcase UI")

    def _reader_at_showcase_page(self, driver: ZenDriver, book: StagedBook) -> None:
        state = driver.reader_state()
        if state.get("reader", {}).get("open") is not True:
            _require_ok(driver.open_book(book.path), "open reader book")
            _wait_for(
                driver.reader_state,
                lambda value: value.get("reader", {}).get("open") is True,
                "reader",
            )
        _require_ok(driver.command("ensure_reader_status_fonts"), "reader status fonts")
        # The first open of a real book landed on page 9 after the jump; jump again until it holds.
        for attempt in range(3):
            _require_ok(
                driver.command("goto_reader_page", page=READER_SHOWCASE_PAGE),
                f"go to reader page {READER_SHOWCASE_PAGE}",
            )
            try:
                _wait_for(
                    driver.reader_state,
                    lambda value: value.get("reader", {}).get("page") == READER_SHOWCASE_PAGE,
                    f"reader page {READER_SHOWCASE_PAGE}",
                    timeout=10,
                )
                break
            except CaptureError:
                if attempt == 2:
                    raise
        _wait_for(
            driver.reader_state,
            lambda value: value.get("reader", {}).get("active_preset")
            == READER_SHOWCASE_PRESET,
            READER_SHOWCASE_PRESET,
        )
        _require_ok(
            driver.command("ensure_reader_chapter_time"),
            "reader chapter time remaining",
        )

    def _prepare_scenario(
        self,
        driver: ZenDriver,
        scenario: Scenario,
        books: Sequence[StagedBook],
    ) -> None:
        action = scenario.action
        options = scenario.options
        if action == "example_plugin":
            self._example_plugin(driver, scenario, books)
            return
        expected_navbar = None
        if scenario.session not in ("reader", "stock"):
            navbar_mode = str(options.get("navbar", "default"))
            expected_navbar = SHOWCASE_NAVBAR_STATES[navbar_mode]
            navbar_response = _require_ok(
                driver.command("showcase_navbar", mode=navbar_mode),
                f"{scenario.id} navbar",
            )
            if navbar_response.get("navbar") != expected_navbar:
                raise CaptureError(
                    f"{scenario.id} navbar state mismatch: {navbar_response.get('navbar')}"
                )
        if action in ("home_preset", "home_simple"):
            response = driver.command(
                "showcase_home",
                preset=options.get("preset"),
                simple=action == "home_simple",
            )
            _require_ok(response, action)
            featured_title = self._role(books, "featured").title
            expected_quote = (
                self.quote
                if action == "home_preset" and options.get("preset") == "Zen Default"
                else None
            )
            minimum_images = 5
            _wait_for(
                lambda: driver.command("home_state"),
                lambda value: value.get("home", {}).get("active") is True
                and int(value.get("home", {}).get("image_widget_count", 0)) >= minimum_images
                and featured_title in value.get("home", {}).get("visible_texts", [])
                and (
                    expected_quote is None
                    or expected_quote
                    in (
                        value.get("home", {})
                        .get("quote_content_bounds", {})
                        .get("text")
                        or ""
                    )
                )
                and value.get("home", {}).get("navbar") == expected_navbar
                and (
                    action != "home_simple"
                    or (
                        all(widget_id in value.get("home", {}).get("widget_ids", []) for widget_id in (
                            "datetime", "featured", "stats_triplet", "strip",
                        ))
                        and int(value.get("home", {}).get("strip_control_count", 0)) > 0
                    )
                ),
                scenario.id,
            )
            return
        if action == "library":
            visible_books = options.get("visible_books")
            ordered_books = None
            if isinstance(visible_books, list):
                visible_titles = [str(title) for title in visible_books]
                if len(visible_titles) != len(set(visible_titles)):
                    raise CaptureError("list showcase book titles must be unique")
                books_by_title = {book.title: book for book in books}
                missing = [title for title in visible_titles if title not in books_by_title]
                if missing:
                    raise CaptureError(
                        f"list showcase books were not staged: {', '.join(missing)}"
                    )
                requested = set(visible_titles)
                ordered_books = [books_by_title[title] for title in visible_titles]
                ordered_books.extend(book for book in books if book.title not in requested)
            _require_ok(
                driver.command("set_library_display_mode", mode=options["mode"]),
                action,
            )
            if ordered_books is not None:
                _require_ok(
                    driver.command(
                        "showcase_library_order",
                        paths=[str(book.path.resolve()) for book in ordered_books],
                    ),
                    f"{scenario.id} book order",
                )
            _wait_for(
                lambda: driver.command("file_chooser_items"),
                lambda value: value.get("file_chooser", {}).get("display_mode_type")
                in ("mosaic", "list")
                and value.get("file_chooser", {}).get("status_bar", {}).get(
                    "hide_browser_bar"
                ) is True
                and value.get("file_chooser", {}).get("status_bar", {}).get(
                    "center_item_count"
                ) == 0
                and int(value.get("file_chooser", {}).get("status_bar", {}).get(
                    "custom_height", 0
                )) > 0
                and value.get("file_chooser", {}).get("mosaic_title_strip", {}).get(
                    "show_title"
                ) is False
                and value.get("file_chooser", {}).get("mosaic_title_strip", {}).get(
                    "show_author"
                ) is False,
                scenario.id,
            )
            if ordered_books is not None:
                expected_paths = [
                    str(next(book.path for book in books if book.title == title).resolve())
                    for title in visible_titles
                ]
                _wait_for(
                    lambda: driver.command("file_chooser_items"),
                    lambda value: [
                        item.get("path")
                        for item in value.get("file_chooser", {}).get("items", [])[
                            :len(expected_paths)
                        ]
                    ] == expected_paths,
                    f"{scenario.id} visible books",
                )
            return
        if action == "context":
            book = self._role(books, str(options["book_role"]))
            _require_ok(driver.command("set_library_display_mode", mode="mosaic_image"), action)
            _require_ok(driver.command("open_file_context", path=str(book.path.resolve())), action)
            return
        if action == "metadata_editor":
            title = str(options["book_title"])
            book = next((book for book in books if book.title == title), None)
            if book is None:
                raise CaptureError(f"metadata editor book was not staged: {title}")
            response = _require_ok(
                driver.command(
                    "show_metadata_editor_fixture",
                    orientation="portrait",
                    file=str(book.path.resolve()),
                ),
                action,
            )
            metadata = response.get("metadata", {})
            if (metadata.get("file") != str(book.path.resolve())
                    or metadata.get("title") != book.title
                    or metadata.get("dirty") is not False
                    or metadata.get("has_current_cover") is not True):
                raise CaptureError(f"metadata editor fixture mismatch: {metadata}")
            return
        if action == "navbar":
            _require_ok(driver.command("set_library_display_mode", mode="mosaic_image"), action)
            return
        if action == "stats":
            _require_ok(driver.command("activate_navbar_tab", id="stats"), action)
            _wait_for(
                lambda: driver.command("navbar_state"),
                lambda value: value.get("navbar", {}).get("top_name") == "stats",
                scenario.id,
            )
            return
        if action in ("menu_tab", "menu_button"):
            background = options.get("background")
            if background in ("home", "home_simple"):
                _require_ok(
                    driver.command(
                        "showcase_home",
                        preset="Zen Default",
                        simple=background == "home_simple",
                    ),
                    "Home background",
                )
                featured_title = self._role(books, "featured").title
                _wait_for(
                    lambda: driver.command("home_state"),
                    lambda value: value.get("home", {}).get("active") is True
                    and int(value.get("home", {}).get("image_widget_count", 0)) >= 5
                    and featured_title in value.get("home", {}).get("visible_texts", []),
                    "Home background",
                )
            if options.get("show_lockdown_control") is True:
                _require_ok(driver.command("showcase_lockdown_control"), action)
            if options.get("minimal_controls") is True:
                _require_ok(driver.command("showcase_minimal_controls"), action)
            if options.get("zen_mode_off") is True:
                _require_ok(driver.command("showcase_full_koreader_menu"), action)
            if options.get("split_sliders") is True:
                _require_ok(driver.command("showcase_split_light_sliders"), action)
            layout = _require_ok(driver.command("menu_tab_layout", tab_id=options["tab"]), action)
            if options["tab"] == "app_launcher" and (
                layout.get("active_tab") != "app_launcher"
                or not {
                    "Rakuyomi", "OPDS", "Calibre", "Battery", "Terminal", "Games", "Network", "ZenPM",
                }.issubset(layout.get("visible_texts", []))
            ):
                raise CaptureError(f"Launcher layout mismatch: {layout}")
            if scenario.session in ICON_PACK_SESSIONS and options["tab"] == "quicksettings":
                expected_buttons = [
                    "wifi", "night", "rotate", "zen", "zen_settings", "restart", "sleep",
                ]
                if scenario.session == "gradient_icons":
                    expected_buttons.remove("zen")
                if (
                    layout.get("button_ids") != expected_buttons
                    or "Settings" not in layout.get("visible_texts", [])
                    or Path(layout.get("button_icons", {}).get("zen_settings", "")).stem != "appbar.settings"
                    or layout.get("tabs", [])[-1:] != ["zen_library_home"]
                    or Path(layout.get("tab_icons", {}).get("zen_library_home", "")).stem != "home"
                    or layout.get("invert_custom_icons") is not False
                ):
                    raise CaptureError(f"icon pack Controls layout mismatch: {layout}")
            if options.get("minimal_controls") is True and (
                layout.get("active_tab") != "quicksettings"
                or "app_launcher" in layout.get("tabs", [])
                or layout.get("button_ids") != [
                    "wifi", "night", "screenshot", "zen_settings", "launcher", "library_home",
                ]
                or layout.get("unified_slider") is not True
                or not {
                    "Wi-Fi", "Night", "Screenshot", "Settings", "Launcher", "Home",
                }.issubset(layout.get("visible_texts", []))
            ):
                raise CaptureError(f"minimal Controls layout mismatch: {layout}")
            if options.get("split_sliders") is True and layout.get("unified_slider") is not False:
                raise CaptureError(f"split slider Controls layout mismatch: {layout}")
            if options.get("zen_mode_off") is True and (
                layout.get("active_tab") != options["tab"]
                or not {"setting", "tools", "search", "main"}.issubset(layout.get("tabs", []))
            ):
                raise CaptureError(f"full KOReader menu layout mismatch: {layout}")
            return
        if action == "network_switcher":
            names = options.get("wifi_names")
            if not isinstance(names, list) or len(names) < 2:
                raise CaptureError("network switcher fixture needs fictional Wi-Fi names")
            names = [str(name) for name in names]
            _require_ok(driver.command("show_network_switcher_fixture", names=names), action)
            _wait_for(
                lambda: driver.command("network_switcher_fixture_state"),
                lambda value: value.get("network_switcher", {}).get("labels") == names
                and value.get("network_switcher", {}).get("status_visible") is True,
                scenario.id,
            )
            return
        if action == "bluetooth_switcher":
            names = options.get("device_names")
            if not isinstance(names, list) or len(names) < 2:
                raise CaptureError("Bluetooth switcher fixture needs fictional device names")
            names = [str(name) for name in names]
            _require_ok(driver.command("show_bluetooth_switcher_fixture", names=names), action)
            _wait_for(
                lambda: driver.command("bluetooth_switcher_fixture_state"),
                lambda value: value.get("bluetooth_switcher", {}).get("labels") == names
                and value.get("bluetooth_switcher", {}).get("status_visible") is True,
                scenario.id,
            )
            return
        if action == "quickstart":
            _require_ok(driver.command("open_quickstart"), action)
            return
        if action == "zen_settings":
            _require_ok(driver.command("open_settings_page"), action)
            _wait_for(
                lambda: driver.command("settings_page_state"),
                lambda value: value.get("ok") is True,
                scenario.id,
            )
            return
        if action in (
            "launcher_add_plugin_menu",
            "launcher_add_koreader_menu",
            "controls_buttons_settings",
            "navbar_buttons_settings",
        ):
            _require_ok(driver.command("open_settings_page"), action)

            def settings_root() -> dict[str, object]:
                state = driver.command("settings_page_state")
                # Settings reopen on the page an earlier scenario left.
                if state.get("settings", {}).get("back_visible") is True:
                    driver.command("settings_page_back")
                return state

            _wait_for(
                settings_root,
                lambda value: value.get("settings", {}).get("title") == "Settings",
                "settings root",
            )
            _require_ok(
                driver.command("settings_page_select", label="Interface"),
                "Interface",
            )
            if action.startswith("launcher_add_"):
                root_label = "Launcher"
            elif action == "controls_buttons_settings":
                root_label = "Controls"
            else:
                root_label = "Navbar"
            _require_ok(
                driver.command("settings_page_select", label=root_label),
                root_label,
            )
            opener = "Tabs" if action == "navbar_buttons_settings" else "Buttons"
            _wait_for(
                lambda: driver.command("settings_page_state"),
                lambda value: value.get("settings", {}).get("title") == root_label
                and opener in value.get("settings", {}).get("labels", []),
                f"{root_label} settings",
            )
            _require_ok(
                driver.command("settings_page_select", label=opener),
                opener,
            )
            arrange = _wait_for(
                lambda: driver.command("arrange_page_state"),
                lambda value: value.get("arrange", {}).get("title") == opener,
                f"{opener} settings",
            )["arrange"]
            if action == "navbar_buttons_settings":
                expected = {
                    "Library": True,
                    "Home": True,
                    "To Be Read": True,
                    "Authors": False,
                    "Tags": False,
                    "Sci-Fi folder": False,
                }
                actual = dict(zip(arrange["labels"], arrange["checked"], strict=True))
                if any(actual.get(label) is not checked for label, checked in expected.items()):
                    raise CaptureError(f"navbar button states did not match: {actual}")
                return

            if action == "controls_buttons_settings":
                expected = {
                    "Wi-Fi": True,
                    "Night mode": True,
                    "Zen mode": True,
                    "Lockdown": False,
                    "Incognito": False,
                    "USB": False,
                    "File search": False,
                    "Restart": True,
                    "Exit": False,
                    "Sleep": True,
                }
                actual = dict(zip(arrange["labels"], arrange["checked"], strict=True))
                if any(actual.get(label) is not checked for label, checked in expected.items()):
                    raise CaptureError(f"Controls button states did not match: {actual}")
                return

            _require_ok(driver.command("arrange_page_action"), "Launcher Add")
            picker_label = (
                "Plugin Menu" if action == "launcher_add_plugin_menu"
                else "KOReader menu"
            )
            add_menu = _wait_for(
                lambda: driver.command("arrange_page_state"),
                lambda value: value.get("arrange", {}).get("title") == "Add"
                and picker_label in value.get("arrange", {}).get("labels", []),
                "Launcher Add menu",
            )["arrange"]
            picker_index = add_menu["labels"].index(picker_label) + 1
            _require_ok(
                driver.command("arrange_page_select", index=picker_index),
                f"Add {picker_label}",
            )
            picker_title = (
                "Choose plugin menu" if action == "launcher_add_plugin_menu"
                else "Choose KOReader menu"
            )
            _wait_for(
                lambda: driver.command("showcase_picker_state"),
                lambda value: value.get("picker", {}).get("title") == picker_title
                and len(value.get("picker", {}).get("labels", [])) >= 3,
                picker_title,
            )
            return
        if action == "end_book":
            title = str(options["book_title"])
            book = next((book for book in books if book.title == title), None)
            if book is None:
                raise CaptureError(f"end-of-book showcase book was not staged: {title}")
            self._open_book(driver, book)
            _require_ok(
                driver.command(
                    "end_book", show=True, finish=True, auto_mark=True,
                    action="zen_end_book",
                ),
                "show end of book",
            )
            _require_ok(
                driver.command("end_book", select_source="continue"),
                "select Continue",
            )
            staged_paths = {str(item.path.resolve()) for item in books if item != book}
            _wait_for(
                lambda: driver.command("end_book"),
                lambda value: value.get("active") is True
                and value.get("file") == str(book.path.resolve())
                and value.get("book_status") == "complete"
                and value.get("source") == "continue"
                and "statistics_label" not in value
                and title in value.get("visible_texts", [])
                and [label["label"] for label in value.get("strip_labels", [])]
                == ["More by Andy Weir", "Series", "Continue"]
                and len(value.get("strip_covers", [])) == 4
                and all(cover.get("image_cache_key") for cover in value["strip_covers"])
                and all(item.get("path") in staged_paths
                        for item in value.get("strip_items", [])),
                scenario.id,
            )
            return
        if action == "reader":
            book = self._role(books, str(options["book_role"]))
            self._reader_at_showcase_page(driver, book)
            return
        if action == "reader_control":
            reader_book = self._role(books, "reader")
            self._reader_at_showcase_page(driver, reader_book)
            _require_ok(
                driver.command("clear_reader_bookmarks"),
                "clear reader bookmarks",
            )
            control = str(options["control"])
            footer_preset = str(options.get("footer_preset", "default"))
            expected_preset = READER_FOOTER_PRESETS.get(footer_preset)
            if expected_preset is None:
                raise CaptureError(f"unknown reader footer preset: {footer_preset}")
            if footer_preset != "default":
                _require_ok(
                    driver.command(
                        "ensure_reader_status_fonts",
                        preset=footer_preset,
                    ),
                    expected_preset,
                )
                _wait_for(
                    driver.reader_state,
                    lambda value: value.get("reader", {}).get("active_preset")
                    == expected_preset,
                    expected_preset,
                )
            if control in HIGHLIGHT_CONTROLS:
                for params in HIGHLIGHT_CONTROLS[control]:
                    if params["action"] == "lookup":
                        params = {**params, "word": options.get("word")}
                    elif params["action"] == "seed" and "span" in options:
                        params = {**params, "span": options["span"]}
                    _require_ok(driver.command("highlight_tools", **params), control)
                if control == "dictionary_lookup":
                    _wait_for(
                        lambda: driver.command("reader_overlay_state"),
                        lambda value: bool(value.get("overlays", {}).get("lookup_buttons")),
                        control,
                    )
                return
            if control in ("page_browser_grid", "page_browser_carousel", "page_browser_controls"):
                _require_ok(driver.command("activate_reader_control", name="page_browser"), control)
                _wait_for(
                    lambda: driver.command("page_browser_state"),
                    lambda value: value.get("ok") is True,
                    "Page Browser",
                )
            elif control == "highlight_dictionary":
                _require_ok(
                    driver.command("activate_reader_control", name="show_highlight_menu"),
                    "highlight menu",
                )
            elif control == "book_details":
                _require_ok(
                    driver.command("activate_reader_control", name="seed_annotations"),
                    "book annotations",
                )
            if control in ("reader_controls", "book_switcher"):
                _require_ok(driver.command("reader_controls", action="open"), control)
                if control == "book_switcher":
                    driver.command("reader_controls", action="choose", id="book_switcher")
                section = "book_switcher" if control == "book_switcher" else "book_info"
                _wait_for(
                    lambda: driver.command("reader_controls", action="paint"),
                    lambda value: value.get("section") == section,
                    control,
                )
            elif control == "book_details":
                _require_ok(driver.command("reader_controls", action="book_info"), control)
            else:
                _require_ok(driver.command("activate_reader_control", name=control), control)
            if control == "book_details":
                _wait_for(
                    lambda: driver.command("hardware_overlay_state"),
                    lambda value: value.get("overlay", {}).get("kind") == "book_info"
                    and int(value.get("overlay", {}).get("annotation_count", 0)) >= 3,
                    control,
                )
            elif control == "highlight_dictionary":
                dictionary_dir = str((self.runtime / "data" / "dict").resolve())
                _wait_for(
                    lambda: driver.command("reader_overlay_state"),
                    lambda value: value.get("overlays", {}).get("dictionary_menu") is True
                    and value.get("overlays", {}).get("dictionary_data_dir") == dictionary_dir,
                    control,
                )
            return
        if action == "stock_menu":
            _require_ok(driver.command("showcase_stock_menu"), action)
            return
        if action == "reader_reference":
            self._reader_reference(driver, scenario)
            return
        raise CaptureError(f"unsupported scenario action: {action}")

    def _example_plugin(self, driver: ZenDriver, scenario: Scenario, books: Sequence[StagedBook]) -> None:
        """The library scenarios must come before the ones that open a book."""
        view, item = scenario.options["view"], PLUGIN_ITEMS[str(scenario.options.get("item", "toggle"))]
        if view == "controls":
            _require_ok(driver.command("menu_tab_layout", tab_id="quicksettings"), scenario.id)
            return
        if view == "home":
            _require_ok(driver.command("show_home"), scenario.id)
            _wait_for(
                lambda: driver.command("home_state"),
                lambda value: value.get("home", {}).get("active") is True
                and "25 minutes left" in value["home"].get("visible_texts", []),
                "timer on Home",
            )
            return
        self._reader_at_showcase_page(driver, self._role(books, "reader"))
        if view == "reader_controls":
            _require_ok(driver.command("reader_controls", action="open"), scenario.id)
            _wait_for(lambda: driver.command("reader_controls"), lambda value: not value.get("locked"), scenario.id)
            name = str(scenario.options["item"])
            _require_ok(driver.command("reader_controls", action="choose", id=f"app_{name}", tap=True), scenario.id)
            return
        _require_ok(driver.command("activate_reader_control", name="page_browser"), scenario.id)
        state = _wait_for(
            lambda: driver.command("page_browser_state"), lambda value: value.get("ok") is True, "Page Browser",
        )["page_browser"]
        tabs = state["header_tabs"]
        count = len(state["header_icons"]) - 2
        index = 2 + ("toggle", "extend", "settings", "clock").index(str(scenario.options["item"]))
        _require_ok(driver.command(
            "send_gesture", ges="tap", x=tabs["x"] + tabs["w"] * (index + 0.5) / count, y=tabs["y"] + tabs["h"] / 2,
        ), scenario.id)
        _wait_for(
            lambda: driver.command("page_browser_state"),
            lambda value: value["page_browser"]["active_tab"] == item, scenario.id,
        )

    def _open_book(self, driver: ZenDriver, book: StagedBook) -> None:
        """Opens book, closing another open one first: books open from the Library."""
        def opened(value: dict[str, object]) -> bool:
            return Path(str(value.get("reader", {}).get("file", ""))).name == book.path.name

        if opened(driver.reader_state()):
            return
        if driver.reader_state().get("reader", {}).get("open"):
            _require_ok(driver.command("reference_action", action="close_book"), "close book")
            _wait_for(
                lambda: driver.command("file_chooser_items"),
                lambda value: value.get("ok") is True,
                "Library after closing the book",
            )
        _require_ok(driver.open_book(book.path), f"open {book.title}")
        _wait_for(driver.reader_state, opened, f"open {book.title}")

    def _reader_reference(self, driver: ZenDriver, scenario: Scenario) -> None:
        options = scenario.options
        book = self._role([], str(options["book_role"]))
        fragment = epub_spine_fragment(book.path, str(options["fragment_pattern"]))
        self._open_book(driver, book)
        _wait_for(
            lambda: driver.command("reader_fragment_page", index=fragment),
            lambda value: value.get("ok") is True,
            f"{scenario.id} fragment page",
        )
        page = int(driver.command("reader_fragment_page", index=fragment)["page"])
        mode = options["mode"]
        if mode == "pin":
            _require_ok(driver.command("reference_action", action="pin", page=page), "pin page")
            reading_page = page + int(options.get("reading_offset", 0))
            _require_ok(driver.command("goto_reader_page", page=reading_page), "reading page")
            _wait_for(
                driver.reader_state,
                lambda value: value.get("reader", {}).get("page") == reading_page,
                f"{scenario.id} reading page",
            )
            _require_ok(driver.command("reference_action", action="open_pin", index=1), "open pin")
            return
        # Footnote: the first page of the fragment holding a note link.
        for offset in range(int(options.get("max_pages", 12))):
            _require_ok(driver.command("goto_reader_page", page=page + offset), "footnote page")
            _wait_for(
                driver.reader_state,
                lambda value, wanted=page + offset: value.get("reader", {}).get("page") == wanted,
                f"{scenario.id} page",
            )
            # Mid-page link: the drawer then covers KOReader's in-page copy of the note.
            result = driver.command(
                "reference_action", action="footnote", index=1, min_y_ratio=0.35, max_y_ratio=0.6,
            )
            if result.get("ok") and (result.get("references") or {}).get("drawer"):
                return
        raise CaptureError(f"{scenario.id}: no footnote drawer opened")

    def _semantic_bounds(self, driver: ZenDriver, scenario: Scenario) -> dict[str, object] | None:
        crop = scenario.options.get("crop")
        if not isinstance(crop, dict):
            return None
        response = _require_ok(
            driver.command(
                "showcase_bounds",
                target=crop["target"],
                label=crop.get("label"),
            ),
            f"{scenario.id} crop bounds",
        )
        bounds = response.get("bounds")
        if not isinstance(bounds, dict):
            raise CaptureError(f"{scenario.id} returned no semantic bounds")
        return bounds

    def _capture_one(
        self,
        driver: ZenDriver,
        scenario: Scenario,
        books: Sequence[StagedBook],
    ) -> None:
        started = time.monotonic()
        result: dict[str, object] = {
            "id": scenario.id,
            "filename": scenario.filename,
            "group": scenario.group,
            "session": scenario.session,
            "docs": list(scenario.docs),
        }
        if scenario.session in ICON_PACK_SESSIONS:
            result["icon_pack"] = ICON_PACK_SESSIONS[scenario.session]
            result["accent_color"] = scenario.options["accent_color"]
        try:
            self._reset(driver, scenario.session)
            self._prepare_scenario(driver, scenario, books)
            raw = self.raw_dir / scenario.filename
            raw_hash = stable_frame(driver, raw, interval=self.frame_interval)
            if scenario.session == "reader":
                reader = driver.reader_state().get("reader", {})
                result["reader_page"] = reader.get("page")
                result["reader_preset"] = reader.get("active_preset")
            if scenario.action == "end_book":
                state = driver.command("end_book")
                result["finished_book"] = scenario.options["book_title"]
                result["strip_source"] = state["source"]
                result["strip_labels"] = [label["label"] for label in state["strip_labels"]]
                result["strip_cover_count"] = len(state["strip_covers"])
            bounds = self._semantic_bounds(driver, scenario)
            crop_bottom = scenario.options.get("crop_bottom")
            if bounds is None and crop_bottom is not None:
                height = round(SCREEN_SIZE[1] * float(crop_bottom))
                bounds = {"x": 0, "y": SCREEN_SIZE[1] - height, "w": SCREEN_SIZE[0], "h": height}
            output = self.output_dir / scenario.filename
            if bounds is None:
                output.parent.mkdir(parents=True, exist_ok=True)
                shutil.copyfile(raw, output)
                dimensions = SCREEN_SIZE
            else:
                crop = scenario.options.get("crop", {})
                dimensions = crop_from_bounds(raw, output, bounds, int(crop.get("padding", 0)))
                result["crop_bounds"] = bounds
            with Image.open(output) as image:
                image.verify()
            result.update({
                "status": "passed",
                "raw_dimensions": list(SCREEN_SIZE),
                "dimensions": list(dimensions),
                "raw_sha256": raw_hash,
                "sha256": sha256_file(output),
            })
        except Exception as error:
            result.update({"status": "failed", "error": f"{type(error).__name__}: {error}"})
        result["duration_seconds"] = round(time.monotonic() - started, 3)
        self.results.append(result)

    def _session(
        self,
        session: str,
        scenarios: Sequence[Scenario],
        books: Sequence[StagedBook],
        root: Path,
    ) -> None:
        ko_home = root / f"ko-home-{session}"
        ko_home.mkdir()
        seed_showcase(
            ko_home, books, self.runtime,
            icon_pack=ICON_PACK_SESSIONS.get(session),
            accent_color=scenarios[0].options.get("accent_color"),
            inherit_settings=self.inherit_settings,
            stock=session == "stock",
            example_plugin=session == "plugin",
        )
        socket_path = root / f"{session}.sock"
        scale = window_scale()  # 1 for hidden (offscreen) windows, 2 on a Retina desktop
        window_size = (SCREEN_SIZE[0] // scale, SCREEN_SIZE[1] // scale)
        process = launch(
            self.runtime,
            ko_home,
            socket_path,
            books[0].path.parent,
            env_overrides={
                "EMULATE_READER_W": str(window_size[0]),
                "EMULATE_READER_H": str(window_size[1]),
                "EMULATE_READER_DPI": "300",
                "LC_ALL": "en_US.UTF-8",
                "TZ": "America/New_York",
                "STARDICT_DATA_DIR": str((self.runtime / "data" / "dict").resolve()),
                "ZEN_UI_SHOWCASE_TIMESTAMP": str(int(time.mktime(FIXED_LOCAL_TIME.timetuple()))),
                "ZEN_UI_SHOWCASE_BATTERY": "82",
            },
            language="en",
            initialize_settings=False,
        )
        try:
            wait_for_socket(socket_path, timeout=45)
            driver = ZenDriver(socket_path)
            showcase_options: dict[str, object] = {
                "timestamp": int(time.mktime(FIXED_LOCAL_TIME.timetuple())),
                "battery": 82,
                "wifi": True,
            }
            if self.quote is not None and session != "stock":
                showcase_options["quote"] = self.quote
            _require_ok(
                driver.command("configure_showcase", **showcase_options),
                "configure showcase",
            )
            if session == "stock":
                for scenario in scenarios:
                    self._capture_one(driver, scenario, books)
                return
            # The first Home scales its strip covers from the stored thumbnails a moment after it
            # opens. Resetting before that makes every later strip rescale the Library's copies.
            _wait_for(
                lambda: driver.command("home_state"),
                lambda value: value.get("home", {}).get("active") is True
                and value["home"].get("pending_covers") == 0,
                "startup Home covers",
            )
            if session == "plugin":
                _require_ok(driver.command("menu_tab_layout", button_id=PLUGIN_ITEMS["toggle"]), "start the timer")
            for scenario in scenarios:
                self._capture_one(driver, scenario, books)
        finally:
            stop(process)

    def run(self) -> dict[str, object]:
        self.run_dir.mkdir(parents=True, exist_ok=False)
        website_paths = _website_watch_paths(self.website_root)
        website_before = snapshot_files(website_paths)
        settings_baseline_before = snapshot_files(_settings_baseline_files(self.runtime))
        source_before = (
            snapshot_tree(self.calibre_root)
            if self.calibre_root else snapshot_files([book.source for book in self.books])
        )
        started = time.monotonic()
        with tempfile.TemporaryDirectory(prefix="zenos-website-screenshots-") as temporary:
            root = Path(temporary)
            self.raw_dir = root / "raw"
            staged = stage_books(
                [book for book in self.books if book.role not in EXTRA_ROLES], root / "library")
            stage_placeholder_texts(root / "library")
            extras = [book for book in self.books if book.role in EXTRA_ROLES]
            self.extras = stage_books(extras, root / "extras") if extras else []
            for session in SESSIONS:
                selected = [scenario for scenario in self.scenarios if scenario.session == session]
                if selected:
                    self._session(session, selected, staged, root)
        source_after = (
            snapshot_tree(self.calibre_root)
            if self.calibre_root else snapshot_files([book.source for book in self.books])
        )
        website_after = snapshot_files(website_paths)
        settings_baseline_after = snapshot_files(_settings_baseline_files(self.runtime))
        sources_unchanged = source_before == source_after
        website_unchanged = website_before == website_after
        settings_baseline_unchanged = settings_baseline_before == settings_baseline_after
        audit = audit_inventory(
            load_catalog(),
            website_source=(self.website_root / "src/pages/ZenOsPage.tsx")
            if self.website_root else None,
        )
        report = {
            "schema_version": 1,
            "created_at": datetime.now().astimezone().isoformat(),
            "fixed_showcase_time": FIXED_LOCAL_TIME.isoformat(),
            "quote": self.quote,
            "runtime": runtime_version(self.runtime),
            "screen": {"width": SCREEN_SIZE[0], "height": SCREEN_SIZE[1], "dpi": 300},
            "selected_count": len(self.scenarios),
            "catalog_count": len(EXPECTED_IDS),
            "website_ready_directory": str(self.output_dir.resolve()),
            "results": self.results,
            "source_files": source_before,
            "source_files_unchanged": sources_unchanged,
            "settings_baseline_files": settings_baseline_before,
            "settings_baseline_files_unchanged": settings_baseline_unchanged,
            "website_watch_files": website_before,
            "website_files_unchanged": website_unchanged,
            "audit": audit,
            "duration_seconds": round(time.monotonic() - started, 3),
        }
        write_report(self.run_dir / "report.json", report)
        if not sources_unchanged:
            raise CaptureError("one or more Calibre source files changed during capture")
        if not website_unchanged:
            raise CaptureError("one or more watched website files changed during capture")
        if not settings_baseline_unchanged:
            raise CaptureError("one or more KOReader baseline settings files changed during capture")
        return report


def _website_watch_paths(website_root: Path | None) -> list[Path]:
    if website_root is None or not website_root.is_dir():
        return []
    paths: list[Path] = []
    for directory_name in ("src", "public"):
        directory = website_root / directory_name
        if directory.is_dir():
            paths.extend(path for path in directory.rglob("*") if path.is_file())
    paths.extend(
        website_root / name
        for name in (
            "package.json", "package-lock.json", "vite.config.ts", "tsconfig.json",
        )
    )
    return [path for path in paths if path.is_file()]


def prepare_artifact_directory(root: Path = ARTIFACT_ROOT) -> Path:
    root = root.expanduser()
    if root.is_symlink():
        raise ValueError(f"refusing to clear symlinked artifact directory: {root}")
    root = root.resolve()
    if root.name != "screenshots" or root.parent.name != ".artifacts":
        raise ValueError(f"refusing to clear unexpected artifact directory: {root}")
    if root.exists():
        if not root.is_dir():
            raise ValueError(f"artifact path is not a directory: {root}")
        shutil.rmtree(root)
    return root


def select_scenarios(
    catalog: Sequence[Scenario],
    screen_ids: Sequence[str] | None,
    group: str | None,
    all_screens: bool,
) -> list[Scenario]:
    if all_screens:
        return list(catalog)
    if group:
        return [scenario for scenario in catalog if scenario.group == group]
    if screen_ids:
        by_id = {scenario.id: scenario for scenario in catalog}
        unknown = sorted(set(screen_ids) - by_id.keys())
        if unknown:
            raise ValueError(f"unknown screen ID(s): {', '.join(unknown)}")
        wanted = set(screen_ids)
        return [scenario for scenario in catalog if scenario.id in wanted]
    raise ValueError("choose --screen, --group, or --all")


def _website_root() -> Path | None:
    candidate = REPO_ROOT.parent / "website"
    return candidate if candidate.is_dir() else None


def _is_within(path: Path, root: Path) -> bool:
    try:
        path.relative_to(root)
        return True
    except ValueError:
        return False


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        description="Capture deterministic ZenOS website screenshots into review artifacts.",
    )
    selector = parser.add_mutually_exclusive_group()
    selector.add_argument("--list", action="store_true", help="list the tracked scenario catalog")
    selector.add_argument("--audit", action="store_true", help="audit docs and website carousel references")
    selector.add_argument("--all", action="store_true", help="capture all catalog scenarios")
    selector.add_argument("--group", choices=sorted(GROUPS), help="capture a scenario group")
    selector.add_argument("--screen", action="append", metavar="ID", help="capture one screen; may be repeated")
    parser.add_argument("--profile", type=Path, default=DEFAULT_PROFILE, help="personal Calibre book profile")
    parser.add_argument(
        "--output",
        type=Path,
        metavar="FOLDER",
        help="also copy successful PNGs into a new or empty folder",
    )
    parser.add_argument(
        "--update-docs", action="store_true",
        help="replace the captured images in images/docs, which the README and website use",
    )
    return parser


def main(argv: Sequence[str] | None = None) -> int:
    parser = build_parser()
    args = parser.parse_args(argv)
    catalog = load_catalog()
    if args.list:
        for scenario in catalog:
            print(f"{scenario.id:26} {scenario.group:8} {scenario.session}")
        return 0
    website_root = _website_root()
    if args.audit:
        audit = audit_inventory(
            catalog,
            website_source=(website_root / "src/pages/ZenOsPage.tsx") if website_root else None,
        )
        print(json.dumps(audit, indent=2, sort_keys=True))
        return 0 if audit["ok"] else 1
    try:
        selected = select_scenarios(catalog, args.screen, args.group, args.all)
    except ValueError as error:
        parser.error(str(error))
    profile = args.profile.expanduser().resolve()
    manual_output = args.output.expanduser().resolve() if args.output else None
    if manual_output and website_root and _is_within(manual_output, website_root.resolve()):
        parser.error("--output must be outside the website repository; use --update-docs")
    if manual_output and manual_output.exists() and (
            not manual_output.is_dir() or any(manual_output.iterdir())):
        parser.error(f"--output must name a new or empty folder: {manual_output}")
    if not profile.is_file():
        parser.error(
            f"book profile not found: {profile}; copy "
            "spec/python/website_screenshot_books.example.json to "
            ".website-screenshot-books.json and adjust it"
        )
    runtime_value = os.environ.get("KOREADER_DIR", "")
    runtime = Path(runtime_value).resolve() if runtime_value else None
    if runtime is None or not (runtime / "reader.lua").is_file():
        parser.error("KOREADER_DIR must point to the staged KOReader runtime")
    calibre_root, requests, quote = load_profile(profile)
    books = resolve_calibre_books(calibre_root, requests)
    if shutil.which("zstd") is None:
        parser.error("zstd is required to seed deterministic embedded cover thumbnails")
    run_dir = prepare_artifact_directory()
    workflow = CaptureWorkflow(
        runtime, selected, books, run_dir, website_root, calibre_root, quote
    )
    try:
        report = workflow.run()
    except Exception as error:
        print(f"capture failed: {error}")
        print(f"review artifacts: {run_dir}")
        return 1
    failures = [result for result in report["results"] if result["status"] != "passed"]
    print(f"captured {len(report['results']) - len(failures)}/{len(report['results'])} screens")
    print(f"review artifacts: {run_dir}")
    print(f"website-ready images: {workflow.output_dir}")
    if failures:
        for failure in failures:
            print(f"  {failure['id']}: {failure['error']}")
        return 1
    if args.update_docs:
        updated = update_docs_images(workflow.output_dir, [str(result["filename"]) for result in report["results"]])
        print(f"updated in {DOCS_IMAGES}: {', '.join(updated) or 'none'}")
    if args.all and len(report["results"]) != len(catalog):
        print(f"full capture did not produce exactly {len(catalog)} results")
        return 1
    if manual_output:
        try:
            export_screenshots(
                workflow.output_dir,
                manual_output,
                [str(result["filename"]) for result in report["results"]],
            )
        except ValueError as error:
            print(f"manual output failed: {error}")
            return 1
        report["manual_output_directory"] = str(manual_output)
        write_report(run_dir / "report.json", report)
        print(f"manual output: {manual_output}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
