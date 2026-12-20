#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-only
# Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

# Archive a stable release and its pinned KOReader set to archive.org.
# Usage: archive_release.sh <tag>
# Env: GH_TOKEN, IA_ACCESS_KEY_ID, IA_SECRET_ACCESS_KEY,
#      IA_COLLECTION, IA_PREFIX, ARCHIVE_DRY_RUN=1 (stage only, upload nothing)
set -euo pipefail

TAG=${1:?usage: archive_release.sh <tag>}
REPO=${GITHUB_REPOSITORY:-xZenLabs/zen-os}
KO_REPO=koreader/koreader
COLLECTION=${IA_COLLECTION:-open_source_software}
PREFIX=${IA_PREFIX:-zenos}
DRY=${ARCHIVE_DRY_RUN:-}

[[ $TAG =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "Not a stable tag: $TAG" >&2; exit 1; }
if [[ -z $DRY && ( -z ${IA_ACCESS_KEY_ID:-} || -z ${IA_SECRET_ACCESS_KEY:-} ) ]]; then
    echo "::notice::Internet Archive credentials not set; skipping archive of $TAG."
    exit 0
fi

# SHA256SUMS is uploaded last, so its presence means the item is complete.
has_marker() {
    curl -fsSL --retry 3 "https://archive.org/metadata/$1/files" |
        jq -e 'any(.result[]?; .name == "SHA256SUMS")' > /dev/null
}

write_sums() {
    (cd "$1" && rm -f SHA256SUMS && sha256sum -- * > ../sums.tmp && mv ../sums.tmp SHA256SUMS)
}

sums_json() {
    jq -Rn '[inputs | capture("^(?<sha256>[0-9a-f]{64})  (?<name>.+)$")]' "$1"
}

# ia only retries S3 503s; --checksum makes a rerun skip what already landed.
ia_upload() {
    local n=1
    until ia upload "$@" --retries 10 --checksum --verify --no-derive; do
        (( n++ < 3 )) || return 1
        echo "::warning::ia upload failed; retrying ($n/3)"
        sleep 60
    done
}

upload() { # <id> <dir> <key:value>...
    local id=$1 dir=$2 m f
    shift 2
    if [[ -n $DRY ]]; then
        echo "[dry run] $id ($COLLECTION):"
        ls -l "$dir"
        return
    fi
    local meta=(--metadata="mediatype:software" --metadata="collection:$COLLECTION") payload=()
    for m in "$@"; do meta+=(--metadata="$m"); done
    for f in "$dir"/*; do [[ ${f##*/} == SHA256SUMS ]] || payload+=("$f"); done
    ia_upload "$id" "${payload[@]}" "${meta[@]}"
    ia_upload "$id" "$dir/SHA256SUMS"
}

ZEN_ID="$PREFIX-release-$TAG"
if has_marker "$ZEN_ID"; then
    echo "$ZEN_ID is already archived."
    exit 0
fi

WORK=$(mktemp -d)
[[ -n $DRY ]] || trap 'rm -rf "$WORK"' EXIT
KO_DIR="$WORK/koreader" ZEN_DIR="$WORK/zenos"
mkdir "$KO_DIR" "$ZEN_DIR"

# KOReader version this release was tested against; older tags predate the lock file.
if LOCK=$(gh api -H 'Accept: application/vnd.github.raw' \
    "repos/$REPO/contents/spec/koreader-lock.json?ref=$TAG" 2>&1); then
    KO_TAG=$(jq -r '.stable.tag // empty' <<< "$LOCK")
elif [[ $LOCK == *"HTTP 404"* ]]; then
    KO_TAG=
else
    echo "$LOCK" >&2
    exit 1
fi

