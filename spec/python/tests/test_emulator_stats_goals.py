import os
import tempfile
import time
from pathlib import Path

import pytest
from PIL import Image, ImageChops

from website_screenshots import StagedBook, _seed_statistics
from zen_driver import ZenDriver, launch, stop, wait_for_socket


pytestmark = pytest.mark.skipif(
    os.environ.get("ZEN_UI_RUN_EMULATOR") != "1",
    reason="set ZEN_UI_RUN_EMULATOR=1 to run a real KOReader emulator",
)


@pytest.mark.parametrize("width,height", [(600, 800), (800, 600)])
def test_daily_goal_change_refreshes_open_stats(width, height):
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
            zen_config_source=time.strftime(
                'return { _meta = { wrapped_shown_for = "%Y" }, updater = { update_auto_check = false } }'
            ),
            env_overrides={"EMULATE_READER_W": str(width), "EMULATE_READER_H": str(height)},
        )
        try:
            wait_for_socket(socket)
            driver = ZenDriver(socket)
            assert driver.command("showcase_navbar", mode="few_items")["ok"]
            assert driver.command("activate_navbar_tab", id="stats")["ok"]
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
            assert driver.command("close_arrange_page")["ok"]
            assert driver.command("close_settings_page")["ok"]
            driver.screenshot(root / "time.png")

            # Today occupies the left half in landscape. Its totals must stay put
            # while the goal label changes from pages to minutes in the same view.
            with Image.open(root / "pages.png") as before, Image.open(root / "time.png") as after:
                diff = ImageChops.difference(before.convert("L"), after.convert("L"))
                w, h = diff.size
                panel = w if width < height else w / 2
                y = h * (0.275 if width < height else 0.32)
                assert not diff.crop((0, 0.16 * h, panel, y - 0.04 * h)).getbbox()
                assert diff.crop((panel / 2, y - 0.04 * h, panel, y + 0.04 * h)).getbbox()
        finally:
            stop(process)
