-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Recorded from api.open-meteo.com / geocoding-api.open-meteo.com on 2026-12-19.
local FORECAST = table.concat{
    [[{"latitude":52.512604,"longitude":13.419517,"generationtime_ms":0.18,"utc_offset_seconds":3600,]],
    [["timezone":"Europe/Berlin","timezone_abbreviation":"GMT+1","elevation":38.0,]],
    [["current_units":{"time":"iso8601","interval":"seconds","temperature_2m":"°C","weather_code":"wmo code",]],
    [["is_day":""},"current":{"time":"2026-12-19T22:00","interval":900,"temperature_2m":5.3,"weather_code":3,]],
    [["is_day":0},"daily_units":{"time":"iso8601","weather_code":"wmo code","temperature_2m_max":"°C",]],
    [["temperature_2m_min":"°C"},"daily":{"time":["2026-12-19","2026-12-20","2026-12-21","2026-12-22"],]],
    [["weather_code":[3,61,45,45],"temperature_2m_max":[7.7,6.3,4.8,4.1],"temperature_2m_min":[3.1,3.8,2.7,]],
    [[1.5]}}]],
}
local PLACES = table.concat{
    [[{"results":[{"id":2950159,"name":"Berlin","latitude":52.52437,"longitude":13.41053,"country_code":"DE",]],
    [["timezone":"Europe/Berlin","country":"Germany","admin1":"State of Berlin"},{"id":5083330,"name":"Berlin",]],
    [["latitude":44.46867,"longitude":-71.18508,"country_code":"US","country":"United States",]],
    [["admin1":"New Hampshire"}],"generationtime_ms":0.6}]],
}

