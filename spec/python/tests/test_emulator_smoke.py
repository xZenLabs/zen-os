import os
import platform
import tempfile
import threading
import time
from contextlib import contextmanager
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

import pytest
from PIL import Image, ImageChops

from zen_driver import (
    ZenDriver, find_text, golden_dir, launch, settle_goldens, stop, update_or_compare_golden,
    wait_for_socket,
)
from fixtures import offline_requests, plugin_version, stage_epub_library, stage_offline_releases


pytestmark = pytest.mark.skipif(
    os.environ.get("ZEN_UI_RUN_EMULATOR") != "1",
    reason="set ZEN_UI_RUN_EMULATOR=1 to run a real KOReader emulator",
)


def _wait_for_library(driver: ZenDriver, library: Path) -> dict[str, object]:
    deadline = time.monotonic() + 30
    latest: dict[str, object] = {}
    while time.monotonic() < deadline:
        response = driver.command("file_chooser_items")
        latest = response.get("file_chooser", {})
        if Path(str(latest.get("path", ""))).resolve() == library.resolve() and latest.get("items"):
            return latest
        time.sleep(0.25)
    raise AssertionError(f"file browser did not load fixture library: {latest}")


def _wait_command(
    driver: ZenDriver, kind: str, predicate, timeout: float = 10, **params: object
) -> dict[str, object]:
    deadline = time.monotonic() + timeout
    latest: dict[str, object] = {}
    while time.monotonic() < deadline:
        latest = driver.command(kind, **params)
        if predicate(latest):
            return latest
        time.sleep(0.1)
    raise AssertionError(f"{kind} did not reach expected state: {latest}")


def _golden_root() -> Path:
    default_dir = "macos-1200x1600" if platform.system() == "Darwin" else "linux-800x600"
    return Path(__file__).parents[2] / "goldens" / "v2026.07" / default_dir


def _artifact_path(name: str) -> Path:
    path = Path(__file__).parents[2] / ".artifacts" / "goldens" / name
    path.parent.mkdir(parents=True, exist_ok=True)
    return path


def _assert_golden(actual: Path, name: str) -> None:
    if golden_dir():
        settle_goldens(actual)  # in the screenshot net: a missing or different baseline fails here
        return
    if platform.system() == "Darwin" and os.environ.get("ZEN_UI_UPDATE_GOLDENS") != "1":
        return
    expected = _golden_root() / name
    if not expected.exists() and os.environ.get("ZEN_UI_UPDATE_GOLDENS") != "1":
        return
    update_or_compare_golden(
        actual,
        expected,
        _artifact_path(f"{actual.stem}.diff.png"),
        os.environ.get("ZEN_UI_UPDATE_GOLDENS") == "1",
    )


def _select_arrange_label(driver: ZenDriver, label: str) -> None:
    arrange = driver.command("arrange_page_state")["arrange"]
    assert label in arrange["labels"], (arrange["title"], arrange["labels"])
    index = arrange["labels"].index(label) + 1
    items_per_page = int(arrange["items_per_page"])
    page = (index - 1) // items_per_page + 1
    if page != 1:
        assert driver.command("arrange_page_go_to", page=page)["ok"] is True
    assert driver.command("arrange_page_select", index=index)["ok"] is True


def _open_buttons_arrange(driver: ZenDriver) -> None:
    assert driver.command("open_settings_page")["ok"] is True
    attempts: list[dict[str, object]] = []
    for _attempt in range(4):
        arrange = driver.command("arrange_page_state")
        if arrange.get("ok") is True:
            return
        settings = driver.command("settings_page_state")
        labels = settings["settings"]["labels"]
        target = "Interface" if "Interface" in labels else "Controls" if "Controls" in labels else "Buttons"
        selected = driver.command("settings_page_select", label=target)
        attempts.append({
            "arrange": arrange,
            "labels": labels,
            "target": target,
            "selected": selected,
        })
        assert selected["ok"] is True, attempts
    raise AssertionError(f"Buttons arrange page did not open: {attempts}")


def _toggle_launcher_in_controls(driver: ZenDriver) -> None:
    _open_buttons_arrange(driver)
    if driver.command("arrange_page_state")["arrange"]["title"] == "Buttons":
        _select_arrange_label(driver, "Launcher")  # otherwise settings resumed inside the entry
    _select_arrange_label(driver, "Show Launcher in Controls")
    while driver.command("arrange_page_state").get("ok") is True:
        assert driver.command("arrange_page_back")["ok"] is True
    assert driver.command("close_settings_page")["ok"] is True


@pytest.mark.parametrize("home_in_controls", [False, True])
@pytest.mark.parametrize("launcher_in_controls", [False, True])
def test_flip_lh_rh_swaps_both_menu_tab_pairs(
    home_in_controls: bool, launcher_in_controls: bool
) -> None:
    runtime = Path(os.environ["KOREADER_DIR"])
    with tempfile.TemporaryDirectory(prefix="zen-ui-flip-tabs-") as temporary:
        root = Path(temporary)
        ko_home, library = root / "home", root / "library"
        ko_home.mkdir()
        library.mkdir()
        socket_path = root / "driver.sock"
        process = launch(
            runtime,
            ko_home,
            socket_path,
            library,
            zen_config_source="""return {
  updater = { update_auto_check = false },
  quick_settings = {
    layout_version = 2,
    flip_lh_rh_icon = true,
    button_order = { 'library_home', 'launcher' },
    show_buttons = { library_home = HOME_IN_CONTROLS },
  },
}
""".replace("HOME_IN_CONTROLS", str(home_in_controls).lower()),
        )
        try:
            wait_for_socket(socket_path)
            driver = ZenDriver(socket_path)
            if launcher_in_controls:
                _toggle_launcher_in_controls(driver)
            layout = driver.command("menu_tab_layout")
            assert layout["ok"] is True
            left_tabs = ["zen_ui"] if home_in_controls else ["zen_library_home", "zen_ui"]
            assert layout["tabs"][:len(left_tabs)] == left_tabs
            assert ("zen_library_home" in layout["tabs"]) is (not home_in_controls)
            right_tabs = ["quicksettings"] if launcher_in_controls else ["app_launcher", "quicksettings"]
            assert layout["tabs"][-len(right_tabs):] == right_tabs
            assert ("app_launcher" in layout["tabs"]) is (not launcher_in_controls)
            if not launcher_in_controls:
                assert layout["group_positions"][-1] - layout["group_positions"][-2] == 2

            tab_offsets = [(-1, (-1,))] if launcher_in_controls else [(-2, (-1, 1)), (-1, (-1,))]
            for tab_offset, expected_separator_offsets in tab_offsets:
                active_tab = layout["tabs"][tab_offset]
                active = driver.command("menu_tab_layout", tab_id=active_tab)
                icon_group_position = active["group_positions"][tab_offset]
                assert active["active_tab"] == active_tab
                assert active["solid_separator_positions"] == [
                    icon_group_position + offset for offset in expected_separator_offsets
                ]
                assert active["empty_segment"] == active["tab_segments"][tab_offset]
            assert ("launcher" in active["button_ids"]) is launcher_in_controls
            if launcher_in_controls:
                _toggle_launcher_in_controls(driver)
                restored = driver.command("menu_tab_layout", tab_id="quicksettings")
                assert "app_launcher" in restored["tabs"]
                assert "launcher" not in restored["button_ids"]
            if not home_in_controls:
                tapped = driver.command("menu_tab_layout", tab_id="zen_library_home", tap=True)
                assert tapped["ok"] is True
                assert tapped["feedback_repaints"] > 0
                assert driver.command("home_state")["home"]["on_top"] is True
        finally:
            stop(process)


def test_reader_controls_hide_on_first_library_menu_open() -> None:
    runtime = Path(os.environ["KOREADER_DIR"])
    with tempfile.TemporaryDirectory(prefix="zen-ui-reader-controls-") as temporary:
        root = Path(temporary)
        ko_home, library = root / "home", root / "library"
        ko_home.mkdir()
        library.mkdir()
        socket_path = root / "driver.sock"
        process = launch(
            runtime,
            ko_home,
            socket_path,
            library,
            zen_config_source="""return {
  updater = { update_auto_check = false },
  quick_settings = {
    layout_version = 2,
    button_order = { 'rotate', 'night', 'cb_1' },
    show_buttons = { rotate = true, night = true, cb_1 = true },
    reader_actions = { rotate = true },
    custom_buttons = {
      { id = 'cb_1', type = 'action', label = 'Reader control',
        action = { suspend = true }, reader_action = true },
    },
  },
}
""",
        )
        try:
            wait_for_socket(socket_path)
            driver = ZenDriver(socket_path)
            layout = driver.command("menu_tab_layout")
            assert layout["ok"] is True
            assert layout["active_tab"] == "quicksettings"
            assert layout["button_ids"] == ["night"]
        finally:
            stop(process)


