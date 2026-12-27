-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Buttons other plugins register (common/core/plugin_api), resolved the same way for every surface.
-- Settings keep "action:<plugin>.<id>" where a control's id goes, so a button stays placed while its plugin is away.

local Api = require("common/core/plugin_api")
local _ = require("gettext")

---@class ZenPluginActions
local M = {}

M.DEFAULT_ICON = "lightning"

local HOLD_SURFACES = { controls = true, launcher = true }
-- The touch menu tab each menu surface is drawn in.
local MENU_TABS = { controls = "quicksettings", launcher = "app_launcher", reader_controls = "reader_controls" }

---@class ZenPluginActionDef a button in the shape of the built-in Controls
---@field label string
---@field icon string
---@field visible_func fun(): boolean
---@field active_func fun(): boolean
---@field disabled_func fun(): boolean
---@field callback fun(menu?: table)
---@field hold_callback? fun(menu?: table)
---@field reader_action? boolean always nil: whether it shows in the library is the user's choice

---@class ZenPluginDrawn
---@field ids string[]
---@field state string
---@field redraw fun()

---@type table<string, ZenPluginDrawn>
local drawn = {}
local menus = setmetatable({}, { __mode = "v" })
local refreshers = {}

---@param id any
---@return boolean
function M.isAction(id)
    return type(id) == "string" and id:sub(1, 7) == "action:"
end

local function registered(id, surface)
    local item = M.isAction(id) and Api.get(id)
    return item and item.spec.surfaces[surface] and item or nil
end

local function run(id, surface, field, menu)
    local item = registered(id, surface)
    local ok = item and Api.call(item, field, Api.context(item, surface, {
        width = menu and menu.item_width,
        refresh = M.refresher(surface),
        force = true,
        close = menu and function()
            menu:closeMenu()
            require("common/ui/settings_transition").close()
        end,
    }))
    if not ok then
        require("ui/uimanager"):show(require("ui/widget/infomessage"):new{ text = _("This action is not available.") })
    end
end

-- The button for one surface; nil when its plugin is away or doesn't offer it there.
---@param id any
---@param surface string?
---@return ZenPluginActionDef?
function M.def(id, surface)
    if not surface then return nil end
    local item = registered(id, surface)
    if not item then return nil end
    item.defs = item.defs or {}
    if item.defs[surface] then return item.defs[surface] end
    local spec = item.spec
    local ctx = Api.context(item, surface, { refresh = M.refresher(surface) })
    -- What the plugin's own function says; the fallback without one, false after an error.
    local function ask(field, fallback)
        if not spec[field] then return fallback end
        local ok, result = Api.query(item, field, ctx)
        return ok and result and true or false
    end
    local def = {
        label = spec.label,
        icon = spec.icon or M.DEFAULT_ICON,
        visible_func = function() return ask("visible_func", true) end,
        active_func = function() return ask("active_func", false) end,
        disabled_func = function() return not ask("enabled_func", true) end,
        callback = function(menu) run(id, surface, "callback", menu) end,
        hold_callback = spec.hold_callback and HOLD_SURFACES[surface]
            and function(menu) run(id, surface, "hold_callback", menu) end or nil,
    }
    item.defs[surface] = def
    return def
end

-- What a settings picker offers for a surface, buttons hidden for now included.
---@param surface string
---@return { id: string, text: string, label: string, icon: string?, plugin_action: true }[]
function M.list(surface)
    local list = {}
    for _i, item in ipairs(Api.list("action", surface)) do
        list[#list + 1] = { id = item.id, text = item.spec.label, label = item.spec.label,
            icon = item.spec.icon, plugin_action = true }
    end
    return list
end

-- Fills a saved button from a picked control. A plugin's label and icon stay its own until the user sets others.
---@param entry table
---@param item table from State.quick_settings.getItems
function M.apply(entry, item)
    entry.quick_setting_id = item.id
    entry.label = item.label
    entry.label_auto = item.plugin_action
    entry.icon = nil
    if not item.plugin_action then
        entry.icon = require("common/ui/icons/icon_utils").suggestIcon(item.label, nil, item.icon)
    end
end

---@param entry table
---@return string? label
---@return string? icon
function M.display(entry)
    local label, icon = entry.label, entry.icon
    local item = M.isAction(entry.quick_setting_id) and Api.get(entry.quick_setting_id)
    if item then
        if entry.label_auto then label = item.spec.label end
        icon = icon or item.spec.icon
    end
    return label, icon
end

local function state_of(surface, ids)
    local state = {}
    for i, id in ipairs(ids) do
        local def = M.def(id, surface)
        state[i] = def and def.visible_func() and table.concat({ def.label, def.icon,
            tostring(def.disabled_func()), tostring(def.active_func()) }, "\0") or ""
    end
    return table.concat(state, "\1")
end

-- A surface was just built: `ids` are the plugin buttons placed on it, the hidden ones too.
---@param surface string
---@param ids string[]
---@param redraw fun()
function M.drawn(surface, ids, redraw)
    drawn[surface] = { ids = ids, state = state_of(surface, ids), redraw = redraw }
end

---@param surface string
---@param menu table a TouchMenu
---@param ids string[]
function M.menuDrawn(surface, menu, ids)
    if not menu.item_table then return end -- a settings preview
    menus[surface] = menu
    M.drawn(surface, ids, function()
        local open = menus[surface]
        if open and open.item_table and open.item_table.id == MENU_TABS[surface]
                and require("ui/uimanager"):isWidgetShown(open.show_parent or open) then
            open:updateItems(1)
        end
    end)
end

-- The surface's redraw, for Api.queueRefresh: only when a plugin button on it changed, unless forced.
---@param surface string
---@return fun(force?: boolean)
function M.refresher(surface)
    if not refreshers[surface] then
        refreshers[surface] = function(force)
            local shown = drawn[surface]
            if not shown then return end
            local state = state_of(surface, shown.ids)
            -- Only a menu is worth redrawing for what else a plugin changed.
            if state == shown.state and not (force and (MENU_TABS[surface] or surface == "page_browser")) then return end
            shown.state = state
            shown.redraw()
        end
    end
    return refreshers[surface]
end

return M
