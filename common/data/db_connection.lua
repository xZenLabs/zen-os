-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Shared SQLite path resolution and connections, so each database module does not duplicate them.

local SQ3 = require("lua-ljsqlite3/init")
local logger = require("common/core/zen_logger").new("db_connection")

---@class ZenDbConnection
local M = {}

-- Returns the filesystem path to statistics.sqlite3.
-- Tries the primary location first; falls back to the settings subdir.
---@return string
function M.getStatsDbPath()
    local DataStorage = require("datastorage")
    local lfs = require("libs/libkoreader-lfs")
    local primary = DataStorage:getDataDir() .. "/statistics.sqlite3"
    if lfs.attributes(primary, "mode") == "file" then return primary end
    local fallback = DataStorage:getSettingsDir() .. "/statistics.sqlite3"
    if lfs.attributes(fallback, "mode") == "file" then return fallback end
    return primary
end

-- Returns true when a readable SQLite file exists at path.
---@param path string
---@return boolean
function M.isAvailable(path)
    local lfs = require("libs/libkoreader-lfs")
    return lfs.attributes(path, "mode") == "file"
end

-- Opens a SQLite connection to path.
-- Returns (conn, nil) on success, (nil, errmsg) on failure.
---@param path string
---@return table?
---@return string?
function M.open(path)
    if not M.isAvailable(path) then
        return nil, "file not found: " .. tostring(path)
    end
    local ok, conn = pcall(SQ3.open, path)
    if not ok then
        logger.warn("failed to open", path, ":", conn)
        return nil, tostring(conn)
    end
    return conn, nil
end

return M
