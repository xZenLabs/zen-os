#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
# Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

"""Write the README's shields.io endpoint files: passing tests and languages for one branch, all-time downloads."""
import json
import os
import sys
import xml.etree.ElementTree as ET
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]


def passed(report):
    root = ET.parse(report).getroot()
    # Busted puts the totals on <testsuites>, pytest on each <testsuite>.
    suites = [root] if "tests" in root.attrib else root.iter("testsuite")
    total = 0
    for suite in suites:
        tests, failures, errors, skip, skipped = (
            int(suite.get(key, 0)) for key in ("tests", "failures", "errors", "skip", "skipped")
        )
        total += tests - failures - errors - (skip or skipped)
    return total


def write_badge(path, label, message, color):
    path.write_text(json.dumps({"schemaVersion": 1, "label": label, "message": message, "color": color}) + "\n")


def main(branch, out_dir, shards_dir, lua_dir):
    out_dir, shards_dir = Path(out_dir), Path(shards_dir)
    shards = sorted(path for path in shards_dir.iterdir() if path.is_dir())
    # The Lua specs run once, in their own job; pytest cases are split between shards.
    reports = [Path(lua_dir) / "lua" / "junit.xml"] + [shard / "python" / "junit.xml" for shard in shards]
    missing = [str(report) for report in reports if not report.is_file()]
    if not shards or missing:
        sys.exit(f"missing test reports: {missing or shards_dir}")
    tests = sum(passed(report) for report in reports)
    languages = len(list((ROOT / "locales").glob("*.po")))
    write_badge(out_dir / f"tests-{branch}.json", "tests", f"{tests:,} passing", "brightgreen")
    write_badge(out_dir / f"languages-{branch}.json", "languages", str(languages), "blue")
    # shields' own downloads badge only sums the newest releases.
    write_badge(out_dir / "downloads.json", "downloads", f"{int(os.environ['DOWNLOADS']):,}", "brightgreen")


if __name__ == "__main__":
    if len(sys.argv) != 5:
        sys.exit("usage: badge_counts.py BRANCH OUT_DIR SHARDS_DIR LUA_DIR")
    main(*sys.argv[1:])
