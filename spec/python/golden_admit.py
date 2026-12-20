# SPDX-License-Identifier: AGPL-3.0-only
# Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

"""Capture the screenshot net several times and admit only the screens that never change.

    KOREADER_DIR=... python3 spec/python/golden_admit.py OUTPUT_DIR

Each capture is `ZEN_UI_GOLDEN_DIR=<dir> ZEN_UI_UPDATE_GOLDENS=1 ./spec/run smoke`. A screen is
admitted when every capture produced it with identical bytes; the rest are listed as rejected in
OUTPUT_DIR/MANIFEST.json, which makes later comparisons skip them.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import platform
import shutil
import subprocess
import sys
from datetime import datetime, timezone
from pathlib import Path


REPO_ROOT = Path(__file__).resolve().parents[2]
CAPTURES = REPO_ROOT / "spec" / ".artifacts" / "goldens" / "captures"
# What the emulator renders from; a baseline describes exactly this tree.
OWN_PLUGINS = frozenset(("zenos.koplugin", "zen_ui.koplugin", "zen_ui_test_driver.koplugin"))
RUNTIME_PATHS = (
    "_meta.lua", "main.lua", "common", "config", "modules", "icons", "fonts", "locales", "images",
)


def git(*args: str) -> str:
    return subprocess.run(
        ["git", *args], cwd=REPO_ROOT, check=True, capture_output=True, text=True,
    ).stdout.strip()


def runtime_code_commit(base: str) -> str:
    """Resolve `base` and refuse a working tree whose runtime code differs from it."""
    commit = git("rev-parse", f"{base}^{{commit}}")
    changed = git("diff", "--name-only", commit, "--", *RUNTIME_PATHS)
    untracked = git("ls-files", "--others", "--exclude-standard", "--", *RUNTIME_PATHS)
    if changed or untracked:
        raise SystemExit(f"runtime code differs from {base}:\n{changed}\n{untracked}".rstrip())
    return commit


def koreader_runtime() -> dict[str, str]:
    value = os.environ.get("KOREADER_DIR")
    if not value or not (Path(value) / "reader.lua").is_file():
        raise SystemExit("set KOREADER_DIR to the KOReader emulator runtime")
    runtime = Path(value).resolve()
    revision = runtime / "git-rev"
    # KOReader's own code and the plugins, fonts and dictionaries installed beside it are rendered
    # too: a changed digest explains a difference that no ZenOS change caused.
    contents = {}
    for folder in ("frontend", "plugins", "fonts", "data/dict"):
        digest = hashlib.sha256()
        for path in sorted((runtime / folder).rglob("*")):
            if path.is_file() and not OWN_PLUGINS.intersection(path.parts):
                digest.update(f"{path.relative_to(runtime)}\0{path.stat().st_size}\n".encode())
        contents[folder] = digest.hexdigest()[:16]
    return {
        "path": str(runtime),
        "git_rev": revision.read_text(encoding="utf-8").strip() if revision.is_file() else "",
        "contents": contents,
    }


def capture(index: int) -> Path:
    target = CAPTURES / f"run-{index}"
    shutil.rmtree(target, ignore_errors=True)
    environment = {**os.environ, "ZEN_UI_GOLDEN_DIR": str(target), "ZEN_UI_UPDATE_GOLDENS": "1"}
    status = subprocess.run([str(REPO_ROOT / "spec" / "run"), "smoke"], env=environment).returncode
    if status != 0:
        print(f"capture {index}: ./spec/run smoke exited {status}; its screens still count", file=sys.stderr)
    return target


def screens(root: Path) -> dict[str, str]:
    return {
        path.relative_to(root).as_posix(): hashlib.sha256(path.read_bytes()).hexdigest()
        for path in sorted(root.rglob("*.png"))
    }


def admit(runs: list[Path]) -> tuple[list[str], dict[str, str]]:
    captured = [screens(run) for run in runs]
    admitted: list[str] = []
    rejected: dict[str, str] = {}
    for name in sorted(set().union(*captured)):
        hashes = [run[name] for run in captured if name in run]
        if len(hashes) < len(runs):
            rejected[name] = f"captured in {len(hashes)} of {len(runs)} runs"
        elif len(set(hashes)) > 1:
            rejected[name] = "differs between captures"
        else:
            admitted.append(name)
    return admitted, rejected


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n", 1)[0])
    parser.add_argument("output", type=Path, nargs="?", help="baseline directory to replace")
    parser.add_argument(
        "--runtime", action="store_true",
        help="print the KOReader runtime description, to compare with MANIFEST.json, and exit",
    )
    parser.add_argument("--runs", type=int, default=2, help="number of captures (default 2)")
    parser.add_argument("--base", default="HEAD", help="commit whose runtime code the baseline reflects")
    parser.add_argument(
        "--from", dest="existing", nargs="+", type=Path, metavar="DIR",
        help="admit from existing capture directories instead of capturing",
    )
    args = parser.parse_args()
    koreader = koreader_runtime()
    if args.runtime:
        print(json.dumps(koreader, indent=2))
        return 0
    if args.output is None:
        parser.error("give the baseline directory")
    commit = runtime_code_commit(args.base)
    runs = args.existing or [capture(index) for index in range(1, max(args.runs, 2) + 1)]
    if len(runs) < 2:
        parser.error("admission needs at least two captures")
    admitted, rejected = admit(runs)
    output = args.output.expanduser().resolve()
    shutil.rmtree(output, ignore_errors=True)
    for name in admitted:
        (output / name).parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(runs[0] / name, output / name)
    output.mkdir(parents=True, exist_ok=True)
    manifest = {
        "runtime_code_commit": commit,
        "captured_at_commit": git("rev-parse", "HEAD"),
        "captured_at": datetime.now(timezone.utc).isoformat(timespec="seconds"),
        "koreader": koreader,
        "platform": f"{platform.system()} {platform.machine()}",
        "captures": len(runs),
        "screens": admitted,
        "rejected": rejected,
    }
    (output / "MANIFEST.json").write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")
    print(f"admitted {len(admitted)} screens, rejected {len(rejected)}: {output}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
