-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Standard ZenOS logger; adapts KOReader's logger backend.
---@class ZenLoggerModule
local M = {}

local _logger
local _original = {}
local _enabled = {}
local _installed = false
local _plugin_root
local _now

local LEVELS = { "dbg", "info", "warn", "err" }
M.SLOW_THRESHOLD_MS = 500

-- KOReader dumps every raw evdev event (~640 lines/s under a finger or pen);
-- logging them keeps input busy enough to starve the hold timer.
local function is_input_dump(message)
    return type(message) == "string" and message:find("^input event => ") ~= nil
end

local function has_network_identifiers(...)
    for i = 1, select("#", ...) do
        local message = select(i, ...)
        -- Every identifier below needs ":", "=" or "."; most log lines exit here.
        if type(message) == "string" and message:find("[:=%.]") then
            local network = message:match("NetworkMgr:%s*(.*)")
                or message:match("WpaSupplicant:%s*(.*)")
            if network then
                network = network:lower()
                if network:find("ssid", 1, true) or network:find("to network", 1, true)
                        or network:find("on preferred network", 1, true)
                        or network:find("connected network:", 1, true)
                        or network:find("current network:", 1, true)
                        or network == "interface" or network:find("is up @", 1, true) then
                    return true
                end
            end
            if message:find("%f[%w][eE]?[sS][sS][iI][dD]%W*[=:]")
                    or message:find("%f[%w][iI][pP]%W*[=:]")
                    or message:find("%d+%.%d+%.%d+%.%d+")
                    or message:find("%f[%w_:%.][%x:]*::[%x:%.]*%f[^%w_:%.]")
                    or message:find("%f[%w_:%.]%x+:%x+:%x+:%x+:%x+:%x+:%x+:%x+%f[^%w_:%.]") then
                return true
            end
        end
    end
    return false
end

