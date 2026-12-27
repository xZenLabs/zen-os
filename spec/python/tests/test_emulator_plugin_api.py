# SPDX-License-Identifier: AGPL-3.0-only
# Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

"""The documented example plugin (docs/examples) on every surface of the plugin API."""

import os
import shutil
import tempfile
import time
from contextlib import contextmanager
from pathlib import Path

import pytest

from test_emulator_reader_tools import _wait_command, _write_reader_epub
from zen_driver import ZenDriver, launch, stop, wait_for_socket

pytestmark = pytest.mark.skipif(
    os.environ.get("ZEN_UI_RUN_EMULATOR") != "1", reason="requires real KOReader emulator"
)

ROOT = Path(__file__).resolve().parents[3]
ARTIFACTS = ROOT / "spec" / ".artifacts" / "plugin-api"
EXAMPLE = ROOT / "docs" / "examples" / "focustimer.koplugin"
TOGGLE, EXTEND = "action:focustimer.toggle", "action:focustimer.extend"

CARD, LEFT = "home:focustimer.card", "status:focustimer.left"

CONFIG = f"""return {{
  updater = {{ update_auto_check = false }},
  features = {{ quick_settings = true, app_launcher = true, navbar = true, reader_controls = true }},
  quick_settings = {{
    button_order = {{ 'night', '{TOGGLE}', '{EXTEND}', 'action:gone.button' }},
    show_buttons = {{ night = true, ['{TOGGLE}'] = true, ['{EXTEND}'] = true, ['action:gone.button'] = true }},
  }},
  navbar = {{
    show_labels = true, next_custom_id = 1,
    tab_order = {{ 'books', 'home', 'ct_1' }},
    show_tabs = {{ books = true, home = true, ct_1 = true }},
    custom_tabs = {{ {{ id = 'ct_1', type = 'quick_setting', label = 'Focus', label_auto = false,
      quick_setting_id = '{TOGGLE}' }} }},
  }},
  status_bar = {{ right_order = {{ '{LEFT}', 'battery' }} }},
  reader_controls = {{ entries = {{
    {{ id = 'app_1', type = 'quick_setting', label = 'Old name', label_auto = true, quick_setting_id = '{TOGGLE}' }},
    {{ id = 'app_2', type = 'quick_setting', label = 'More', label_auto = false, quick_setting_id = '{EXTEND}' }},
    {{ id = 'app_3', type = 'quick_setting', label = 'Gone', quick_setting_id = 'action:gone.button' }},
  }}, next_id = 3 }},
  page_browser = {{
    tab_order = {{ 'browser', '{TOGGLE}', '{EXTEND}', 'action:gone.button', 'toc' }},
    tabs = {{ ['{TOGGLE}'] = true, ['{EXTEND}'] = true, ['action:gone.button'] = true }},
  }},
}}
"""

LAUNCHER = f"""return {{ next_id = 3, entries = {{
  {{ id = 'app_1', type = 'quick_setting', label = 'Old name', label_auto = true, quick_setting_id = '{TOGGLE}' }},
  {{ id = 'app_2', type = 'quick_setting', label = 'More time', label_auto = false, quick_setting_id = '{EXTEND}' }},
  {{ id = 'app_3', type = 'quick_setting', label = 'Gone', quick_setting_id = 'action:gone.button' }},
}} }}
"""

HOME = f"""return {{ version = 1, presets = {{}}, settings = {{
  show_status_bar = true,
  rows = {{ capacity_units = 10, layout_schema_version = 2, order = {{ 'strip', '{CARD}' }},
    enabled = {{ strip = true, ['{CARD}'] = true }} }},
  modules = {{ strip = {{ count = 4, interactive = true, controls = {{
    enabled = true, order = {{ 'recent', 'ct_1' }}, show_buttons = {{ recent = true, ct_1 = true }},
    labels = {{}}, next_custom_id = 1,
    custom_buttons = {{ {{ id = 'ct_1', type = 'quick_setting', label = 'Focus', quick_setting_id = '{TOGGLE}' }} }},
  }} }} }},
}} }}
"""


