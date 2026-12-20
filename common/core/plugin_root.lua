-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Absolute path of the plugin root. debug.getinfo gives a relative source path on some installs,
-- so it is resolved against lfs.currentdir().
local src = debug.getinfo(1, "S").source or ""
---@alias ZenPluginRoot string
---@type ZenPluginRoot?
local path = (src:sub(1, 1) == "@") and src:sub(2):match("^(.*)/common/core/[^/]+$") or nil
if path and path:sub(1, 1) ~= "/" then
    local ok, lfs = pcall(require, "libs/libkoreader-lfs")
    local cwd = ok and lfs and lfs.currentdir()
    if cwd then path = cwd .. "/" .. path end
end
return path
