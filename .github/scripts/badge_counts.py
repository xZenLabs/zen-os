#!/usr/bin/env python3
"""Write the README's shields.io endpoint files: passing tests and languages for one branch."""
import json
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


def main(branch, out_dir, shards_dir):
    out_dir, shards_dir = Path(out_dir), Path(shards_dir)
    shards = sorted(path for path in shards_dir.iterdir() if path.is_dir())
    pytest_reports = [shard / "python" / "junit.xml" for shard in shards]
    missing = [str(report) for report in pytest_reports if not report.is_file()]
    if not shards or missing:
        sys.exit(f"missing test reports in {shards_dir}: {missing}")
    # Every shard reruns all Lua specs, so only shard 1 counts; pytest cases are split between shards.
    tests = passed(shards_dir / "stable-test-artifacts-1" / "lua" / "junit.xml")
    tests += sum(passed(report) for report in pytest_reports)
    languages = len(list((ROOT / "locales").glob("*.po")))
    write_badge(out_dir / f"tests-{branch}.json", "tests", f"{tests:,} passing", "brightgreen")
    write_badge(out_dir / f"languages-{branch}.json", "languages", str(languages), "blue")


if __name__ == "__main__":
    if len(sys.argv) != 4:
        sys.exit("usage: badge_counts.py BRANCH OUT_DIR SHARDS_DIR")
    main(*sys.argv[1:])
