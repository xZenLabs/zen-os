-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Updater part: version compare, release asset checks and release notes.
---@param ctx table
return function(ctx)
    local _ = require("gettext")
    local json = require("json")
    local MarkdownText = require("common/ui/markdown_text")
    local logger, Install, PLUGIN_ROOT = ctx.logger, ctx.Install, ctx.PLUGIN_ROOT
    local RELEASE_ASSET_NAME = ctx.RELEASE_ASSET_NAME
    local TRUSTED_RELEASE_REPOS, TRUSTED_DL_HOSTS = ctx.TRUSTED_RELEASE_REPOS, ctx.TRUSTED_DL_HOSTS

    --- Parse major/minor/patch integers from version strings like "v1.2.3",
    --- "1.2.3", or "1.2.3-beta1". Returns nums + a boolean for pre-release and
    --- the trailing integer from the pre-release label (e.g. 3 for "beta3") so
    --- that "1.2.1-beta3" compares greater than "1.2.1-beta2".
    local function parse_semver(v)
        v = (v or ""):match("^v?(.+)$") or ""
        local base = v:match("^([%d%.]+)") or ""
        local pre_str = v:match("^[%d%.]+[-+](.+)$") or ""
        local is_pre = pre_str ~= ""
        local pre_num = tonumber(pre_str:match("(%d+)$")) or 0
        local maj, min, pat = base:match("^(%d+)%.(%d+)%.?(%d*)$")
        return tonumber(maj) or 0, tonumber(min) or 0, tonumber(pat) or 0, is_pre, pre_num
    end

    local function semver_base(v)
        local maj, min, pat = parse_semver(v)
        return string.format("%d.%d.%d", maj, min, pat)
    end

    --- Returns true when version string a is strictly greater than b.
    --- Stable "1.2.3" > pre-release "1.2.3-beta1" per semver precedence rules.
    --- Among pre-releases with the same base, compares trailing number (beta3 > beta2).
    local function semver_gt(a, b)
        local a1, a2, a3, a_pre, a_pn = parse_semver(a)
        local b1, b2, b3, b_pre, b_pn = parse_semver(b)
        if a1 ~= b1 then return a1 > b1 end
        if a2 ~= b2 then return a2 > b2 end
        if a3 ~= b3 then return a3 > b3 end
        -- same numbers: stable beats pre-release
        if a_pre ~= b_pre then return not a_pre end
        -- both pre-release: compare trailing number (e.g. beta3 > beta2)
        if a_pre then return a_pn > b_pn end
        return false
    end

    local function semver_eq(a, b)
        return (not semver_gt(a, b)) and (not semver_gt(b, a))
    end

    --- Entries newer than version `from` and no newer than `to`, in the order given.
    local function entries_between(entries, from, to)
        local between = {}
        for _i, entry in ipairs(entries) do
            if semver_gt(entry.version, from) and not semver_gt(entry.version, to) then
                between[#between + 1] = entry
            end
        end
        return between
    end

    --- Read the current plugin version from _meta.lua.
    local function get_current_version()
        if not PLUGIN_ROOT then return "0.0.0" end
        local ok, meta = pcall(dofile, PLUGIN_ROOT .. "/_meta.lua")
        if ok and type(meta) == "table" and meta.version then
            return meta.version
        end
        return "0.0.0"
    end

    local function parse_sha256_digest(digest)
        if type(digest) ~= "string" then return nil end
        local sha = digest:match("^sha256:([0-9a-fA-F]+)$")
            or digest:match("^([0-9a-fA-F]+)$")
        if not Install().is_sha256(sha) then return nil end
        return sha:lower()
    end

    --- Validate release asset origin URL before use.
    local function is_valid_asset_url(url)
        local scheme, host, path = Install().parse_url(url)
        if not scheme or scheme ~= "https" then return false end
        if not TRUSTED_DL_HOSTS[host] then return false end
        if not path then return false end
        if host == "github.com" then
            -- parse_url includes query string in path; strip query/fragment for filename checks.
            local asset_path = path:match("^([^%?#]+)") or path
            local normalized_path = asset_path:lower()
            local asset_suffix = ("/" .. RELEASE_ASSET_NAME):lower()
            local repo_path = normalized_path:match("^(/[^/]+/[^/]+)/releases/download/")
            if not repo_path or not TRUSTED_RELEASE_REPOS[repo_path] then return false end
            if normalized_path:sub(-#asset_suffix) ~= asset_suffix then return false end
        end
        return true
    end

    local function parse_release_api_url(url)
        local scheme, host, path = Install().parse_url(url)
        if scheme ~= "https" or host ~= "api.github.com" or not path then return nil, false end
        local api_path = path:match("^([^%?#]+)") or path
        local owner, repo, release_id = api_path:match("^/repos/([^/]+)/([^/]+)/releases/?(%d*)$")
        if owner and repo then
            return string.format("/%s/%s", owner, repo):lower(), release_id == ""
        end
        if api_path:match("^/repositories/%d+/releases$") then
            return nil, true
        end
        return nil, false
    end

    --- Get plugin asset metadata from a decoded release object.
    local function get_asset_info(release)
        if not release or type(release.assets) ~= "table" then
            return nil, "missing_assets_table"
        end
        local canonical_repo = parse_release_api_url(release.url)
        if canonical_repo then
            TRUSTED_RELEASE_REPOS[canonical_repo] = true
        end
        for _i, asset in ipairs(release.assets) do
            if asset.name == RELEASE_ASSET_NAME then
                if is_valid_asset_url(asset.browser_download_url) then
                    return {
                        url = asset.browser_download_url,
                        sha256 = parse_sha256_digest(asset.digest),
                    }, nil
                end
                logger.warn(
                    "rejected asset URL tag=",
                    tostring(release.tag_name),
                    "url=",
                    tostring(asset.browser_download_url)
                )
                return nil, "invalid_asset_url"
            end
        end
        return nil, "missing_named_asset"
    end

    local function normalize_release_notes(notes)
        if type(notes) ~= "string" then
            return _("No changelog provided.")
        end
        notes = notes:gsub("\r\n", "\n"):gsub("\r", "\n")
        notes = notes:gsub("<details><summary>Benchmark</summary>.*", "") -- CI-appended report
        notes = notes:gsub("^%s+", ""):gsub("%s+$", "")
        if notes == "" then
            return _("No changelog provided.")
        end
        return notes
    end

    local function normalize_whats_changed_line(line)
        local heading = line:match("^%s*##%s*(.-)%s*$")
        if not heading then
            return nil
        end
        local lower = heading:lower()
        if lower == "what's changed" or lower == "what’s changed" then
            return "## " .. _("What's changed")
        end
        return nil
    end

    local function render_release_text(entry)
        local label = entry.version ~= "" and ("v" .. entry.version) or (entry.tag or _("unknown"))
        local lines = {}
        local notes = normalize_release_notes(entry.notes)
        for raw in (notes .. "\n"):gmatch("(.-)\n") do
            local line = raw:gsub("\r", "")
            local normalized = normalize_whats_changed_line(line)
            lines[#lines + 1] = normalized or line
        end
        return MarkdownText.bold(label) .. "\n"
            .. MarkdownText.render_fragment(table.concat(lines, "\n"))
    end

    local function sort_entries_most_recent(entries)
        table.sort(entries, function(a, b)
            local a_time = type(a.release_time) == "string" and a.release_time or ""
            local b_time = type(b.release_time) == "string" and b.release_time or ""
            if a_time ~= b_time then
                return a_time > b_time
            end
            local a_idx = tonumber(a.source_index) or 0
            local b_idx = tonumber(b.source_index) or 0
            return a_idx < b_idx
        end)
    end

    --- Decode a releases list JSON body into installable release entries.
    local function parse_release_entries(body)
        local ok, releases = pcall(json.decode, body)
        if not ok or type(releases) ~= "table" then
            logger.warn("JSON decode failed")
            return nil
        end
        local decoded_count = #releases
        if decoded_count == 0 then
            if type(releases.message) == "string" then
                logger.warn(
                    "releases API returned non-list payload message=",
                    releases.message,
                    "status=",
                    tostring(releases.status)
                )
            else
                logger.warn("decoded releases list is empty")
            end
        end
        local entries = {}
        local drop_missing_assets_table = 0
        local drop_missing_named_asset = 0
        local drop_invalid_asset_url = 0
        for _i, release in ipairs(releases) do
            local asset, reason = get_asset_info(release)
            if asset then
                local tag = release.tag_name
                table.insert(entries, {
                    tag = tag,
                    version = tag and (tag:match("^v?(.+)$") or tag) or "",
                    url = asset.url,
                    sha256 = asset.sha256,
                    prerelease = release.prerelease == true,
                    notes = normalize_release_notes(release.body),
                    release_time = release.published_at or release.created_at or "",
                    source_index = _i,
                })
            elseif reason == "missing_assets_table" then
                drop_missing_assets_table = drop_missing_assets_table + 1
            elseif reason == "missing_named_asset" then
                drop_missing_named_asset = drop_missing_named_asset + 1
            elseif reason == "invalid_asset_url" then
                drop_invalid_asset_url = drop_invalid_asset_url + 1
            end
        end
        sort_entries_most_recent(entries)
        logger.dbg(
            "parse_release_entries total=",
            decoded_count,
            "accepted=",
            #entries,
            "drop_missing_assets_table=",
            drop_missing_assets_table,
            "drop_missing_named_asset=",
            drop_missing_named_asset,
            "drop_invalid_asset_url=",
            drop_invalid_asset_url
        )
        return entries
    end

    --- Filter installable entries by channel. Stable: releases only.
    --- Beta: releases + beta prereleases, preferring stable for the same M.m.p base.
    local function is_beta_release(entry)
        return not entry.prerelease or entry.version:match("%-beta%d*$") ~= nil
    end

    local function filter_entries_for_channel(entries, channel)
        local filtered = {}
        if channel == "stable" then
            local skipped_prerelease = 0
            for _i, entry in ipairs(entries) do
                if not entry.prerelease then
                    table.insert(filtered, entry)
                else
                    skipped_prerelease = skipped_prerelease + 1
                end
            end
            logger.dbg(
                "filter channel=stable in=",
                #entries,
                "out=",
                #filtered,
                "skipped_prerelease=",
                skipped_prerelease
            )
            return filtered
        end

        local base_index = {}
        local replaced_with_stable = 0
        for _i, entry in ipairs(entries) do
            if is_beta_release(entry) then
                local base = semver_base(entry.tag)
                local idx = base_index[base]
                if not idx then
                    table.insert(filtered, entry)
                    base_index[base] = #filtered
                else
                    local existing = filtered[idx]
                    if existing.prerelease and not entry.prerelease then
                        filtered[idx] = entry
                        replaced_with_stable = replaced_with_stable + 1
                    end
                end
            end
        end
        logger.dbg(
            "filter channel=beta in=",
            #entries,
            "out=",
            #filtered,
            "replaced_with_stable=",
            replaced_with_stable
        )
        return filtered
    end

    -- Changelog should show all channel entries in chronological order without
    -- collapsing prerelease/stable siblings that share the same semver base.
    local function filter_changelog_entries_for_channel(entries, channel)
        if channel == "stable" then
            local stable = {}
            for _i, entry in ipairs(entries) do
                if not entry.prerelease then
                    table.insert(stable, entry)
                end
            end
            logger.dbg(
                "changelog stable filter in=",
                #entries,
                "out=",
                #stable
            )
            return stable
        end

        local beta = {}
        for _i, entry in ipairs(entries) do
            if is_beta_release(entry) then
                table.insert(beta, entry)
            end
        end
        logger.dbg("changelog beta filter in=", #entries, "out=", #beta)
        return beta
    end

    ctx.parse_semver, ctx.semver_base, ctx.semver_gt, ctx.semver_eq = parse_semver, semver_base, semver_gt, semver_eq
    ctx.entries_between, ctx.get_current_version = entries_between, get_current_version
    ctx.is_valid_asset_url, ctx.parse_release_api_url = is_valid_asset_url, parse_release_api_url
    ctx.render_release_text, ctx.parse_release_entries = render_release_text, parse_release_entries
    ctx.filter_entries_for_channel = filter_entries_for_channel
    ctx.filter_changelog_entries_for_channel = filter_changelog_entries_for_channel
end
