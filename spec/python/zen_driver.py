# SPDX-License-Identifier: AGPL-3.0-only
# Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

"""Deterministic KOReader framebuffer and semantic-selector test driver."""

from __future__ import annotations

import argparse
import shutil
import json
import os
import re
import socket
import sqlite3
import subprocess
import sys
import time
from dataclasses import dataclass
from pathlib import Path
from typing import IO

from PIL import Image, ImageChops


STARTUP_ALERT_PATCH = Path(__file__).with_name("userpatches") / (
    "2-zen-ui-suppress-startup-alerts.lua"
)

GOLDEN_ARTIFACTS = Path(__file__).parents[1] / ".artifacts" / "goldens" / "net"
GOLDEN_CLOCK = 1781777340  # 2026-06-18 10:09 UTC

_golden_frames: dict[str, Path] = {}  # screen name -> last frame of the running test
_golden_rejected: dict[Path, frozenset[str]] = {}

_BIDI_CONTROLS = str.maketrans(
    "", "", "\u061c\u200e\u200f\u202a\u202b\u202c\u202d\u202e\u2066\u2067\u2068\u2069"
)


@dataclass(frozen=True)
class Bounds:
    x: int
    y: int
    width: int
    height: int


def normalize_visible_text(value: str) -> str:
    """Remove invisible bidi formatting added by KOReader widgets."""
    return value.translate(_BIDI_CONTROLS)


def compare_frames(expected: Path, actual: Path, diff: Path) -> bool:
    """Return true only for exact stable-emulator framebuffer matches."""
    with Image.open(expected) as expected_image, Image.open(actual) as actual_image:
        diff.parent.mkdir(parents=True, exist_ok=True)
        if expected_image.size != actual_image.size:
            actual_image.save(diff)
            return False
        delta = ImageChops.difference(expected_image.convert("RGB"), actual_image.convert("RGB"))
        if delta.getbbox() is None:
            return True
        delta.point(lambda value: 255 if value else 0).save(diff)  # any change shows at full strength
        return False


def update_or_compare_golden(actual: Path, expected: Path, diff: Path, update: bool) -> None:
    if update:
        expected.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(actual, expected)
        return
    if not expected.exists():
        raise AssertionError(f"missing golden baseline: {expected} (actual: {actual})")
    if not compare_frames(expected, actual, diff):
        raise AssertionError(
            f"framebuffer differs from golden: {expected} (actual: {actual}, diff: {diff})"
        )


def golden_dir() -> Path | None:
    """The screenshot-net baseline directory, set only through ZEN_UI_GOLDEN_DIR."""
    value = os.environ.get("ZEN_UI_GOLDEN_DIR")
    return Path(value) if value else None


def _golden_name(actual: Path) -> str:
    # "tests/test_x.py::test_y[z] (call)" -> "test_x/test_y_z_/<file name>"
    module, _sep, test = os.environ["PYTEST_CURRENT_TEST"].rsplit(" ", 1)[0].partition("::")
    return "/".join((Path(module).stem, re.sub(r"[^\w.-]+", "_", test), actual.name))


def record_golden(actual: Path) -> Path | None:
    """Queue a frame for the net. A later frame saved under the same file name replaces it."""
    if golden_dir() is None or "PYTEST_CURRENT_TEST" not in os.environ or not actual.is_file():
        return None
    name = _golden_name(actual)
    kept = GOLDEN_ARTIFACTS / name
    kept.parent.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(actual, kept)
    _golden_frames[name] = kept
    return kept


def settle_goldens(only: Path | None = None) -> None:
    """Write (ZEN_UI_UPDATE_GOLDENS=1) or exactly compare the queued frames, or just `only`."""
    root = golden_dir()
    if root is None:
        return
    update = os.environ.get("ZEN_UI_UPDATE_GOLDENS") == "1"
    if root not in _golden_rejected:
        manifest = root / "MANIFEST.json"
        _golden_rejected[root] = frozenset(
            json.loads(manifest.read_text(encoding="utf-8"))["rejected"] if manifest.is_file() else ()
        )
    failures = []
    for name in [_golden_name(only)] if only else list(_golden_frames):
        actual = _golden_frames.pop(name, None)
        # Screens that were unstable at capture time are listed in the manifest, not compared.
        if actual is None or not update and name in _golden_rejected[root]:
            continue
        diff = actual.with_suffix(".diff.png")
        diff.unlink(missing_ok=True)
        try:
            update_or_compare_golden(actual, root / name, diff, update)
        except AssertionError as error:
            failures.append(str(error))
    if failures:
        raise AssertionError("\n".join(failures))