KO_JSON=null
if [[ -n $KO_TAG ]]; then
    KO_ID="$PREFIX-koreader-$KO_TAG"
    KO_URL="https://github.com/$KO_REPO/releases/tag/$KO_TAG"
    if has_marker "$KO_ID"; then
        echo "$KO_ID is already archived."
        curl -fsSL --retry 3 "https://archive.org/download/$KO_ID/SHA256SUMS" -o "$KO_DIR/SHA256SUMS"
    else
        gh release download "$KO_TAG" --repo "$KO_REPO" --dir "$KO_DIR"
        gh api "repos/$KO_REPO/releases/tags/$KO_TAG" \
            --jq '.assets[] | select(.digest) | "\(.digest | ltrimstr("sha256:"))  \(.name)"' > "$WORK/digests"
        [[ ! -s $WORK/digests ]] || (cd "$KO_DIR" && sha256sum -c --quiet "$WORK/digests")
        # Release tarballs omit submodules, so snapshot the full source tree.
        git -c advice.detachedHead=false clone --quiet --depth 1 --branch "$KO_TAG" --recurse-submodules --shallow-submodules \
            "https://github.com/$KO_REPO.git" "$WORK/koreader-$KO_TAG"
        tar --exclude=.git -cJf "$KO_DIR/koreader-source-$KO_TAG.tar.xz" -C "$WORK" "koreader-$KO_TAG"
        write_sums "$KO_DIR"
        upload "$KO_ID" "$KO_DIR" \
            "title:KOReader $KO_TAG (all platforms)" \
            "creator:KOReader contributors" \
            "subject:KOReader" \
            "licenseurl:https://www.gnu.org/licenses/agpl-3.0.html" \
            "source:$KO_URL" \
            "description:Unmodified mirror of the KOReader $KO_TAG release packages for every platform, with a full source snapshot. Kept alongside the ZenOS releases tested against it. Upstream: $KO_URL"
    fi
    KO_JSON=$(jq -n --arg tag "$KO_TAG" --arg item "$KO_ID" --arg upstream "$KO_URL" \
        --argjson files "$(sums_json "$KO_DIR/SHA256SUMS")" \
        '{tag: $tag, item: $item, url: "https://archive.org/details/\($item)", upstream: $upstream, files: $files}')
fi

# Published assets, not a rebuild, so the archive matches what users installed.
gh release download "$TAG" --repo "$REPO" --dir "$ZEN_DIR"
gh release download "$TAG" --repo "$REPO" --dir "$ZEN_DIR" --archive=tar.gz
REL=$(gh release view "$TAG" --repo "$REPO" --json body,publishedAt,url)
COMMIT=$(gh api "repos/$REPO/commits/$TAG" --jq .sha)
LICENSE_KEY=$(gh api "repos/$REPO/license?ref=$TAG" --jq .license.key) # gpl-3.0 before 5.0.0
PUBLISHED=$(jq -r .publishedAt <<< "$REL")
ZEN_URL=$(jq -r .url <<< "$REL")
jq -r .body <<< "$REL" > "$ZEN_DIR/release_notes.md"

write_sums "$ZEN_DIR"
jq -n --arg tag "$TAG" --arg commit "$COMMIT" --arg published "$PUBLISHED" \
    --arg item "$ZEN_ID" --arg upstream "$ZEN_URL" \
    --argjson files "$(sums_json "$ZEN_DIR/SHA256SUMS")" --argjson koreader "$KO_JSON" \
    '{zenos: {tag: $tag, commit: $commit, published: $published, item: $item,
        url: "https://archive.org/details/\($item)", upstream: $upstream, files: $files},
      koreader: $koreader}' > "$ZEN_DIR/manifest.json"
write_sums "$ZEN_DIR"

DESC="ZenOS $TAG, a clean, minimal interface for KOReader. Release: $ZEN_URL"
[[ -z $KO_TAG ]] || DESC+=" Tested against KOReader $KO_TAG: https://archive.org/details/$KO_ID"
upload "$ZEN_ID" "$ZEN_DIR" \
    "title:ZenOS $TAG" \
    "creator:ZenLabs" \
    "subject:ZenOS" \
    "subject:KOReader" \
    "date:${PUBLISHED%%T*}" \
    "licenseurl:https://www.gnu.org/licenses/$LICENSE_KEY.html" \
    "source:$ZEN_URL" \
    "description:$DESC"

if [[ -n $DRY ]]; then
    cat "$ZEN_DIR/manifest.json"
    echo "Staged in $WORK"
fi
