"""Zen Settings after the 5.0.0 regroup: every menu opens and returns, search lands on moved rows,
the page resumes, and a config saved by v4.5.0 shows the same state in the new places."""

import os
import tempfile
import time
from pathlib import Path

import pytest

from fixtures import stage_epub_library
from zen_driver import ZenDriver, launch, stop, wait_for_socket


pytestmark = pytest.mark.skipif(
    os.environ.get("ZEN_UI_RUN_EMULATOR") != "1",
    reason="set ZEN_UI_RUN_EMULATOR=1 to run a real KOReader emulator",
)

FIXTURES = Path(__file__).parents[2] / "fixtures"
SECTIONS = ["Home", "Library", "Reader", "Interface", "General", "Extras", "About"]
# Moved rows: search label -> (breadcrumb, settings title it lands on, path, row it lands on).
MOVED = {
    "Language": ("General", "Language", ["General", "Language"], None),
    "Time and date": ("General", "Time and date", ["General", "Time and date"], None),
    "Vivid colors": ("Interface › Appearance", "Appearance", ["Interface", "Appearance"], "Vivid colors"),
    "Blur menu background": ("Interface › Appearance", "Appearance", ["Interface", "Appearance"],
                             "Blur menu background"),
    "Disable Zen Settings": ("Extras › Lockdown mode", "Lockdown mode", ["Extras", "Lockdown mode"],
                             "Disable Zen Settings"),
    "Page Browser": ("Reader › Navigation", "Page Browser", ["Reader", "Navigation", "Page Browser"], None),
    "Show chapter page counts": ("Reader › Navigation", "Navigation", ["Reader", "Navigation"],
                                 "Show chapter page counts"),
    "Sliders: Unified": ("Interface › Controls", "Sliders", ["Interface", "Controls", "Sliders: Unified"], None),
    "Group book series into folders": ("Library › Folders", "Folders", ["Library", "Folders"],
                                       "Group book series into folders"),
    "Underline above icon": ("Interface › Navbar › Styling › Active tab", "Active tab",
                             ["Interface", "Navbar", "Styling", "Active tab"], "Underline above icon"),
}

# Where those rows were in 4.5.0: search must find none of them there.
OLD_PLACES = {
    "About › Device", "General › Color", "Extras", "Extras › Lockdown mode › Controls",
    "Reader", "Reader › Table of contents", "Library › Folders › Series",
    "Interface › Navbar › Styling › Active tab › Underline",
}


def _wait(driver: ZenDriver, kind: str, predicate, timeout: float = 10, **params: object) -> dict:
    deadline = time.monotonic() + timeout
    latest: dict = {}
    while time.monotonic() < deadline:
        latest = driver.command(kind, **params)
        if predicate(latest):
            return latest
        time.sleep(0.1)
    raise AssertionError(f"{kind}: {latest}")


def _state(driver: ZenDriver) -> dict:
    result = driver.command("settings_page_state")
    assert result["ok"], result
    return result["settings"]


def _select(driver: ZenDriver, label: str) -> None:
    result = driver.command("settings_page_select", label=label)
    assert result["ok"], (label, result)


def _items(driver: ZenDriver) -> dict:
    return {item["label"]: item for item in _state(driver)["items"]}


def _back(driver: ZenDriver, title: str, depth: int) -> None:
    assert driver.command("settings_page_back")["ok"]
    state = _state(driver)
    assert (state["title"], state["depth"]) == (title, depth), state


def _launch(root: Path, **kwargs):
    home, library = root / "home", root / "library"
    home.mkdir(exist_ok=True)
    library.mkdir()
    stage_epub_library(library)
    socket = root / "driver.sock"
    process = launch(Path(os.environ["KOREADER_DIR"]), home, socket, library, **kwargs)
    wait_for_socket(socket)
    return process, ZenDriver(socket), home


def _visit(driver: ZenDriver, title: str, depth: int, opened: list[str]) -> None:
    """Open every row with a caret on this page, two levels down, and come back each time."""
    for item in _state(driver)["items"]:
        label = item["label"]
        if not item["submenu"] or not item["enabled"]:
            continue
        opened.append(f"{title} > {label}")
        _select(driver, label)
        state = _state(driver)
        if not state["standalone"] and state["depth"] == depth + 1:
            assert state["title"] == (item.get("sub_title") or label), (label, state["title"])
            if depth < 3:
                _visit(driver, state["title"], depth + 1, opened)
            _back(driver, title, depth)
            continue
        # A screen of its own (arrange list, switcher, stacked settings page) over this page.
        _wait(driver, "settings_page_overlays", lambda result: result.get("overlays"))
        closed = driver.command("settings_page_overlays", close=True)
        assert closed["settings_open"] and closed["on_top"], (label, closed)
        assert not driver.command("settings_page_overlays")["overlays"], label
        state = _state(driver)
        assert (state["title"], state["depth"]) == (title, depth), (label, state)


