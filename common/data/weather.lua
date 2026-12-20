-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Open-Meteo weather (no key): last result cached per location, fetched in a subprocess only when already online.
local _ = require("gettext")
local logger = require("common/core/zen_logger").new("weather")

---@class ZenWeatherLocation
---@field lat number
---@field lon number

---@class ZenWeatherDay
---@field date string YYYY-MM-DD at the location
---@field code integer
---@field max number °C
---@field min number °C

---@class ZenWeatherResult
---@field temp number °C
---@field code integer
---@field is_day boolean
---@field days ZenWeatherDay[]
---@field fetched integer os.time() of the fetch
---@field offset? integer the location's UTC offset in seconds

---@class ZenWeatherPlace
---@field name string
---@field label string name, region, country
---@field lat number
---@field lon number

---@class ZenWeatherRefreshOptions
---@field owner? string widget instance whose callback this replaces (also refreshed on reconnect)
---@field force? boolean ignore freshness and the retry back-off

---@class ZenWeather
local M = {}

M.FRESH_SECONDS = 3 * 3600
M.RETRY_SECONDS = 30 * 60 -- after any attempt, until the next connect
local KEEP_SECONDS = 7 * 86400
local DEADLINE_SECONDS = 75 -- http.get: 30 s, one retry
local POLL_SECONDS = 0.5
local FORECAST_HOST = "api.open-meteo.com"
local GEOCODING_HOST = "geocoding-api.open-meteo.com"
local HEADERS = { ["User-Agent"] = "ZenOS weather (https://github.com/xZenLabs/zen-os)" }

-- WMO weather codes: label, icon.
local CLEAR = { _("Clear"), "clear" }
local DRIZZLE = { _("Drizzle"), "rain" }
local FREEZING = { _("Freezing rain"), "rain" }
local RAIN = { _("Rain"), "rain" }
local SNOW = { _("Snow"), "snow" }
local SHOWERS = { _("Showers"), "rain" }
local SNOW_SHOWERS = { _("Snow showers"), "snow" }
local THUNDER = { _("Thunderstorm"), "thunder" }
local FOG = { _("Fog"), "fog" }
local CONDITIONS = {
    [0] = CLEAR, [1] = { _("Mostly clear"), "clear" },
    [2] = { _("Partly cloudy"), "partly" }, [3] = { _("Cloudy"), "cloud" },
    [45] = FOG, [48] = FOG,
    [51] = DRIZZLE, [53] = DRIZZLE, [55] = DRIZZLE, [56] = FREEZING, [57] = FREEZING,
    [61] = RAIN, [63] = RAIN, [65] = RAIN, [66] = FREEZING, [67] = FREEZING,
    [71] = SNOW, [73] = SNOW, [75] = SNOW, [77] = SNOW,
    [80] = SHOWERS, [81] = SHOWERS, [82] = SHOWERS, [85] = SNOW_SHOWERS, [86] = SNOW_SHOWERS,
    [95] = THUNDER, [96] = THUNDER, [97] = THUNDER, [99] = THUNDER,
}

local store -- LuaSettings over the cache file, opened on first use
local running = {} -- key -> true while a fetch runs
local attempted = {} -- key -> os.time() of the last fetch start
local watchers = {} -- key -> { location =, fns = { [owner] = fn } }
local searching = false

---@param code? integer
---@param is_day? boolean
---@return string label
---@return string icon icon name under icons/
function M.condition(code, is_day)
    local entry = CONDITIONS[tonumber(code) or -1] or { _("Unknown"), "cloud" }
    local icon = entry[2]
    if icon == "clear" and is_day == false then icon = "night" end
    return entry[1], "weather_" .. icon
end

---@param location any
---@return boolean
function M.validLocation(location)
    if type(location) ~= "table" then return false end
    local lat, lon = tonumber(location.lat), tonumber(location.lon)
    return lat ~= nil and lon ~= nil and lat >= -90 and lat <= 90 and lon >= -180 and lon <= 180
end

-- ~1 km grid: the cache key and all that is sent.
local function key_of(location)
    return string.format("%.2f,%.2f", location.lat, location.lon)
end

---@param age? number seconds since the fetch
---@return boolean
function M.isFresh(age)
    return age ~= nil and age >= 0 and age < M.FRESH_SECONDS -- a future fetch time (clock jump) is stale
end

