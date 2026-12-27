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
EXAMPLE = ROOT / "docs" / "examples" / "exampletimer.koplugin"
TOGGLE, EXTEND = "action:exampletimer.toggle", "action:exampletimer.extend"

SETTINGS, CLOCK = "panel:exampletimer.settings", "panel:exampletimer.clock"
CARD, LEFT = "home:exampletimer.card", "status:exampletimer.left"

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
    custom_tabs = {{ {{ id = 'ct_1', type = 'quick_setting', label = 'Timer', label_auto = false,
      quick_setting_id = '{TOGGLE}' }} }},
  }},
  status_bar = {{ right_order = {{ '{LEFT}', 'battery' }} }},
  reader_controls = {{ buttons_initialized = true, annotations_merged = true, contrast_split = true,
    menu_buttons_added = true, book_switcher_added = true, book_info_actions = true, entries = {{
    {{ id = 'reader_book_info', type = 'reader_control', control = 'book_info' }},
    {{ id = 'reader_font', type = 'reader_control', control = 'font' }},
    {{ id = 'app_1', type = 'quick_setting', label = 'Old name', label_auto = true, quick_setting_id = '{TOGGLE}' }},
    {{ id = 'app_2', type = 'quick_setting', label = 'More', label_auto = false, quick_setting_id = '{EXTEND}' }},
    {{ id = 'app_3', type = 'quick_setting', label = 'Gone', quick_setting_id = 'panel:gone.panel' }},
    {{ id = 'app_4', type = 'quick_setting', label = 'Settings', label_auto = true, quick_setting_id = '{SETTINGS}' }},
    {{ id = 'app_5', type = 'quick_setting', label = 'Clock', label_auto = true, quick_setting_id = '{CLOCK}' }},
  }}, next_id = 5 }},
  page_browser = {{
    tab_order = {{ 'browser', '{TOGGLE}', '{EXTEND}', 'action:gone.button', '{SETTINGS}', '{CLOCK}', 'toc' }},
    tabs = {{ ['{TOGGLE}'] = true, ['{EXTEND}'] = true, ['action:gone.button'] = true, ['{SETTINGS}'] = true,
      ['{CLOCK}'] = true, highlights = false }},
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
    custom_buttons = {{ {{ id = 'ct_1', type = 'quick_setting', label = 'Timer', quick_setting_id = '{TOGGLE}' }} }},
  }} }} }},
}} }}
"""


# Fails wherever it can.
BROKEN = """local WidgetContainer = require("ui/widget/container/widgetcontainer")
local Broken = WidgetContainer:extend{ name = "broken" }
function Broken:init()
    local zen = rawget(_G, "__ZENOS_API").forPlugin(self)
    local surfaces = { "reader_controls", "page_browser" }
    local function fail() error("broken on purpose") end
    zen.registerAction{ id = "button", label = "Broken", surfaces = surfaces, callback = fail }
    zen.registerPanel{ id = "rows", label = "Broken rows", surfaces = surfaces, rows = fail }
    zen.registerPanel{ id = "paint", label = "Broken paint", surfaces = surfaces, build = function(ctx)
        local widget = WidgetContainer:new{ dimen = require("ui/geometry"):new{ w = ctx.width, h = 40 } }
        widget.paintTo = fail
        return widget
    end }