class ZenDriver:
    def __init__(self, socket_path: Path):
        self.socket_path = socket_path

    def command(self, kind: str, **params: object) -> dict[str, object]:
        with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as client:
            client.settimeout(10)
            deadline = time.monotonic() + 10
            while True:
                try:
                    client.connect(str(self.socket_path))
                    break
                except (FileNotFoundError, ConnectionRefusedError):
                    # Browser/reader transitions briefly recreate the socket.
                    if time.monotonic() >= deadline:
                        raise
                    time.sleep(0.1)
            client.sendall((json.dumps({"type": kind, "params": params}) + "\n").encode())
            response = client.makefile("r", encoding="utf-8").readline()
        return json.loads(response)

    def visible_ui(self) -> dict[str, object]:
        return self.command("visible_ui")

    def ids(self) -> dict[str, dict[str, object]]:
        """Every widget id on screen (`zen_id`, or a dialog button's `id`): bounds, text, enabled."""
        return self.command("ui_ids")["ids"]

    def wait_ids(self, *ids: str, gone: tuple[str, ...] = (), timeout: float = 10) -> dict[str, dict[str, object]]:
        """The ids on screen once every one of `ids` is painted and none of `gone` is there."""
        deadline = time.monotonic() + timeout
        found: dict[str, dict[str, object]] = {}
        while time.monotonic() < deadline:
            found = self.ids()
            if all(found.get(i, {}).get("bounds") for i in ids) and not any(i in found for i in gone):
                return found
            time.sleep(0.2)
        raise AssertionError(f"ids not on screen: {[i for i in ids if not found.get(i, {}).get('bounds')]}, "
                             f"still there: {[i for i in gone if i in found]}; have {sorted(found)}")

    def tap_id(self, id: str, ges: str = "tap") -> None:
        """Tap the widget with this id once it is painted."""
        self.wait_ids(id)
        result = self.command("tap_id", id=id, ges=ges)
        assert result["ok"] is True, result

    def select(self, *ids: str) -> None:
        """Open settings rows by id, one after the other."""
        for id in ids:
            result = self.command("settings_page_select", id=id)
            assert result["ok"] is True, (id, result, self.command("settings_page_state")["settings"]["ids"])

    def arrange(self, *ids: str, toggle: bool = False) -> None:
        """Select arrange rows by id, paging to each row before tapping it."""
        for row_id in ids:
            state = self.command("arrange_page_state")["arrange"]
            assert row_id in state["ids"], (row_id, state["ids"])
            page = state["ids"].index(row_id) // state["items_per_page"] + 1
            if state["page_count"] > 1:
                assert self.command("arrange_page_go_to", page=page)["ok"]
            result = self.command("arrange_page_select", id=row_id, toggle=toggle)
            assert result["ok"], (row_id, result)

    def plugin_loaded(self, name: str) -> bool:
        response = self.command("plugin_loaded", name=name)
        return response.get("ok") is True and response.get("loaded") is True

    def screenshot(self, output: Path, golden: bool = True) -> None:
        self.command("screenshot", output=str(output))
        if golden and (kept := record_golden(output)):
            # Covers and thumbnails land after the reply; the net keeps the first frame that repeats.
            for _attempt in range(10):
                previous = kept.read_bytes()
                time.sleep(0.2)
                self.command("screenshot", output=str(kept))
                if kept.read_bytes() == previous:
                    break

    def checkpoint(self, name: str) -> dict[str, object]:
        return self.command("checkpoint", name=name)

    def open_book(self, path: Path) -> dict[str, object]:
        return self.command("open_book", path=str(path.resolve()))

    def reader_state(self) -> dict[str, object]:
        return self.command("reader_state")

    def reader_menu_home(self) -> dict[str, object]:
        return self.command("reader_menu_home")

    def file_chooser_next_page(self) -> dict[str, object]:
        return self.command("file_chooser_next_page")


def find_text(node: dict[str, object], text: str) -> Bounds | None:
    """Find a visible widget by its stable displayed text and geometry."""
    if node.get("text") == text:
        return Bounds(
            int(node.get("x", 0)),
            int(node.get("y", 0)),
            int(node.get("width", 0)),
            int(node.get("height", 0)),
        )
    children = node.get("children", [])
    if isinstance(children, list):
        for child in children:
            if isinstance(child, dict):
                result = find_text(child, text)
                if result:
                    return result
    return None


