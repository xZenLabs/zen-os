#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
# Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

"""LuaLS type check of the plugin, held to stored totals per warning code (CONTRIBUTING.md > Type annotations).

./spec/run types                          check; a total above tools/lint/type_baseline.json fails
./spec/run types --update                 store lower totals
./spec/run types --update --allow-rise    also store higher ones, after printing every new warning
./spec/run types --self-test              the checker must catch each planted file in spec/fixtures/typecheck
"""
import argparse
import collections
import json
import os
import subprocess
import sys
import tempfile
from pathlib import Path
from urllib.parse import unquote, urlparse

ROOT = Path(__file__).resolve().parents[2]
BASELINE = ROOT / "tools/lint/type_baseline.json"
SELF_TEST = ROOT / "spec/fixtures/typecheck"
# Codes that may stay above zero while their totals come down. Every other code, broken annotations included,
# must be zero.
RATCHET = (
    "assign-type-mismatch", "cast-local-type", "inject-field", "need-check-nil", "param-type-mismatch",
    "redundant-parameter", "return-type-mismatch", "unbalanced-assignments", "undefined-field",
)
# Fixed, not the CPU count: each worker infers types over its own share of files, which moves a few results.
THREADS = 4


def provision():
    out = subprocess.run([str(ROOT / "spec/provision-luals.sh")], stdout=subprocess.PIPE, text=True)
    if out.returncode:
        sys.exit("typecheck: could not fetch the checker, see above")
    cache = Path(out.stdout.strip().splitlines()[-1])
    # A missing library changes the totals without any error, so check it is there.
    for need in ("server/bin/lua-language-server", "frontend/ui/widget/widget.lua", "ffi/blitbuffer.lua"):
        if not (cache / need).is_file():
            sys.exit(f"typecheck: {cache / need} is missing; delete {cache} and run again")
    return cache


def run(cache, workspace, library):
    config = json.loads((ROOT / ".luarc.json").read_text(encoding="utf-8"))
    # --configpath overrides .luarc.json key by key and keeps the rest, so every key is passed, library swapped.
    config["workspace.library"] = [str(path) for path in library]
    with tempfile.TemporaryDirectory() as tmp:
        luarc = Path(tmp) / "luarc.json"
        luarc.write_text(json.dumps(config), encoding="utf-8")
        proc = subprocess.run(
            [str(cache / "server/bin/lua-language-server"), f"--check={workspace}", "--check_format=json",
             "--checklevel=Warning", f"--configpath={luarc}", f"--logpath={tmp}", f"--num_threads={THREADS}"],
            stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        # The merge reads a worker that died as "no warnings": every part must be there.
        parts = [Path(tmp) / f"check-partial-{i}.json" for i in range(1, THREADS + 1)]
        if not all(part.is_file() for part in parts + [Path(tmp) / "check.json"]):
            sys.exit(f"{proc.stdout}\ntypecheck: lua-language-server did not finish (exit {proc.returncode})")
        report = json.loads((Path(tmp) / "check.json").read_text(encoding="utf-8"))
    warnings = []
    for uri, diagnostics in report.items():
        path = Path(unquote(urlparse(uri).path)).relative_to(workspace)
        for d in diagnostics:
            message = d["message"].splitlines()[0]
            warnings.append((d["code"], path.as_posix(), d["range"]["start"]["line"] + 1, message))
    return sorted(warnings)


def show(warnings):
    for code, path, line, message in warnings:
        print(f"  {path}:{line}: [{code}] {message}")


def self_test(cache):
    found = collections.defaultdict(set)
    for code, path, _line, _message in run(cache, SELF_TEST, []):
        found[path].add(code)
    missed = [p.name for p in sorted(SELF_TEST.glob("*.lua")) if p.stem not in found[p.name]]
    for name in missed:
        print(f"  {name}: expected [{name[:-4]}], got {sorted(found[name]) or 'nothing'}")
    if missed:
        sys.exit(f"typecheck self-test failed: {len(missed)} planted warnings not caught")
    print(f"Type check self-test: all {len(list(SELF_TEST.glob('*.lua')))} planted warnings caught")


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--update", action="store_true", help="store the new totals (lower ones only)")
    parser.add_argument("--allow-rise", action="store_true", help="with --update: store higher totals too")
    parser.add_argument("--self-test", action="store_true", help="check the planted files instead")
    args = parser.parse_args()
    if args.allow_rise and not args.update:
        parser.error("--allow-rise needs --update")

    # The pinned checker, its fetch script and its paths are POSIX-only, so the pre-push hook on Git for Windows
    # leaves the check to CI.
    if os.name == "nt" or sys.platform in ("cygwin", "msys"):
        print("Type check skipped: it does not run on Windows. CI runs it on every pull request.")
        return
    cache = provision()
    if args.self_test:
        return self_test(cache)

    warnings = run(cache, ROOT, [ROOT / "tools/types", cache / "frontend", cache / "ffi"])
    counts = collections.Counter(code for code, *_rest in warnings)
    stored = json.loads(BASELINE.read_text(encoding="utf-8")) if BASELINE.is_file() else {}
    forbidden = sorted(code for code in counts if code not in RATCHET)
    risen = sorted(code for code in RATCHET if counts[code] > stored.get(code, 0))
    fallen = sorted(code for code in RATCHET if counts[code] < stored.get(code, 0))

    for code in forbidden:
        print(f"[{code}] {counts[code]}, must be 0:")
        show(w for w in warnings if w[0] == code)
    # No paths are stored, so a rise lists the whole code; the new ones are among them.
    for code in risen:
        print(f"[{code}] {counts[code]}, stored total is {stored.get(code, 0)}:")
        show(w for w in warnings if w[0] == code)
    for code in fallen:
        print(f"[{code}] {counts[code]}, stored total is {stored[code]}: run ./spec/run types --update")

    if forbidden or risen and not args.allow_rise:
        sys.exit("Type check failed. Rules: CONTRIBUTING.md > Type annotations")
    if args.update:
        BASELINE.write_text(json.dumps({code: counts[code] for code in RATCHET}, indent=2) + "\n", encoding="utf-8")
        print(f"Stored totals in {BASELINE.relative_to(ROOT)}")
    elif fallen:
        sys.exit("Type check failed: the stored totals must follow the count down")
    print(f"Type check: {len(warnings)} warnings, none above the stored totals")


if __name__ == "__main__":
    main()
