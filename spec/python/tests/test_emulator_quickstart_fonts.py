# SPDX-License-Identifier: AGPL-3.0-only
# Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

import os
import tempfile
import time
from pathlib import Path

import pytest

from fixtures import offline_requests, plugin_version, stage_offline_releases
from zen_driver import ZenDriver, launch, stop, wait_for_socket
from test_emulator_reader_tools import _write_reader_epub, _wait_command

pytestmark = pytest.mark.skipif(
    os.environ.get("ZEN_UI_RUN_EMULATOR") != "1", reason="requires real KOReader emulator"
)

def _inside(inner: dict, outer: dict) -> bool:
    return (inner["x"] >= outer["x"] and inner["y"] >= outer["y"]
            and inner["x"] + inner["w"] <= outer["x"] + outer["w"]
            and inner["y"] + inner["h"] <= outer["y"] + outer["h"])


def test_setup_guide_scaling_and_font_pages():
    runtime = Path(os.environ["KOREADER_DIR"])
    with tempfile.TemporaryDirectory(prefix="zqf-", dir="/tmp") as temporary:
        root = Path(temporary)
        home, library = root / "home", root / "library"
        home.mkdir()
        library.mkdir()
        first, second = library / "first.epub", library / "second.epub"
        for book in (first, second):
            _write_reader_epub(book)
            sidecar = book.with_suffix(".sdr")
            sidecar.mkdir()
            (sidecar / "metadata.epub.lua").write_text(
                'return {font_face="Noto Sans",copt_font_size=25,copt_line_spacing=120}\n')
        socket_path = root / "driver.sock"
        process = launch(runtime, home, socket_path, library, zen_config_source=(
            "return { updater = { update_auto_check = false }, _meta = { quickstart_completed = true }, "
            "library_font = { font_size = 30 }, navbar = { label_size = 26 }, "
            "browser_cover_badges = { badge_font_size = 14 }, "
            "reader_top_status_bar = { font_size = 22, font_face = 'NotoSans-Bold.ttf' } }\n"))
        try:
            wait_for_socket(socket_path)
            driver = ZenDriver(socket_path)

            def quickstart(action, **params):
                result = driver.command("quickstart", action=action, **params)
                assert result["ok"], result
                return result

            def config(*path):
                return driver.command("zen_config", path=list(path))

            def reader_values(book):
                assert driver.open_book(book)["ok"]
                _wait_command(driver, "reader_state",
                              lambda result: result.get("reader", {}).get("file") == str(book.resolve()))
                values = driver.command("native_settings_state", keys=["font_size", "line_spacing"])["values"]
                return driver.command("reader_controls")["font_face"], values["font_size"], values["line_spacing"]

            # Most recently read book supplies the preview prose.
            assert reader_values(first) == ("Noto Sans", 25, 120)
            assert driver.command("reference_action", action="close_book")["ok"]
            assert driver.command("open_quickstart")["ok"]

            # Scaling: a rerun keeps sizes unless automatic scaling is chosen.
            page = quickstart("page", title="Scaling")
            screen = page["screen"]
            assert page["selection"] == {"keep": True}
            quickstart("next")
            assert config("navbar", "label_size")["value"] == 26
            quickstart("page", title="Scaling")
            quickstart("choose", id="auto")
            page = quickstart("next")
            assert page["title"] == "Interface Font Size"
            assert config("navbar", "label_size")["value"] == 20
            assert config("library_font", "font_size")["value"] == 18
            assert config("browser_cover_badges", "badge_font_size").get("value") is None
            assert config("reader_top_status_bar", "font_size")["value"] == 14
            assert config("reader_top_status_bar", "font_face")["value"] == "NotoSans-Bold.ttf"

            # Interface font size: preview follows the slider; saved when leaving the page.
            assert (page["size"], page["number"]) == (18, "18")
            # Placeholder until the book has been indexed.
            assert page["preview_text"] in ("Reader Tools Fixture", "Book Title")
            assert _inside(page["box"], page["bounds"]) and _inside(page["slider"], page["bounds"])
            assert _inside(page["bounds"], screen)
            small_px = page["preview_px"]
            page = quickstart("step", count=6)
            assert (page["size"], page["number"]) == (24, "24")
            assert page["preview_px"] > small_px
            page = quickstart("tap_slider", fraction=0.98)
            assert page["size"] >= 38
            page = quickstart("drag_slider", fraction=0.5)
            assert 22 <= page["size"] <= 28 and page["pending"] is False
            assert page["number"] == str(page["size"])
            # Three-dot menu: reset to where the guide started, or set an exact value.
            page = quickstart("more", row="size", item="Reset")
            assert page["menu"] == ["Set value", "Reset"]
            assert (page["size"], page["number"]) == (18, "18")
            page = quickstart("more", row="size", item="Set value", value=21)
            assert page["spin"] == {"min": 10, "max": 40, "step": 1}
            assert (page["size"], page["number"]) == (21, "21")
            assert config("library_font", "font_size")["value"] == 18
            quickstart("next")
            assert config("library_font", "font_size")["value"] == 21
            page = quickstart("page", title="Interface Font Size")
            assert quickstart("more", row="size", item="Reset")["size"] == 18
            quickstart("next")
            assert config("library_font", "font_size")["value"] == 18

            # Reading font: book prose in the saved font, then every book follows the change.
            page = quickstart("page", title="Reading Font")
            assert page["preview_text"].startswith("Reader tools deterministic selection text.")
            assert len(page["preview_text"]) < 1600
            assert page["preview_rows"] >= 3
            assert _inside(page["box"], page["bounds"]) and _inside(page["bounds"], screen)
            start_size, start_family, start_px = page["size"], page["family"], page["preview_px"]
            page = quickstart("step", count=3)
            assert page["size"] == start_size + 1.5
            assert page["number"] == f"{start_size + 1.5:g}"
            assert page["preview_px"] > start_px
            new_family = "FreeSerif" if start_family != "FreeSerif" else "Noto Sans"
            page = quickstart("family", name=new_family)
            assert page["family"] == new_family
            assert page["preview_font"] != ""
            changed_font = page["preview_font"]
            # Reset goes to Zen's reading font, not back to the saved one.
            assert (start_family, start_size) != ("Readerly R", 23)
            page = quickstart("more", row="family", item="Reset")
            assert page["menu"] == ["Reset"]
            assert page["family"] == "Readerly R" and "Readerly" in page["preview_font"]
            assert page["preview_font"] != changed_font
            page = quickstart("more", row="size", item="Set value", value=60.5)
            assert page["spin"] == {"min": 12, "max": 255, "step": 0.5}
            assert (page["size"], page["number"]) == (60.5, "60.5")
            assert _inside(page["slider"], page["bounds"])
            page = quickstart("more", row="size", item="Reset")
            assert (page["size"], page["number"]) == (23, "23")
            quickstart("family", name=new_family)
            page = quickstart("step", count=3)
            assert page["size"] == 24.5
            assert config()["reader"].get("cre_font") != new_family
            quickstart("next")
            saved = config()["reader"]
            assert saved == {"cre_font": new_family, "copt_font_size": 24.5}
            quickstart("close")

            assert reader_values(second) == (new_family, 24.5, 120)
            assert driver.command("reference_action", action="close_book")["ok"]
            assert reader_values(first) == (new_family, 24.5, 120)
        finally:
            stop(process)