def test_launcher_book_switcher_fits_inside_the_panel() -> None:
    runtime = Path(os.environ["KOREADER_DIR"])
    with tempfile.TemporaryDirectory(prefix="zen-ui-book-switcher-") as temporary:
        root = Path(temporary)
        ko_home, library = root / "home", root / "library"
        ko_home.mkdir()
        books = stage_epub_library(library)
        launcher_settings = ko_home / "settings" / "ZenOS"
        launcher_settings.mkdir(parents=True)
        launcher_settings.joinpath("app_launcher.lua").write_text(
            """return {
  entries = {},
  show_book_switcher = true,
  page_order = { "book_switcher", "buttons", "book_details" },
}
""",
            encoding="utf-8",
        )
        switcher_paths = [path.resolve() for path in list(books.values())[:4]]
        ko_home.joinpath("history.lua").write_text(
            "return {\n"
            + "\n".join(
                f"  {{ time = {1704067200 - index}, file = {str(path)!r} }},"
                for index, path in enumerate(switcher_paths)
            )
            + "\n}\n",
            encoding="utf-8",
        )
        socket_path = root / "driver.sock"
        process = launch(
            runtime,
            ko_home,
            socket_path,
            library,
            zen_config_source="""return {
  updater = { update_auto_check = false },
  features = { browser_cover_mosaic_uniform = true },
  mosaic_title_strip = { show_title = true, show_author = true },
}
""",
        )
        try:
            wait_for_socket(socket_path)
            driver = ZenDriver(socket_path)
            layout = driver.command("menu_tab_layout", tab_id="app_launcher")
            assert layout["active_tab"] == "app_launcher"
            state = _wait_command(
                driver,
                "book_switcher_state",
                lambda result: len(result.get("covers", [])) == 4,
            )
            assert state["page"] == 1
            assert state["menu_height"] < state["screen_height"] * 0.7
            for item in state["covers"]:
                cell, cover = item["cell"], item["cover"]
                assert cell["y"] > state["divider_bottom"]
                assert cover["y"] >= cell["y"]
                assert cover["y"] + cover["h"] <= cell["y"] + cell["h"]
                assert cell["w"] * 0.90 <= cover["w"] <= cell["w"]
                assert cover["h"] <= cell["h"] * 0.84

            assert driver.command("set_open_confirmation", enabled=True)["ok"] is True
            assert driver.command("activate_book_switcher", index=1)["ok"] is True
            confirmation = _wait_command(
                driver,
                "book_switcher_state",
                lambda result: result.get("confirmation_open") is True,
            )
            assert confirmation["launcher_open"] is False
            assert confirmation["opening_banner_count"] == 0
        finally:
            stop(process)


def test_native_koreader_menu_shortcuts_open_in_library_and_reader() -> None:
    runtime = Path(os.environ["KOREADER_DIR"])
    with tempfile.TemporaryDirectory(prefix="zen-ui-native-menus-") as temporary:
        root = Path(temporary)
        ko_home, library = root / "home", root / "library"
        ko_home.mkdir()
        books = stage_epub_library(library)
        launcher_settings = ko_home / "settings" / "ZenOS"
        launcher_settings.mkdir(parents=True)
        launcher_settings.joinpath("app_launcher.lua").write_text(
            """return {
  entries = {
    { id = "native_title", type = "break", label = "Native menus" },
    {
      id = "native_tools", type = "koreader_menu", label = "Tools",
      koreader_menu = { id = "tools", title = "Tools" },
    },
    { id = "native_end", type = "break", label = "More soon", divider = true },
  },
  next_id = 1,
}
""",
            encoding="utf-8",
        )
        socket_path = root / "driver.sock"
        process = launch(
            runtime,
            ko_home,
            socket_path,
            library,
            zen_config_source="""return {
  updater = { update_auto_check = false },
  navbar = {
    default_tab = "books",
    tab_order = { "books", "ct_network" },
    show_tabs = { books = true, ct_network = true },
    custom_tabs = {
      {
        id = "ct_network", type = "koreader_menu", label = "Network",
        koreader_menu = { id = "network", title = "Network" },
      },
    },
  },
  quick_settings = {
    button_order = { "native_network", "native_style" },
    show_buttons = { native_network = true, native_style = true },
    custom_buttons = {
      {
        id = "native_network", type = "koreader_menu", label = "Network",
        koreader_menu = { id = "network", title = "Network" },
      },
      {
        id = "native_style", type = "koreader_menu", label = "Style tweaks",
        koreader_menu = { id = "style_tweaks", title = "Style tweaks" },
      },
    },
  },
}
""",
        )
        try:
            wait_for_socket(socket_path)
            driver = ZenDriver(socket_path)
            _wait_for_library(driver, library)
            native_network = _wait_command(
                driver,
                "native_menu_state",
                lambda result: result.get("exists") is True
                and result.get("control_present") is True
                and result.get("control_disabled") is False,
                id="network",
                scope="filemanager",
                control_id="native_network",
            )
            assert "network" in native_network["ids"]
            root_ids = [
                item_id
                for item_id in native_network["ids"]
                if item_id in {"filemanager_settings", "setting", "tools", "search"}
            ]
            assert root_ids == ["filemanager_settings", "setting", "tools", "search"]

            assert driver.command(
                "activate_custom_control", id="native_network"
            )["ok"] is True
            network = _wait_command(
                driver,
                "arrange_page_state",
                lambda result: result.get("arrange", {}).get("title") == "Network",
            )
            assert network["arrange"]["title"] == "Network"
            assert driver.command("close_arrange_page")["ok"] is True

            layout = driver.command("menu_tab_layout", tab_id="app_launcher")
            assert layout["active_tab"] == "app_launcher"
            assert "Native menus" in layout["visible_texts"]
            assert "M\u2009O\u2009R\u2009E\u2009 \u2009S\u2009O\u2009O\u2009N" in layout["visible_texts"]
            assert driver.command("activate_launcher_entry", index=1)["ok"] is True
            tools = _wait_command(
                driver,
                "arrange_page_state",
                lambda result: result.get("arrange", {}).get("title") == "Tools",
            )
            assert tools["arrange"]["title"] == "Tools"
            assert driver.command("close_arrange_page")["ok"] is True

            assert driver.command("activate_navbar_tab", id="ct_network")["ok"] is True
            navbar_network = _wait_command(
                driver,
                "arrange_page_state",
                lambda result: result.get("arrange", {}).get("title") == "Network",
            )
            assert navbar_network["arrange"]["title"] == "Network"
            assert driver.command("close_arrange_page")["ok"] is True

            book = next(iter(books.values()))
            assert driver.command("open_book", path=str(book.resolve()))["ok"] is True
            _wait_command(
                driver,
                "reader_state",
                lambda result: result.get("reader", {}).get("file") == str(book.resolve()),
                timeout=30,
            )
            assert driver.command(
                "activate_custom_control", id="native_style"
            )["ok"] is True
            style = _wait_command(
                driver,
                "arrange_page_state",
                lambda result: result.get("arrange", {}).get("title", "").startswith(
                    "Style tweaks"
                ),
            )
            assert style["arrange"]["title"].startswith("Style tweaks")
        finally:
            stop(process)


def test_pt_br_settings_root_labels_are_localized() -> None:
    runtime = Path(os.environ["KOREADER_DIR"])
    with tempfile.TemporaryDirectory(prefix="zen-ui-pt-br-") as temporary:
        root = Path(temporary)
        ko_home, library = root / "home", root / "library"
        ko_home.mkdir()
        library.mkdir()
        socket_path = root / "driver.sock"
        process = launch(runtime, ko_home, socket_path, library, language="pt_BR")
        try:
            wait_for_socket(socket_path)
            driver = ZenDriver(socket_path)
            assert driver.command("open_settings_page")["ok"] is True
            labels = driver.command("settings_page_state")["settings"]["labels"]
            assert {"Biblioteca", "Interface", "Geral", "Adicionais"}.issubset(labels)
            assert {"Library", "Navbar", "General", "Extras"}.isdisjoint(labels)
            assert driver.command("settings_page_select", label="Interface")["ok"] is True
            labels = driver.command("settings_page_state")["settings"]["labels"]
            assert {"Controles", "Inicializador", "Barra de navegação", "Aparência"}.issubset(labels)
            assert {"Controls", "Launcher", "Navbar", "Appearance"}.isdisjoint(labels)
        finally:
            stop(process)