describe("weather data", function()
    local Weather, ui, ffiutil, http, connected, cache_dir, clock

    local BERLIN = { lat = 52.5244, lon = 13.4105 }

    local function forbidden(name)
        return function() error(name .. " must never be called") end
    end

    -- Runs the pending UIManager callbacks (polls, ticks) until none are left.
    local function drain()
        for _round = 1, 20 do
            local pending = {}
            for _i, entry in ipairs(ui.scheduled or {}) do pending[#pending + 1] = entry.callback end
            for _i, entry in ipairs(ui.ticks or {}) do pending[#pending + 1] = entry.callback end
            ui.scheduled, ui.ticks = nil, nil
            if #pending == 0 then return end
            for _i, callback in ipairs(pending) do callback() end
        end
    end

    -- The child: http.get, then the pipe; the parent reads what it wrote.
    local function run_children()
        for _i, child in ipairs(ffiutil.children) do
            if not child.ran then
                child.ran = true
                child.fn(4242, 9)
            end
        end
    end

    before_each(function()
        ZenSpec.fake("gettext")
        ui = ZenSpec.fake("ui/uimanager")
        connected = true
        clock = 1800000000
        local real_time = os.time
        ZenSpec.stub(os, { time = function(t) if t then return real_time(t) end return clock end })
        ZenSpec.replace("ui/network/manager", {
            isConnected = function() return connected end,
            turnOnWifi = forbidden("turnOnWifi"),
            turnOffWifi = forbidden("turnOffWifi"),
            runWhenOnline = forbidden("runWhenOnline"),
            runWhenConnected = forbidden("runWhenConnected"),
            promptWifiOn = forbidden("promptWifiOn"),
            beforeWifiAction = forbidden("beforeWifiAction"),
        })
        ffiutil = setmetatable({ children = {}, done = true, terminated = 0, pipe = "" },
            { __index = require("ffi/util") }) -- LuaSettings fsyncs through the real one
        ffiutil.runInSubProcess = function(fn, with_pipe)
            assert.is_true(with_pipe)
            if ffiutil.fail_fork then return false, "no fork" end
            ffiutil.children[#ffiutil.children + 1] = { fn = fn }
            return 4242, ffiutil.next_fd or 9
        end
        ffiutil.writeToFD = function(_fd, data) ffiutil.pipe = data return true end
        ffiutil.isSubProcessDone = function() run_children() return ffiutil.done end
        ffiutil.getNonBlockingReadSize = function() return 0 end
        ffiutil.readAllFromFD = function() return ffiutil.pipe end
        ffiutil.terminateSubProcess = function() ffiutil.terminated = ffiutil.terminated + 1 end
        ZenSpec.replace("ffi/util", ffiutil)
        http = { calls = {}, body = FORECAST, status = 200 }
        http.get = function(url, host, headers)
            http.calls[#http.calls + 1] = { url = url, host = host, headers = headers }
            return http.body and { status = http.status, body = http.body } or nil
        end
        ZenSpec.replace("modules/library/metadata/http", http)
        require("common/core/optional_provider").register{ metadata_http = "modules/library/metadata/http" }
        cache_dir = os.tmpname()
        os.remove(cache_dir)
        require("lfs").mkdir(cache_dir)
        ZenSpec.replace("config/preset_store", { rootDir = function() return cache_dir end })
        ZenSpec.unload("common/data/weather")
        Weather = require("common/data/weather")
    end)

    after_each(function()
        os.remove(cache_dir .. "/weather_cache.lua")
        os.remove(cache_dir .. "/weather_cache.lua.old")
        os.remove(cache_dir)
    end)

    it("maps WMO codes to a label and an icon", function()
        local cases = {
            { 0, true, "Clear", "weather_clear" }, { 0, false, "Clear", "weather_night" },
            { 1, true, "Mostly clear", "weather_clear" }, { 2, false, "Partly cloudy", "weather_partly" },
            { 3, true, "Cloudy", "weather_cloud" }, { 45, true, "Fog", "weather_fog" }, { 48, true, "Fog", "weather_fog" },
            { 53, true, "Drizzle", "weather_rain" }, { 67, true, "Freezing rain", "weather_rain" },
            { 63, true, "Rain", "weather_rain" }, { 77, true, "Snow", "weather_snow" },
            { 81, true, "Showers", "weather_rain" }, { 86, true, "Snow showers", "weather_snow" },
            { 95, true, "Thunderstorm", "weather_thunder" }, { 99, true, "Thunderstorm", "weather_thunder" },
            { 42, true, "Unknown", "weather_cloud" }, { nil, true, "Unknown", "weather_cloud" },
        }
        for _i, case in ipairs(cases) do
            local label, icon = Weather.condition(case[1], case[2])
            assert.are.same({ case[3], case[4] }, { label, icon })
        end
    end)

    it("parses a recorded forecast and rejects malformed ones", function()
        local result = Weather.parseForecast(FORECAST, 123)
        assert.are.same({
            temp = 5.3, code = 3, is_day = false, fetched = 123, offset = 3600,
            days = {
                { date = "2026-12-19", code = 3, max = 7.7, min = 3.1 },
                { date = "2026-12-20", code = 61, max = 6.3, min = 3.8 },
                { date = "2026-12-21", code = 45, max = 4.8, min = 2.7 },
                { date = "2026-12-22", code = 45, max = 4.1, min = 1.5 },
            },
        }, result)
        assert.is_nil(Weather.parseForecast(""))
        assert.is_nil(Weather.parseForecast("not json"))
        assert.is_nil(Weather.parseForecast([[{"error":true,"reason":"Latitude must be in range"}]]))
        assert.are.same({}, Weather.parseForecast([[{"current":{"temperature_2m":1,"weather_code":0}}]]).days)
    end)

    it("parses geocoding results, an empty search and an error", function()
        assert.are.same({
            { name = "Berlin", label = "Berlin, State of Berlin, Germany", lat = 52.52437, lon = 13.41053 },
            { name = "Berlin", label = "Berlin, New Hampshire, United States", lat = 44.46867, lon = -71.18508 },
        }, Weather.parsePlaces(PLACES))
        assert.are.same({}, Weather.parsePlaces([[{"generationtime_ms":0.12}]]))
        assert.is_nil(Weather.parsePlaces([[{"error":true,"reason":"Parameter count must be between 1 and 100."}]]))
    end)

    it("validates locations and freshness", function()
        assert.is_true(Weather.validLocation(BERLIN))
        assert.is_false(Weather.validLocation({ lat = 91, lon = 0 }))
        assert.is_false(Weather.validLocation({ lat = 0, lon = -181 }))
        assert.is_false(Weather.validLocation({ lat = "x", lon = 0 }))
        assert.is_false(Weather.validLocation(nil))
        assert.is_true(Weather.isFresh(0))
        assert.is_true(Weather.isFresh(3 * 3600 - 1))
        assert.is_false(Weather.isFresh(3 * 3600))
        assert.is_false(Weather.isFresh(-60)) -- clock went back
        assert.is_false(Weather.isFresh(nil))
    end)

    it("never fetches or touches Wi-Fi while offline", function()
        connected = false
        assert.is_false(Weather.refresh(BERLIN, function() error("no result offline") end, { owner = "weather" }))
        assert.is_false(Weather.search("Berlin", function() end))
        assert.are.equal(0, #ffiutil.children)
        assert.is_nil(Weather.get(BERLIN))
        assert.is_nil(ui.scheduled)
    end)

    it("fetches once in a subprocess, caches the result per rounded location and reports its age", function()
        local results = {}
        assert.is_true(Weather.refresh(BERLIN, function(result) results[#results + 1] = result end, { owner = "weather" }))
        assert.is_false(Weather.refresh(BERLIN, nil, { force = true })) -- already running
        assert.are.equal(1, #ffiutil.children)
        drain()

        assert.are.equal(1, #http.calls)
        local call = http.calls[1]
        assert.are.equal("api.open-meteo.com", call.host)
        assert.are.equal("https://api.open-meteo.com/v1/forecast?latitude=52.52&longitude=13.41"
            .. "&current=temperature_2m,weather_code,is_day"
            .. "&daily=weather_code,temperature_2m_max,temperature_2m_min&timezone=auto&forecast_days=4", call.url)
        assert.are.same({ "User-Agent" }, (function()
            local keys = {}
            for key in pairs(call.headers) do keys[#keys + 1] = key end
            return keys
        end)())
        assert.are.equal(1, #results)
        assert.are.equal(5.3, results[1].temp)

        clock = clock + 600
        local cached, age = Weather.get({ lat = 52.521, lon = 13.409 })
        assert.are.equal(5.3, cached.temp)
        assert.are.equal(600, age)
        assert.is_false(Weather.refresh(BERLIN)) -- fresh
        clock = clock + 3 * 3600
        assert.is_true(Weather.refresh(BERLIN)) -- stale

        -- On disk: a new session reads it back.
        ZenSpec.unload("common/data/weather")
        package.loaded.luasettings = nil
        local reloaded = require("common/data/weather")
        assert.are.equal(5.3, reloaded.get(BERLIN).temp)
    end)

    it("backs off after a failed fetch until the retry delay or a reconnect", function()
        http.body = nil
        local called = false
        assert.is_true(Weather.refresh(BERLIN, function() called = true end, { owner = "weather" }))
        drain()
        assert.is_false(called)
        assert.is_nil(Weather.get(BERLIN))
        assert.is_false(Weather.refresh(BERLIN)) -- a Home rebuild does not retry at once
        clock = clock + 29 * 60
        assert.is_false(Weather.refresh(BERLIN))
        assert.are.equal(1, #ffiutil.children)

        http.body = FORECAST
        Weather.onNetworkConnected()
        assert.are.equal(2, #ffiutil.children)
        drain()
        assert.is_true(called) -- the watcher registered by the first build
    end)

    it("ignores freshness and back-off when forced", function()
        Weather.refresh(BERLIN)
        drain()
        assert.is_false(Weather.refresh(BERLIN))
        assert.is_true(Weather.refresh(BERLIN, nil, { force = true }))
        assert.are.equal(2, #ffiutil.children)
    end)

    it("shares one fetch between instances and follows an instance to its new location", function()
        local hits = {}
        Weather.refresh(BERLIN, function() hits.a = (hits.a or 0) + 1 end, { owner = "weather" })
        Weather.refresh(BERLIN, function() hits.b = (hits.b or 0) + 1 end, { owner = "weather_2" })
        assert.are.equal(1, #ffiutil.children)
        drain()
        assert.are.same({ a = 1, b = 1 }, hits)

        -- weather_2 moves away: reconnecting refreshes its new place, and no longer calls it for Berlin.
        local paris = { lat = 48.85, lon = 2.35 }
        connected = false
        Weather.refresh(paris, function() hits.b = hits.b + 10 end, { owner = "weather_2" })
        connected = true
        clock = clock + 4 * 3600
        Weather.onNetworkConnected()
        assert.are.equal(3, #ffiutil.children)
        drain()
        assert.are.same({ a = 2, b = 11 }, hits)
    end)

    it("stops refreshing a freed instance on reconnect", function()
        local old = function() end
        Weather.refresh(BERLIN, old, { owner = "weather" })
        drain()
        Weather.unwatch("weather", function() end) -- not its current callback: kept
        clock = clock + 4 * 3600
        Weather.onNetworkConnected()
        assert.are.equal(2, #ffiutil.children)
        drain()
        Weather.unwatch("weather", old)
        clock = clock + 4 * 3600
        Weather.onNetworkConnected()
        assert.are.equal(2, #ffiutil.children)
    end)

    it("calls only the latest callback of a rebuilt instance", function()
        local calls = {}
        Weather.refresh(BERLIN, function() calls[#calls + 1] = "old" end, { owner = "weather" })
        Weather.refresh(BERLIN, function() calls[#calls + 1] = "new" end, { owner = "weather" })
        drain()
        assert.are.same({ "new" }, calls)
    end)

    it("releases a failed fork on the next tick and kills a fetch past its deadline", function()
        ffiutil.fail_fork = true
        assert.is_true(Weather.refresh(BERLIN))
        drain()
        assert.is_nil(Weather.get(BERLIN))

        ffiutil.fail_fork = false
        ffiutil.done = false
        local ffi = require("ffi")
        require("ffi/posix_h")
        local pipe = ffi.new("int[2]")
        assert.are.equal(0, ffi.C.pipe(pipe))
        ffi.C.close(pipe[1])
        ffiutil.next_fd = pipe[0] -- a real fd: the deadline closes it
        clock = clock + 3600
        assert.is_true(Weather.refresh(BERLIN, nil, { force = true }))
        ffiutil.isSubProcessDone = function() return false end
        for _i = 1, 3 do
            local entry = table.remove(ui.scheduled)
            entry.callback()
        end
        assert.are.equal(0, ffiutil.terminated)
        clock = clock + 76
        ui.scheduled[#ui.scheduled].callback()
        assert.are.equal(1, ffiutil.terminated)
        assert.are.equal(-1, ffi.C.close(pipe[0])) -- already closed
        ffiutil.next_fd = nil
        assert.is_true(Weather.refresh(BERLIN, nil, { force = true })) -- no longer running
    end)

    it("searches places by name", function()
        assert.is_false(Weather.search(" B ", function() end))
        http.body = PLACES
        local found
        assert.is_true(Weather.search("  New York ", function(places) found = places end))
        assert.is_false(Weather.search("Paris", function() end)) -- one at a time
        drain()
        assert.are.equal("https://geocoding-api.open-meteo.com/v1/search?name=New%20York&count=5&format=json",
            http.calls[1].url)
        assert.are.equal("geocoding-api.open-meteo.com", http.calls[1].host)
        assert.are.equal(2, #found)
        assert.is_true(Weather.search("Paris", function() end))
    end)
end)