def test_fresh_install_has_no_font_sizes_to_reset():
    runtime = Path(os.environ["KOREADER_DIR"])
    with tempfile.TemporaryDirectory(prefix="zqf-", dir="/tmp") as temporary:
        root = Path(temporary)
        home, library = root / "home", root / "library"
        home.mkdir()
        library.mkdir()
        _write_reader_epub(library / "book.epub")
        socket_path = root / "driver.sock"
        process = launch(runtime, home, socket_path, library)
        try:
            wait_for_socket(socket_path)
            driver = ZenDriver(socket_path)
            _wait_command(driver, "home_state", lambda result: result.get("ok") is True)
            assert driver.command("zen_config", path=["library_font", "font_size"])["home"]

            result = driver.command("auto_font_sizes")
            assert result["changed"] is False and not result["changes"], result
        finally:
            stop(process)


def test_fresh_install_opens_the_setup_guide_once():
    runtime = Path(os.environ["KOREADER_DIR"])
    version = plugin_version()
    with tempfile.TemporaryDirectory(prefix="zqf-", dir="/tmp") as temporary:
        root = Path(temporary)
        home, library = root / "home", root / "library"
        library.mkdir()
        _write_reader_epub(library / "book.epub")
        (home / "settings").mkdir(parents=True)
        # KOReader already set up, ZenOS new: no ZenOS config, so its update check is on by default.
        (home / "settings.reader.lua").write_text(f'return {{ ["home_dir"] = {str(library.resolve())!r} }}\n')
        served = root / "served"
        env = stage_offline_releases(home, served, version)
        socket_path = root / "driver.sock"

        def boot():
            process = launch(runtime, home, socket_path, library, initialize_settings=False, env_overrides=env)
            wait_for_socket(socket_path)
            return process, ZenDriver(socket_path)

        process, driver = boot()
        try:
            page = _wait_command(driver, "quickstart", lambda result: result.get("ok") is True, action="state")
            meta = driver.command("zen_config", path=["_meta"])["value"]
            assert meta["quickstart_shown_for_version"] == version  # saved before the guide shows
            assert not meta.get("quickstart_completed")
            titles = [page["title"]]
            for _page in range(30):
                page = driver.command("quickstart", action="next")
                assert page["ok"] is True, page
                if page.get("closed"):
                    break
                titles.append(page["title"])
            assert page.get("closed") is True, titles
            assert len(titles) > 1 and len(set(titles)) == len(titles), titles
            meta = driver.command("zen_config", path=["_meta"])["value"]
            assert meta["quickstart_completed"] is True
            assert driver.command("quickstart", action="state") == {"ok": False, "error": "quickstart not open"}
        finally:
            stop(process)

        process, driver = boot()
        try:
            _wait_command(driver, "home_state", lambda result: result.get("ok") is True)
            time.sleep(1.5)  # the guide shows 0.5 s after start
            assert driver.command("quickstart", action="state") == {"ok": False, "error": "quickstart not open"}
            assert driver.command("zen_config", path=["_meta", "quickstart_shown_for_version"])["value"] == version
        finally:
            stop(process)
        assert all(answer[-1] == "200" for answer in offline_requests(served)), offline_requests(served)