def test_action_selection_saves_immediately_and_x_closes_settings_stack() -> None:
    runtime = Path(os.environ["KOREADER_DIR"])
    with tempfile.TemporaryDirectory(prefix="zen-ui-action-save-") as temporary:
        root = Path(temporary)
        ko_home, library = root / "home", root / "library"
        ko_home.mkdir()
        library.mkdir()
        socket_path = root / "driver.sock"
        process = launch(runtime, ko_home, socket_path, library)
        try:
            wait_for_socket(socket_path)
            driver = ZenDriver(socket_path)
            _open_buttons_arrange(driver)
            assert driver.command("arrange_page_action")["ok"] is True
            _select_arrange_label(driver, "Action")
            _select_arrange_label(driver, "Action: (none)")
            _select_arrange_label(driver, "General")
            _select_arrange_label(driver, "History")

            actions = driver.command("custom_action_state")["actions"]
            assert len(actions) == 1
            assert actions[0]["history"] is True

            assert driver.command("arrange_page_hardware_back")["ok"] is True
            actions = driver.command("custom_action_state")["actions"]
            assert len(actions) == 1
            assert actions[0]["history"] is True

            assert driver.command("arrange_page_close_button")["ok"] is True
            stack = driver.command("zen_settings_stack_state")
            assert stack["settings_open"] is False
            assert stack["arrange_count"] == 0

            assert driver.command("open_settings_page")["ok"] is True
            _wait_command(
                driver, "settings_page_state", lambda result: result.get("ok") is True
            )
            assert driver.command(
                "activate_custom_control", id=actions[0]["id"]
            )["ok"] is True
            history = _wait_command(
                driver,
                "history_state",
                lambda result: result.get("open") is True
                and result.get("settings_open") is False,
            )
            assert history["open"] is True
            assert history["settings_open"] is False
            assert driver.command("close_history")["ok"] is True

            _open_buttons_arrange(driver)
            _select_arrange_label(driver, "History")
            _select_arrange_label(driver, "Action: History")
            _select_arrange_label(driver, "General")
            _select_arrange_label(driver, "History")
            _select_arrange_label(driver, "File browser")

            actions = driver.command("custom_action_state")["actions"]
            assert actions[0]["history"] is False
            assert actions[0]["filebrowser"] is True
            assert driver.command("arrange_page_close_button")["ok"] is True

            assert driver.command("open_settings_page")["ok"] is True
            _wait_command(
                driver, "settings_page_state", lambda result: result.get("ok") is True
            )
            assert driver.command(
                "activate_custom_control", id=actions[0]["id"]
            )["ok"] is True
            stack = _wait_command(
                driver,
                "zen_settings_stack_state",
                lambda result: result.get("settings_open") is False
                and result.get("arrange_count") == 0,
            )
            assert stack["settings_open"] is False
            assert stack["arrange_count"] == 0

            assert driver.command("open_settings_page")["ok"] is True
            _wait_command(
                driver, "settings_page_state", lambda result: result.get("ok") is True
            )
            assert driver.command("open_koreader_history")["ok"] is True
            history = _wait_command(
                driver,
                "history_state",
                lambda result: result.get("open") is True
                and result.get("settings_open") is False,
            )
            assert history["open"] is True
            assert history["settings_open"] is False
        finally:
            stop(process)


