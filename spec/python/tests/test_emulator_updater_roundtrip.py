# SPDX-License-Identifier: AGPL-3.0-only
# Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

"""An installed release updates itself, with its own updater, to a package built from this tree.

The other way round too: this tree's updater installs a newer build of itself."""

import hashlib
import json
import os
import re
import shutil
import subprocess
import tempfile
import time
import urllib.request
import zipfile
from contextlib import contextmanager, suppress
from fnmatch import fnmatch
from pathlib import Path

import pytest

from fixtures import stage_epub_library
from zen_driver import ZenDriver, find_text, launch, stop


pytestmark = pytest.mark.skipif(
    os.environ.get("ZEN_UI_UPDATER_ROUNDTRIP") != "1",
    reason="run through ./spec/run updater-roundtrip: it downloads releases and builds the package",
)

ROOT = Path(__file__).parents[3]
PATCH = ROOT / "spec" / "python" / "userpatches" / "2-zen-updater-roundtrip.lua"
RELEASE_CACHE = ROOT / "spec" / ".cache" / "releases"
ARTIFACTS = ROOT / "spec" / ".artifacts" / "updater-roundtrip"
# Every release from v3.0.0 on moves itself into this folder on first boot, so it updates from there.
PLUGIN_DIR = "zenos.koplugin"
ASSETS = (f"{PLUGIN_DIR}.zip", "zen_ui.koplugin.zip")

# Tag -> sha256 of its zenos.koplugin.zip (gh release view <tag> -R xZenLabs/zen-os --json assets).
RELEASES = {
    "v3.0.0": "a528dfaf89930e92594e2680bf933ee6651f8c1fc7998c94a24bc4cf9145d33b",
    # The last v3.2 build whose updater still asks the old repository.
    "v3.2.0-beta8": "16cddbfbf230900bbc5f3bd797c334851e17e0fbd8348d62649610027350f230",
    "v4.4.2": "a1977c2df40ab3e9e783ced36da465dbe25c9f48a2f7438d22a9ced41a615320",
    "v4.5.0-alpha7": "23d3dd4d3244bebdbdd12169b8e3bd632203acddf7ab8383fbd914b874ccdede",
}
# Plugin files old code may ask the new tree for and not find: fnmatch pattern -> why that is fine.
TOLERATED_MISSING: dict[str, str] = {}
# From v4.3.0-alpha18 on, reader patches wait for ReaderUI's first require. Updating from Home with no book
# opened, that require happens during the restart itself (the old navbar closes its widgets), so the old
# code then loads its reader patches from the swapped tree by their old paths. Each load is pcall-guarded
# and the process exits right after, so a path the new tree moved is only a warning. Paths that still
# exist must load, and the new version's own boot must be clean.
EXIT_READER_PATCHES = (4, 3, 0)
EXIT_READER_WARNING = re.compile(
    r"WARN  ZenOS: \[reader\] reader patch module missing \w+"
    r"|WARN  ZenOS: \[on_require\] Deferred patch failed apps/reader/readerui module '([^']+)' not found")

# Dialogs an old release raises on a newer KOReader that a user would tap away before updating.
KNOWN_NOTICES = (
    # KOReader after v2026.07 (koreader#16254) reads a second result from the file list, which v3 releases drop.
    "Current folder not readable. Some content may not be shown.",
)
# What this tree's updater binds before the swap: taking any of them from the new tree is the old bug.
BOUND_BEFORE_SWAP = {"common/restart.lua", "common/core/restart.lua", "common/core/package_install.lua",
                     "common/core/files.lua"}
LEFTOVERS = (f"{PLUGIN_DIR}.backup", ".zenos_update_stage", "zenos_update.zip")
# A failed require or call, an updater rollback, an error, or a ZenOS warning other than a timing note.
TROUBLE = re.compile(r"module '[^']+' not found|attempt to \w+|rollback| ERROR | WARN  ZenOS: (?!\[\w+\] SLOW:)")
RESTART = 85


