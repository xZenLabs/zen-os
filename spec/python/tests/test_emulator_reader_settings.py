# SPDX-License-Identifier: AGPL-3.0-only
# Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

import json
import os
import tempfile
from pathlib import Path

import pytest

from zen_driver import ZenDriver, launch, stop, wait_for_socket
from test_emulator_reader_tools import _write_reader_epub, _wait_command

pytestmark = pytest.mark.skipif(
    os.environ.get("ZEN_UI_RUN_EMULATOR") != "1", reason="requires real KOReader emulator"
)


@pytest.mark.parametrize("custom_icons", [False, True])
def test_reader_and_launcher_add_buttons_share_the_active_plus_icon(custom_icons):
    runtime = Path(os.environ["KOREADER_DIR"])
    with tempfile.TemporaryDirectory(prefix="zen-reader-add-", dir="/tmp") as temporary:
        root = Path(temporary)
        home, library = root / "home", root / "library"
        home.mkdir()
        library.mkdir()
        _write_reader_epub(library / "reader.epub")
        pack = home / "icons" / "zen" / "add"
        pack.mkdir(parents=True)
        (pack / "pack.json").write_text(json.dumps({"schema_version": 1, "id": "add", "name": "Add"}))
        (pack / "plus.svg").write_text(
            '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24">'
            '<path d="M3 12h18M12 3v18" stroke="#000" stroke-width="4"/></svg>'
        )
        settings = home / "settings" / "ZenOS"
        settings.mkdir(parents=True)
        (settings / "app_launcher.lua").write_text(
            'return {entries={{id="test",type="action",label="Test",action={}}}}\n'
        )
        config = ('return {features={custom_icons_enabled=' + str(custom_icons).lower()
                  + '},custom_icons={active_pack="add"},'
                  'reader_controls={buttons_initialized=true,annotations_merged=true,contrast_split=true,'
                  'entries={{id="reader_font",type="reader_control",control="font",label="Font",'
                  'icon="appbar.textsize"}}}}')
        socket = root / "driver.sock"
        process = launch(runtime, home, socket, library, zen_config_source=config)
        try:
            wait_for_socket(socket)
            driver = ZenDriver(socket)
            assert driver.command("open_settings_page")["ok"]
            icons = []
            for path in [("reader", "navigation", "reader_controls"), ("interface", "launcher", "buttons")]:
                while "reader" not in driver.command("settings_page_state")["settings"]["ids"]:
                    assert driver.command("settings_page_back")["ok"]
                driver.select(*path)
                reader_buttons = {"reader_vocabulary", "reader_page_browser", "reader_koreader_menu"}
                if path[0] == "reader":
                    assert {"reader_font", *reader_buttons}.issubset(
                        driver.command("arrange_page_state")["arrange"]["ids"]
                    )
                icon = driver.command("arrange_page_state")["arrange"]["action_icon"]
                icons.append(icon)
                if custom_icons:
                    assert Path(icon).resolve() == (pack / "plus.svg").resolve()
                else:
                    assert icon.endswith("/plugins/zenos.koplugin/icons/plus.svg")
                assert driver.command("arrange_page_action")["ok"]
                ids = driver.command("arrange_page_state")["arrange"]["ids"]
                assert {"action", "control", "plugin_menu", "koreader_menu"}.issubset(ids)
                if path[0] == "reader":
                    assert reader_buttons.isdisjoint(ids)
                assert driver.command("arrange_page_back")["ok"]
                assert driver.command("arrange_page_back")["ok"]
            assert icons[0] == icons[1]
        finally:
            stop(process)