end
return Broken
"""


@contextmanager
def _emulator(config: str = CONFIG, broken: bool = False):
    with tempfile.TemporaryDirectory(prefix="zen-plugin-api-") as temporary:
        root = Path(temporary)
        home, library = root / "home", root / "library"
        library.mkdir()
        book = library / "book.epub"
        _write_reader_epub(book)
        shutil.copytree(EXAMPLE, home / "plugins" / EXAMPLE.name)
        if broken:
            plugin = home / "plugins" / "broken.koplugin"
            plugin.mkdir()
            (plugin / "_meta.lua").write_text('return { fullname = "Broken", description = "" }\n', encoding="utf-8")
            (plugin / "main.lua").write_text(BROKEN, encoding="utf-8")
        settings = home / "settings" / "ZenOS"
        settings.mkdir(parents=True)
        (settings / "app_launcher.lua").write_text(LAUNCHER, encoding="utf-8")
        (settings / "home.lua").write_text(HOME, encoding="utf-8")
        ARTIFACTS.mkdir(parents=True, exist_ok=True)
        with open(root / "koreader.log", "w") as log:
            process = launch(Path(os.environ["KOREADER_DIR"]), home, root / "driver.sock", library,
                             zen_config_source=config, log=log)
            try:
                wait_for_socket(root / "driver.sock")
                driver = ZenDriver(root / "driver.sock")
                assert driver.plugin_loaded("exampletimer")
                yield driver, book
            finally:
                stop(process)
        assert ("Plugin item failed" in (root / "koreader.log").read_text(errors="replace")) is broken


def _shot(driver: ZenDriver, name: str) -> None:
    driver.screenshot(ARTIFACTS / f"{name}.png", golden=False)


def _texts(driver: ZenDriver) -> str:
    return str(driver.visible_ui())


def _wait_text(driver: ZenDriver, text: str) -> None:
    deadline = time.monotonic() + 5
    while text not in _texts(driver):
        assert time.monotonic() < deadline, f"{text!r} not shown"
        time.sleep(0.1)


def _browser(driver: ZenDriver) -> dict[str, object]:
    return driver.command("page_browser_state")["page_browser"]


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
        assert "Timer is off" in home["visible_texts"]
        assert driver.command("activate_home_target", key="strip-control:ct_1")["ok"]
        _wait_command(driver, "home_state", lambda r: "25 minutes left" in r["home"]["visible_texts"])
        _shot(driver, "home-on")
        assert driver.command("activate_navbar_tab", id="ct_1")["ok"]
        state = _wait_command(driver, "home_state", lambda r: "Timer is off" in r["home"]["visible_texts"])
        assert state["home"]["active_tab_id"] == "home"
        _shot(driver, "home-off")


def _tap_browser_tab(driver: ZenDriver, index: int) -> None:
    state = _browser(driver)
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
        assert ids[2:] == ["app_1", "app_2", "app_4", "app_5"]
        _wait_command(driver, "reader_controls", lambda r: not r.get("locked"))
        driver.command("reader_controls", action="choose", id="app_1", tap=True)
        # The dimmed "add 5 minutes" next to it became available, and the open section stayed.
        after = _wait_command(driver, "reader_controls", lambda r: r["icons"], action="paint")
        assert after["bounds"].keys() == before["bounds"].keys()
        time.sleep(0.3)
        _shot(driver, "reader-controls-on")
        driver.command("reader_controls", action="close")
        assert driver.command("activate_reader_control", name="page_browser")["activated"]
        state = _browser(driver)
        assert state["active_tab"] == "browser"
        assert "25m" in str(state["status_bar"]["values"])
        _shot(driver, "page-browser-on")
        _tap_browser_tab(driver, 1)
        time.sleep(0.3)
        _shot(driver, "page-browser-off")
        state = _browser(driver)
        assert state["active_tab"] == "browser"
        assert "25m" not in str(state["status_bar"]["values"])


def test_plugin_panels() -> None:
    with _emulator() as (driver, book):
        assert driver.open_book(book)["ok"]
        _wait_command(driver, "reader_state", lambda r: r.get("reader", {}).get("open"))
        driver.command("reader_controls", action="open")
        _wait_command(driver, "reader_controls", lambda r: not r.get("locked"))
        driver.command("reader_controls", action="choose", id="app_4", tap=True)
        driver.wait_ids(f"{SETTINGS}:1:2")
        _shot(driver, "panel-rows")
        driver.tap_id(f"{SETTINGS}:1:2")
        driver.tap_id(f"{SETTINGS}:2:1")
        time.sleep(0.3)
        _shot(driver, "panel-rows-on")
        driver.command("reader_controls", action="choose", id="app_5", tap=True)
        time.sleep(0.3)
        _shot(driver, "panel-clock")
        driver.command("reader_controls", action="close")

        assert driver.command("activate_reader_control", name="page_browser")["activated"]
        _tap_browser_tab(driver, 3)
        driver.wait_ids(f"{SETTINGS}:3:2")
        assert _browser(driver)["active_tab"] == SETTINGS
        driver.tap_id(f"{SETTINGS}:3:2")
        time.sleep(0.3)
        _shot(driver, "browser-rows")
        _tap_browser_tab(driver, 4)
        time.sleep(0.3)
        _shot(driver, "browser-clock")
        # Keys reach the plugin's own widget: down from the tabs to Stop, and press it.
        assert "24:" in _texts(driver)
        driver.command("page_browser_key", key="Down")
        driver.command("page_browser_key", key="Press")
        time.sleep(0.3)
        assert "15:00" in _texts(driver)
        assert "25m" not in str(_browser(driver)["status_bar"]["values"])

        # It opens on the plugin's panel again, and the library gets its own instance back.
        assert driver.command("page_browser_key", key="Back")["handled"]
        assert driver.command("activate_reader_control", name="page_browser")["activated"]
        assert _browser(driver)["active_tab"] == CLOCK
        assert driver.command("page_browser_key", key="Back")["handled"]
        driver.reader_menu_home()
        _wait_command(driver, "reader_state", lambda r: not r.get("reader", {}).get("open"))
        _wait_control(driver, False)
        driver.command("menu_tab_layout", button_id=TOGGLE)
        _wait_control(driver, True)


def test_failing_plugins_leave_the_reader_usable() -> None:
    config = CONFIG.replace(TOGGLE, "action:broken.button").replace(SETTINGS, "panel:broken.rows").replace(
        CLOCK, "panel:broken.paint")
    with _emulator(config, broken=True) as (driver, book):
        assert driver.open_book(book)["ok"]
        _wait_command(driver, "reader_state", lambda r: r.get("reader", {}).get("open"))
        driver.command("reader_controls", action="open")
        for entry in ("app_1", "app_4", "app_5"):
            _wait_command(driver, "reader_controls", lambda r: not r.get("locked"))
            driver.command("reader_controls", action="choose", id=entry, tap=True)
            _wait_text(driver, "is not available.")
            _shot(driver, f"broken-{entry}")
            driver.command("screen_tap", x=300, y=60)
            state = driver.command("reader_controls", action="paint")
            assert state["card_actions"] == ["search", "bookmarks", "toc"], entry  # Book info
            assert [entry["id"] for entry in state["header"]][:2] == ["book_info", "font"]
        driver.command("reader_controls", action="close")
        assert driver.command("activate_reader_control", name="page_browser")["activated"]
        for index in (3, 4):
            _tap_browser_tab(driver, index)
            _wait_text(driver, "This panel is not available.")
            driver.command("screen_tap", x=300, y=500)
            assert _browser(driver)["active_tab"] == "browser"


def test_plugin_items_in_settings() -> None:
    config = CONFIG.replace(f"'{TOGGLE}', '{EXTEND}', 'action:gone.button', '{SETTINGS}', '{CLOCK}', ", "")
    with _emulator(config) as (driver, book):
        assert driver.open_book(book)["ok"]
        assert driver.command("open_settings_page")["ok"]
        driver.select("reader", "navigation", "page_browser", "tabs")
        ids = driver.command("arrange_page_state")["arrange"]["ids"]
        assert {TOGGLE, EXTEND, SETTINGS, CLOCK} <= set(ids)
        assert "action:gone.button" not in ids
