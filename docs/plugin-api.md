---
title: Plugin API
category: Contributing
summary: Add your KOReader plugin's buttons, panels, Home widgets, and status bar items to ZenOS.
settingsPath: ''
order: 92
---

<!-- Documentation current through ZenOS v5.0.0. -->

For plugin developers. From ZenOS 5.0.0, your KOReader plugin can offer its own buttons, panels, Home widgets, and status bar items. You register them; users decide where they go.

For running ZenOS actions from gestures or other plugins, use KOReader's Dispatcher instead. This API is only for adding to the ZenOS interface.

## Quick start

```lua
function MyPlugin:init()
    self:registerWithZenOS()
end

function MyPlugin:onZenOSReady()
    self:registerWithZenOS()
end

function MyPlugin:registerWithZenOS()
    local api = rawget(_G, "__ZENOS_API")
    if not api then return end -- no ZenOS, or one before 5.0.0
    local zen = api.forPlugin(self)

    zen.registerAction{
        id = "sync",
        label = _("Sync now"),
        icon = "cloud",
        surfaces = { "controls", "launcher" },
        callback = function(ctx)
            self:sync()
            ctx.close()
        end,
    }
end
```

Register in both places: ZenOS may load before or after your plugin, and registering an ID again only replaces it.

For a complete plugin with one of every kind of item on this page, see the [full example](#full-example) at the end.

## Where things can go

| | Name in `surfaces` | Button | Hold | Panel | Users add it under |
| --- | --- | --- | --- | --- | --- |
| Controls | `controls` | Yes | Yes | | Interface > Controls > Buttons |
| Launcher | `launcher` | Yes | Yes | | Interface > Launcher > Buttons |
| Navbar | `navbar` | Yes | | | Interface > Navbar > Tabs |
| Reader controls | `reader_controls` | Yes | | Yes | Reader > Navigation > Reader controls |
| Page browser | `page_browser` | Yes | | Yes | Reader > Navigation > Page Browser > Tabs |
| Home book strip | `home_strip` | Yes | | | the book strip's Controls |

Home widgets and status bar items have their own functions, below. Nothing you register appears until a user turns it on. They can rename it and change its icon, and their choices stay saved while your plugin is disabled or removed.

## Buttons

`zen.registerAction{ ... }`

| Field | | |
| --- | --- | --- |
| `id` | required | Letters, digits, `_` or `-`. Users' choices are saved under it, so keep it. |
| `label` | required | The name, already translated. |
| `surfaces` | required | A list of names from the table above. |
| `callback(ctx)` | required | Runs on tap. |
| `icon` | | The name of a ZenOS or KOReader icon, or the absolute path of an image. An unknown name shows a lightning bolt. |
| `hold_callback(ctx)` | | Runs on hold, in Controls and the Launcher only. |
| `visible_func(ctx)` | | `false` hides the button for now. |
| `enabled_func(ctx)` | | `false` dims it and ignores taps. |
| `active_func(ctx)` | | `true` draws it as switched on. |

The last three run whenever a surface is drawn, so return something you already know: no network, disk, or database access. Settings always list the button, even while it is hidden or dimmed.

A button never changes the open tab or panel.

## Panels

A panel opens inside Reader controls or the page browser, like ZenOS's own. `zen.registerPanel{ ... }` takes `id`, `label`, `icon`, and `surfaces` as above, and either `rows` or `build`. It is only built when someone opens it.

### Rows

ZenOS draws the settings, splits them into pages, and handles keys:

```lua
zen.registerPanel{
    id = "settings",
    label = _("Timer settings"),
    surfaces = { "reader_controls", "page_browser" },
    rows = function(ctx)
        return {
            { type = "toggle", label = _("Timer"), value = self.running,
                callback = function(on) self:setRunning(on) end },
            { type = "choice", label = _("Minutes"), items = { 15, 25, 45 }, value = self.minutes,
                callback = function(minutes) self.minutes = minutes end },
            { type = "button", label = _("Start again"),
                callback = function() self:setRunning(true) end },
        }
    end,
}
```

`items` can also be `{ label = _("Long"), value = 45 }`. After a callback, ZenOS asks for the rows again, so always return the current values.

### Your own widget

```lua
build = function(ctx)
    return widget
end
```

Return a KOReader widget no larger than `ctx.width` x `ctx.height`; a larger one is refused. In Reader controls it can be shorter, and the panel shrinks to fit.

- **Keys:** set `widget.layout` to rows of focusable widgets, as in KOReader's `FocusManager`. Without it, only touch works.
- **Cleanup:** ZenOS calls `widget:free()` when it rebuilds or closes the panel. Stop your timers there.

## Home widgets

```lua
zen.registerHomeItem{
    id = "card",
    label = _("Timer"),
    size = "m",
    build = function(ctx) return widget end,
}
```

`size` is `xs`, `s`, `m` (the default), `l`, or `xl`: 1, 2, 3, 4, or 10 units of height. A 4:3 screen has 10 units, taller screens up to 20. Size the widget to `ctx.width` and `ctx.height`; `ctx.is_first_row` and `ctx.module_cfg` are there too. Users turn it on in **Home > Widgets**.

## Status bar items

```lua
zen.registerStatusItem{
    id = "left",
    label = _("Timer"),
    side = "right",
    fetch = function() return icon, text, color end,
}
```

`side` is `left`, `center`, or `right` (the default). `icon` is a character from KOReader's symbol font, or `nil` for text only. `fetch` runs on every status bar refresh, so keep it as cheap as the state functions above. Users add the item in **Interface > Status bar > Left, Center or Right items**.

## The context

Buttons, panels, and Home widgets get `ctx`:

| Field | |
| --- | --- |
| `surface` | Where it was tapped or drawn: a name from the table, or `home`. |
| `ui` | The `FileManager` or `ReaderUI` your plugin belongs to. |
| `document` | The open book, or `nil`. |
| `width`, `height` | The space available, where there is one. |
| `close()` | Closes the menu or page browser. Does nothing where there is nothing to close. |
| `refresh()` | Redraws that surface. |

Don't keep `ctx` for later. When something changes outside a callback, such as after a download, call `zen.refresh("sync")` with your item's ID. ZenOS redraws only what is on screen, once, however often you call it. Don't call it on a timer: every redraw costs battery.

## Lifecycle

- KOReader makes one instance of your plugin for the library and one for each book. Register from both. ZenOS uses the one that is open and drops its items when it closes.
- Keep state that both need in a local at the top of your file, or in your settings.
- `unregisterAction`, `unregisterPanel`, `unregisterHomeItem`, and `unregisterStatusItem` take the `id`. You only need them to withdraw something while your plugin runs.

## When something goes wrong

- A `register` function returns `true`, or `false` and the reason. Refusals are also logged.
- Errors in your functions are caught and logged with the item's full ID, such as `action:exampletimer.toggle`. Search KOReader's `crash.log` for `Plugin item failed`.
- A failing state function or `fetch` isn't called again until you call `zen.refresh(id)` or register the item again. A failing panel closes, and a ZenOS panel opens in its place; tapping it tries again.

## Versions

`api.version` is `1`. New optional fields can appear without a new version; it only goes up if a plugin written for this page would stop working.

The older `__ZENOS_REGISTER_HOME_ITEM` and `__ZENOS_REGISTER_STATUS_ITEM` globals still work.

## Full example

Example Timer is a simple timer with two buttons, two panels, a Home widget, and a status bar item. To try it, make a folder named `exampletimer.koplugin` in KOReader's `plugins` folder, add the two files under [The code](#the-code), and restart KOReader. They are also [on GitHub](https://github.com/xZenLabs/zen-os/tree/dev/docs/examples/exampletimer.koplugin).

To keep it short, the time left updates when ZenOS redraws, not every second, and nothing rings at the end.

This is what it looks like with the timer running and every item turned on. In Controls, on Home, and in the navbar and status bar:

![Controls with the timer switched on and a +5 min button](/images/zen_os/plugin_controls.webp)
![Home with the time left as a widget, in the status bar, and as a book strip button](/images/zen_os/plugin_home.webp)

The settings panel, drawn by ZenOS from `rows`, and the clock panel, a widget from `build`, in Reader controls:

![Timer settings in Reader controls](/images/zen_os/plugin_reader_panel.webp)
![Timer clock with a Stop button in Reader controls](/images/zen_os/plugin_reader_clock.webp)

The same settings panel in the page browser:

![Timer settings in the page browser](/images/zen_os/plugin_page_browser.webp)

### The code

`_meta.lua`:

```lua
local _ = require("gettext")
return {
    fullname = _("Example Timer"),
    description = _("Shows everything a plugin can add to ZenOS, with a simple timer."),
}
```

`main.lua`:

```lua
-- Example Timer: one of everything a plugin can add to ZenOS (docs/plugin-api.md).

local InfoMessage = require("ui/widget/infomessage")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local _ = require("gettext")

-- KOReader makes one plugin instance for the library and another for each book, so what they share lives here.
local timer = { minutes = 25, show_seconds = false, ends_at = nil }

local ExampleTimer = WidgetContainer:extend{ name = "exampletimer" }

local function minutes_left()
    return timer.ends_at and math.max(0, math.ceil((timer.ends_at - os.time()) / 60)) or nil
end

function ExampleTimer:init()
    self:registerWithZenOS()
end

-- ZenOS may load after this plugin; registering twice only replaces.
function ExampleTimer:onZenOSReady()
    self:registerWithZenOS()
end

function ExampleTimer:registerWithZenOS()
    local api = rawget(_G, "__ZENOS_API")
    if not api then return end -- no ZenOS, or one before 5.0.0
    local zen = api.forPlugin(self)
    self.zen = zen

    zen.registerAction{
        id = "toggle",
        label = _("Timer"),
        icon = "timer",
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
        label = _("+5 min"),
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
        label = _("Timer settings"),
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
        label = _("Timer"),
        icon = "settings_clock_outline",
        surfaces = { "reader_controls", "page_browser" },
        build = function(ctx) return self:buildClock(ctx) end,
    }

    zen.registerStatusItem{
        id = "left",
        label = _("Timer"),
        side = "right",
        fetch = function()
            local left = minutes_left()
            return nil, left and left .. "m" or ""
        end,
    }

    zen.registerHomeItem{
        id = "card",
        label = _("Timer"),
        size = "xs",
        build = function(ctx) return self:buildCard(ctx) end,
    }
end

function ExampleTimer:buildCard(ctx)
    local CenterContainer = require("ui/widget/container/centercontainer")
    local Font = require("ui/font")
    local Geom = require("ui/geometry")
    local TextWidget = require("ui/widget/textwidget")
    local left = minutes_left()
    return CenterContainer:new{
        dimen = Geom:new{ w = ctx.width, h = ctx.height },
        TextWidget:new{
            text = left and left .. " " .. _("minutes left") or _("Timer is off"),
            face = Font:getFace("cfont", 18),
            max_width = ctx.width,
        },
    }
end

function ExampleTimer:buildClock(ctx)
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
function ExampleTimer:refreshAll()
    if not self.zen then return end
    for _i, id in ipairs{ "toggle", "extend", "left", "card", "settings", "clock" } do self.zen.refresh(id) end
end

function ExampleTimer:setRunning(running)
    timer.ends_at = running and os.time() + timer.minutes * 60 or nil
    self:refreshAll()
end

return ExampleTimer
```
