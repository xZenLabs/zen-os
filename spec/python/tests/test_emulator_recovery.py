"""What ZenOS does when start-up goes wrong: failed features, a damaged config, a crash loop."""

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

FAILED = "These ZenOS features failed to start"
NOTICES = (FAILED,)


def _notices(driver: ZenDriver) -> list[str]:
    windows = driver.visible_ui()["ui"]["windows"]
    return [window["text"] for window in windows
            if any(notice in str(window.get("text", "")) for notice in NOTICES)]


def _wait_notices(driver: ZenDriver, count: int, timeout: float = 15) -> list[str]:
    deadline = time.monotonic() + timeout
    shown = _notices(driver)
    while len(shown) < count and time.monotonic() < deadline:
        time.sleep(0.2)
        shown = _notices(driver)
    return shown


def _settle(driver: ZenDriver) -> None:
    # A few UI ticks: anything scheduled at boot has shown by then.
    for _attempt in range(5):
        driver.command("visible_ui")
        time.sleep(0.2)


def _dismiss(driver: ZenDriver) -> None:
    window = driver.visible_ui()["ui"]["windows"][0]
    driver.command("screen_tap", x=window["x"] + window["width"] // 2, y=window["y"] + window["height"] // 2)


def test_normal_boot_shows_no_recovery_notice() -> None:
    runtime = Path(os.environ["KOREADER_DIR"])
    with tempfile.TemporaryDirectory(prefix="zen-recovery-normal-") as temporary:
        root = Path(temporary)
        ko_home, socket_path = root / "home", root / "driver.sock"
        stage_epub_library(root / "library")
        with (root / "boot.log").open("w", encoding="utf-8") as log:
            process = launch(runtime, ko_home, socket_path, root / "library", log=log)
        try:
            wait_for_socket(socket_path)
            driver = ZenDriver(socket_path)
            assert driver.plugin_loaded("zenos")
            _settle(driver)
            assert _notices(driver) == []
        finally:
            stop(process)
        boot_log = (root / "boot.log").read_text(encoding="utf-8", errors="replace")
        assert "Feature failed" not in boot_log and "Feature condition failed" not in boot_log


def test_failed_features_show_one_notice_at_boot_and_one_when_the_reader_loads() -> None:
    runtime = Path(os.environ["KOREADER_DIR"])
    with tempfile.TemporaryDirectory(prefix="zen-recovery-failed-") as temporary:
        root = Path(temporary)
        ko_home, socket_path = root / "home", root / "driver.sock"
        books = stage_epub_library(root / "library")
        patches = ko_home / "patches"
        patches.mkdir(parents=True)
        # One boot row and one row that waits for ReaderUI, both throwing from apply.
        patches.joinpath("2-zen-recovery-failing-features.lua").write_text(
            'for _i, name in ipairs({ "modules/library/disable_modal_drag", "modules/reader/bar_refresh" }) do\n'
            '    package.preload[name] = function()\n'
            '        return { apply = function() error("planted failure") end }\n'
            '    end\n'
            'end\n',
            encoding="utf-8",
        )
        process = launch(runtime, ko_home, socket_path, root / "library")
        try:
            wait_for_socket(socket_path)
            driver = ZenDriver(socket_path)
            shown = _wait_notices(driver, 1)
            _settle(driver)
            shown = _notices(driver)
            assert len(shown) == 1, shown
            assert "disable_modal_drag" in shown[0] and "reader_bar_refresh" not in shown[0]
            _dismiss(driver)
            assert _notices(driver) == []

            assert driver.open_book(books["trees123456789011"])["ok"] is True
            shown = _wait_notices(driver, 1)
            _settle(driver)
            shown = _notices(driver)
            assert len(shown) == 1, shown
            assert "reader_bar_refresh" in shown[0] and "disable_modal_drag" not in shown[0]
        finally:
            stop(process)