@pytest.mark.parametrize("configured", [False, True])
def test_reader_settings_hierarchy_icons_and_bottom_swipe(configured):
    runtime = Path(os.environ["KOREADER_DIR"])
    with tempfile.TemporaryDirectory(prefix="zen-reader-settings-", dir="/tmp") as temporary:
        root = Path(temporary)
        home, library = root / "home", root / "library"
        home.mkdir()
        library.mkdir()
        book = library / "reader.epub"
        _write_reader_epub(book)
        socket = root / "driver.sock"
        config = """return {
            reader_bottom_swipe = { entries = {{ id = 'swipe_1', type = 'quick_setting',
                label = 'Settings', quick_setting_id = 'zen_settings' }}, next_id = 1 },
        }""" if configured else None
        process = launch(runtime, home, socket, library, zen_config_source=config)
        try:
            wait_for_socket(socket)
            driver = ZenDriver(socket)
            assert driver.open_book(book)["ok"]
            _wait_command(driver, "reader_state", lambda result: result.get("reader", {}).get("open"))

            def state():
                return driver.command("settings_page_state")["settings"]

            def open_reader():
                assert driver.command("open_settings_page")["ok"]
                while "reader" not in state()["ids"]:
                    assert driver.command("settings_page_back")["ok"]
                driver.select("reader")

            def open_navigation():
                open_reader()
                driver.select("navigation")

            open_reader()
            assert state()["ids"] == ["appearance", "highlight", "lookup", "navigation", "footnotes", "annotation_viewer", "end_book"]
            assert [item.get("icon_glyph") for item in state()["items"]] == [
                "\uead7", "\ueaec", "\uea48", "\ue7be", None, None, "\ue7c0",
            ]
            driver.select("navigation")
            assert state()["ids"] == ["bottom_swipe", "page_browser", "reader_controls", "chapter_counts", "restore_library_view"]
            assert [item.get("icon_glyph") for item in state()["items"]] == [
                "\uee3e", "\uec6b", "\ue7bd", None, "\ue76e",
            ]
            driver.select("reader_controls")
            assert driver.command("arrange_page_state")["arrange"]["has_action"]
            assert driver.command("arrange_page_back")["ok"]
            assert "reader_controls" in state()["ids"]
            assert driver.command("settings_page_back")["ok"]
            driver.select("appearance")
            assert state()["ids"] == ["reader_top_status_bar", "bottom_status_bar", "reader_status_bar_margins", "reader_themes", "reader_flash_cbz",
                                      "reader_light_slider"]
            driver.screenshot(Path(__file__).resolve().parents[2] / ".artifacts/reader-appearance.png")
            driver.select("bottom_status_bar", "status_bar_items", "chapter_time_format", "chapter_time_format")
            assert state()["ids"] == ["chapter_time_format:" + key for key in ("full", "compact", "number", "koreader")]
            assert all(item["radio"] for item in state()["items"])
            assert driver.command("close_settings_page")["ok"]
            open_navigation()
            driver.select("bottom_swipe")
            assert state()["ids"] == ["koreader", "reader_controls", "page_browser", "none", "custom"]
            assert all(item["radio"] for item in state()["items"])
            driver.select("none")
            assert [item["checked"] for item in state()["items"]] == [False, False, False, True, False]
            assert driver.command("close_settings_page")["ok"]
            assert not driver.command("activate_reader_control", name="page_browser")["activated"]
            open_navigation()
            driver.select("bottom_swipe")
            driver.select("reader_controls")
            assert [item["checked"] for item in state()["items"]] == [False, True, False, False, False]
            assert driver.command("close_settings_page")["ok"]
            assert driver.command("activate_reader_control", name="page_browser")["activated"]
            controls = _wait_command(driver, "reader_controls", lambda result: result.get("menu_open"))
            assert controls["active_tab"] == "reader_controls"
            assert controls["menu_bottom"] == controls["screen_height"]
            driver.command("reader_controls", action="close")
            open_navigation()
            driver.select("bottom_swipe")
            driver.select("none")
            swipe_title = state()["title"]
            assert driver.command("settings_page_select", id="custom", control=not configured)["ok"]
            assert state()["title"] == swipe_title
            assert driver.command("zen_settings_stack_state")["arrange_count"] == 0
            assert state()["ids"] == ["action", "control", "plugin_menu", "koreader_menu"]
            driver.select("action")
            assert state()["title"] == swipe_title
            assert state()["ids"] == ["action", "delete"]
            assert driver.command("settings_page_back")["ok"]
            assert state()["ids"] == ["action", "control", "plugin_menu", "koreader_menu"]
            assert driver.command("settings_page_back")["ok"]
            assert state()["title"] == swipe_title
            assert state()["ids"] == ["koreader", "reader_controls", "page_browser", "none", "custom"]
            assert [item["checked"] for item in state()["items"]] == [False, False, False, True, False]
            assert driver.command("close_settings_page")["ok"]
            assert not driver.command("activate_reader_control", name="page_browser")["activated"]
            open_navigation()
            driver.select("bottom_swipe")
            assert driver.command("settings_page_select", id="custom", control=True)["ok"]
            driver.select("action")
            driver.select("action")
            for label in ("Reader", "Page browser"):
                assert driver.command("settings_page_select", label=label)["ok"]
            for _level in range(4):
                assert driver.command("settings_page_back")["ok"]
            assert state()["ids"] == ["koreader", "reader_controls", "page_browser", "none", "custom"]
            assert [item["checked"] for item in state()["items"]] == [False, False, False, False, True]
            assert driver.command("close_settings_page")["ok"]
            assert driver.command("activate_reader_control", name="page_browser")["activated"]
            browser = _wait_command(driver, "page_browser_state",
                                    lambda result: result.get("page_browser", {}).get("layout") == "carousel")
            assert browser["page_browser"]["header_icons"] == [
                "more_vertical.svg", "view_carousel_outline.svg", "font.svg", "bookmark_outline.svg",
                "lookup_highlight.svg", "toc.svg", "close.svg",
            ]
        finally:
            stop(process)
