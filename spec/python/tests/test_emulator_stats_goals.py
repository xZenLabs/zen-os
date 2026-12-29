import os
import tempfile
import time
from datetime import date, timedelta
from pathlib import Path

import pytest
from PIL import Image, ImageChops

from website_screenshots import FIXED_LOCAL_TIME, StagedBook, _seed_statistics
from zen_driver import ZenDriver, launch, stop, wait_for_socket


pytestmark = pytest.mark.skipif(
    os.environ.get("ZEN_UI_RUN_EMULATOR") != "1",
    reason="set ZEN_UI_RUN_EMULATOR=1 to run a real KOReader emulator",
)


def _stats_overview(driver):
    deadline = time.monotonic() + 10
    state = driver.command("stats_overview_state")
    while not state["ok"] and time.monotonic() < deadline:
        time.sleep(0.1)
        state = driver.command("stats_overview_state")
    assert state["ok"], state
    return state


@pytest.mark.parametrize("rollover", [False, True], ids=["same-day", "next-day"])
@pytest.mark.parametrize("width,height", [(600, 800), (800, 600)])
def test_daily_goal_change_refreshes_open_stats(width, height, rollover):
    with tempfile.TemporaryDirectory(prefix="zen-goals-") as temporary:
        root = Path(temporary)
        home, library, socket = root / "home", root / "library", root / "driver.sock"
        (home / "settings").mkdir(parents=True)
        library.mkdir()
        book = library / "sample.txt"
        book.write_text("Sample text\n")
        _seed_statistics(home, [StagedBook(None, "Sample", "Author", None, book, book, "sample", "txt")])
        process = launch(
            Path(os.environ["KOREADER_DIR"]), home, socket, library, language="en",
            zen_config_source=FIXED_LOCAL_TIME.strftime(
                'return { _meta = { wrapped_shown_for = "%Y" }, updater = { update_auto_check = false } }'
            ),
            env_overrides={
                "EMULATE_READER_W": str(width),
                "EMULATE_READER_H": str(height),
                "ZEN_UI_SHOWCASE_TIMESTAMP": str(int(FIXED_LOCAL_TIME.timestamp())),
            },
        )
        try:
            wait_for_socket(socket)
            driver = ZenDriver(socket)
            assert driver.command("showcase_navbar", mode="few_items")["ok"]
            assert driver.command("activate_navbar_tab", id="stats")["ok"]
            before = _stats_overview(driver)
            assert date(before["year"], before["month"], before["day"]) == FIXED_LOCAL_TIME.date()
            assert (before["today_pages"], before["today_sec"]) == (24, 38 * 60)
            assert before["goal"]["time"] is False
            assert before["goal"]["current"] == before["today_pages"]
            driver.screenshot(root / "pages.png")

            assert driver.command("open_settings_page")["ok"]
            for label in ("Home", "Widgets"):
                assert driver.command("settings_page_select", label=label)["ok"]
            for label in ("Reading goals", "Daily", "Time"):
                state = driver.command("arrange_page_state")["arrange"]
                index = state["labels"].index(label) + 1
                page = (index - 1) // state["items_per_page"] + 1
                if page > 1:
                    assert driver.command("arrange_page_go_to", page=page)["ok"]
                assert driver.command("arrange_page_select", index=index)["ok"]
            now = FIXED_LOCAL_TIME
            if rollover:
                # The reading day changes while Settings covers the open Overview.
                now += timedelta(days=1)
                assert driver.command("configure_showcase", timestamp=int(now.timestamp()), wifi=True)["ok"]
            assert driver.command("close_arrange_page")["ok"]
            assert driver.command("close_settings_page")["ok"]
            after = _stats_overview(driver)
            assert after["view_id"] == before["view_id"]
            assert (after["snapshot_id"] != before["snapshot_id"]) == rollover
            assert date(after["year"], after["month"], after["day"]) == now.date()
            expected = (0, 0) if rollover else (before["today_pages"], before["today_sec"])
            assert (after["today_pages"], after["today_sec"]) == expected
            assert after["goal"]["time"] is True
            assert after["goal"]["current"] == after["today_sec"] // 60
            driver.screenshot(root / "time.png")

            # Check that the goal label was repainted, independent of font metrics.
            # Today spans the full portrait width and the left half in landscape.
            with Image.open(root / "pages.png") as pages, Image.open(root / "time.png") as minutes:
                diff = ImageChops.difference(pages.convert("L"), minutes.convert("L"))
                w, h = diff.size
                panel = w if width < height else w / 2
                assert diff.crop((panel / 2, 0.22 * h, panel, 0.36 * h)).getbbox()

            if not rollover:
                # With no settings edit, the visible page's clock handles midnight.
                tomorrow = FIXED_LOCAL_TIME + timedelta(days=1)
                assert driver.command("configure_showcase", timestamp=int(tomorrow.timestamp()), wifi=True)["ok"]
                assert driver.command("refresh_clock")["ok"]
                idle = _stats_overview(driver)
                assert idle["view_id"] == before["view_id"]
                assert date(idle["year"], idle["month"], idle["day"]) == tomorrow.date()
                assert (idle["today_pages"], idle["today_sec"], idle["goal"]["current"]) == (0, 0, 0)
        finally:
            stop(process)
