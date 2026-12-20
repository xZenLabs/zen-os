# SPDX-License-Identifier: AGPL-3.0-only
# Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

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
RESET = "ZenOS settings could not be read and were reset"
SAFE_MODE = "ZenOS is in safe mode."
TURNED_OFF = "KOReader crashed multiple times."
NOTICES = (FAILED, RESET, SAFE_MODE, TURNED_OFF)
# Stands in for a native crash: the process dies after ZenOS's init, before the UI loop's first frame.
KILL_BEFORE_FIRST_FRAME = """
require("ui/uimanager").run = function()
    local ffi = require("ffi")
    require("ffi/posix_h")
    ffi.C.kill(ffi.C.getpid(), 9)
end
"""

# A patch whose hook throws from the first paint once a file browser or reader is up: a start in a
# book loads it, and the plugins, inside a pass of the running UI loop.
THROW_IN_FIRST_PAINT = """
local UIManager = require("ui/uimanager")
local repaint = UIManager._repaint
UIManager._repaint = function(...)
    for _i, name in ipairs({ "apps/reader/readerui", "apps/filemanager/filemanager" }) do
        local ui = package.loaded[name]
        if type(ui) == "table" and ui.instance then error("planted crash") end
    end
    return repaint(...)
end
"""

def _crash_starts(runtime: Path, ko_home: Path, socket_path: Path, library: Path, counts: range,
                  initialize: bool = True) -> None:
    for count in counts:
        socket_path.unlink(missing_ok=True)
        process = launch(runtime, ko_home, socket_path, library, initialize_settings=initialize and count == 1)
        assert process.wait(timeout=60) not in (0, 85), count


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
    # Notices have a single OK button along their bottom edge; a tap inside the text keeps them open.
    window = driver.visible_ui()["ui"]["windows"][0]
    driver.command("screen_tap", x=window["x"] + window["width"] // 2, y=window["y"] + window["height"] - 20)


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
        with (root / "boot.log").open("w", encoding="utf-8") as log:
            process = launch(runtime, ko_home, socket_path, root / "library", log=log)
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
        # Each failure is logged once, with the traceback that says where it broke.
        boot_log = (root / "boot.log").read_text(encoding="utf-8", errors="replace")
        failures = boot_log.split("Feature failed")[1:]
        assert len(failures) == 2, failures
        assert all("planted failure" in failure and "stack traceback" in failure for failure in failures), failures


def test_damaged_config_boots_on_defaults_with_a_notice_and_leaves_user_settings_alone() -> None:
    runtime = Path(os.environ["KOREADER_DIR"])
    with tempfile.TemporaryDirectory(prefix="zen-recovery-config-") as temporary:
        root = Path(temporary)
        ko_home, socket_path, library = root / "home", root / "driver.sock", root / "library"
        stage_epub_library(library)
        settings = ko_home / "settings" / "ZenOS"
        settings.mkdir(parents=True)
        # What the first-run steps would overwrite on a fresh install: the sort order and both backups.
        ko_home.joinpath("settings.reader.lua").write_text(
            "return { home_dir = " + repr(str(library.resolve())) + ', collate = "title", '
            'footer = { all_at_once = true }, screensaver_message = "current" }\n', encoding="utf-8")
        settings.joinpath("screensaver.lua").write_text(
            'return { version = 1, settings = {}, active_preset = "backup", '
            'presets = { backup = { name = "backup", screensaver_message = "seeded backup" } } }\n',
            encoding="utf-8")
        settings.joinpath("reader.lua").write_text(
            'return { version = 1, settings = {}, presets = { ["Backup of Original"] = '
            '{ name = "Backup of Original", builtin = true, footer = { seeded_footer = true } } } }\n',
            encoding="utf-8")
        settings.joinpath("config.lua").write_text("return { navbar = ", encoding="utf-8")

        process = launch(runtime, ko_home, socket_path, library, initialize_settings=False)
        try:
            wait_for_socket(socket_path)
            driver = ZenDriver(socket_path)
            shown = _wait_notices(driver, 1)
            _settle(driver)
            shown = _notices(driver)
            assert len(shown) == 1 and RESET in shown[0] and "config.lua.broken-" in shown[0], shown
            meta = driver.command("zen_config", path=["_meta"])["value"]
            assert meta["quickstart_shown_for_version"] != False and meta["quickstart_completed"] is True
            assert driver.command("quickstart", action="page", title="")["error"] == "quickstart not open"
        finally:
            stop(process)

        assert [path.name for path in settings.glob("config.lua.broken-*")] != []
        assert next(settings.glob("config.lua.broken-*")).read_text(encoding="utf-8") == "return { navbar = "
        assert "return {" in settings.joinpath("config.lua").read_text(encoding="utf-8")
        assert "seeded backup" in settings.joinpath("screensaver.lua").read_text(encoding="utf-8")
        assert "seeded_footer" in settings.joinpath("reader.lua").read_text(encoding="utf-8")
        assert '["collate"] = "title"' in ko_home.joinpath("settings.reader.lua").read_text(encoding="utf-8")


def test_a_restart_before_the_first_frame_does_not_count_as_a_crash() -> None:
    runtime = Path(os.environ["KOREADER_DIR"])
    with tempfile.TemporaryDirectory(prefix="zen-recovery-restart-") as temporary:
        root = Path(temporary)
        ko_home, socket_path, library = root / "home", root / "driver.sock", root / "library"
        library.mkdir()
        patch = ko_home / "patches" / "2-zen-recovery-restart-at-once.lua"
        patch.parent.mkdir(parents=True)
        # Queued before ZenOS's init, so it runs ahead of the tick that would clear the marker.
        patch.write_text('local UIManager = require("ui/uimanager")\n'
                         'UIManager:nextTick(function() UIManager:restartKOReader() end)\n', encoding="utf-8")
        with (root / "boot.log").open("w", encoding="utf-8") as log:
            process = launch(runtime, ko_home, socket_path, library, log=log)
        assert process.wait(timeout=60) == 85
        assert "ZenOS: [modules/onboarding/flow] current_ver=" in (root / "boot.log").read_text(encoding="utf-8", errors="replace")
        assert not ko_home.joinpath("settings", "ZenOS", "unfinished_boots").exists()


def test_three_crashed_starts_start_in_safe_mode_and_a_finished_start_leaves_it() -> None:
    runtime = Path(os.environ["KOREADER_DIR"])
    with tempfile.TemporaryDirectory(prefix="zen-recovery-safe-") as temporary:
        root = Path(temporary)
        ko_home, socket_path, library = root / "home", root / "driver.sock", root / "library"
        stage_epub_library(library)
        marker = ko_home / "settings" / "ZenOS" / "unfinished_boots"
        kill = ko_home / "patches" / "2-zen-recovery-kill-before-first-frame.lua"
        kill.parent.mkdir(parents=True)
        kill.write_text(KILL_BEFORE_FIRST_FRAME, encoding="utf-8")
        # Controls carries the Zen Settings button and Lockdown hides the panel, so only safe mode puts the menu
        # tab back.
        config = ("return { updater = { update_auto_check = false }, "
                  "features = { quick_settings = true, lockdown_mode = true }, "
                  "lockdown = { disable_settings_panel = true }, "
                  "quick_settings = { show_buttons = { zen_settings = true } } }\n")

        for count in (1, 2, 3):
            socket_path.unlink(missing_ok=True)
            process = launch(runtime, ko_home, socket_path, library, zen_config_source=config,
                             initialize_settings=count == 1)
            assert process.wait(timeout=60) == -9
            assert marker.read_text(encoding="utf-8") == f"{count}\n"

        kill.unlink()

        def boot() -> tuple[object, ZenDriver]:
            socket_path.unlink(missing_ok=True)
            process = launch(runtime, ko_home, socket_path, library, initialize_settings=False)
            wait_for_socket(socket_path)
            return process, ZenDriver(socket_path)

        process, driver = boot()
        try:
            shown = _wait_notices(driver, 1)
            _settle(driver)
            shown = _notices(driver)
            assert len(shown) == 1 and SAFE_MODE in shown[0], shown
            _dismiss(driver)
            tabs = driver.command("menu_tab_layout")["tabs"]
            assert "zen_ui" in tabs and "app_launcher" not in tabs, tabs
            assert driver.command("open_settings_page")["ok"] is True
            assert driver.command("settings_page_state")["ok"] is True
            assert not marker.exists()
        finally:
            stop(process)
        assert not marker.exists()

        process, driver = boot()
        try:
            _settle(driver)
            assert _notices(driver) == []
            tabs = driver.command("menu_tab_layout")["tabs"]
            assert "zen_ui" not in tabs and "app_launcher" in tabs, tabs
        finally:
            stop(process)
        assert not marker.exists()


@pytest.mark.parametrize("in_book", [False, True])
def test_a_patch_that_keeps_crashing_the_start_is_turned_off_and_named(in_book: bool) -> None:
    runtime = Path(os.environ["KOREADER_DIR"])
    with tempfile.TemporaryDirectory(prefix="zen-recovery-culprit-") as temporary:
        root = Path(temporary)
        ko_home, socket_path, library = root / "home", root / "driver.sock", root / "library"
        books = stage_epub_library(library)
        if in_book:
            # KOReader opens the last book inside the running UI loop, then loads the plugins.
            settings = ko_home / "settings" / "ZenOS"
            settings.mkdir(parents=True)
            settings.joinpath("config.lua").write_text("return { updater = { update_auto_check = false } }\n",
                                                        encoding="utf-8")
            book = str(next(iter(books.values())).resolve())
            ko_home.joinpath("settings.reader.lua").write_text(
                f"return {{ home_dir = {str(library.resolve())!r}, start_with = \"last\", lastfile = {book!r} }}\n",
                encoding="utf-8")
        marker = ko_home / "settings" / "ZenOS" / "unfinished_boots"
        turned_off = ko_home / "settings" / "ZenOS" / "crash_turned_off"
        patch = ko_home / "patches" / "2-zen-recovery-throws.lua"
        patch.parent.mkdir(parents=True)
        patch.write_text(THROW_IN_FIRST_PAINT, encoding="utf-8")

        _crash_starts(runtime, ko_home, socket_path, library, range(1, 4), initialize=not in_book)
        assert marker.read_text(encoding="utf-8") == f"3\npatch {patch.name}\n"
        # The guard ZenOS wrote on the first start turns it off on the fourth, before it loads.
        socket_path.unlink(missing_ok=True)
        process = launch(runtime, ko_home, socket_path, library, initialize_settings=False)
        try:
            wait_for_socket(socket_path)
            driver = ZenDriver(socket_path)
            _wait_notices(driver, 1)
            _settle(driver)
            shown = _notices(driver)
            assert len(shown) == 1 and TURNED_OFF in shown[0] and patch.name in shown[0], shown
            assert not patch.exists() and patch.with_name(patch.name + ".disabled").exists()
            assert not marker.exists() and not turned_off.exists()
            if in_book:
                assert driver.command("reader_state")["reader"]["file"] == book
        finally:
            stop(process)


def test_a_crashing_safe_start_turns_off_all_third_party_code_and_lists_it() -> None:
    runtime = Path(os.environ["KOREADER_DIR"])
    with tempfile.TemporaryDirectory(prefix="zen-recovery-all-") as temporary:
        root = Path(temporary)
        ko_home, socket_path, library = root / "home", root / "driver.sock", root / "library"
        stage_epub_library(library)
        marker = ko_home / "settings" / "ZenOS" / "unfinished_boots"
        kill = ko_home / "patches" / "2-zen-recovery-kill-before-first-frame.lua"
        kill.parent.mkdir(parents=True)
        kill.write_text(KILL_BEFORE_FIRST_FRAME, encoding="utf-8")

        # A native crash names nothing: three starts, then the safe start, all die.
        _crash_starts(runtime, ko_home, socket_path, library, range(1, 5))
        assert marker.read_text(encoding="utf-8") == "4\n"
        socket_path.unlink(missing_ok=True)
        process = launch(runtime, ko_home, socket_path, library, initialize_settings=False)
        try:
            wait_for_socket(socket_path)
            driver = ZenDriver(socket_path)
            assert driver.plugin_loaded("zenos")
            _wait_notices(driver, 1)
            _settle(driver)
            shown = _notices(driver)
            assert len(shown) == 1 and TURNED_OFF in shown[0] and kill.name in shown[0], shown
            assert not kill.exists() and kill.with_name(kill.name + ".disabled").exists()
        finally:
            stop(process)


# A patch that dies natively while its own file runs, before any plugin loads.
KILL_WHILE_LOADING = """
local ffi = require("ffi")
require("ffi/posix_h")
ffi.C.kill(ffi.C.getpid(), 9)
"""


def test_a_patch_that_crashes_while_it_loads_is_counted_turned_off_and_named() -> None:
    runtime = Path(os.environ["KOREADER_DIR"])
    with tempfile.TemporaryDirectory(prefix="zen-recovery-loading-") as temporary:
        root = Path(temporary)
        ko_home, socket_path, library = root / "home", root / "driver.sock", root / "library"
        stage_epub_library(library)
        marker = ko_home / "settings" / "ZenOS" / "unfinished_boots"
        guard = ko_home / "patches" / "1-!zenos-crash-guard.lua"

        # A normal start writes the guard patch.
        process = launch(runtime, ko_home, socket_path, library)
        try:
            wait_for_socket(socket_path)
        finally:
            stop(process)
        assert guard.exists()
        marker.unlink(missing_ok=True)

        patch = ko_home / "patches" / "2-zen-recovery-kill-while-loading.lua"
        patch.write_text(KILL_WHILE_LOADING, encoding="utf-8")
        _crash_starts(runtime, ko_home, socket_path, library, range(1, 4), initialize=False)
        assert marker.read_text(encoding="utf-8") == f"3\npatch {patch.name}\n"

        socket_path.unlink(missing_ok=True)
        process = launch(runtime, ko_home, socket_path, library, initialize_settings=False)
        try:
            wait_for_socket(socket_path)
            driver = ZenDriver(socket_path)
            _wait_notices(driver, 1)
            _settle(driver)
            shown = _notices(driver)
            assert len(shown) == 1 and TURNED_OFF in shown[0] and patch.name in shown[0], shown
            assert not patch.exists() and patch.with_name(patch.name + ".disabled").exists()
            assert not marker.exists()
        finally:
            stop(process)