local function cache()
    if not store then
        store = require("luasettings"):open(require("config/preset_store").rootDir() .. "/weather_cache.lua")
    end
    return store
end

-- Already connected; never turns Wi-Fi on or prompts.
---@return boolean
function M.isOnline()
    local ok, connected = pcall(function()
        return require("ui/network/manager"):isConnected()
    end)
    return ok and connected == true
end

---@param location ZenWeatherLocation
---@return ZenWeatherResult? result
---@return number? age seconds since it was fetched
function M.get(location)
    if not M.validLocation(location) then return nil end
    local entry = cache():readSetting(key_of(location))
    if type(entry) ~= "table" or type(entry.fetched) ~= "number" then return nil end
    return entry, os.time() - entry.fetched
end

local function decode(body)
    if type(body) == "table" then return body end
    if type(body) ~= "string" or body == "" then return nil end
    local ok, data = pcall(require("json").decode, body)
    return ok and type(data) == "table" and data or nil
end

---@param body string|table forecast JSON
---@param now? integer
---@return ZenWeatherResult?
function M.parseForecast(body, now)
    local data = decode(body)
    local current = type(data) == "table" and data.current
    if not data or type(current) ~= "table" or type(current.temperature_2m) ~= "number"
            or type(current.weather_code) ~= "number" then return nil end
    local days = {}
    local daily = type(data.daily) == "table" and data.daily or {}
    local dates, codes = daily.time, daily.weather_code
    local maxs, mins = daily.temperature_2m_max, daily.temperature_2m_min
    if type(dates) == "table" and type(codes) == "table" and type(maxs) == "table" and type(mins) == "table" then
        for i, date in ipairs(dates) do
            if type(date) == "string" and type(codes[i]) == "number"
                    and type(maxs[i]) == "number" and type(mins[i]) == "number" then
                days[#days + 1] = { date = date, code = codes[i], max = maxs[i], min = mins[i] }
            end
        end
    end
    return {
        temp = current.temperature_2m,
        code = current.weather_code,
        is_day = current.is_day ~= 0,
        days = days,
        fetched = now or os.time(),
        offset = type(data.utc_offset_seconds) == "number" and data.utc_offset_seconds or nil,
    }
end

---@param body string|table geocoding JSON
---@return ZenWeatherPlace[]?
function M.parsePlaces(body)
    local data = decode(body)
    if not data or data.error then return nil end
    local places = {}
    for _i, row in ipairs(type(data.results) == "table" and data.results or {}) do -- no match: no results key
        if type(row) == "table" and type(row.name) == "string" and M.validLocation{ lat = row.latitude, lon = row.longitude } then
            local parts = { row.name }
            if type(row.admin1) == "string" and row.admin1 ~= row.name then parts[#parts + 1] = row.admin1 end
            if type(row.country) == "string" then parts[#parts + 1] = row.country end
            places[#places + 1] = {
                name = row.name, label = table.concat(parts, ", "), lat = row.latitude, lon = row.longitude,
            }
        end
    end
    return places
end

-- GET url in a subprocess polled from UIManager; on_body(body|nil) on the UI loop.
local function fetch_async(url, host, on_body)
    local FFIUtil = require("ffi/util")
    local UIManager = require("ui/uimanager")
    local ok_http, Http = pcall(require("common/core/optional_provider").get, "metadata_http")
    local pid, read_fd
    if not ok_http then
        logger.warn("no metadata_http provider")
    else
        pid, read_fd = FFIUtil.runInSubProcess(function(_pid, write_fd)
            local response = Http.get(url, host, HEADERS)
            FFIUtil.writeToFD(write_fd, response and response.status == 200 and response.body or "", true)
        end, true)
    end
    if not pid then
        if ok_http then logger.warn("subprocess failed host=", host) end
        UIManager:nextTick(function() on_body(nil) end)
        return
    end
    UIManager:preventStandby()
    local deadline = os.time() + DEADLINE_SECONDS
    local function collect()
        if not FFIUtil.isSubProcessDone(pid) then UIManager:scheduleIn(1, collect) end
    end
    local function poll()
        local done = FFIUtil.isSubProcessDone(pid)
        local available = FFIUtil.getNonBlockingReadSize(read_fd)
        local body
        if done or (available and available > 0) then
            body = FFIUtil.readAllFromFD(read_fd) -- the child writes once, after HTTP ends
            if not done then collect() end
        elseif os.time() > deadline then
            FFIUtil.terminateSubProcess(pid)
            require("ffi").C.close(read_fd)
            collect()
            logger.warn("fetch timed out host=", host)
        else
            UIManager:scheduleIn(POLL_SECONDS, poll)
            return
        end
        UIManager:allowStandby()
        on_body(body ~= "" and body or nil)
    end
    UIManager:scheduleIn(POLL_SECONDS, poll)
end

local function watch(key, location, owner, fn)
    for other_key, watcher in pairs(watchers) do
        if other_key ~= key and watcher.fns[owner] then
            watcher.fns[owner] = nil
            if next(watcher.fns) == nil then watchers[other_key] = nil end
        end
    end
    local watcher = watchers[key] or { fns = {} }
    watcher.location = { lat = location.lat, lon = location.lon }
    watcher.fns[owner] = fn
    watchers[key] = watcher
end

local function save(key, result)
    local settings = cache()
    local now = os.time()
    for other_key, entry in pairs(settings.data or {}) do
        if not watchers[other_key] and (type(entry) ~= "table" or type(entry.fetched) ~= "number"
                or now - entry.fetched > KEEP_SECONDS) then
            settings:delSetting(other_key)
        end
    end
    settings:saveSetting(key, result)
    settings:flush()
end

-- Starts a fetch unless fresh, offline, running, or retried too soon; true when it started.
-- on_done(result) runs on success, with every other callback watching that location.
---@param location ZenWeatherLocation
---@param on_done? fun(result: ZenWeatherResult)
---@param opts? ZenWeatherRefreshOptions
---@return boolean
function M.refresh(location, on_done, opts)
    if not M.validLocation(location) then return false end
    opts = opts or {}
    local key = key_of(location)
    local direct = on_done -- one-off unless an owner watches with it
    if opts.owner and on_done then
        watch(key, location, opts.owner, on_done)
        direct = nil
    end
    if running[key] then return false end
    local now = os.time()
    if not opts.force then
        local _result, age = M.get(location)
        if M.isFresh(age) then return false end
        local last = attempted[key]
        if last and now >= last and now - last < M.RETRY_SECONDS then return false end
    end
    if not M.isOnline() then return false end
    running[key], attempted[key] = true, now
    local url = string.format("https://%s/v1/forecast?latitude=%s&longitude=%s"
        .. "&current=temperature_2m,weather_code,is_day"
        .. "&daily=weather_code,temperature_2m_max,temperature_2m_min&timezone=auto&forecast_days=4",
        FORECAST_HOST, key:match("^([^,]+),(.+)$"))
    fetch_async(url, FORECAST_HOST, function(body)
        running[key] = nil
        local result = M.parseForecast(body)
        if not result then
            logger.warn("forecast failed key=", key)
            return
        end
        save(key, result)
        local fns = {}
        for _owner, fn in pairs(watchers[key] and watchers[key].fns or {}) do fns[fn] = true end
        if direct then fns[direct] = true end
        for fn in pairs(fns) do
            local ok, err = pcall(fn, result)
            if not ok then logger.warn("callback failed", err) end
        end
    end)
    return true
end

-- A freed widget stops watching; a newer callback of the same owner stays.
---@param owner string
---@param fn function
function M.unwatch(owner, fn)
    for key, watcher in pairs(watchers) do
        if watcher.fns[owner] == fn then
            watcher.fns[owner] = nil
            if next(watcher.fns) == nil then watchers[key] = nil end
        end
    end
end

-- Wi-Fi came up: retry every watched location now (still at most one fetch per fresh period).
function M.onNetworkConnected()
    for key, watcher in pairs(watchers) do
        attempted[key] = nil
        M.refresh(watcher.location)
    end
end

-- Geocoding; on_done(places|nil). False when offline or a search is running.
---@param query string
---@param on_done fun(places: ZenWeatherPlace[]?)
---@return boolean
function M.search(query, on_done)
    query = type(query) == "string" and query:match("^%s*(.-)%s*$") or ""
    if searching or #query < 2 or not M.isOnline() then return false end
    searching = true
    local url = string.format("https://%s/v1/search?name=%s&count=5&format=json",
        GEOCODING_HOST, require("socket.url").escape(query))
    fetch_async(url, GEOCODING_HOST, function(body)
        searching = false
        on_done(M.parsePlaces(body))
    end)
    return true
end

return M
