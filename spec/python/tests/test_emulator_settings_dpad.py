"""Zen Settings on a touchless D-pad device, keys only (#1000): every row reachable, pages, toggles,
submenus, search and Back. DISABLE_TOUCH gives the emulator a Kindle 3's caps: keyboard, Sym key, D-pad."""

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


def _keys(driver: ZenDriver, *keys: str, text: str = "") -> dict:
    result = driver.command("settings_page_keys", keys=list(keys), text=text)
    assert result["ok"], result
    return result


def _labels(driver: ZenDriver) -> list[str]:
    return driver.command("settings_page_state")["settings"]["labels"]


def _walk_down(driver: ZenDriver, start: dict) -> dict:
    """Down from the first row through every row of every page, back round to the header."""
    labels, state = _labels(driver), start
    for label in labels:
        assert state.get("focused") == label, (label, state)
        state = _keys(driver, "Down")
    assert state.get("control") and state["page"] == state["page_count"], state
    return state


def test_d_pad_reaches_every_settings_row() -> None:
    with tempfile.TemporaryDirectory(prefix="zen-settings-dpad-") as temporary:
        root = Path(temporary)
        home, library = root / "home", root / "library"
        home.mkdir()
        library.mkdir()
        stage_epub_library(library)
        socket = root / "driver.sock"
        process = launch(Path(os.environ["KOREADER_DIR"]), home, socket, library,
                         env_overrides={"DISABLE_TOUCH": "1"})
        try:
            wait_for_socket(socket)
            driver = ZenDriver(socket)
            assert driver.command("open_settings_page", direct=True)["ok"]
            deadline = time.monotonic() + 10
            while not driver.command("settings_page_keys").get("focused") and time.monotonic() < deadline:
                time.sleep(0.1)

            # Root: every section in turn, then round to the header and on to the first row.
            root_labels = _labels(driver)
            header = _walk_down(driver, _keys(driver))
            assert _keys(driver, "Down")["focused"] == root_labels[0], header
            interface = root_labels.index("Interface")
            state = _keys(driver, *["Down"] * interface)
            assert state.get("focused") == "Interface", state

            # Interface: Down through its rows and over its pages, Up back over the page edge, page keys, Back.
            state = _keys(driver, "Press")
            assert (state["title"], state["depth"], state["page"]) == ("Interface", 1, 1), state
            labels, perpage = _labels(driver), state["rows"]
            last_page = _walk_down(driver, state)["page_count"]
            state = _keys(driver, "Down")
            assert state.get("focused") == labels[(last_page - 1) * perpage], state
            if last_page > 1:
                state = _keys(driver, "Up")
                above = labels[(last_page - 1) * perpage - 1]
                assert (state["page"], state.get("focused")) == (last_page - 1, above), state
                state = _keys(driver, "RPgFwd")
                assert (state["page"], state.get("focused")) == (last_page, labels[(last_page - 1) * perpage]), state
                state = _keys(driver, *["RPgBack"] * (last_page - 1))
                assert (state["page"], state.get("focused")) == (1, labels[0]), state
            state = _keys(driver, "Back")
            assert (state["title"], state["depth"], state.get("focused")) == ("Settings", 0, "Interface"), state

            # A toggle keeps the cursor on its row: Interface > Appearance > Blur menu background.
            _keys(driver, "Press")
            state = _keys(driver, *["Down"] * _labels(driver).index("Appearance"), "Press")
            assert state["title"] == "Appearance", state
            state = _keys(driver, *["Down"] * _labels(driver).index("Blur menu background"))
            assert state.get("focused") == "Blur menu background", state
            state = _keys(driver, "Press")
            assert (state["title"], state.get("focused")) == ("Appearance", "Blur menu background"), state
            state = _keys(driver, "Back")
            assert (state["title"], state.get("focused")) == ("Interface", "Appearance"), state
            state = _keys(driver, "Back")
            assert (state["title"], state.get("focused")) == ("Settings", "Interface"), state

            # Search: Up to the header, open it, type, then Down into the results and over their pages.
            state = _keys(driver, *["Up"] * (interface + 1))
            assert state.get("control") == "search_button", state
            assert _keys(driver, "Press").get("control") == "search_input"
            _keys(driver, text="wi")
            deadline = time.monotonic() + 5
            while _keys(driver)["page_count"] < 2:
                assert time.monotonic() < deadline, driver.command("settings_page_state")
                time.sleep(0.1)
            results = _labels(driver)
            state = _keys(driver, "Down")
            assert state.get("focused") == results[0], state
            perpage = state["rows"]
            state = _keys(driver, *["Down"] * perpage)
            assert (state["page"], state.get("focused")) == (2, results[perpage]), state
            state = _keys(driver, "Back")
            assert (state["title"], state["depth"]) == ("Settings", 0), state
            assert _labels(driver) == root_labels
        finally:
            stop(process)
