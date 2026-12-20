# SPDX-License-Identifier: AGPL-3.0-only
# Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

import os
import tempfile
from pathlib import Path

import pytest

from zen_driver import ZenDriver, launch, stop, wait_for_socket
from test_emulator_reader_tools import _wait_command, _write_reader_epub

pytestmark = pytest.mark.skipif(
    os.environ.get("ZEN_UI_RUN_EMULATOR") != "1", reason="requires real KOReader emulator"
)


def _edge(start: float, end: float, steps: int = 10, x: float = 0.04) -> list[list[float]]:
    return [[x, start + (end - start) * step / steps] for step in range(steps + 1)]


def test_light_follows_the_finger_along_the_left_edge():
    with tempfile.TemporaryDirectory(prefix="zen-edge-", dir="/tmp") as temporary:
        root = Path(temporary)
        home, library = root / "home", root / "library"
        home.mkdir()
        library.mkdir()
        book = library / "reader.epub"
        _write_reader_epub(book)
        socket = root / "driver.sock"
        process = launch(Path(os.environ["KOREADER_DIR"]), home, socket, library)
        try:
            wait_for_socket(socket)
            driver = ZenDriver(socket)

            def slide(points, **params):
                return driver.command("finger_slide", points=points, **params)

            # Home, then the file browser.
            assert driver.command("show_home")["ok"]
            for tab in ("home", "books"):
                assert driver.command("tap_navbar_tab", id=tab)["ok"]
                up = slide(_edge(0.7, 0.35), level=40)
                assert up["level"] > 80 and up["bar"] == up["level"], (tab, up)

            assert driver.open_book(book)["ok"]
            _wait_command(driver, "reader_state", lambda result: result.get("reader", {}).get("open"))

            # Slower than KOReader's swipe interval: a pan to it, which used to change nothing.
            up = slide(_edge(0.7, 0.35), level=40, step_ms=200)
            assert up["kinds"][-1] == "pan_release", up
            assert up["levels"] == sorted(up["levels"]) and len(set(up["levels"])) > 7, up
            assert up["level"] > 80 and up["bar"] == up["level"], up
            driver.screenshot(Path(__file__).resolve().parents[2] / ".artifacts/edge-slide.png", golden=False)

            flick = slide(_edge(0.6, 0.4, steps=2), level=40, step_ms=20)
            assert flick["kinds"][-1] == "swipe" and 55 < flick["level"] < 75, flick

            off = slide(_edge(0.1, 0.8), level=40)
            assert off["level"] == 0 and off["on_level"] == 40, off

            # Away from the edge nothing changes.
            assert slide(_edge(0.6, 0.3, x=0.5), level=40)["level"] == 40

            assert driver.command("screen_tap", x=300, y=400)["ok"]  # closes the bar
            assert driver.command("open_settings_page")["ok"]
            while "reader" not in driver.command("settings_page_state")["settings"]["ids"]:
                assert driver.command("settings_page_back")["ok"]
            driver.select("reader", "appearance", "reader_light_slider")
            assert driver.command("zen_config", path=["features", "reader_light_slider"])["value"] is False
            assert driver.command("close_settings_page")["ok"]
            quiet = slide(_edge(0.7, 0.35), level=40)
            assert quiet["level"] > 80 and quiet["bar"] is False, quiet
        finally:
            stop(process)
