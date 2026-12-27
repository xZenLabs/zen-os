-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Focus timer: a small example of everything a plugin can add to ZenOS (docs/plugin-api.md).

local InfoMessage = require("ui/widget/infomessage")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local _ = require("gettext")

-- KOReader makes one plugin instance for the library and another for each book, so what they share lives here.
local timer = { minutes = 25, ends_at = nil }

local FocusTimer = WidgetContainer:extend{ name = "focustimer" }

local function minutes_left()
    return timer.ends_at and math.max(0, math.ceil((timer.ends_at - os.time()) / 60)) or nil
end

function FocusTimer:init()
    self:registerWithZenOS()
end

-- ZenOS may load after this plugin; registering twice only replaces.
function FocusTimer:onZenOSReady()
    self:registerWithZenOS()
end

function FocusTimer:registerWithZenOS()
    local api = rawget(_G, "__ZENOS_API")
    if not api then return end -- no ZenOS, or one before 5.0.0
    local zen = api.forPlugin(self)
    self.zen = zen

    zen.registerAction{
        id = "toggle",
        label = _("Focus timer"),
        icon = "history",
        surfaces = { "controls", "launcher", "navbar", "reader_controls", "page_browser", "home_strip" },
        callback = function(ctx)
            self:setRunning(not timer.ends_at)
            ctx.refresh()
        end,
        hold_callback = function(ctx)
            ctx.close()
            UIManager:show(InfoMessage:new{ text = timer.ends_at
                and minutes_left() .. " " .. _("minutes left") or _("The timer is off.") })
        end,
        active_func = function() return timer.ends_at ~= nil end,
    }

    zen.registerAction{
        id = "extend",
        label = _("Add 5 minutes"),
        icon = "plus",
        surfaces = { "controls", "launcher", "reader_controls", "page_browser" },
        callback = function(ctx)
            timer.ends_at = timer.ends_at + 5 * 60
            self:refreshAll()
            ctx.refresh()
        end,
        enabled_func = function() return timer.ends_at ~= nil end,
    }

    zen.registerStatusItem{
        id = "left",
        label = _("Focus timer"),
        side = "right",
        fetch = function()
            local left = minutes_left()
            return nil, left and left .. "m" or ""
        end,
    }

    zen.registerHomeItem{
        id = "card",
        label = _("Focus timer"),
        size = "xs",
        build = function(ctx) return self:buildCard(ctx) end,
    }
end

function FocusTimer:buildCard(ctx)
    local CenterContainer = require("ui/widget/container/centercontainer")
    local Font = require("ui/font")
    local Geom = require("ui/geometry")
    local TextWidget = require("ui/widget/textwidget")
    local left = minutes_left()
    return CenterContainer:new{
        dimen = Geom:new{ w = ctx.width, h = ctx.height },
        TextWidget:new{
            text = left and left .. " " .. _("minutes left") or _("Focus timer is off"),
            face = Font:getFace("cfont", 18),
            max_width = ctx.width,
        },
    }
end

-- Tells ZenOS what changed; it redraws only what is on screen, once.
function FocusTimer:refreshAll()
    if not self.zen then return end
    for _i, id in ipairs{ "toggle", "extend", "left", "card" } do self.zen.refresh(id) end
end

function FocusTimer:setRunning(running)
    timer.ends_at = running and os.time() + timer.minutes * 60 or nil
    self:refreshAll()
end

return FocusTimer
