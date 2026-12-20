# SPDX-License-Identifier: AGPL-3.0-only
# Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

"""ZenOS reader defaults deferred to the next open reach a book already read, without a reload prompt."""
import json
import os
import re
import shutil
import tempfile
import time
from pathlib import Path

import pytest

from fixtures import EPUB_LIBRARY_FIXTURES
from zen_driver import ZenDriver, launch, stop, wait_for_socket


pytestmark = pytest.mark.skipif(
    os.environ.get("ZEN_UI_RUN_EMULATOR") != "1",
    reason="set ZEN_UI_RUN_EMULATOR=1 to run a real KOReader emulator",
)

RELOAD_PROMPT = "Styles have changed"


def _sidecar(book: Path) -> dict[str, str]:
    text = (book.parent / (book.stem + ".sdr") / "metadata.epub.lua").read_text(encoding="utf-8")
    return dict(re.findall(r'^\s*\["([a-z_]+)"\] = ([^{\n]+?),?$', text, re.MULTILINE))


def _reader(driver: ZenDriver, is_open: bool) -> dict[str, object]:
    deadline = time.monotonic() + 30
    state: dict[str, object] = {}
    while time.monotonic() < deadline:
        try:
            state = driver.reader_state().get("reader", {})
        except OSError:
            state = {}
        if state.get("open") is is_open:
            return state
        time.sleep(0.2)
    raise AssertionError(f"reader open={is_open} not reached: {state}")


def _session(home: Path, library: Path, book: Path, global_settings: str, pending: bool, check) -> None:
    (home / "settings.reader.lua").write_text(
        "return { [\"home_dir\"] = %r%s }\n" % (str(library), global_settings), encoding="utf-8")
    (home / "settings" / "ZenOS" / "config.lua").write_text(
        "return { updater = { update_auto_check = false }, _meta = { quickstart_completed = true, "
        "quickstart_shown_for_version = true, reader_defaults_apply_on_next_open = %s } }\n"
        % str(pending).lower(), encoding="utf-8")
    socket_path = home.parent / "driver.sock"
    process = launch(Path(os.environ["KOREADER_DIR"]), home, socket_path, library, initialize_settings=False)
    try:
        wait_for_socket(socket_path, 45)
        driver = ZenDriver(socket_path)
        assert driver.open_book(book).get("ok") is True
        _reader(driver, True)
        # A rerender schedules KOReader's DOM coherence check: turning pages gives it time to show.
        assert driver.command("goto_reader_page", page=3).get("ok") is True
        time.sleep(2)
        check(driver)
        assert driver.reader_menu_home().get("ok") is True
        _reader(driver, False)
    finally:
        stop(process)


def test_deferred_defaults_reach_a_read_book_without_reload_prompt() -> None:
    with tempfile.TemporaryDirectory(prefix="zen-ui-deferred-defaults-") as temporary:
        root = Path(temporary).resolve()
        home = root / "home"
        library = root / "library"
        (home / "settings" / "ZenOS").mkdir(parents=True)
        library.mkdir()
        book = library / "book.epub"
        shutil.copyfile(EPUB_LIBRARY_FIXTURES / "wasteland123456789011.epub", book)

        _session(home, library, book, "", False, lambda driver: None)
        first = _sidecar(book)
        assert first.get("copt_embedded_css") == "1", first
        # The cached DOM was built with the book's CSS on.
        cache = json.loads(first.get("cache_file_path", "null"))
        assert cache and Path(cache).is_file(), first

        def check(driver: ZenDriver) -> None:
            assert RELOAD_PROMPT not in json.dumps(driver.visible_ui())
            state = _reader(driver, True)
            assert state.get("reader_defaults_pending") is False, state
            assert state.get("dom_stale") is False, state
            assert state.get("embedded_css") == 0, state
            assert state.get("font_face") == "Readerly R", state

        _session(home, library, book, ', ["copt_embedded_css"] = 0', True, check)
        final = _sidecar(book)
        expected = {
            "copt_embedded_css": "0",
            "copt_embedded_fonts": "0",
            "copt_font_size": "23",
            "copt_line_spacing": "110",
            "copt_t_page_margin": "15",
            "copt_b_page_margin": "15",
            "copt_sync_t_b_page_margins": "1",
            "font_face": '"Readerly R"',
        }
        assert {key: final.get(key) for key in expected} == expected, final
        assert '["reader_defaults_apply_on_next_open"] = false' in (
            home / "settings" / "ZenOS" / "config.lua").read_text(encoding="utf-8")


def test_quickstart_defaults_reopen_a_book_with_its_css_without_reload_prompt() -> None:
    with tempfile.TemporaryDirectory(prefix="zen-ui-qs-defaults-") as temporary:
        root = Path(temporary).resolve()
        home = root / "home"
        library = root / "library"
        (home / "settings" / "ZenOS").mkdir(parents=True)
        library.mkdir()
        book = library / "book.epub"
        shutil.copyfile(EPUB_LIBRARY_FIXTURES / "wasteland123456789011.epub", book)

        _session(home, library, book, "", False, lambda driver: None)
        assert _sidecar(book).get("copt_embedded_css") == "1"

        def check(driver: ZenDriver) -> None:
            assert driver.command("open_quickstart").get("ok") is True
            for action, params in (("page", {"title": "Reader"}), ("choose", {"id": "zen"}), ("next", {})):
                assert driver.command("quickstart", action=action, **params).get("ok") is True
            # KOReader checks the DOM 0.1s after a rerender.
            time.sleep(2)
            assert RELOAD_PROMPT not in json.dumps(driver.visible_ui())
            assert driver.command("quickstart", action="close").get("ok") is True

            deadline = time.monotonic() + 30
            state: dict[str, object] = {}
            while time.monotonic() < deadline and state.get("embedded_css") != 0:
                time.sleep(0.2)
                try:
                    state = driver.reader_state().get("reader", {})
                except OSError:
                    state = {}
            assert state.get("open") is True and state.get("embedded_css") == 0, state
            assert state.get("dom_stale") is False, state
            assert state.get("reader_defaults_pending") is False, state
            assert driver.command("goto_reader_page", page=3).get("ok") is True
            time.sleep(2)
            assert RELOAD_PROMPT not in json.dumps(driver.visible_ui())

        _session(home, library, book, "", False, check)
        assert _sidecar(book).get("copt_embedded_css") == "0"