def _sha256(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def _release_zip(tag: str) -> Path:
    cached = RELEASE_CACHE / tag / ASSETS[0]
    if not cached.is_file():
        cached.parent.mkdir(parents=True, exist_ok=True)
        url = f"https://github.com/xZenLabs/zen-os/releases/download/{tag}/{ASSETS[0]}"
        partial = cached.with_suffix(".part")
        with urllib.request.urlopen(url, timeout=120) as response, partial.open("wb") as sink:
            shutil.copyfileobj(response, sink)
        partial.replace(cached)
    assert _sha256(cached) == RELEASES[tag], f"{cached} is not the published {tag} package: delete it"
    return cached


def _version(plugin: Path) -> str:
    return re.search(r'version = "([^"]+)"', (plugin / "_meta.lua").read_text(encoding="utf-8")).group(1)


def _numbers(version: str) -> tuple[int, ...]:
    return tuple(map(int, re.match(r"v?(\d+)\.(\d+)\.(\d+)", version).groups()))


def _stage_runtime(base: Path, runtime: Path, release: Path) -> Path:
    """The suite's runtime with its ZenOS swapped for the release exactly as shipped."""
    plugins = runtime / "plugins"
    plugins.mkdir(parents=True)
    for item in base.iterdir():
        if item.name != "plugins":
            (runtime / item.name).symlink_to(item)
    for item in (base / "plugins").iterdir():
        if item.name not in (PLUGIN_DIR, "zen_ui.koplugin"):
            (plugins / item.name).symlink_to(item)
    with zipfile.ZipFile(release) as archive:
        archive.extractall(plugins)
    return plugins / PLUGIN_DIR


def _bumped_build(directory: Path, version: str) -> dict[str, Path]:
    """This tree's packages with only the version in their `_meta.lua` raised."""
    directory.mkdir()
    packages = {}
    for name in ASSETS:
        packages[name] = directory / name
        with zipfile.ZipFile(ROOT / "dist" / name) as built, zipfile.ZipFile(packages[name], "w",
                                                                             zipfile.ZIP_DEFLATED) as bumped:
            for item in built.infolist():
                data = built.read(item)
                if re.fullmatch(r"[^/]+/_meta\.lua", item.filename):
                    data, count = re.subn(rb'version = "[^"]+"', f'version = "{version}"'.encode(), data, count=1)
                    assert count == 1, f"no version in {name}:{item.filename}"
                bumped.writestr(item, data)
    return packages


def _serve_build(served: Path, version: str, packages: dict[str, Path]) -> None:
    """What GitHub would answer once these packages are the latest release."""
    served.mkdir()
    assets = []
    for name in ASSETS:
        built = packages[name]
        served.joinpath(name).symlink_to(built)
        assets.append({
            "name": name,
            "browser_download_url": f"https://github.com/xZenLabs/zen-os/releases/download/v{version}/{name}",
            "digest": "sha256:" + _sha256(built),
        })
    served.joinpath("releases.json").write_text(json.dumps([{
        "url": "https://api.github.com/repos/xZenLabs/zen-os/releases/1",
        "tag_name": f"v{version}",
        "prerelease": False,
        "published_at": "2026-12-18T00:00:00Z",
        "body": "## What's changed\n- Updater round trip",
        "assets": assets,
    }]), encoding="utf-8")


def _events(served: Path, kind: str) -> list[list[str]]:
    log = served / "events.log"
    lines = log.read_text(encoding="utf-8").splitlines() if log.exists() else []
    return [fields[1:] for fields in (line.split("\t") for line in lines) if fields[0] == kind]


def _command(process: subprocess.Popen[str], served: Path, kind: str, text: str = "", meanwhile=None) -> str:
    """Hand the userpatch one command and return its answer."""
    answered = len(_events(served, kind))
    pending = served / "command.new"
    pending.write_text(f"{kind}\t{text}", encoding="utf-8")
    pending.replace(served / "command")
    deadline = time.monotonic() + 60
    while time.monotonic() < deadline and process.poll() is None:
        answers = _events(served, kind)
        if len(answers) > answered:
            status, detail = answers[-1]
            assert status == "ok", f"{kind} {text}: {detail}"
            return detail
        if meanwhile:
            meanwhile()
        time.sleep(0.2)
    raise AssertionError(f"{kind} {text}: no answer, KOReader exit code {process.poll()}")


def _wait(process: subprocess.Popen[str], check, what: str, timeout: float = 30):
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline and process.poll() is None:
        if result := check():
            return result
        time.sleep(0.25)
    raise AssertionError(f"{what}: not reached, KOReader exit code {process.poll()}")


def _trouble(log: Path, since: str = "", moved: set[str] | None = None) -> list[str]:
    """Lines of a boot log that report a problem, from the last `since` marker on.

    With `moved`, old reader patches failing at exit on a path in that set are not trouble.
    """
    text = log.read_text(encoding="utf-8", errors="replace")
    start = max(text.rfind(since), 0) if since else 0
    found = []
    for line in text[start:].splitlines():
        if moved is not None and (match := EXIT_READER_WARNING.search(line)):
            if match.group(1) is None or match.group(1).replace(".", "/") + ".lua" in moved:
                continue
        if TROUBLE.search(line):
            found.append(line)
    return found


def _reached_new_tree(
    served: Path, old: zipfile.ZipFile, plugin: Path, new_version: str, moved: set[str] = frozenset()
) -> tuple[list[str], list[str]]:
    """Plugin files old code asked for once the new version was on disk, and those it then lacked."""
    shipped = {name.removeprefix(PLUGIN_DIR + "/") for name in old.namelist()} - moved
    touched, missing = set(), set()
    for kind in ("require", "open", "loadfile", "dofile"):
        for path, version, *outcome in _events(served, kind):
            if version != new_version:
                continue
            touched.add(path)
            failed = outcome[0] != "ok" if outcome else not (plugin / path).exists()
            if failed and path in shipped and not any(fnmatch(path, pattern) for pattern in TOLERATED_MISSING):
                missing.add(f"{path} ({outcome[0]})" if outcome else path)
    return sorted(touched), sorted(missing)


def _round_trip(label: str, release: Path, start: str, packages: dict[str, Path], new_version: str,
                tag: str | None = None) -> None:
    """Install `release`, update it from `start` to `packages`, then boot what the restart left."""
    base = Path(os.environ["KOREADER_DIR"]).resolve()
    artifacts = ARTIFACTS / f"{label}-{start}"
    shutil.rmtree(artifacts, ignore_errors=True)
    artifacts.mkdir(parents=True)

    with tempfile.TemporaryDirectory(prefix="zenos-roundtrip-") as temporary:
        root = Path(temporary).resolve()
        ko_home, served, socket_path = root / "home", root / "served", root / "driver.sock"
        plugin = _stage_runtime(base, root / "koreader", release)
        old_version = _version(plugin)
        if tag:
            assert _numbers(old_version) == _numbers(tag)
        updater = plugin.joinpath("modules/settings/zen_updater.lua").read_text(encoding="utf-8")
        asked = "/".join(re.findall(r'^local GITHUB_(?:OWNER|REPO) = "([^"]+)"', updater, re.M))
        assert _numbers(new_version) > _numbers(old_version), f"{new_version} is not an update for {label}"
        books = stage_epub_library(root / "library")
        _serve_build(served, new_version, packages)
        ko_home.joinpath("patches").mkdir(parents=True)
        shutil.copyfile(PATCH, ko_home / "patches" / PATCH.name)

        @contextmanager
        def boot(number: int, **options: object):
            socket_path.unlink(missing_ok=True)
            with artifacts.joinpath(f"boot-{number}.log").open("w", encoding="utf-8") as log:
                process = launch(root / "koreader", ko_home, socket_path, root / "library", log=log,
                                 env_overrides={"ZEN_UI_UPDATER_ROUNDTRIP_DIR": str(served)}, **options)
            driver = ZenDriver(socket_path)
            try:
                _wait(process, socket_path.exists, "KOReader up")
                yield process, driver
            except BaseException:
                if process.poll() is None and socket_path.exists():
                    with suppress(OSError, ValueError):
                        driver.screenshot(artifacts / f"boot-{number}-failed.png", golden=False)
                raise
            finally:
                stop(process)
                if served.joinpath("events.log").exists():
                    shutil.copyfile(served / "events.log", artifacts / "events.log")

        with boot(1) as (process, driver):
            assert driver.plugin_loaded("zenos"), f"{label} does not load on this KOReader"
            if start == "book":
                assert driver.open_book(books["trees123456789011"])["ok"] is True
            if start == "settings":  # where Update now usually runs: lazy sections may load after the swap
                assert driver.command("open_settings_page")["ok"]
                for label in ("General", "Updates"):
                    assert driver.command("settings_page_select", label=label)["ok"]
                assert driver.command("settings_page_state")["settings"]["title"] == "Updates"
            assert _command(process, served, "update", "book" if start == "book" else "home") == old_version

            def dismiss_notice() -> None:
                top = driver.visible_ui()["ui"]["windows"][:1]
                for notice in KNOWN_NOTICES:
                    if bounds := top and find_text(top[0], notice):
                        driver.command("screen_tap", x=bounds.x + bounds.width // 2, y=bounds.y + bounds.height // 2)
                        artifacts.joinpath("notices.txt").write_text(notice + "\n", encoding="utf-8")

            _command(process, served, "press", "Update now", dismiss_notice)
            try:
                code = process.wait(timeout=60)
            except subprocess.TimeoutExpired:
                raise AssertionError(f"{label} did not restart after Update now: "
                                     f"{_trouble(artifacts / 'boot-1.log', 'install begin')[:3]}") from None

        # The old updater validated, swapped and asked for the restart.
        assert code == RESTART, f"{label} exited with {code} after its update: {artifacts}"
        with zipfile.ZipFile(packages[ASSETS[0]]) as built, zipfile.ZipFile(release) as old:
            built_files = {name.removeprefix(PLUGIN_DIR + "/") for name in built.namelist() if not name.endswith("/")}
            moved = None
            if start != "book" and _numbers(old_version) >= EXIT_READER_PATCHES:
                moved = {name.removeprefix(PLUGIN_DIR + "/") for name in old.namelist()} - built_files
            touched, missing = _reached_new_tree(served, old, plugin, new_version, moved or set())
        assert not _trouble(artifacts / "boot-1.log", "install begin", moved), artifacts / "boot-1.log"
        assert "install transaction completed successfully" in artifacts.joinpath("boot-1.log").read_text(
            encoding="utf-8", errors="replace")
        requests = ["\t".join(request) for request in _events(served, "request")]
        assert f"GET\thttps://api.github.com/repos/{asked}/releases?per_page=100\t" in "\n".join(requests)
        assert any(re.fullmatch(rf"GET\t.*/{ASSETS[0]}\t200", request) for request in requests), requests
        assert not [request for request in requests if request.endswith("\tnil")], requests
        installed = {path.relative_to(plugin).as_posix() for path in plugin.rglob("*") if path.is_file()}
        assert installed == built_files and _version(plugin) == new_version
        assert not [path.name for path in plugin.parent.iterdir() if path.name in LEFTOVERS]
        artifacts.joinpath("reached-new-tree.txt").write_text("\n".join(touched) + "\n", encoding="utf-8")
        assert not missing, f"{label} code needed these after the swap and the new tree lacks them: {missing}"
        if _numbers(old_version) < (5, 0, 0):  # later updaters load their restart helper before the swap
            assert "common/restart.lua" in touched, "the updater did not take its restart helper from the new tree"
        else:
            late = BOUND_BEFORE_SWAP & set(touched)
            assert not late, f"the updater took {sorted(late)} from the new tree after the swap"

        # The new version boots, greets the update and shows the library.
        with boot(2, initialize_settings=False) as (process, driver):
            assert driver.plugin_loaded("zenos")
            _command(process, served, "press", f"Updated to v{new_version}")
            assert driver.command("activate_navbar_tab", id="books")["ok"] is True  # a book in progress opens Home
            shown = _wait(process, lambda: driver.command("file_chooser_items").get("file_chooser", {}).get("items"),
                          "library")
            assert {Path(item["path"]).name for item in shown} >= {book.name for book in books.values()}
            assert driver.command("zen_config", path=["_meta", "quickstart_shown_for_version"])["value"] == new_version
            assert driver.command("zen_config", path=["updater", "just_updated_version"])["value"] == ""
            driver.screenshot(artifacts / "library.png", golden=False)
        assert not _trouble(artifacts / "boot-2.log"), artifacts / "boot-2.log"
        # Neither the update's restart nor the new version's start counts as a crash (safe mode's marker).
        assert not ko_home.joinpath("settings", "ZenOS", "unfinished_boots").exists()


@pytest.mark.parametrize("start", ["home", "book"])
@pytest.mark.parametrize("tag", RELEASES)
def test_release_updates_itself_to_this_tree(tag: str, start: str) -> None:
    packages = {name: ROOT / "dist" / name for name in ASSETS}
    _round_trip(tag, _release_zip(tag), start, packages, _version(ROOT), tag)


@pytest.mark.parametrize("start", ["home", "book", "settings"])
def test_this_tree_updates_itself_to_a_newer_build(start: str, tmp_path: Path) -> None:
    major, minor, patch = _numbers(_version(ROOT))
    newer = f"{major}.{minor}.{patch + 1}"
    _round_trip("this-tree", ROOT / "dist" / ASSETS[0], start, _bumped_build(tmp_path / "newer", newer), newer)