def test_clean_emulator_renders_fixture_library_and_reader_goldens() -> None:
    runtime = Path(os.environ["KOREADER_DIR"])
    with tempfile.TemporaryDirectory(prefix="zen-ui-emulator-") as temporary:
        root = Path(temporary)
        ko_home = root / "home"
        ko_home.mkdir()
        launcher_settings = ko_home / "settings" / "ZenOS"
        launcher_settings.mkdir(parents=True)
        launcher_settings.joinpath("app_launcher.lua").write_text(
            """return {
  entries = {
    {
      id = "fixture", type = "action", label = "History",
      action = { history = true },
    },
  },
  next_id = 1,
}
""",
            encoding="utf-8",
        )
        library = root / "library"
        books = stage_epub_library(library)
        ko_home.joinpath("history.lua").write_text(
            "return {{ time = 1704067200, file = "
            + repr(str(books["wasteland123456789011"].resolve()))
            + " }}\n",
            encoding="utf-8",
        )
        socket_path = root / "driver.sock"
        library_screenshot = _artifact_path("fixture-library.png")
        settings_screenshot = _artifact_path("fixture-settings.png")
        arrange_screenshot = _artifact_path("fixture-settings-arrange.png")
        add_screenshot = _artifact_path("fixture-settings-add.png")
        reader_screenshot = _artifact_path("fixture-reader.png")
        process = launch(
            runtime,
            ko_home,
            socket_path,
            library,
            zen_config_source="""return {
  updater = { update_auto_check = false },
  features = { status_bar = false, reader_top_status_bar = false },
  navbar = { default_tab = "books" },
}
""",
        )
        try:
            wait_for_socket(socket_path)
            driver = ZenDriver(socket_path)
            response = driver.visible_ui()
            assert response["ok"] is True
            assert isinstance(response["ui"]["windows"], list)
            assert driver.plugin_loaded("coverbrowser")
            assert len(books) >= 5

            assert driver.command("activate_navbar_tab", id="books")["ok"] is True
            chooser = _wait_for_library(driver, library)
            assert len(chooser["items"]) >= len(books)
            driver.screenshot(library_screenshot)
            assert library_screenshot.stat().st_size > 0
            _assert_golden(library_screenshot, "fixture-library.png")

            assert driver.command("open_settings_page")["ok"] is True
            deadline = time.monotonic() + 10
            settings: dict[str, object] = {}
            while time.monotonic() < deadline:
                response = driver.command("settings_page_state")
                if response.get("ok"):
                    settings = response["settings"]
                    break
                time.sleep(0.1)
            assert settings.get("title") == "Settings"
            assert settings.get("back_visible") is False
            assert settings.get("search_focused") is False
            assert settings.get("has_search_input") is False
            assert settings.get("has_search_button") is True
            assert settings.get("has_more") is False
            assert settings.get("shortcuts_enabled") is False
            assert settings.get("row_focusable") is True
            assert settings.get("row_focus_inner_border") is True
            assert settings.get("row_focus_feedback") is True
            settings_focus_border = settings.get("row_focus_border_size")
            modal_enter = driver.command("settings_modal_enter_behavior")
            assert modal_enter.get("dismissed") is True
            assert modal_enter.get("submitted") is False
            assert settings.get("row_style") == settings.get("standard_style")
            assert settings.get("title_font_size") == settings["row_style"]["font_size"]
            assert settings.get("title_bold") is True
            assert settings.get("labels") == [
                "Home", "Library", "Reader", "Interface", "General", "Extras", "KOReader", "About",
            ]
            assert driver.command("settings_page_select", label="Interface")["ok"] is True
            interface_labels = driver.command("settings_page_state")["settings"]["labels"]
            assert interface_labels == [
                "Controls", "Launcher", "Navbar", "Status bar", "Gestures", "Appearance", "Zen mode",
            ]
            assert driver.command("settings_page_select", label="Appearance")["ok"] is True
            appearance_labels = driver.command("settings_page_state")["settings"]["labels"]
            assert appearance_labels[0] == "Accent color"
            assert appearance_labels[1].startswith("Font:")
            assert appearance_labels[2:] == ["Wallpaper", "Custom icons", "Blur menu background"]
            assert driver.command("settings_page_select", label=appearance_labels[1])["ok"] is True
            font_labels = driver.command("settings_page_state")["settings"]["labels"]
            assert font_labels[0].startswith("Font size:")
            assert font_labels[1].startswith("Font:")
            assert font_labels[2] == "Reset font"
            assert driver.command("settings_page_back")["ok"] is True
            assert driver.command("settings_page_back")["ok"] is True
            assert driver.command("settings_page_back")["ok"] is True
            assert driver.command("settings_page_select", label="General")["ok"] is True
            general_labels = driver.command("settings_page_state")["settings"]["labels"]
            expected_general = [
                "Wi-Fi", "Schedules", "Sleep", "Battery", "Language", "Time and date", "Advanced", "Updates",
            ]
            if "Bluetooth" in general_labels:
                expected_general.insert(1, "Bluetooth")
            assert general_labels == expected_general
            assert driver.command("settings_page_select", label="Advanced")["ok"] is True
            advanced_labels = driver.command("settings_page_state")["settings"]["labels"]
            assert "Double tap to open books" not in advanced_labels
            assert driver.command("settings_page_back")["ok"] is True
            assert driver.command("settings_page_back")["ok"] is True
            assert driver.command("settings_page_select", label="About")["ok"] is True
            about_labels = driver.command("settings_page_state")["settings"]["labels"]
            assert about_labels[1] == "Created by Anthony @ ZenLabs"
            assert about_labels[-1] == "Support ZenOS"
            windows_before = len(driver.visible_ui()["ui"]["windows"])
            assert driver.command("settings_page_select", label="Support ZenOS")["ok"] is True
            qr_card = driver.visible_ui()["ui"]["windows"][0]
            assert find_text(qr_card, "https://ko-fi.com/xzenlabs") is not None
            assert driver.command(
                "screen_tap",
                x=int(qr_card["x"]) + int(qr_card["width"]) // 2,
                y=int(qr_card["y"]) + int(qr_card["height"]) // 2,
            )["ok"] is True
            assert len(driver.visible_ui()["ui"]["windows"]) == windows_before
            assert driver.command("settings_page_select", label="Device")["ok"] is True
            device_labels = driver.command("settings_page_state")["settings"]["labels"]
            assert {"Language", "Time and date"}.isdisjoint(device_labels)
            assert driver.command("settings_page_back")["ok"] is True
            assert driver.command("settings_page_back")["ok"] is True
            assert driver.command(
                "settings_page_titlebar_tap", button="search"
            )["ok"] is True
            settings = driver.command("settings_page_state")["settings"]
            assert settings.get("has_search_input") is True
            assert driver.command("settings_page_select", label="Library")["ok"] is True
            settings = driver.command("settings_page_state")["settings"]
            assert settings.get("title") == "Library"
            assert settings.get("back_visible") is True
            assert not any(label.startswith("Font:") for label in settings["labels"])
            assert settings["labels"] == ["Appearance", "Folders", "Books", "Context menu"]
            assert driver.command("settings_page_select", label="Folders")["ok"] is True
            settings = driver.command("settings_page_state")["settings"]
            assert settings.get("title") == "Folders"
            alignment_keys = {
                "text_x", "toggle_x", "toggle_right", "caret_x", "caret_right",
            }
            settings_row_alignment = settings.get("row_alignment", {})
            assert alignment_keys.issubset(settings_row_alignment)
            assert driver.command("settings_page_select", label="Covers")["ok"] is True
            settings = driver.command("settings_page_state")["settings"]
            assert settings.get("title") == "Covers"
            radio_items = [item for item in settings.get("items", []) if item["radio"]]
            assert len(radio_items) > 1
            unchecked = next(item for item in radio_items if not item["checked"])
            assert driver.command(
                "settings_page_select", label=unchecked["label"]
            )["ok"] is True
            settings = driver.command("settings_page_state")["settings"]
            selected = next(
                item for item in settings["items"] if item["label"] == unchecked["label"]
            )
            assert selected["checked"] is True
            driver.screenshot(settings_screenshot)
            assert settings_screenshot.stat().st_size > 0

            for expected_title in ("Folders", "Library", "Settings"):
                assert driver.command("settings_page_back")["ok"] is True
                settings = driver.command("settings_page_state")["settings"]
                assert settings.get("title") == expected_title
            assert settings.get("back_visible") is False

            assert driver.command(
                "settings_page_type_search", text="bu"
            )["ok"] is True
            settings = driver.command("settings_page_state")["settings"]
            assert settings.get("search_text") == "bu"
            assert settings.get("search_focused") is True
            assert settings.get("has_search_input") is True
            assert settings.get("has_search_button") is False
            assert int(settings.get("search_text_inset", 0)) >= int(
                settings.get("search_radius", 0)
            )
            assert settings.get("shortcuts_enabled") is False

            assert driver.command("settings_page_submit_search")["ok"] is True
            time.sleep(0.4)
            settings = driver.command("settings_page_state")["settings"]
            assert settings.get("search_focused") is False
            assert settings.get("search_keyboard_visible") is False

            assert driver.command("settings_page_search", query="")["ok"] is True
            assert driver.command("settings_page_select", label="Interface")["ok"] is True
            assert driver.command("settings_page_select", label="Controls")["ok"] is True
            settings = driver.command("settings_page_state")["settings"]
            assert "Blur menu background" not in settings["labels"]
            assert settings.get("has_search_input") is False
            assert settings.get("has_search_button") is True
            assert driver.command("settings_page_back")["ok"] is True
            assert driver.command("settings_page_back")["ok"] is True
            non_touch_search = driver.command("settings_page_non_touch_search")
            assert non_touch_search.get("search_button_focused") is True
            assert non_touch_search.get("close_focused_from_search") is True
            assert non_touch_search.get("search_focused_from_close") is True
            assert non_touch_search.get("search_input_focused") is True
            assert non_touch_search.get("exited") is True
            assert non_touch_search.get("close_focused") is True
            assert non_touch_search.get("search_input_focused_after_exit") is False
            assert non_touch_search.get("search_closed") is True
            assert non_touch_search.get("search_button_focused_after_close") is True

            assert driver.command(
                "settings_page_search", query="items per page"
            )["ok"] is True
            settings = driver.command("settings_page_state")["settings"]
            assert settings.get("search_active") is True
            assert any(label.startswith("Items per page") for label in settings.get("labels", []))
            search_row_style = settings.get("row_style")
            assert search_row_style == settings.get("standard_style")
            assert driver.command(
                "settings_page_search", query="show"
            )["ok"] is True
            settings = driver.command("settings_page_state")["settings"]
            assert settings.get("page_count", 1) > 1
            pager_x = settings.get("pager_x")
            pager_y = settings.get("pager_y")
            pager_width = settings.get("pager_width")
            assert isinstance(pager_y, (int, float))
            assert pager_width == int(settings.get("screen_width", 0) * 0.92)
            footer = driver.command("settings_page_footer_tap", zone="right")
            assert footer.get("ok") is True, footer
            assert footer.get("page") == 2
            settings = driver.command("settings_page_state")["settings"]
            assert settings.get("pager_x") == pager_x
            assert settings.get("pager_y") == pager_y
            assert settings.get("pager_width") == pager_width
            assert driver.command(
                "settings_page_search", query="quotes"
            )["ok"] is True
            settings = driver.command("settings_page_state")["settings"]
            quotes_item = next(
                item for item in settings.get("items", [])
                if item["label"] == "Quotes"
            )
            assert quotes_item.get("breadcrumb") == "Home"
            assert driver.command(
                "settings_page_select", label=quotes_item["label"]
            )["ok"] is True
            time.sleep(0.2)
            arrange = driver.command("arrange_page_state")["arrange"]
            assert arrange.get("title") == quotes_item["label"]
            assert driver.command("close_arrange_page")["ok"] is True
            assert driver.command("close_settings_page")["ok"] is True

            assert driver.command("open_settings_page")["ok"] is True
            time.sleep(0.2)
            assert driver.command(
                "settings_page_search", query="reading trend"
            )["ok"] is True
            settings = driver.command("settings_page_state")["settings"]
            trend_item = next(
                item for item in settings.get("items", [])
                if item["label"] == "Reading trend"
            )
            assert trend_item.get("breadcrumb") == "Extras › Stats"
            assert driver.command(
                "settings_page_select", label=trend_item["label"]
            )["ok"] is True
            time.sleep(0.2)
            arrange = driver.command("arrange_page_state")["arrange"]
            assert arrange.get("title") == trend_item["label"]
            assert driver.command("close_arrange_page")["ok"] is True
            assert driver.command("close_settings_page")["ok"] is True

            assert driver.command("open_settings_page")["ok"] is True
            time.sleep(0.2)
            assert driver.command("settings_page_select", label="Interface")["ok"] is True
            assert driver.command("settings_page_select", label="Launcher")["ok"] is True
            assert driver.command("settings_page_select", label="Buttons")["ok"] is True
            arrange = _wait_command(
                driver,
                "arrange_page_state",
                lambda result: result.get("arrange", {}).get("row_alignment")
                == settings_row_alignment,
            )["arrange"]
            assert arrange.get("back_visible") is True
            assert arrange.get("has_search") is False
            assert arrange.get("has_more") is False
            assert arrange.get("has_close") is True
            assert arrange.get("page_count") == 1
            assert arrange.get("pagination_visible") is False
            assert arrange.get("row_style") == arrange.get("standard_style")
            assert arrange.get("row_style") == search_row_style
            assert arrange.get("row_alignment") == settings_row_alignment
            assert arrange.get("row_focusable") is True
            assert arrange.get("row_focus_inner_border") is True
            assert arrange.get("row_focus_feedback") is True
            assert arrange.get("row_focus_border_size") == settings_focus_border
            assert arrange.get("handle_visible") is True
            assert arrange.get("footer_cancel_hidden") is True
            assert arrange.get("footer_first_hidden") is True
            assert arrange.get("footer_last_hidden") is True
            assert arrange.get("footer_ok_hidden") is True
            driver.screenshot(arrange_screenshot)
            assert arrange_screenshot.stat().st_size > 0
            if str(arrange.get("title", "")).startswith("Buttons"):
                assert arrange.get("has_action") is True
                assert arrange.get("action_focusable") is True
                assert arrange.get("close_focusable") is True
                assert arrange.get("action_focus_feedback") is True
                assert arrange.get("close_focus_feedback") is True
                header_focus = driver.command("arrange_page_focus_header")
                assert header_focus.get("action_focused") is True
                assert header_focus.get("close_focused") is True
                assert driver.command("arrange_page_action")["ok"] is True
                time.sleep(0.2)
                arrange = driver.command("arrange_page_state")["arrange"]
            assert arrange.get("title") == "Add"
            driver.screenshot(add_screenshot)
            assert add_screenshot.stat().st_size > 0
            assert driver.command(
                "arrange_page_search", query="items per page"
            )["ok"] is False
            assert driver.command("close_arrange_page")["ok"] is True
            assert driver.command("close_settings_page")["ok"] is True

            assert driver.command("open_settings_page")["ok"] is True
            assert driver.command("settings_page_search", query="tabs interface")["ok"] is True
            assert driver.command("settings_page_select", label="Tabs")["ok"] is True
            time.sleep(0.2)
            arrange = driver.command("arrange_page_state")["arrange"]
            initial_labels = arrange.get("labels", [])
            assert {"Home", "Library"}.issubset(initial_labels)
            dragged = driver.command("arrange_page_drag", **{"from": 1, "to": 2})
            assert dragged.get("ok") is True, dragged
            assert dragged.get("marked") == 0
            arrange = driver.command("arrange_page_state")["arrange"]
            assert arrange.get("labels", [])[:2] == initial_labels[1::-1]
            assert driver.command("close_arrange_page")["ok"] is True
            assert driver.command("close_settings_page")["ok"] is True

            assert driver.command("race_home_to_books")["ok"] is True
            deadline = time.monotonic() + 30
            cover_state: dict[str, object] = {}
            while time.monotonic() < deadline:
                cover_state = driver.command("file_chooser_cover_state").get("covers", {})
                if int(cover_state.get("files", 0)) > 0 \
                        and cover_state.get("fetched") == cover_state.get("files"):
                    break
                time.sleep(0.25)
            assert cover_state.get("fetched") == cover_state.get("files")

            deadline = time.monotonic() + 30
            cache_comparison: dict[str, object] = {}
            while time.monotonic() < deadline:
                response = driver.command("cover_cache_comparison")
                if response.get("ok"):
                    cache_comparison = response["measurement"]
                    break
                time.sleep(0.25)
            assert cache_comparison, "no visible extracted cover reached the cache"
            cold = cache_comparison["cold"]
            warm = cache_comparison["warm"]
            assert int(cold["delta"].get("full_reads", 0)) == 1
            assert int(cold["delta"].get("decode_reads", 0)) == 1
            assert int(warm["delta"].get("fast_hits", 0)) == 1
            assert int(warm["delta"].get("full_reads", 0)) == 0
            assert int(warm["delta"].get("decode_reads", 0)) == 0
            assert int(warm["delta"].get("validation_reads", 0)) == 0
            assert float(cold["elapsed_ms"]) >= 0
            assert float(warm["elapsed_ms"]) >= 0

            wasteland = books["wasteland123456789011"]
            assert driver.open_book(wasteland)["ok"] is True
            deadline = time.monotonic() + 30
            reader: dict[str, object] = {}
            while time.monotonic() < deadline:
                reader = driver.reader_state().get("reader", {})
                if reader.get("open") and Path(str(reader.get("file"))).resolve() == wasteland.resolve():
                    break
                time.sleep(0.25)
            assert reader.get("open") is True
            driver.screenshot(reader_screenshot)
            assert reader_screenshot.stat().st_size > 0
            _assert_golden(reader_screenshot, "fixture-reader.png")
        finally:
            stop(process)