def tap(bounds: Bounds) -> None:
    """Send a real pointer tap to the current emulator window."""
    import pyautogui

    pyautogui.click(bounds.x + bounds.width // 2, bounds.y + bounds.height // 2)


def install_startup_alert_patch(ko_home: Path) -> Path:
    """Install the late KOReader patch without replacing an existing patch."""
    patch_path = ko_home / "patches" / STARTUP_ALERT_PATCH.name
    patch_path.parent.mkdir(parents=True, exist_ok=True)
    if not patch_path.exists():
        shutil.copyfile(STARTUP_ALERT_PATCH, patch_path)
    return patch_path


def video_driver() -> str:
    # Hidden windows on macOS unless --fg; Linux CI draws into xvfb.
    hidden = sys.platform == "darwin" and os.environ.get("ZEN_UI_TEST_FOREGROUND") != "1"
    return os.environ.get("SDL_VIDEO_DRIVER") or os.environ.get("SDL_VIDEODRIVER") or ("offscreen" if hidden else "")


def window_scale() -> int:
    # Cocoa renders a 2x Retina target from a half-size window.
    return 2 if sys.platform == "darwin" and video_driver() in ("", "cocoa") else 1


def launch(
    koreader_dir: Path,
    ko_home: Path,
    socket_path: Path,
    library_dir: Path | None = None,
    zen_config_source: str | None = None,
    env_overrides: dict[str, str] | None = None,
    language: str | None = None,
    initialize_settings: bool = True,
    capture_output: bool = False,
    plugins_disabled: tuple[str, ...] = (),
    log: IO[str] | None = None,
) -> subprocess.Popen[str]:
    if socket_path.is_socket():
        socket_path.unlink()
    elif socket_path.exists():
        raise FileExistsError(f"KOReader test socket path is occupied: {socket_path}")
    settings_parent = ko_home / "settings"
    settings_parent.mkdir(parents=True, exist_ok=True)
    install_startup_alert_patch(ko_home)
    bookinfo_cache = settings_parent / "bookinfo_cache.sqlite3"
    if not bookinfo_cache.exists():
        with sqlite3.connect(bookinfo_cache) as connection:
            connection.execute("PRAGMA user_version=20201210")
    if initialize_settings:
        settings_dir = settings_parent / "ZenOS"
        settings_dir.mkdir(parents=True, exist_ok=True)
        home_dir = str(library_dir.resolve()) if library_dir else ""
        language_setting = ', ["language"] = ' + repr(language) if language else ""
        disabled_setting = ', ["plugins_disabled"] = { ' + "".join(
            f"[{name!r}] = true, " for name in plugins_disabled) + "}" if plugins_disabled else ""
        (ko_home / "settings.reader.lua").write_text(
            'return { ["home_dir"] = ' + repr(home_dir) + language_setting + disabled_setting + ' }\n',
            encoding="utf-8",
        )
        (settings_dir / "config.lua").write_text(
            zen_config_source
            or 'return { updater = { update_auto_check = false } }\n',
            encoding="utf-8",
        )
    env = os.environ.copy()
    foreground = env.get("ZEN_UI_TEST_FOREGROUND") == "1"
    env.update({
        "KO_HOME": str(ko_home),
        "ZEN_UI_TEST_SOCKET": str(socket_path),
        "ZEN_UI_TESTING": "1",
        "ZEN_UI_FIXTURES": str(Path(__file__).resolve().parents[1] / "fixtures"),
        "SDL_MAC_BACKGROUND_APP": "0" if foreground else "1",
        "SDL_WINDOW_NO_ACTIVATION_WHEN_SHOWN": "0" if foreground else "1",  # SDL2
        "SDL_WINDOW_ACTIVATE_WHEN_SHOWN": "1" if foreground else "0",  # SDL3
        "SDL_WINDOW_ACTIVATE_WHEN_RAISED": "1" if foreground else "0",
    })
    if driver := video_driver():
        env.update({"SDL_VIDEODRIVER": driver, "SDL_VIDEO_DRIVER": driver})  # SDL2, SDL3
    if golden_dir():
        # The driver plugin pins clock and battery and hides Reading Wrapped for the whole run.
        env.update({"ZEN_UI_TEST_CLOCK": str(GOLDEN_CLOCK), "TZ": "UTC"})
    if env_overrides:
        env.update(env_overrides)
    output = {"stdout": subprocess.PIPE, "stderr": subprocess.STDOUT, "bufsize": 1} if capture_output else {}
    if log:
        output = {"stdout": log, "stderr": subprocess.STDOUT}
    process = subprocess.Popen(
        [str(koreader_dir / "reader.lua")], cwd=koreader_dir, env=env, text=True, **output
    )
    process._zen_socket_path = socket_path
    return process


def stop(process: subprocess.Popen[str]) -> None:
    if process.poll() is not None:
        return
    shutdown_requested = False
    socket_path = getattr(process, "_zen_socket_path", None)
    if socket_path is not None and socket_path.is_socket():
        try:
            shutdown_requested = ZenDriver(socket_path).command("shutdown").get("ok") is True
        except (OSError, ValueError):
            pass
    if not shutdown_requested:
        process.terminate()
    try:
        process.wait(timeout=15)
    except subprocess.TimeoutExpired:
        process.kill()
        process.wait()


def wait_for_socket(path: Path, timeout: float = 30) -> None:
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        if path.exists():
            return
        time.sleep(0.1)
    raise TimeoutError(f"KOReader test socket did not appear: {path}")


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--compare", nargs=3, metavar=("EXPECTED", "ACTUAL", "DIFF"))
    args = parser.parse_args()
    if args.compare:
        return 0 if compare_frames(*(Path(value) for value in args.compare)) else 1
    parser.error("choose an action")
    return 2


if __name__ == "__main__":
    raise SystemExit(main())
