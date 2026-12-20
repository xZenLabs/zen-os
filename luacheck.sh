#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-only
# Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

# The one lint command: LuaCheck, then the convention lint, over one path list, then the license headers.
# The pre-commit hook, CI's luacheck-gate action and spec/run all call this.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$ROOT"
PATHS=(_meta.lua main.lua common config modules spec/lua spec/python/zen_ui_test_driver.koplugin tools/lint)

luacheck=""
for bin in .luarocks/bin/luacheck luacheck luacheck.bat; do
  if [[ -x "$bin" ]] || command -v "$bin" >/dev/null 2>&1; then luacheck="$bin"; break; fi
done
if [[ -z "$luacheck" ]]; then
  echo "luacheck not found: luarocks install luacheck 1.2.0-1" >&2
  exit 1
fi

status=0
mkdir -p spec/.cache
"$luacheck" -q --cache spec/.cache/luacheck "${PATHS[@]}" || status=$?

# The convention lint runs on LuaCheck's parser: project tree first, then wherever luarocks put it.
lua_path="$ROOT/.luarocks/share/lua/5.1/?.lua;$ROOT/.luarocks/share/lua/5.1/?/init.lua"
if [[ ! -f .luarocks/share/lua/5.1/luacheck/parser.lua ]] && command -v luarocks >/dev/null 2>&1; then
  lua_path="$lua_path;$(luarocks path --lr-path 2>/dev/null || true)"
fi
export LUA_PATH="$lua_path;${LUA_PATH:-;}"

lua=""
for bin in luajit lua5.1 lua; do
  if command -v "$bin" >/dev/null 2>&1 && "$bin" -e 'require("luacheck.parser")' >/dev/null 2>&1; then
    lua="$bin"
    break
  fi
done
if [[ -n "$lua" ]]; then
  find "${PATHS[@]}" -name '*.lua' | LC_ALL=C sort | "$lua" tools/lint/conventions.lua || status=$?
elif [[ -n "${CI:-}" ]]; then
  echo "convention lint cannot run: no luajit, lua5.1 or lua that loads luacheck.parser" >&2
  status=1
else
  echo "convention lint skipped: no luajit, lua5.1 or lua that loads luacheck.parser (CI still runs it)" >&2
fi

unlicensed="$(git grep -L 'SPDX-License-Identifier: ' -- '*.lua' '*.py' '*.sh' .githooks spec/run ':!spec/fixtures' || true)"
if [[ -n "$unlicensed" ]]; then
  printf 'missing SPDX-License-Identifier line (CONTRIBUTING.md > License):\n%s\n' "$unlicensed" >&2
  status=1
fi
exit "$status"