@pytest.mark.parametrize("in_reader", [False, True])
@pytest.mark.parametrize("settings_in_controls", [False, True])
def test_lone_controls_tab_hides_the_tab_row(settings_in_controls: bool, in_reader: bool) -> None:
    runtime = Path(os.environ["KOREADER_DIR"])
    with tempfile.TemporaryDirectory(prefix="zen-ui-lone-controls-") as temporary:
        root = Path(temporary)
        ko_home, library = root / "home", root / "library"
        ko_home.mkdir()
        library.mkdir()
        book = next(iter(stage_epub_library(library).values())).resolve()
        socket_path = root / "driver.sock"
        process = launch(runtime, ko_home, socket_path, library, zen_config_source="""return {
  updater = { update_auto_check = false },
  features = { zen_mode = true, quick_settings = true, app_launcher = true },
  quick_settings = {
    button_order = { 'launcher', 'library_home', 'zen_settings' },
    show_buttons = { launcher = true, library_home = true, zen_settings = SETTINGS_IN_CONTROLS },
  },
}
""".replace("SETTINGS_IN_CONTROLS", str(settings_in_controls).lower()))
        try:
            wait_for_socket(socket_path)
            driver = ZenDriver(socket_path)
            if in_reader:
                assert driver.command("open_book", path=str(book))["ok"] is True
                _wait_command(driver, "reader_state",
                              lambda result: result.get("reader", {}).get("file") == str(book), timeout=30)
            layout = driver.command("menu_tab_layout")
            assert layout["ok"] is True
            assert sorted(layout["tabs"]) == (["quicksettings"] if settings_in_controls else ["quicksettings", "zen_ui"])
            assert layout["active_tab"] == "quicksettings"
            assert layout["tab_bar_visible"] is not settings_in_controls
            assert {"launcher", "library_home"} <= set(layout["button_ids"])
            assert layout["frame_width"] >= layout["screen_width"]
            context = "reader" if in_reader else "library"
            driver.screenshot(_artifact_path(f"lone-controls-{context}-{str(settings_in_controls).lower()}.png"))
            launcher = driver.command("menu_tab_layout", button_id="launcher")
            assert launcher["panel_id"] == "app_launcher"
            assert launcher["tab_bar_visible"] is not settings_in_controls
            assert launcher["frame_width"] >= launcher["screen_width"]
            driver.screenshot(_artifact_path(f"lone-controls-{context}-{str(settings_in_controls).lower()}-launcher.png"))
        finally:
            stop(process)


