-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Focus timer: a small example of everything a plugin can add to ZenOS (docs/plugin-api.md).

local InfoMessage = require("ui/widget/infomessage")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local _ = require("gettext")

-- KOReader makes one plugin instance for the library and another for each book, so what they share lives here.
local timer = { minutes = 25, show_seconds = false, ends_at = nil }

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

    -- Settings drawn by ZenOS. It asks for the rows again after each change.
    zen.registerPanel{
        id = "settings",
        label = _("Focus timer settings"),
        icon = "settings_cog",
        surfaces = { "reader_controls", "page_browser" },
        rows = function(_ctx)
            return {
                { type = "toggle", label = _("Timer"), value = timer.ends_at ~= nil,
                    callback = function(on) self:setRunning(on) end },
                { type = "choice", label = _("Minutes"), items = { 15, 25, 45, 60 }, value = timer.minutes,
                    callback = function(minutes) timer.minutes = minutes end },
                { type = "choice", label = _("Shown as"), value = timer.show_seconds,
                    items = { { label = _("Minutes"), value = false }, { label = _("Minutes and seconds"), value = true } },
                    callback = function(value) timer.show_seconds = value end },
                { type = "button", label = _("Start again"), callback = function() self:setRunning(true) end },
            }
        end,
    }

    -- A widget of its own, no larger than ctx.width x ctx.height.
    zen.registerPanel{
        id = "clock",
        label = _("Focus timer"),
        icon = "history",
        surfaces = { "reader_controls", "page_browser" },
        build = function(ctx) return self:buildClock(ctx) end,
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

function FocusTimer:buildClock(ctx)
    local Button = require("ui/widget/button")
    local Font = require("ui/font")
    local Size = require("ui/size")
    local TextWidget = require("ui/widget/textwidget")
    local VerticalGroup = require("ui/widget/verticalgroup")
    local VerticalSpan = require("ui/widget/verticalspan")
    local left = timer.ends_at and math.max(0, timer.ends_at - os.time()) or timer.minutes * 60
    local button = Button:new{
        text = timer.ends_at and _("Stop") or _("Start"),
        width = math.floor(ctx.width / 2),
        callback = function()
            self:setRunning(not timer.ends_at)
            ctx.refresh()
        end,
    }
    local clock = VerticalGroup:new{
        align = "center",
        VerticalSpan:new{ width = Size.span.vertical_large },
        TextWidget:new{
            text = timer.show_seconds and ("%d:%02d"):format(math.floor(left / 60), left % 60)
                or math.ceil(left / 60) .. " " .. _("minutes"),
            face = Font:getFace("cfont", 36),
            max_width = ctx.width,
        },
        VerticalSpan:new{ width = Size.span.vertical_large },
        button,
        VerticalSpan:new{ width = Size.span.vertical_large },
    }
    clock.layout = { { button } } -- rows of what the keys can reach
    return clock
end

-- Tells ZenOS what changed; it redraws only what is on screen, once.
function FocusTimer:refreshAll()
    if not self.zen then return end
    for _i, id in ipairs{ "toggle", "extend", "left", "card", "settings", "clock" } do self.zen.refresh(id) end
end

function FocusTimer:setRunning(running)
    timer.ends_at = running and os.time() + timer.minutes * 60 or nil
    self:refreshAll()
end

return FocusTimer
