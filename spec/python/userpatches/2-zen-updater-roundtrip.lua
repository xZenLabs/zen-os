-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Updater round trip: an installed release updates from disk instead of GitHub, its own files untouched.
local dir = os.getenv("ZEN_UI_UPDATER_ROUNDTRIP_DIR")
if not dir then return end

local ltn12 = require("ltn12")
local UIManager = require("ui/uimanager")

local LEGACY_REPO_ID = "1194031944" -- AnthonyGress/zen_ui.koplugin, renamed to xZenLabs/zen-os
local CDN = "https://release-assets.githubusercontent.com/updater-roundtrip/"
local open, load_file, run_file, plain_require = io.open, loadfile, dofile, require
local plugin_root, in_plugin -- set by the update command: plugin file access is recorded from then on

local function record(...)
    local log = open(dir .. "/events.log", "a") -- reopened per line: the updater also runs in forks
    if not log then return end
    log:write(table.concat({ ... }, "\t"), "\n")
    log:close()
end

-- GitHub's answers, redirects included: status plus a file to send or the next location.
local function answer(url)
    local api = url:match("^https://api%.github%.com(/[^?]*)")
    if api == "/repos/AnthonyGress/zen_ui.koplugin/releases" then
        return 301, "https://api.github.com/repositories/" .. LEGACY_REPO_ID .. "/releases" .. (url:match("%?.*") or "")
    elseif api == "/repos/xZenLabs/zen-os/releases" or api == "/repositories/" .. LEGACY_REPO_ID .. "/releases" then
        return 200, dir .. "/releases.json"
    end
    local asset = url:match("^https://github%.com/xZenLabs/zen%-os/releases/download/[^/]+/([%w_.]+)$")
    if asset then return 302, CDN .. asset end
    if url:sub(1, #CDN) == CDN then return 200, dir .. "/" .. url:sub(#CDN + 1) end
end

-- Stands in for ssl.https.request (table form): nothing reaches the network.
require("ssl.https").request = function(req)
    local method, url = req.method or "GET", req.url
    if req.redirect then return nil, "redirect not supported" end -- as LuaSec answers
    for _hop = 1, 5 do
        local code, target = answer(url)
        record("request", method, url, tostring(code))
        if not code then return nil, "blocked by the updater round trip" end
        if code == 200 then
            if method ~= "HEAD" then
                local body = open(target, "rb")
                if not body then return 1, 404, {}, "HTTP/1.1 404 Not Found" end
                ltn12.pump.all(ltn12.source.file(body), req.sink or ltn12.sink.null())
            end
            return 1, 200, {}, "HTTP/1.1 200 OK"
        end
        if req.redirect == false then
            if req.sink then req.sink(nil) end
            return 1, code, { location = target }, "HTTP/1.1 " .. code
        end
        url = target -- LuaSocket follows a redirect unless told not to
    end
    return nil, "redirected too many times"
end

local function installed_version()
    local ok, meta = pcall(run_file, plugin_root .. "/_meta.lua")
    return ok and type(meta) == "table" and meta.version or "none"
end

-- Each record carries the version on disk at that moment: under the new one, old code is
-- reaching into the new tree.
function _G.require(name)
    if not plugin_root or package.loaded[name] ~= nil or type(name) ~= "string"
            or not (name:find("^common/") or name:find("^config/") or name:find("^modules/")) then
        return plain_require(name)
    end
    local ok, value = pcall(plain_require, name)
    record("require", name .. ".lua", installed_version(), ok and "ok" or tostring(value):match("^[^\n]*"))
    if not ok then error(value, 0) end
    return value
end

local function recording(kind, call)
    return function(path, ...)
        local file = plugin_root and type(path) == "string" and ("/" .. path):match(in_plugin)
        if file then record(kind, file, installed_version()) end
        return call(path, ...)
    end
end
io.open, loadfile, dofile = recording("open", open), recording("loadfile", load_file), recording("dofile", run_file)

local commands = {}

local SCREENS = { home = "apps/filemanager/filemanager", book = "apps/reader/readerui" }

-- Updates > Update ZenOS, on the plugin instance of the screen named, once that screen is up.
function commands.update(screen)
    local ui = require(SCREENS[screen]).instance
    local plugin = ui and (ui.zenos or ui.zen_ui)
    if not plugin or screen == "book" and not ui.document then return false end
    local item = plain_require("modules/settings/zen_updater").build_update_now_item(plugin)
    plugin_root = plugin.path
    in_plugin = "/" .. plugin_root:match("[^/]+$"):gsub("%p", "%%%0") .. "/(.+)$" -- relative or absolute spelling
    package.loaded["common/restart"] = nil -- worst case: the updater has to take its restart helper from the new tree
    item.callback()
    return installed_version()
end

-- Taps the main button of the ZenScreen on top once it shows `text` as its button or subtitle.
function commands.press(text)
    local top = UIManager._window_stack[#UIManager._window_stack]
    local screen, rect = top and top.widget, top and top.widget._btn_rect
    if not rect or (screen.button ~= text and screen.subtitle ~= text) then return false end
    UIManager:sendEvent(require("ui/event"):new("Gesture", {
        ges = "tap",
        pos = require("ui/geometry"):new{ x = rect.x + rect.w / 2, y = rect.y + rect.h / 2, w = 0, h = 0 },
    }))
end

-- The test writes one command at a time; an event line answers it.
local function poll()
    UIManager:scheduleIn(0.25, poll)
    local file = open(dir .. "/command")
    if not file then return end
    local kind, text = file:read("*a"):match("^(%a+)\t?(.*)$")
    file:close()
    local ok, result = pcall(commands[kind], text)
    if ok and result == false then return end -- not on screen yet
    os.remove(dir .. "/command")
    record(kind, ok and "ok" or "error", tostring(result or ""))
end
UIManager:scheduleIn(0.25, poll)