@pytest.mark.parametrize("in_reader", [False, True])
def test_about_qr_rows_open_close_and_are_searchable(in_reader: bool) -> None:
    runtime = Path(os.environ["KOREADER_DIR"])
    with tempfile.TemporaryDirectory(prefix="zen-ui-about-qr-") as temporary:
        root = Path(temporary)
        ko_home, library = root / "home", root / "library"
        ko_home.mkdir()
        library.mkdir()
        book = next(iter(stage_epub_library(library).values())).resolve()
        socket_path = root / "driver.sock"
        process = launch(runtime, ko_home, socket_path, library,
                         zen_config_source="return { updater = { update_auto_check = false } }\n")
        try:
            wait_for_socket(socket_path)
            driver = ZenDriver(socket_path)
            if in_reader:
                assert driver.command("open_book", path=str(book))["ok"] is True
                _wait_command(driver, "reader_state",
                              lambda result: result.get("reader", {}).get("file") == str(book), timeout=30)
            assert driver.command("open_settings_page")["ok"] is True
            _wait_command(driver, "settings_page_state",
                          lambda result: "About" in result.get("settings", {}).get("labels", []))
            assert driver.command("settings_page_select", label="About")["ok"] is True
            windows_before = len(driver.visible_ui()["ui"]["windows"])
            for label, url in (("Created by Anthony @ ZenLabs", "https://zen-labs.org"),
                               ("Support ZenOS", "https://ko-fi.com/xzenlabs")):
                assert driver.command("settings_page_select", label=label)["ok"] is True
                card = driver.visible_ui()["ui"]["windows"][0]
                assert find_text(card, url) is not None
                assert driver.command("screen_tap", x=int(card["x"]) + int(card["width"]) // 2,
                                      y=int(card["y"]) + int(card["height"]) // 2)["ok"] is True
                assert len(driver.visible_ui()["ui"]["windows"]) == windows_before
                assert driver.command("settings_page_state")["settings"]["labels"][1] == "Created by Anthony @ ZenLabs"
            for query, label in (("created by", "Created by Anthony @ ZenLabs"), ("support zenos", "Support ZenOS"),
                                 ("donate", "Support ZenOS")):
                assert driver.command("settings_page_search", query=query)["ok"] is True
                assert label in driver.command("settings_page_state")["settings"]["labels"]
        finally:
            stop(process)


@pytest.mark.parametrize("tab_id", ["quicksettings", "app_launcher"])
def test_panel_minute_refresh_updates_only_the_clock(tab_id: str) -> None:
    runtime = Path(os.environ["KOREADER_DIR"])
    with tempfile.TemporaryDirectory(prefix="zen-ui-panel-clock-") as temporary:
        root = Path(temporary)
        ko_home, library = root / "home", root / "library"
        ko_home.mkdir()
        library.mkdir()
        socket_path = root / "driver.sock"
        process = launch(runtime, ko_home, socket_path, library, zen_config_source="""return {
  updater = { update_auto_check = false },
  features = { status_bar = true, app_launcher = true },
  quick_settings = { show_buttons = { launcher = false } },
  status_bar = { left_order = { "time" }, center_order = {}, right_order = {} },
}
""")
        try:
            wait_for_socket(socket_path)
            driver = ZenDriver(socket_path)
            assert driver.command("configure_showcase", timestamp=1720000000)["ok"]
            before = driver.command("menu_tab_layout", tab_id=tab_id)
            assert before["active_tab"] == tab_id
            before_path, after_path = root / "before.png", root / "after.png"
            driver.screenshot(before_path)

            assert driver.command("configure_showcase", timestamp=1720000060)["ok"]
            assert driver.command("refresh_clock")["ok"]
            after = driver.command("menu_tab_layout")
            assert after["active_tab"] == tab_id
            assert after["visible_texts"] != before["visible_texts"]
            driver.screenshot(after_path)
            with Image.open(before_path) as first, Image.open(after_path) as second:
                bounds = ImageChops.difference(first.convert("RGB"), second.convert("RGB")).getbbox()
                assert bounds is not None
                assert bounds[2] < first.width // 2 and bounds[3] < first.height // 3, bounds
        finally:
            stop(process)


def test_settings_page_keeps_enabled_status_bar_at_top() -> None:
    runtime = Path(os.environ["KOREADER_DIR"])
    with tempfile.TemporaryDirectory(prefix="zen-ui-settings-status-") as temporary:
        root = Path(temporary)
        ko_home = root / "home"
        library = root / "library"
        ko_home.mkdir()
        library.mkdir()
        socket_path = root / "driver.sock"
        process = launch(
            runtime,
            ko_home,
            socket_path,
            library,
            zen_config_source="""return {
  updater = { update_auto_check = false },
  features = { status_bar = true, reader_top_status_bar = false },
}
""",
        )
        try:
            wait_for_socket(socket_path)
            driver = ZenDriver(socket_path)
            assert driver.command("open_settings_page")["ok"] is True
            deadline = time.monotonic() + 10
            settings: dict[str, object] = {}
            while time.monotonic() < deadline:
                response = driver.command("settings_page_state")
                if response.get("ok"):
                    settings = response["settings"]
                    break
                time.sleep(0.1)
            assert settings.get("status_visible") is True
            settings_status_y = settings.get("status_y")
            settings_status_identity = settings.get("status_identity")
            assert settings.get("status_spacer_height", 0) < settings.get("status_height", 0)
            assert driver.command("refresh_clock")["ok"] is True
            deadline = time.monotonic() + 5
            while time.monotonic() < deadline:
                settings = driver.command("settings_page_state")["settings"]
                if settings.get("status_identity") != settings_status_identity:
                    break
                time.sleep(0.1)
            assert settings.get("status_identity") != settings_status_identity, settings
            assert settings.get("status_spacer_height", 0) < settings.get("status_height", 0)
            settings_status_y = settings.get("status_y")
            settings_status_identity = settings.get("status_identity")
            assert driver.command("settings_page_select", label="Interface")["ok"] is True
            assert driver.command("settings_page_select", label="Launcher")["ok"] is True
            settings = driver.command("settings_page_state")["settings"]
            assert settings.get("status_identity") == settings_status_identity
            assert settings.get("status_y") == settings_status_y
            assert driver.command("settings_page_select", label="Buttons")["ok"] is True
            deadline = time.monotonic() + 5
            arrange: dict[str, object] = {}
            while time.monotonic() < deadline:
                response = driver.command("arrange_page_state")
                if response.get("ok"):
                    arrange = response["arrange"]
                    break
                time.sleep(0.1)
            assert arrange.get("status_visible") is True
            assert arrange.get("status_height") == arrange.get("filemanager_status_height")
            assert settings_status_y == arrange.get("filemanager_status_y")
            top_right = driver.command(
                "arrange_page_top_tap", x_ratio=0.97, y_ratio=0.01
            )
            assert top_right.get("ok") is True
            assert top_right.get("same_widget") is True
            assert top_right.get("title") == arrange.get("title")
            assert top_right.get("marked") == 0
            assert top_right.get("menu_open") is False
            top_center = driver.command(
                "arrange_page_top_tap",
                x_ratio=0.5,
                y_ratio=0.01,
                close_menu=True,
            )
            assert top_center.get("ok") is True
            assert top_center.get("same_widget") is True
            assert top_center.get("title") == arrange.get("title")
            assert top_center.get("marked") == 0
            assert top_center.get("menu_open") is True
            status_identity = arrange.get("status_identity")
            assert driver.command("refresh_clock")["ok"] is True
            deadline = time.monotonic() + 5
            while time.monotonic() < deadline:
                arrange = driver.command("arrange_page_state")["arrange"]
                if arrange.get("status_identity") != status_identity:
                    break
                time.sleep(0.1)
            assert arrange.get("status_identity") != status_identity, arrange
            assert arrange.get("status_y") == arrange.get("filemanager_status_y")
        finally:
            stop(process)


def test_touch_arrange_drag_crosses_to_previous_page() -> None:
    runtime = Path(os.environ["KOREADER_DIR"])
    with tempfile.TemporaryDirectory(prefix="zen-ui-touch-arrange-") as temporary:
        root = Path(temporary)
        ko_home, library = root / "home", root / "library"
        ko_home.mkdir()
        library.mkdir()
        socket_path = root / "driver.sock"
        process = launch(
            runtime,
            ko_home,
            socket_path,
            library,
            zen_config_source="""return {
  updater = { update_auto_check = false },
  quick_settings = {
    layout_version = 2,
    button_order = {
      "wifi", "night", "rotate", "zen", "restart", "sleep", "exit", "cloud", "search", "screenshot",
    },
  },
}
""",
        )
        try:
            wait_for_socket(socket_path)
            driver = ZenDriver(socket_path)
            _open_buttons_arrange(driver)
            time.sleep(0.2)

            arrange = driver.command("arrange_page_state")["arrange"]
            initial_labels = arrange["labels"]
            items_per_page = int(arrange["items_per_page"])
            last_page = int(arrange["page_count"])
            assert last_page > 1

            started = driver.command(
                "arrange_page_drag", **{"from": 1, "to": 1, "release": False}
            )
            assert started.get("ok") is True, started
            assert started.get("marked") == 1
            assert started.get("dragging") is True
            turned = driver.command("arrange_page_turn", direction="next")
            assert turned.get("page") == 2, turned
            assert turned.get("marked") == 0
            assert turned.get("dragging") is False
            arrange = driver.command("arrange_page_state")["arrange"]
            assert arrange["handle_focus_visible"] is False
            assert arrange["labels"] == initial_labels

            first_index = (last_page - 1) * items_per_page
            assert driver.command("arrange_page_go_to", page=last_page)["ok"] is True
            dragged = driver.command("arrange_page_drag", **{"from": 1, "edge": "left"})
            assert dragged.get("ok") is True, dragged
            assert dragged.get("marked") == 0
            assert dragged.get("page") == last_page, dragged
            arrange = driver.command("arrange_page_state")["arrange"]
            assert arrange["handle_focus_visible"] is False
            assert arrange["labels"] == initial_labels

            assert driver.command("arrange_page_go_to", page=1)["ok"] is True
            dragged = driver.command("arrange_page_drag", **{"from": 1, "edge": "right"})
            assert dragged.get("ok") is True, dragged
            assert dragged.get("marked") == 0
            assert dragged.get("page") == 1, dragged
            arrange = driver.command("arrange_page_state")["arrange"]
            assert arrange["handle_focus_visible"] is False
            assert arrange["labels"] == initial_labels

            expected_labels = list(initial_labels)
            expected_labels.insert(first_index - 1, expected_labels.pop(first_index))
            assert driver.command("arrange_page_go_to", page=last_page)["ok"] is True
            dragged = driver.command("arrange_page_drag", **{"from": 1, "edge": "up"})
            assert dragged.get("ok") is True, dragged
            assert dragged.get("marked") == 0
            assert dragged.get("page") == last_page - 1, dragged
            arrange = driver.command("arrange_page_state")["arrange"]
            assert arrange["handle_focus_visible"] is False
            assert arrange["labels"] == expected_labels

            submenu_index = arrange["submenu_indices"][0]
            submenu_page = (submenu_index - 1) // items_per_page + 1
            assert driver.command("arrange_page_go_to", page=submenu_page)["ok"] is True
            assert driver.command("arrange_page_select", index=submenu_index)["ok"] is True
            submenu = driver.command("arrange_page_state")["arrange"]
            assert submenu["title"] != arrange["title"]
            assert driver.command("arrange_page_back")["ok"] is True
            arrange = driver.command("arrange_page_state")["arrange"]
            assert arrange["labels"] == expected_labels
        finally:
            stop(process)


def test_touch_arrange_hold_drag_supports_rows_and_handles() -> None:
    runtime = Path(os.environ["KOREADER_DIR"])
    with tempfile.TemporaryDirectory(prefix="zen-ui-arrange-hold-drag-") as temporary:
        root = Path(temporary)
        ko_home, library = root / "home", root / "library"
        ko_home.mkdir()
        library.mkdir()
        socket_path = root / "driver.sock"
        process = launch(runtime, ko_home, socket_path, library)
        try:
            wait_for_socket(socket_path)
            driver = ZenDriver(socket_path)
            _open_buttons_arrange(driver)
            time.sleep(0.2)

            initial_labels = driver.command("arrange_page_state")["arrange"]["labels"]
            assert len(initial_labels) > 1

            touched = driver.command(
                "arrange_page_drag",
                **{
                    "from": 1,
                    "to": 2,
                    "start_area": "row",
                    "start_gesture": "touch",
                    "release": False,
                },
            )
            assert touched.get("ok") is True, touched
            assert touched.get("dragging") is False
            assert touched.get("item_drag_hold_pending") is True
            assert touched.get("item_drag_hold_delay") == 0.25

            time.sleep(0.35)
            armed = driver.command("arrange_page_state")["arrange"]
            assert armed.get("dragging") is True
            assert armed.get("marked") == 1
            assert armed.get("item_drag_hold_pending") is False

            dragged = driver.command(
                "arrange_page_drag",
                **{
                    "from": 1,
                    "to": 2,
                    "start_area": "row",
                    "start_gesture": "continue",
                },
            )
            assert dragged.get("ok") is True, dragged
            labels = driver.command("arrange_page_state")["arrange"]["labels"]
            assert labels[:2] == initial_labels[1::-1]

            dragged = driver.command(
                "arrange_page_drag",
                **{
                    "from": 1,
                    "to": 2,
                    "start_area": "handle",
                    "start_gesture": "hold",
                },
            )
            assert dragged.get("ok") is True, dragged
            labels = driver.command("arrange_page_state")["arrange"]["labels"]
            assert labels[:2] == initial_labels[:2]

            rejected = driver.command(
                "arrange_page_drag",
                **{"from": 1, "to": 2, "start_area": "row"},
            )
            assert rejected.get("ok") is False, rejected
            assert rejected.get("dragging") is False
            labels = driver.command("arrange_page_state")["arrange"]["labels"]
            assert labels[:2] == initial_labels[:2]
        finally:
            stop(process)


def test_touch_arrange_swipe_release_exits_drag_mode() -> None:
    runtime = Path(os.environ["KOREADER_DIR"])
    with tempfile.TemporaryDirectory(prefix="zen-ui-arrange-swipe-release-") as temporary:
        root = Path(temporary)
        ko_home, library = root / "home", root / "library"
        ko_home.mkdir()
        library.mkdir()
        socket_path = root / "driver.sock"
        process = launch(runtime, ko_home, socket_path, library)
        try:
            wait_for_socket(socket_path)
            driver = ZenDriver(socket_path)
            _open_buttons_arrange(driver)
            time.sleep(0.2)

            arrange = driver.command("arrange_page_state")["arrange"]
            initial_labels = arrange["labels"]
            assert len(initial_labels) > 1

            dragged = driver.command(
                "arrange_page_drag",
                **{
                    "from": 1,
                    "to": 2,
                    "release_gesture": "swipe",
                    "focus_without_unfocus": True,
                    "track_refresh_modes": True,
                },
            )
            assert dragged.get("ok") is True, dragged
            assert dragged.get("marked") == 0
            assert dragged.get("dragging") is False
            assert dragged.get("drag_unfocus_pending") is True

            time.sleep(0.2)
            arrange = driver.command("arrange_page_state")["arrange"]
            assert arrange["labels"][:2] == initial_labels[1::-1]
            assert arrange["drag_unfocus_pending"] is False
            assert arrange["handle_focus_visible"] is False
            assert arrange["drop_refresh_modes"][-1] == "ui"

            top_menu = driver.command("arrange_page_top_swipe", close_menu=True)
            assert top_menu.get("ok") is True, top_menu
            assert top_menu.get("menu_open") is True
            assert top_menu.get("marked") == 0
            assert top_menu.get("dragging") is False

            assert driver.command("close_arrange_page")["ok"] is True
            assert driver.command("close_settings_page")["ok"] is True
            _open_buttons_arrange(driver)
            time.sleep(0.2)
            reopened = driver.command("arrange_page_state")["arrange"]
            assert reopened["labels"][:2] == initial_labels[1::-1]
        finally:
            stop(process)


def test_touch_dpad_arrange_handle_reorders_with_keys() -> None:
    runtime = Path(os.environ["KOREADER_DIR"])
    with tempfile.TemporaryDirectory(prefix="zen-ui-non-touch-arrange-") as temporary:
        root = Path(temporary)
        ko_home, library = root / "home", root / "library"
        ko_home.mkdir()
        library.mkdir()
        socket_path = root / "driver.sock"
        process = launch(runtime, ko_home, socket_path, library)
        try:
            wait_for_socket(socket_path)
            driver = ZenDriver(socket_path)
            _open_buttons_arrange(driver)
            time.sleep(0.2)

            arrange = driver.command("arrange_page_state")["arrange"]
            initial_title = arrange["title"]
            initial_labels = arrange["labels"]
            assert arrange["marked"] == 0
            assert arrange["handle_visible"] is True
            assert arrange["handle_focused"] is False
            assert arrange["item_focused"] is True
            assert arrange["item_focusable"] is True
            assert arrange["toggle_focusable"] is True
            assert arrange["toggle_focus_feedback"] is True
            assert arrange["toggle_focus_border_size"] > arrange["row_focus_border_size"]
            assert arrange["footer_cancel_hidden"] is True
            assert arrange["footer_first_hidden"] is True
            assert arrange["footer_last_hidden"] is True
            assert arrange["footer_ok_hidden"] is True

            assert driver.command("arrange_page_key", key="Left")["ok"] is True
            arrange = driver.command("arrange_page_state")["arrange"]
            assert arrange["handle_focused"] is True

            menu_result = driver.command(
                "arrange_page_menu", close_menu=True
            )
            assert menu_result["ok"] is True
            assert menu_result["menu_open"] is True
            assert menu_result["marked"] == 0
            assert menu_result["handle_active"] is False
            arrange = driver.command("arrange_page_state")["arrange"]
            assert arrange["handle_focused"] is True
            assert driver.command("arrange_page_key", key="Right")["ok"] is True
            assert driver.command("arrange_page_state")["arrange"]["item_focused"] is True

            initial_checked = arrange["checked"][0]
            assert driver.command("arrange_page_key", key="Right")["ok"] is True
            arrange = driver.command("arrange_page_state")["arrange"]
            assert arrange["toggle_focused"] is True
            assert arrange["focused_index"] == 1

            assert driver.command("arrange_page_key", key="Press")["ok"] is True
            assert driver.command(
                "arrange_page_key", key="Press", phase="release"
            )["ok"] is True
            arrange = driver.command("arrange_page_state")["arrange"]
            assert arrange["checked"][0] != initial_checked
            assert arrange["toggle_focused"] is True

            assert driver.command("arrange_page_key", key="Down")["ok"] is True
            arrange = driver.command("arrange_page_state")["arrange"]
            assert arrange["toggle_focused"] is True
            assert arrange["focused_index"] == 2
            assert driver.command("arrange_page_key", key="Up")["ok"] is True
            assert driver.command("arrange_page_key", key="Left")["ok"] is True
            arrange = driver.command("arrange_page_state")["arrange"]
            assert arrange["item_focused"] is True
            assert arrange["focused_index"] == 1

            assert driver.command("arrange_page_key", key="Left")["ok"] is True
            arrange = driver.command("arrange_page_state")["arrange"]
            assert arrange["handle_focused"] is True

            assert driver.command("arrange_page_key", key="Press")["ok"] is True
            arrange = driver.command("arrange_page_state")["arrange"]
            assert arrange["marked"] == 1
            assert arrange["handle_active"] is True
            assert driver.command(
                "arrange_page_key", key="Press", phase="repeat"
            )["ok"] is True
            assert driver.command("arrange_page_state")["arrange"]["marked"] == 1
            assert driver.command(
                "arrange_page_key", key="Press", phase="release"
            )["ok"] is True

            assert driver.command("arrange_page_key", key="Down")["ok"] is True
            arrange = driver.command("arrange_page_state")["arrange"]
            assert arrange["marked"] == 2
            assert arrange["labels"][:2] == initial_labels[1::-1]

            assert driver.command("arrange_page_key", key="Press")["ok"] is True
            assert driver.command(
                "arrange_page_key", key="Press", phase="release"
            )["ok"] is True
            arrange = driver.command("arrange_page_state")["arrange"]
            assert arrange["marked"] == 0
            assert arrange["handle_active"] is False
            assert arrange["handle_focused"] is True

            assert driver.command("arrange_page_key", key="Right")["ok"] is True
            arrange = driver.command("arrange_page_state")["arrange"]
            assert arrange["item_focused"] is True
            assert driver.command("arrange_page_key", key="Return")["ok"] is True
            time.sleep(0.2)
            arrange = driver.command("arrange_page_state")["arrange"]
            assert arrange["title"] != initial_title
        finally:
            stop(process)


@contextmanager
def _emulator(name: str, zen_config_source: str, settings: dict[str, str] | None = None, env_overrides=None):
    """A booted emulator on the fixture library; settings are extra files in KOReader's settings folder."""
    runtime = Path(os.environ["KOREADER_DIR"])
    with tempfile.TemporaryDirectory(prefix=f"zen-ui-{name}-") as temporary:
        root = Path(temporary)
        ko_home, library = root / "home", root / "library"
        library.mkdir()
        stage_epub_library(library)
        (ko_home / "settings").mkdir(parents=True)
        for file_name, source in (settings or {}).items():
            (ko_home / "settings" / file_name).write_text(source, encoding="utf-8")
        socket_path = root / "driver.sock"
        process = launch(runtime, ko_home, socket_path, library, zen_config_source=zen_config_source,
                         env_overrides=env_overrides(ko_home, root) if env_overrides else None)
        try:
            wait_for_socket(socket_path)
            yield ZenDriver(socket_path), root
        finally:
            stop(process)


def test_quick_settings_buttons_change_state_and_open_the_opds_catalog() -> None:
    with _emulator("panel", """return {
  updater = { update_auto_check = false },
  features = { quick_settings = true },
  quick_settings = {
    button_order = { 'night', 'opds', 'library_home' },
    show_buttons = { night = true, opds = true, library_home = true },
  },
}
""") as (driver, _root):
        layout = driver.command("menu_tab_layout", tab_id="quicksettings")
        assert layout["active_tab"] == "quicksettings"
        assert {"night", "opds", "library_home"} <= set(layout["button_ids"])
        assert layout["button_active"]["night"] is False
        assert driver.command("menu_tab_layout", button_id="night")["button_active"]["night"] is True
        assert driver.command("menu_tab_layout", button_id="night")["button_active"]["night"] is False

        assert driver.command("opds_state") == {"ok": True, "open": False}
        driver.command("menu_tab_layout", button_id="opds")  # closes the panel on its way
        catalog = _wait_command(driver, "opds_state", lambda result: result.get("open") is True)
        assert catalog["patched"] is True and catalog["depth"] == 0


OPDS_FEED = """<?xml version="1.0" encoding="UTF-8"?>
<feed xmlns="http://www.w3.org/2005/Atom">
  <id>urn:zen:fixture</id>
  <title>Zen Fixture Catalog</title>
  <updated>2024-01-01T00:00:00Z</updated>
  <entry>
    <id>urn:zen:fixture:1</id>
    <title>Offline Fixture Book</title>
    <updated>2024-01-01T00:00:00Z</updated>
    <author><name>Ada Fixture</name></author>
    <link rel="http://opds-spec.org/acquisition" href="/books/1.epub" type="application/epub+zip"/>
  </entry>
  <entry>
    <id>urn:zen:fixture:2</id>
    <title>Second Fixture Book</title>
    <updated>2024-01-01T00:00:00Z</updated>
    <author><name>Ben Fixture</name></author>
    <link rel="http://opds-spec.org/acquisition" href="/books/2.epub" type="application/epub+zip"/>
  </entry>
</feed>
"""


@contextmanager
def _opds_server():
    """A one-feed OPDS catalog on localhost; yields its URL and the paths asked for."""
    requested: list[str] = []

    class Feed(BaseHTTPRequestHandler):
        def do_GET(self) -> None:  # noqa: N802
            requested.append(self.path)
            body = OPDS_FEED.encode() if self.path == "/opds" else b""
            self.send_response(200 if body else 404)
            self.send_header("Content-Type", "application/atom+xml;profile=opds-catalog;kind=acquisition")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

        def log_message(self, *args) -> None:
            pass

    server = ThreadingHTTPServer(("127.0.0.1", 0), Feed)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    try:
        yield f"http://127.0.0.1:{server.server_address[1]}/opds", requested
    finally:
        server.shutdown()
        server.server_close()


def test_opds_browser_lists_and_opens_a_local_catalog() -> None:
    with _opds_server() as (url, requested):
        servers = 'return { ["servers"] = { { ["title"] = "Zen Fixture Catalog", ["url"] = "%s" } } }\n' % url
        with _emulator("opds", "return { updater = { update_auto_check = false } }\n",
                       settings={"opds.lua": servers}) as (driver, _root):
            assert driver.command("open_opds")["ok"] is True
            root = driver.command("opds_state")
            assert root["open"] is True and root["patched"] is True and root["depth"] == 0
            assert "Zen Fixture Catalog" in root["items"]
            assert not {"Project Gutenberg", "Standard Ebooks"} & set(root["items"])  # the local catalog only
            assert root["header"], root
            assert requested == []

            driver.command("opds_state", select="Zen Fixture Catalog")
            feed = _wait_command(driver, "opds_state", lambda result: result.get("depth") == 1, timeout=20)
            assert [item.split(" - ")[0] for item in feed["items"][:2]] == [
                "Offline Fixture Book", "Second Fixture Book"], feed
            assert feed["cover_size"], feed  # Zen's cover-and-title rows
            assert set(requested) == {"/opds"}


@pytest.mark.parametrize("newer", [True, False])
def test_update_check_reports_the_latest_release_without_the_network(newer: bool) -> None:
    latest = "99.0.0" if newer else plugin_version()
    with _emulator("updater", "return { updater = { update_auto_check = false } }\n",
                   env_overrides=lambda ko_home, root: stage_offline_releases(ko_home, root / "served", latest)
                   ) as (driver, root):
        assert driver.command("zen_screen") == {"ok": True, "open": False}
        assert driver.command("check_for_update")["ok"] is True
        expected = f"Update available: v{latest}" if newer else "ZenOS is up to date."
        screen = _wait_command(driver, "zen_screen", lambda result: result.get("subtitle") == expected, timeout=30)
        if newer:
            assert (screen["button"], screen["later_button"]) == ("Update now", "Later")
            assert f"Offline release v{latest}" in screen["text"]
            closed = driver.command("zen_screen", press="later")  # never "Update now": it would install
        else:
            assert screen["button"] == "OK"
            closed = driver.command("zen_screen", press="primary")
        assert closed == {"ok": True, "open": False}
        requests = offline_requests(root / "served")
        assert requests and all(answer[-1] == "200" and answer[1].startswith(
            "https://api.github.com/repos/xZenLabs/zen-os/releases") for answer in requests), requests
