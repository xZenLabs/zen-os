-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

local _ = require("gettext")
local ImagePicker = require("modules/settings/image_picker")
local Items = require("modules/settings/items")
local Pin = require("modules/system/lockdown_mode/pin")

return function(ctx)
    local cfg = ctx.config.pin
    local function save(menu)
        ctx.plugin:saveConfig()
        if menu then menu:updateItems() end
    end
    local function toggle(key, text)
        return {
            text = text, zen_id = key,
            checked_func = function() return cfg[key] == true end,
            callback = function(menu)
                local function change()
                    cfg[key] = not cfg[key]
                    save(menu)
                end
                if not Pin.configured(cfg) and not cfg[key] then Pin.setup(cfg, change)
                else Pin.verify(cfg, change) end
            end,
        }
    end
    local positions = {
        _("Top left"), _("Top"), _("Top right"),
        _("Left"), _("Center"), _("Right"),
        _("Bottom left"), _("Bottom"), _("Bottom right"),
    }
    local options = {}
    for i, label in ipairs(positions) do options[i] = { i, label } end
    return {
        text = _("Screen lock PIN"), zen_id = "pin",
        icon_glyph = require("common/ui/icons/inline_icon_map").settings_lockdown,
        sub_item_table = {
            toggle("wake", _("Require PIN at startup and after sleep")),
            toggle("lockdown", _("Require PIN to turn off Lockdown mode")),
            {
                text = _("Change PIN"), zen_id = "change_pin", keep_menu_open = true,
                enabled_func = function() return Pin.configured(cfg) end,
                callback = function(menu)
                    Pin.verify(cfg, function() Pin.setup(cfg, function() save(menu) end) end)
                end,
            },
            {
                text = _("Remove PIN"), zen_id = "remove_pin", keep_menu_open = true,
                enabled_func = function() return Pin.configured(cfg) end,
                callback = function(menu)
                    Pin.verify(cfg, function()
                        cfg.salt, cfg.digest, cfg.length = nil, nil, nil
                        cfg.wake, cfg.lockdown = false, false
                        save(menu)
                    end)
                end,
            },
            {
                text = _("Background image"), zen_id = "image",
                sub_item_table = {
                    Items.radio{ text = _("Same as sleep screen"), zen_id = "sleep_image",
                        cfg = cfg, key = "image", value = "", on_change = save },
                    {
                        text_func = function()
                            return cfg.image == "" and _("Choose image") or ImagePicker.name(cfg.image)
                        end,
                        zen_id = "choose_image", radio = true, keep_menu_open = true,
                        checked_func = function() return cfg.image ~= "" end,
                        callback = function(menu)
                            local dir = require("datastorage"):getFullDataDir() .. "/resources/screensavers"
                            ImagePicker.show(cfg.image, dir, function(path)
                                cfg.image = path
                                save(menu)
                            end)
                        end,
                    },
                },
            },
            {
                text = _("Keypad position"), zen_id = "position",
                sub_item_table = Items.radios{ cfg = cfg, key = "position", options = options, on_change = save },
            },
            Items.spin{
                text = _("Keypad scale"), zen_id = "scale", keep_menu_open = true,
                spin = function()
                    return { title_text = _("Keypad scale"), value = cfg.scale, value_min = 50,
                        value_max = 150, value_step = 5, default_value = 100, unit = "%" }
                end,
                on_set = function(value, menu) cfg.scale = value save(menu) end,
            },
        },
    }
end