---@param data string
---@return string
function M.redactNetworkLog(data)
    local lines, network_dump = {}, false
    for line in (data .. "\n"):gmatch("(.-)\n") do
        if network_dump and line:match("^[%d/%.%-]+%-%d%d:%d%d:%d%d%s") then
            network_dump = false
        end
        if network_dump then
            if line:match("^}%s*$") then network_dump = false end
        elseif has_network_identifiers(line) then
            network_dump = line:find("WpaSupplicant:", 1, true) ~= nil
                and line:match("{%s*$") ~= nil
        else
            lines[#lines + 1] = line
        end
    end
    return table.concat(lines, "\n")
end

local function get_plugin_root()
    if _plugin_root ~= nil then return _plugin_root end
    local source = debug.getinfo(1, "S").source or ""
    _plugin_root = source:match("^@(.+)/common/core/zen_logger%.lua$") or false
    return _plugin_root
end

local function feature_from_source(source)
    local root = get_plugin_root()
    if type(source) ~= "string" or source:sub(1, 1) ~= "@" or not root then
        return nil
    end
    local path = source:sub(2)
    if path:sub(1, #root) ~= root then return nil end
    return path:sub(#root + 2):match("^(.+)%.lua$") -- module name: file names repeat across folders
end

local function strip_legacy_prefix(message)
    message = message:gsub("^%[?[Zz]en[Oo][Ss]%]?[%s:]*", "")
    message = message:gsub("^%[?[Zz]en[Uu][Ii]%]?[%s:]*", "")
    message = message:gsub("^%[?[Zz]en[ _%-][Uu][Ii]%]?[%s:]*", "")
    message = message:gsub("^%b[]:%s*", "")
    message = message:gsub("^ZenUpdater:%s*", "")
    message = message:gsub("^ZenBugReporter:%s*", "")
    message = message:gsub("^ZenScreen:%s*", "")
    message = message:gsub("^ZenHeader:%s*", "")
    message = message:gsub("^zen%-coll:%s*", "")
    return message
end

local function emit(level, feature, args)
    if not _enabled[level] then return end
    if has_network_identifiers(unpack(args)) then return end
    if type(args[1]) == "string" then
        args[1] = string.format("ZenOS: [%s] %s", feature, strip_legacy_prefix(args[1]))
    else
        table.insert(args, 1, string.format("ZenOS: [%s]", feature))
    end
    return _original[level](unpack(args))
end

local function emit_performance(feature, message, elapsed_ms, ...)
    elapsed_ms = math.floor((tonumber(elapsed_ms) or 0) + 0.5)
    local level = elapsed_ms >= M.SLOW_THRESHOLD_MS and "warn" or "dbg"
    if not _enabled[level] then return end
    local args = { message }
    for i = 1, select("#", ...) do
        args[#args + 1] = select(i, ...)
    end
    args[#args + 1] = "elapsed_ms="
    args[#args + 1] = elapsed_ms
    if elapsed_ms >= M.SLOW_THRESHOLD_MS then
        args[1] = "SLOW: " .. tostring(message)
        args[#args + 1] = "slow_threshold_ms="
        args[#args + 1] = M.SLOW_THRESHOLD_MS
        return emit(level, feature, args)
    end
    return emit(level, feature, args)
end

local function emit_measurement(feature, message, elapsed_ms, ...)
    if not _enabled.dbg then return end
    elapsed_ms = math.floor((tonumber(elapsed_ms) or 0) * 10 + 0.5) / 10
    ---@type any[]
    local args = { "PERF: " .. tostring(message) }
    for i = 1, select("#", ...) do
        args[#args + 1] = select(i, ...)
    end
    args[#args + 1] = "elapsed_ms="
    args[#args + 1] = elapsed_ms
    return emit("dbg", feature, args)
end

---@return number
function M.now()
    if not _now then
        local ok, socket = pcall(require, "socket")
        _now = ok and socket and type(socket.gettime) == "function"
            and socket.gettime or os.clock
    end
    return _now()
end

---@return table
function M.install()
    if _installed then return _logger end

    _logger = require("logger") -- lint: allow logger this is the adapter around it
    local levels = _logger.levels or { dbg = 1, info = 2, warn = 3, err = 4 }
    local function set_enabled(active_level)
        active_level = levels[active_level] or tonumber(active_level)
        if not active_level then
            for _i, level in ipairs(LEVELS) do
                local info = debug.getinfo(_logger[level], "u")
                _enabled[level] = not info or info.nups > 0
            end
            return
        end
        for _i, level in ipairs(LEVELS) do
            _enabled[level] = (levels[level] or math.huge) >= active_level
        end
    end
    set_enabled(_logger.level)
    local wrappers = {}
    for _i, level in ipairs(LEVELS) do
        wrappers[level] = function(...)
            if not _enabled[level] then return end
            if is_input_dump(...) or has_network_identifiers(...) then return end
            -- Tagged already, by a later copy of this module (specs, an update swap) or brand_migration.
            local first = ...
            if type(first) == "string" and first:sub(1, 8) == "ZenOS: [" then return _original[level](...) end
            local source = debug.getinfo(2, "S").source
            local feature = feature_from_source(source)
            if feature then
                return emit(level, feature, { ... })
            end
            return _original[level](...)
        end
    end
    local function wrap_levels(active_level)
        set_enabled(active_level)
        for _i, level in ipairs(LEVELS) do
            if _logger[level] ~= wrappers[level] then -- a setLevel that swapped nothing in keeps ours
                _original[level] = _logger[level]
                _logger[level] = wrappers[level]
            end
        end
    end
    wrap_levels()
    if type(_logger.setLevel) == "function" then
        local original_set_level = _logger.setLevel
        _logger.setLevel = function(self, active_level, ...)
            local result = original_set_level(self, active_level, ...)
            wrap_levels(active_level)
            return result
        end
    end
    _installed = true
    return _logger
end

---@class ZenLogger
---@field dbg fun(...: any)
---@field info fun(...: any)
---@field warn fun(...: any)
---@field err fun(...: any)
---@field isEnabled fun(level: string): boolean
---@field perf fun(message: any, elapsed_ms: number?, ...: any)
---@field measure fun(message: any, elapsed_ms: number?, ...: any)

---@param feature? string
---@return ZenLogger
function M.new(feature)
    M.install()
    feature = feature or "unknown"
    local logger = {}
    local function method(level)
        return function(...)
            if not _enabled[level] then return end
            local source = debug.getinfo(2, "S").source
            return emit(level, feature_from_source(source) or feature, { ... })
        end
    end
    for _i, level in ipairs(LEVELS) do
        logger[level] = method(level)
    end
    logger.isEnabled = function(level) return _enabled[level] == true end
    logger.perf = function(message, elapsed_ms, ...)
        local level = (tonumber(elapsed_ms) or 0) >= M.SLOW_THRESHOLD_MS
            and "warn" or "dbg"
        if not _enabled[level] then return end
        local source = debug.getinfo(2, "S").source
        return emit_performance(feature_from_source(source) or feature, message, elapsed_ms, ...)
    end
    logger.measure = function(message, elapsed_ms, ...)
        if not _enabled.dbg then return end
        local source = debug.getinfo(2, "S").source
        return emit_measurement(feature_from_source(source) or feature, message, elapsed_ms, ...)
    end
    return logger
end

return M
