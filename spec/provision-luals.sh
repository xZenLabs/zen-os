#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-only
# Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

# Fetches the type checker's pinned inputs (spec/koreader-lock.json > luals) into spec/.cache/luals and prints
# that path: the lua-language-server release for this platform, checked against its sha256, and KOReader's
# frontend/ and base ffi/ sources at their pinned commits. Any failure exits non-zero; nothing is half-installed.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
CACHE="$ROOT/spec/.cache/luals" # where CI's cache step restores it

case "$(uname -s)-$(uname -m)" in
  Darwin-arm64) platform=darwin-arm64 ;;
  Darwin-x86_64) platform=darwin-x64 ;;
  Linux-aarch64 | Linux-arm64) platform=linux-arm64 ;;
  Linux-x86_64) platform=linux-x64 ;;
  *) echo "provision-luals: no pinned lua-language-server for $(uname -s) $(uname -m)" >&2; exit 2 ;;
esac

# One line per value; the stamp is the pin itself, so any lock change refetches everything.
pins="$(python3 - "$ROOT/spec/koreader-lock.json" "$platform" <<'PY'
import json, sys
pin = json.load(open(sys.argv[1], encoding="utf-8"))["luals"]
sha = pin["sha256"].get(sys.argv[2])
if not sha:
    sys.exit(f"provision-luals: no sha256 for {sys.argv[2]} in koreader-lock.json")
print(pin["version"], sha, pin["koreader"]["commit"], pin["koreader"]["base_commit"], sep="\n")
print(json.dumps([sys.argv[2], pin], sort_keys=True))
PY
)"
{ read -r version; read -r sha256; read -r ko_commit; read -r base_commit; read -r stamp; } <<< "$pins"

if [[ "$(cat "$CACHE/stamp" 2>/dev/null || true)" == "$stamp" ]]; then
  printf '%s\n' "$CACHE"
  exit 0
fi

mkdir -p "$(dirname "$CACHE")"
tmp="$(mktemp -d "$(dirname "$CACHE")/.luals.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT

echo "provision-luals: fetching lua-language-server $version ($platform) and KOReader sources" >&2
asset="lua-language-server-$version-$platform.tar.gz"
curl -fsSL --retry 3 -o "$tmp/$asset" "https://github.com/LuaLS/lua-language-server/releases/download/$version/$asset"
python3 - "$tmp/$asset" "$sha256" <<'PY'
import hashlib, sys
digest = hashlib.sha256(open(sys.argv[1], "rb").read()).hexdigest()
if digest != sys.argv[2]:
    sys.exit(f"provision-luals: sha256 mismatch for {sys.argv[1]}: got {digest}, pinned {sys.argv[2]}")
PY
mkdir "$tmp/server"
tar -xzf "$tmp/$asset" -C "$tmp/server"
rm "$tmp/$asset"

# Fetching by commit lets git verify the content; only the folder the checker reads is kept.
fetch_dir() {
  local repo="$1" commit="$2" dir="$3" src="$tmp/src-$3"
  git init -q "$src"
  git -C "$src" fetch -q --depth=1 --filter=blob:none "https://github.com/koreader/$repo.git" "$commit"
  git -C "$src" sparse-checkout set "$dir"
  git -C "$src" -c advice.detachedHead=false checkout -q FETCH_HEAD
  [[ "$(git -C "$src" rev-parse HEAD)" == "$commit" && -d "$src/$dir" ]] || {
    echo "provision-luals: $repo $commit has no $dir/" >&2
    exit 1
  }
  mv "$src/$dir" "$tmp/$dir"
  rm -rf "$src"
}
fetch_dir koreader "$ko_commit" frontend
fetch_dir koreader-base "$base_commit" ffi

printf '%s\n' "$stamp" > "$tmp/stamp"
rm -rf "$CACHE"
mv "$tmp" "$CACHE"
trap - EXIT
printf '%s\n' "$CACHE"
