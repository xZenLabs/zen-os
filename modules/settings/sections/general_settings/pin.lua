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
local Position = require("modules/settings/sections/general_settings/pin_position_dialog")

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
            enabled_func = o.enabled_func, help_text = o.help, sub_item_table = rows }
    end
    local function percent(info) return { max = 100, step = 2, hold = 10, unit = "%", info = info } end
    -- Edits cfg[key] in a text box; on_save runs after a save.
    local function edit_text(key, title, menu, on_save)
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
                    if on_save then on_save() end
                    save(menu)
                end },
            } },
        }
        UIManager:show(dialog)
        dialog:onShowKeyboard()
    end
    local function text_row(key, text, title, enabled_func)
        return { text = text, zen_id = key, keep_menu_open = true, enabled_func = enabled_func,
            callback = function(menu) edit_text(key, title, menu) end }
    end
    local function choose_image(menu)
        local dir = require("datastorage"):getFullDataDir() .. "/resources/screensavers"
        ImagePicker.show(cfg.image, dir, function(path)
            cfg.image, cfg.custom_image = path, true
            save(menu)
        end)
    end
    local function beside() return cfg.message_mode ~= "button" end
    local message_title = _("Message on the lock screen, such as how to reach you")

    local look = {
        {
            text_func = function()
                local centered = cfg.pos_x == 50 and cfg.pos_y == 50
                return T(_("Position: %1"), centered and _("Center")
                    or T(_("%1, %2"), Position.vertical(cfg.pos_y), Position.horizontal(cfg.pos_x)))
            end,
            zen_id = "position", keep_menu_open = true,
            callback = function(menu)
                Position.show(cfg, function(pos_x, pos_y)
                    cfg.pos_x, cfg.pos_y = pos_x, pos_y
                    save(menu)
                end)
            end,
        },
        choice{ key = "size", text = _("Keypad size"), spin = percent(_("0 = small, 100 = large")), separator = true,
            options = { { 0, _("Small") }, { 40, _("Medium") }, { 100, _("Large") } } },
        {
            text = _("Custom background image"), zen_id = "custom_image",
            help_text = _("Shows your own image behind the PIN instead of the sleep screen image. The sleep screen itself stays as it is."),
            checked_func = function() return cfg.custom_image == true end,
            callback = function(menu)
                if not cfg.custom_image and cfg.image == "" then return choose_image(menu) end
                cfg.custom_image = not cfg.custom_image
                save(menu)
            end,
        },
        {
            text_func = function()
                return cfg.image == "" and _("Choose image") or ImagePicker.name(cfg.image)
            end,
            zen_id = "choose_image", keep_menu_open = true, separator = true,
            callback = choose_image,
        },
    }
    if Device:hasFrontlight() and Device:isTouchDevice() then
        look[#look + 1] = choice{ key = "brightness", text = _("Brightness control"),
            help = _("Tap beside the keypad: the upper half is brighter, the lower half dimmer. Hold for full or off."),
            options = { { "off", _("Off") }, { "hold", _("Hold only") }, { "on", _("On") } } }
    end
    look[#look + 1] = Items.toggle{ text = _("Allow screenshots"), cfg = cfg, key = "screenshots", on_change = save }
    look[#look + 1] = Items.toggle{ text = _("Flash buttons"), cfg = cfg, key = "flash_buttons",
        default_on = true, on_change = save }

    local when = {}
    if Device:canSuspend() then when[1] = toggle("on_wake", _("Lock on wakeup"), enabled) end
    when[#when + 1] = toggle("on_boot", _("Lock on boot"), enabled)
    if Device:canSuspend() then
        when[#when + 1] = choice{ key = "grace", text = _("Skip PIN after a short sleep"), ask = true, enabled_func = enabled,
            help = _("Waking from a sleep this short does not ask for the PIN."),
            spin = { max = 24 * 3600, step = 5, hold = 60, unit = _("s"), info = _("Seconds asleep") },
            options = { { 0, _("Off") }, { 30, _("30 s") }, { 300, _("5 min") }, { 1200, _("20 min") } } }
    end
    when[#when].separator = true
    when[#when + 1] = {
        text = _("PIN on next lock"), zen_id = "next_lock",
        help_text = _("Changes only the next time the device sleeps or restarts."),
        checked_func = function() return Lock.asksNext(cfg) end,
        callback = function(menu) Lock.toggleNext(ctx.plugin, function() menu:updateItems() end) end,
    }
    when[#when + 1] = toggle("lockdown", _("Require PIN to turn off Lockdown mode"))

    local rows = {
        { text = _("When to ask"), zen_id = "when", sub_item_table = when },
        { text = _("Lock screen options"), zen_id = "options", sub_item_table = look },
        {
            text = _("Message"), zen_id = "message",
            checked_func = function() return cfg.message == true end,
            -- Turning it on without a message asks for one first.
            checkmark_callback = function(menu)
                if not cfg.message and not cfg.message_text:match("%S") then
                    return edit_text("message_text", message_title, menu, function() cfg.message = true end)
                end
                cfg.message = not cfg.message
                save(menu)
            end,
            sub_item_table = {
                text_row("message_text", _("Message text"), message_title),
                choice{ key = "message_mode", text = _("Show"),
                    options = { { "below", _("Below the keypad") }, { "above", _("Above the keypad") },
                        { "button", _("Behind a button") } } },
                text_row("message_preview", _("Short version"),
                    _("Shown beside the keypad; tap it for the whole message. Empty shows the message, 5 lines at most."), beside),
                choice{ key = "message_align", text = _("Alignment"), enabled_func = beside,
                    options = { { "left", _("Left") }, { "center", _("Center") }, { "right", _("Right") } } },
            },
            separator = true,
        },
    }
    for _i, row in ipairs({
        {
            text = _("Lock now"), zen_id = "lock_now", enabled_func = configured,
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

    -- The switch is on the row itself, as for Wi-Fi; a first switch-on sets the PIN.
    return {
        text = _("Screen lock PIN"), zen_id = "pin",
        icon_glyph = require("common/ui/icons/inline_icon_map").settings_lockdown,
        checked_func = enabled,
        checkmark_callback = function(menu) Lock.toggle(ctx.plugin, nil, function() menu:updateItems() end) end,
        sub_item_table = rows,
    }
end