@contextmanager
def _emulator():
    with tempfile.TemporaryDirectory(prefix="zen-plugin-api-") as temporary:
        root = Path(temporary)
        home, library = root / "home", root / "library"
        library.mkdir()
        book = library / "book.epub"
        _write_reader_epub(book)
        shutil.copytree(EXAMPLE, home / "plugins" / EXAMPLE.name)
        settings = home / "settings" / "ZenOS"
        settings.mkdir(parents=True)
        (settings / "app_launcher.lua").write_text(LAUNCHER, encoding="utf-8")
        (settings / "home.lua").write_text(HOME, encoding="utf-8")
        ARTIFACTS.mkdir(parents=True, exist_ok=True)
        with open(ARTIFACTS / "koreader.log", "w") as log:
            process = launch(Path(os.environ["KOREADER_DIR"]), home, root / "driver.sock", library,
                             zen_config_source=CONFIG, log=log)
            try:
                wait_for_socket(root / "driver.sock")
                driver = ZenDriver(root / "driver.sock")
                assert driver.plugin_loaded("focustimer")
                yield driver, book
            finally:
                stop(process)
        assert "Plugin item failed" not in (ARTIFACTS / "koreader.log").read_text(errors="replace")


def _shot(driver: ZenDriver, name: str) -> None:
    driver.screenshot(ARTIFACTS / f"{name}.png", golden=False)


def _wait_control(driver: ZenDriver, active: bool) -> None:
    _wait_command(driver, "menu_tab_layout", lambda r: r["button_active"][TOGGLE] is active, tab_id="quicksettings")


def test_plugin_items_in_the_library() -> None:
    with _emulator() as (driver, _book):
        layout = driver.command("menu_tab_layout", tab_id="quicksettings")
        assert layout["button_ids"] == ["night", TOGGLE, EXTEND]
        assert layout["button_active"][TOGGLE] is False
        driver.command("menu_tab_layout", button_id=TOGGLE)
        _wait_control(driver, True)
        _shot(driver, "controls-on")

        driver.command("menu_tab_layout", tab_id="app_launcher")
        _shot(driver, "launcher-on")
        assert driver.command("activate_launcher_entry", index=1)["ok"]
        _shot(driver, "launcher-off")
        _wait_control(driver, False)
        driver.command("menu_tab_layout", close=True)

        driver.command("show_home")
        home = _wait_command(driver, "home_state", lambda r: r["home"]["active"])["home"]
        assert home["strip_control_count"] == 2
        assert "Focus timer is off" in home["visible_texts"]
        assert driver.command("activate_home_target", key="strip-control:ct_1")["ok"]
        _wait_command(driver, "home_state", lambda r: "25 minutes left" in r["home"]["visible_texts"])
        _shot(driver, "home-on")
        assert driver.command("activate_navbar_tab", id="ct_1")["ok"]
        state = _wait_command(driver, "home_state", lambda r: "Focus timer is off" in r["home"]["visible_texts"])
        assert state["home"]["active_tab_id"] == "home"
        _shot(driver, "home-off")


def _tap_browser_tab(driver: ZenDriver, index: int) -> None:
    state = driver.command("page_browser_state")["page_browser"]
    tabs, count = state["header_tabs"], len(state["header_icons"]) - 2
    assert driver.command("send_gesture", ges="tap", x=tabs["x"] + tabs["w"] * (index + 0.5) / count,
                          y=tabs["y"] + tabs["h"] / 2)["ok"]


def test_plugin_items_in_the_reader() -> None:
    with _emulator() as (driver, book):
        assert driver.open_book(book)["ok"]
        _wait_command(driver, "reader_state", lambda r: r.get("reader", {}).get("open"))
        driver.command("reader_controls", action="open")
        before = driver.command("reader_controls", action="paint")
        _shot(driver, "reader-controls-off")
        ids = [entry["id"] for entry in before["header"]]
        assert ids[-2:] == ["app_1", "app_2"]
        _wait_command(driver, "reader_controls", lambda r: not r.get("locked"))
        driver.command("reader_controls", action="choose", id="app_1", tap=True)
        # The dimmed "add 5 minutes" next to it became available, and the open section stayed.
        after = _wait_command(driver, "reader_controls", lambda r: r["icons"], action="paint")
        assert after["bounds"].keys() == before["bounds"].keys()
        time.sleep(0.3)
        _shot(driver, "reader-controls-on")
        driver.command("reader_controls", action="close")
        assert driver.command("activate_reader_control", name="page_browser")["activated"]
        state = driver.command("page_browser_state")["page_browser"]
        assert state["active_tab"] == "browser"
        assert "25m" in str(state["status_bar"]["values"])
        _shot(driver, "page-browser-on")
        _tap_browser_tab(driver, 1)
        time.sleep(0.3)
        _shot(driver, "page-browser-off")
        state = driver.command("page_browser_state")["page_browser"]
        assert state["active_tab"] == "browser"
        assert "25m" not in str(state["status_bar"]["values"])