def _search(driver: ZenDriver, query: str) -> dict[str, int]:
    """Breadcrumb -> row index of every search hit labelled exactly `query`."""
    assert driver.command("settings_page_search", query=query)["ok"]
    hits: dict[str, int] = {}
    for index, item in enumerate(_state(driver)["items"], 1):
        if item["label"] == query:
            breadcrumb = item.get("breadcrumb", "")
            assert breadcrumb not in hits, (query, breadcrumb)
            hits[breadcrumb] = index
    return hits


def test_settings_rows_open_by_id() -> None:
    with tempfile.TemporaryDirectory(prefix="zen-settings-ids-") as temporary:
        process, driver, _home = _launch(Path(temporary))
        try:
            assert driver.command("open_settings_page")["ok"]
            state = _wait(driver, "settings_page_state", lambda result: result.get("ok") is True)["settings"]
            assert state["ids"] == ["home", "library", "reader", "interface", "general", "extras", "koreader", "about"]
            driver.select("interface")
            state = _state(driver)
            assert state["depth"] == 1 and state["ids"] != [], state
            assert not driver.command("settings_page_select", id="no_such_row")["ok"]
        finally:
            stop(process)


def test_every_section_opens_searches_and_resumes() -> None:
    with tempfile.TemporaryDirectory(prefix="zen-settings-layout-") as temporary:
        root = Path(temporary)
        process, driver, _home = _launch(root)
        try:
            assert driver.command("fake_vivid_backend", param=str(root / "clut"))["ok"]
            assert driver.command("open_settings_page")["ok"]
            _wait(driver, "settings_page_state", lambda result: result.get("ok") is True)
            opened: list[str] = []
            for section in SECTIONS:
                _select(driver, section)
                assert (_state(driver)["title"], _state(driver)["depth"]) == (section, 1)
                _visit(driver, section, 1, opened)
                _back(driver, "Settings", 0)
            assert len(opened) > 60, opened

            for label, (breadcrumb, title, path, row) in MOVED.items():
                hits = _search(driver, label)
                assert breadcrumb in hits and not OLD_PLACES & hits.keys(), (label, hits)
                assert driver.command("settings_page_select", index=hits[breadcrumb])["ok"]
                state = _wait(driver, "settings_page_state",
                              lambda result: result["settings"]["title"] == title)["settings"]
                assert (state["depth"], state["path"]) == (len(path), path), (label, state)
                if row:
                    assert state["labels"][state.get("selected", 0) - 1] == row, (label, state.get("selected"), state["labels"], hits)
                assert driver.command("settings_page_back")["ok"]
                assert driver.command("settings_page_search", query="")["ok"]
                while _state(driver)["depth"] > 0:
                    assert driver.command("settings_page_back")["ok"]

            # Resume: closed and reopened within the window, the page is back where it was.
            _select(driver, "Reader")
            _select(driver, "Navigation")
            assert driver.command("close_settings_page")["ok"]
            assert driver.command("open_settings_page")["ok"]
            state = _wait(driver, "settings_page_state", lambda result: result.get("ok") is True)["settings"]
            assert (state["title"], state["path"]) == ("Navigation", ["Reader", "Navigation"])
            assert driver.command("close_settings_page")["ok"]
        finally:
            stop(process)


def _rows(driver: ZenDriver, *path: str) -> dict:
    """Label -> row of the menu at `path` from the root, left open."""
    while _state(driver)["depth"] > 0:
        assert driver.command("settings_page_back")["ok"]
    for label in path:
        _select(driver, label)
    return _items(driver)


def _arrange(driver: ZenDriver) -> dict:
    return _wait(driver, "arrange_page_state", lambda result: result.get("ok") is True)["arrange"]


