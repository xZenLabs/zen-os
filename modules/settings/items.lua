-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Plain menu-item constructors for the settings sections. An item gets the keys the caller passes
-- plus the ones its builder writes; the builder options below are never copied into it.
-- Labels come in already translated (`text = _("...")`), so extraction still sees each literal.
local M = {}

-- A KOReader TouchMenu row, as the sections build them.
---@class ZenSettingsItem
---@field text? string
---@field text_func? fun(): string
---@field checked_func? fun(): boolean
---@field enabled_func? fun(): boolean
---@field callback? fun(touchmenu_instance: table)
---@field checkmark_callback? fun(touchmenu_instance: table)
---@field hold_callback? fun(touchmenu_instance: table)
---@field sub_item_table? ZenSettingsItem[]
---@field sub_item_table_func? fun(): ZenSettingsItem[]
---@field radio? boolean
---@field keep_menu_open? boolean
---@field separator? boolean
---@field help_text? string
---@field zen_id? string stable name tests select the row by

---@alias ZenSettingsCfg table|fun(create?: boolean): table?

---@class ZenSettingsToggle: ZenSettingsItem
---@field cfg ZenSettingsCfg
---@field key string|integer
---@field default_on? boolean
---@field checkmark? boolean
---@field on_change? fun(touchmenu_instance: table)

---@class ZenSettingsRadio: ZenSettingsItem
---@field cfg ZenSettingsCfg
---@field key string|integer
---@field value any
---@field default? any
---@field on_change? fun(touchmenu_instance: table)

---@class ZenSettingsRadios
---@field cfg ZenSettingsCfg
---@field key string|integer
---@field options { [1]: any, [2]: string }[]
---@field default? any
---@field on_change? fun(touchmenu_instance: table)

---@class ZenSettingsSpin: ZenSettingsItem
---@field spin fun(): table, any?
---@field on_set fun(value: number, touchmenu_instance: table, state: any)

local OPTIONS = {
    cfg = true, key = true, value = true, default = true, default_on = true,
    checkmark = true, on_change = true, options = true, spin = true, on_set = true,
}

-- `zen_id` names the row for tests: its own, else the key it sets (`key:value` for a radio).
local function item_from(o, item)
    for k, v in pairs(o) do
        if not OPTIONS[k] then item[k] = v end
    end
    if item.zen_id == nil and type(o.key) == "string" then
        item.zen_id = o.value == nil and o.key or o.key .. ":" .. tostring(o.value)
    end
    return item
end

-- cfg is a table or a function(create) returning one, read at call time.
local function resolve(cfg, create)
    if type(cfg) == "function" then return cfg(create) end
    return cfg
end

-- parent[key] as a cfg: absent (reads as unset) until the first write creates it.
---@param parent table
---@param key string|integer
---@return ZenSettingsCfg
function M.field(parent, key)
    return function(create)
        local t = parent[key]
        if type(t) == "table" then return t end
        if create then
            t = {}
            parent[key] = t
            return t
        end
    end
end

-- A checkbox over cfg[key]: off unless true, or with default_on, on unless false.
-- checkmark = true writes checkmark_callback (a row that also opens a submenu).
---@param o ZenSettingsToggle
---@return ZenSettingsItem
function M.toggle(o)
    local cfg, key, default_on, on_change = o.cfg, o.key, o.default_on, o.on_change
    local item = item_from(o, {})
    if default_on then
        item.checked_func = function()
            local t = resolve(cfg)
            return t ~= nil and t[key] ~= false
        end
    else
        item.checked_func = function()
            local t = resolve(cfg)
            return t ~= nil and t[key] == true
        end
    end
    item[o.checkmark and "checkmark_callback" or "callback"] = function(touchmenu_instance)
        local t = resolve(cfg, true)
        if default_on then
            t[key] = t[key] == false
        else
            t[key] = t[key] ~= true
        end
        if on_change then on_change(touchmenu_instance) end
    end
    return item
end

-- One choice of cfg[key]; an unset value counts as default.
---@param o ZenSettingsRadio
---@return ZenSettingsItem
function M.radio(o)
    local cfg, key, value, default, on_change = o.cfg, o.key, o.value, o.default, o.on_change
    local item = item_from(o, { radio = true })
    item.checked_func = function()
        local t = resolve(cfg)
        local current = t and t[key]
        if default ~= nil then current = current or default end
        return current == value
    end
    item.callback = function(touchmenu_instance)
        resolve(cfg, true)[key] = value
        if on_change then on_change(touchmenu_instance) end
    end
    return item
end

-- A radio list over options = { { value, text }, ... }.
---@param o ZenSettingsRadios
---@return ZenSettingsItem[]
function M.radios(o)
    local items = {}
    for _i, option in ipairs(o.options) do
        items[#items + 1] = M.radio{
            text = option[2], cfg = o.cfg, key = o.key, value = option[1],
            default = o.default, on_change = o.on_change,
        }
    end
    return items
end

-- A row opening a SpinWidget. spin() runs on tap and returns the widget fields (no callback) and
-- an optional state; on_set(value, touchmenu_instance, state) runs when the value is applied.
---@param o ZenSettingsSpin
---@return ZenSettingsItem
function M.spin(o)
    local spin, on_set = o.spin, o.on_set
    local item = item_from(o, {})
    item.callback = function(touchmenu_instance)
        local SpinWidget = require("ui/widget/spinwidget")
        local fields, state = spin()
        fields.callback = function(widget)
            on_set(widget.value, touchmenu_instance, state)
        end
        require("ui/uimanager"):show(SpinWidget:new(fields))
    end
    return item
end

return M
