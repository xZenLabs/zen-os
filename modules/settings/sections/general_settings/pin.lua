-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- General settings part: the Screen lock PIN row, laid out like the ScreenLockPin plugin's menu.
local _ = require("gettext")
local T = require("ffi/util").template
local Device = require("device")
local ImagePicker = require("modules/settings/image_picker")
local Items = require("modules/settings/items")
local Lock = require("modules/system/lockdown_mode/pin_lock")
local Pin = require("modules/system/lockdown_mode/pin")

return function(ctx)
    local cfg = ctx.config.pin
    local function save(menu)
        ctx.plugin:saveConfig()
        if menu then menu:updateItems() end
    end
    local function configured() return Pin.configured(cfg) end
    local function enabled() return Lock.isEnabled(cfg) end

    -- A switch that changes when the PIN is asked, so it asks for the PIN itself.
    local function toggle(key, text, enabled_func)
        return {
            text = text, zen_id = key, enabled_func = enabled_func,
            checked_func = function() return cfg[key] == true end,
            callback = function(menu)
                local function change()
                    cfg[key] = not cfg[key]
                    save(menu)
                end
                if configured() then Pin.verify(cfg, change) else Pin.setup(cfg, change) end
            end,
        }
    end
    -- One value out of a list, with its name in the row. spin adds any other value, ask the PIN before a change.
    local function choice(o)
        local key, names, rows = o.key, {}, {}
        local function set(value, menu)
            local function apply()
                cfg[key] = value
                save(menu)
            end
            if o.ask then Pin.verify(cfg, apply) else apply() end
        end
        for i, option in ipairs(o.options) do
            names[option[1]] = option[2]
            rows[i] = { text = option[2], zen_id = key .. ":" .. option[1], radio = true,
                checked_func = function() return cfg[key] == option[1] end,
                callback = function(menu) set(option[1], menu) end }
        end
        local function name()
            return names[cfg[key]] or cfg[key] .. " " .. o.spin.unit
        end
        if o.spin then
            rows[#rows + 1] = Items.spin{
                text_func = function() return names[cfg[key]] and _("Custom") or T(_("Custom: %1"), name()) end,
                zen_id = key .. ":custom", radio = true, keep_menu_open = true,
                checked_func = function() return names[cfg[key]] == nil end,
                spin = function()
                    return { title_text = o.text, info_text = o.spin.info, value = cfg[key], value_min = 0,
                        value_max = o.spin.max, value_step = o.spin.step, value_hold_step = o.spin.hold, unit = o.spin.unit }
                end,
                on_set = set,
            }
        end
        return { text_func = function() return T(_("%1: %2"), o.text, name()) end, zen_id = key,
            enabled_func = o.enabled_func, separator = o.separator, sub_item_table = rows }
    end
    local function percent(info) return { max = 100, step = 2, hold = 10, unit = "%", info = info } end
    local function text_row(key, text, title, enabled_func)
        return {
            text = text, zen_id = key, keep_menu_open = true, enabled_func = enabled_func,
            callback = function(menu)
                local UIManager = require("ui/uimanager")
                local dialog
                dialog = require("ui/widget/inputdialog"):new{
                    title = title, input = cfg[key], scroll = true, allow_newline = true,
                    text_height = Device.screen:scaleBySize(150),
                    buttons = { {
                        { text = _("Cancel"), id = "close", callback = function() UIManager:close(dialog) end },
                        { text = _("Save"), callback = function()
                            cfg[key] = dialog:getInputText() or ""
                            UIManager:close(dialog)
                            save(menu)
                        end },
                    } },
                }
                UIManager:show(dialog)
                dialog:onShowKeyboard()
            end,
        }
    end
    local function choose_image(menu)
        local dir = require("datastorage"):getFullDataDir() .. "/resources/screensavers"
        ImagePicker.show(cfg.image, dir, function(path)
            cfg.image, cfg.custom_image = path, true
            save(menu)
        end)
    end
    local function noted() return cfg.note_mode ~= "off" end
    local function previewed() return cfg.note_mode == "below" or cfg.note_mode == "above" end

    local options = {
        choice{ key = "pos_y", text = _("Vertical position"), spin = percent(_("0 = bottom, 100 = top")),
            options = { { 100, _("Top") }, { 50, _("Center") }, { 0, _("Bottom") } } },
        choice{ key = "pos_x", text = _("Horizontal position"), spin = percent(_("0 = left, 100 = right")),
            options = { { 0, _("Left") }, { 50, _("Center") }, { 100, _("Right") } } },
        choice{ key = "size", text = _("Panel size"), spin = percent(_("0 = small, 100 = large")), separator = true,
            options = { { 0, _("Small") }, { 40, _("Medium") }, { 100, _("Large") } } },
        {
            text = _("Custom image instead of the sleep screen"), zen_id = "custom_image",
            help_text = _("Shows your own image behind the PIN. The sleep screen itself stays as it is."),
            checked_func = function() return cfg.custom_image == true end,
            callback = function(menu)
                if not cfg.custom_image and cfg.image == "" then return choose_image(menu) end
                cfg.custom_image = not cfg.custom_image
                save(menu)
            end,
        },
        {
            text_func = function()
                return cfg.image == "" and _("Choose image") or T(_("Image: %1"), ImagePicker.name(cfg.image))
            end,
            zen_id = "choose_image", keep_menu_open = true, separator = true,
            callback = choose_image,
        },
        choice{ key = "note_mode", text = _("Show notes"),
            options = { { "off", _("Off") }, { "button", _("Button") }, { "below", _("Below") }, { "above", _("Above") } } },
        text_row("note_text", _("Notes text"), _("Lock screen notes, such as how to reach you"), noted),
        text_row("note_preview", _("Preview text"), _("Short note beside the keypad (empty = the notes, 5 lines at most)"), previewed),
        choice{ key = "note_align", text = _("Preview text align"), enabled_func = previewed, separator = true,
            options = { { "left", _("Left") }, { "center", _("Center") }, { "right", _("Right") } } },
        Items.toggle{ text = _("Allow screenshots"), cfg = cfg, key = "screenshots", on_change = save },
        Items.toggle{ text = _("Flash buttons"), cfg = cfg, key = "flash_buttons", default_on = true, on_change = save },
    }
    if Device:hasFrontlight() and Device:isTouchDevice() then
        options[#options + 1] = choice{ key = "frontlight", text = _("Frontlight control"),
            options = { { "off", _("Off") }, { "hold", _("Long press only") }, { "on", _("On") } } }
    end
    if Device:canSuspend() then
        options[#options + 1] = choice{ key = "grace", text = _("Lockless suspend"), ask = true,
            spin = { max = 24 * 3600, step = 5, hold = 60, unit = _("s"), info = _("Sleeps up to this long end without the PIN.") },
            options = { { 0, _("Off") }, { 30, _("30 s") }, { 300, _("5 min") }, { 1200, _("20 min") } } }
    end

    local rows = {
        {
            text = _("Enable"), zen_id = "enabled", checked_func = enabled, separator = true,
            callback = function(menu) Lock.toggle(ctx.plugin, nil, function() menu:updateItems() end) end,
        },
    }
    if Device:canSuspend() then rows[2] = toggle("on_wake", _("Lock on wakeup"), enabled) end
    for _i, row in ipairs({
        toggle("on_boot", _("Lock on boot"), enabled),
        toggle("lockdown", _("Require PIN to turn off Lockdown mode")),
        {
            text = _("PIN on next lock"), zen_id = "next_lock", separator = true,
            help_text = _("Changes only the next time the device sleeps or restarts."),
            checked_func = function() return Lock.asksNext(cfg) end,
            callback = function(menu) Lock.toggleNext(ctx.plugin, function() menu:updateItems() end) end,
        },
        { text = _("Lock screen options"), zen_id = "options", sub_item_table = options },
        {
            text = _("Lock now"), zen_id = "lock_now", enabled_func = configured, separator = true,
            callback = function() Lock.lockNow(ctx.plugin) end,
        },
        {
            text_func = function() return configured() and _("Change PIN") or _("Set PIN") end,
            zen_id = "change_pin", keep_menu_open = true,
            callback = function(menu)
                if not configured() then return Lock.toggle(ctx.plugin, true, function() menu:updateItems() end) end
                Pin.verify(cfg, function() Pin.setup(cfg, function() save(menu) end) end)
            end,
        },
        {
            text = _("Remove PIN"), zen_id = "remove_pin", keep_menu_open = true, enabled_func = configured,
            callback = function(menu)
                Pin.verify(cfg, function()
                    cfg.salt, cfg.digest, cfg.length, cfg.lockdown = nil, nil, nil, false
                    Lock.setEnabled(ctx.plugin, false)
                    menu:updateItems()
                end)
            end,
        },
    }) do rows[#rows + 1] = row end

    return {
        text = _("Screen lock PIN"), zen_id = "pin",
        icon_glyph = require("common/ui/icons/inline_icon_map").settings_lockdown,
        sub_item_table = rows,
    }
end