def test_v450_config_shows_the_same_state_in_the_new_places() -> None:
    with tempfile.TemporaryDirectory(prefix="zen-settings-v450-") as temporary:
        root = Path(temporary)
        home = root / "home"
        (home / "settings" / "ZenOS").mkdir(parents=True)
        (home / "settings" / "ZenOS" / "config.lua").write_text(
            (FIXTURES / "config-v4.5.0-alpha7.lua").read_text(encoding="utf-8").replace("@FIXTURES@", str(FIXTURES)),
            encoding="utf-8")
        library = root / "library"
        # An up-to-date KOReader's settings: its one-time migrations would reset the duration format.
        (home / "settings.reader.lua").write_text(
            f'return {{ ["home_dir"] = {str(library)!r}, ["last_migration_date"] = 99999999,'
            ' ["language"] = "en_GB", ["twelve_hour_clock"] = true, ["duration_format"] = "modern" }\n',
            encoding="utf-8")
        process, driver, _home = _launch(root, initialize_settings=False)
        try:
            def saved(*path: str) -> object:
                return driver.command("zen_config", path=list(path))["value"]

            # Loading changed none of them.
            assert (saved("accent_enabled"), saved("accent_color"), saved("kindle", "vivid_colors")) \
                == (False, "#AA3355", False)
            assert all(saved("lockdown").values()) and len(saved("lockdown")) == 7
            assert saved("quick_settings", "button_order")[-3:] == ["library_home", "launcher", "zen_settings"]

            assert driver.command("fake_vivid_backend", param=str(root / "clut"))["ok"]
            # Zen Settings is a Controls button now, so its tab is gone.
            assert not driver.command("open_settings_page")["ok"]
            assert driver.command("open_settings_page", direct=True)["ok"]
            _wait(driver, "settings_page_state", lambda result: result.get("ok") is True)

            assert _rows(driver, "General", "Language")["English (United Kingdom)"]["checked"]
            rows = _rows(driver, "General", "Time and date")
            assert rows["12-hour clock"]["checked"] and "Duration format: Modern" in rows

            rows = _rows(driver, "Interface", "Appearance")
            assert [label for label in rows] == ["Accent color", "Vivid colors", "Font: default, 22", "Wallpaper",
                                                 "Custom icons", "Blur menu background"]
            assert [row.get("checked") for row in rows.values()] == [False, False, None, True, True, True]
            _select(driver, "Accent color")
            rows = _items(driver)
            assert "Accent color: #AA3355" in rows and rows["Night mode accent: #336699"]["checked"]
            rows = _rows(driver, "Interface", "Appearance", "Wallpaper")
            assert {"Image: mountain_gray.jpg", "Opacity: 70%"} < rows.keys()
            assert not rows["Invert with dark mode"]["checked"]
            assert not _rows(driver, "Interface", "Appearance", "Custom icons")["Invert with dark mode"]["checked"]

            rows = _rows(driver, "Extras")
            assert not rows["Zen Search"]["checked"] and not rows["Zen Keyboard"]["checked"]
            assert not _rows(driver, "Extras", "Zen Search")["Match whole words"]["checked"]
            rows = _rows(driver, "Extras", "Lockdown mode")
            assert len(rows) == 7 and all(row["checked"] for row in rows.values())
            assert _rows(driver, "Interface", "Navbar", "Styling", "Active tab")["Underline above icon"]["checked"]

            rows = _rows(driver, "Interface", "Controls")
            assert "Sliders: Warmth" in rows
            _select(driver, "Buttons")
            for index, toggle in ((6, "Show Home in Controls"), (7, "Show Launcher in Controls"),
                                  (8, "Show Zen Settings in Controls")):
                assert driver.command("arrange_page_select", index=index)["ok"]
                entry = _wait(driver, "arrange_page_state",
                              lambda result: toggle in result.get("arrange", {}).get("labels", []))["arrange"]
                assert entry["checked"][entry["labels"].index(toggle)], (toggle, entry)
                assert driver.command("arrange_page_back")["ok"]
            assert driver.command("close_arrange_page")["ok"]

            rows = _rows(driver, "Library", "Folders")
            assert not rows["Group book series into folders"]["checked"]
            assert rows["Hide grouped series"]["checked"] and not rows["Hide grouped series"]["enabled"]

            rows = _rows(driver, "Reader", "Navigation")
            assert rows["Show chapter page counts"]["checked"]
            _select(driver, "Reader controls")
            buttons = _arrange(driver)
            checked = dict(zip(buttons["labels"], buttons["checked"]))
            assert buttons["labels"][0] == "Book switcher", buttons["labels"]
            assert (checked["Book switcher"], checked["Font"], checked["Chapters"]) == (True, False, True)
            assert driver.command("close_arrange_page")["ok"]
            assert driver.command("close_settings_page")["ok"]
        finally:
            stop(process)
