-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Receives ctx: { plugin, config, save_and_apply }

local _ = require("gettext")
local T = require("ffi/util").template
local Device = require("device")
local UIManager = require("ui/uimanager")
local defaults = require("config/defaults")
local icons = require("common/ui/icons/inline_icon_map")
local IconItem = require("common/ui/icon_menu_item")
local zen_utils = require("common/core/utils")

local PARTS = "modules/settings/sections/menu_settings/"

local M = {}

function M.build(ctx)
    local config = ctx.config
    local save_and_apply = ctx.save_and_apply

    local pctx = {}
    for _i, part in ipairs({ "buttons", "add_buttons", "arrange", "button_items" }) do
        require(PARTS .. part)(pctx, ctx)
    end
    local quick_button_label_by_id, getAutorotateLabel = pctx.quick_button_label_by_id, pctx.getAutorotateLabel
    local getZenSettingsLabel, getLauncherLabel = pctx.getZenSettingsLabel, pctx.getLauncherLabel
    local save_and_apply_quick_settings = pctx.save_and_apply_quick_settings
    local quick_button_custom_by_id, build_cb_sub_items = pctx.quick_button_custom_by_id, pctx.build_cb_sub_items
    local build_control_sub_items, showButtonsArrange = pctx.build_control_sub_items, pctx.showButtonsArrange
    local getRotateActionLabel, getScreenshotTimerSeconds = pctx.getRotateActionLabel, pctx.getScreenshotTimerSeconds

    -- Restore the default controls while retaining custom buttons as disabled items.
    local function resetQuickSettings()
        local def = defaults.quick_settings
        local new_show = {}
        local new_order = zen_utils.deepcopy(def.button_order)
        for key, val in pairs(def.show_buttons) do
            new_show[key] = val
        end
        -- Keep custom buttons saved but disabled (not part of defaults).
        if type(config.quick_settings.custom_buttons) == "table" then
            for _i, cb in ipairs(config.quick_settings.custom_buttons) do
                new_show[cb.id] = false
                new_order[#new_order + 1] = cb.id
            end
        end
        -- Old show_buttons lists every built-in id (quick_settings fills it); defaults lack some.
        for id in pairs(config.quick_settings.show_buttons) do
            config.quick_settings[id .. "_icon"] = def[id .. "_icon"]
        end
        config.quick_settings.show_buttons = new_show
        config.quick_settings.button_order = new_order
        config.quick_settings.show_labels = def.show_labels
        config.quick_settings.reader_actions = zen_utils.deepcopy(def.reader_actions)
        config.quick_settings.show_frontlight = def.show_frontlight
        config.quick_settings.show_warmth = def.show_warmth
        config.quick_settings.unified_light_slider = def.unified_light_slider
        config.quick_settings.flip_lh_rh_icon = def.flip_lh_rh_icon
        config.quick_settings.gyro_label = def.gyro_label
        quick_button_label_by_id.gyro = getAutorotateLabel()
        config.quick_settings.zen_settings_label = def.zen_settings_label
        quick_button_label_by_id.zen_settings = getZenSettingsLabel()
        config.quick_settings.launcher_label = def.launcher_label
        quick_button_label_by_id.launcher = getLauncherLabel()
        config.quick_settings.screenshot_timer_seconds = def.screenshot_timer_seconds
        config.quick_settings.tailscale_toggle_wifi = def.tailscale_toggle_wifi
        save_and_apply_quick_settings()
    end

    local function open_button_settings(id)
        local cb = quick_button_custom_by_id[id]
        local items = cb and build_cb_sub_items(cb) or build_control_sub_items(id)
        if type(items) ~= "table" or #items == 0 then
            showButtonsArrange()
            return true
        end
        require("common/ui/zen_arrange_list").show{
            title = quick_button_label_by_id[id] or tostring(id),
            item_table = items,
            hide_footer_cancel = true,
        }
        return true
    end

    local function button_search_label(id)
        if id == "rotate" then
            return _("Rotate") .. ": " .. getRotateActionLabel()
        end
        if id == "screenshot" then
            return T(_("Screenshot: %1 s"), getScreenshotTimerSeconds())
        end
        return quick_button_label_by_id[id]
    end

    local function arrange_search_items()
        local items = {}
        for _i, id in ipairs(config.quick_settings.button_order) do
            local label = button_search_label(id)
            if label then
                local button_id = id
                items[#items + 1] = {
                    text = label,
                    _zen_search_open = function()
                        return open_button_settings(button_id)
                    end,
                }
            end
        end
        return items
    end

    local has_warmth = Device:hasNaturalLight()
    local can_unify_light = Device:hasFrontlight() and has_warmth
    -- One choice over the three saved keys, read as the panel does: Unified overrides the other two.
    local slider_choices = {
        { text = _("Off"), frontlight = false, warmth = false },
        { text = _("Brightness"), frontlight = true, warmth = false },
        { text = _("Warmth"), frontlight = false, warmth = true },
        { text = _("Both"), frontlight = true, warmth = true },
    }
    local unified_choice = { text = _("Unified") }
    local function currentSliders()
        local qs = config.quick_settings
        if can_unify_light and qs.unified_light_slider ~= false then return unified_choice end
        local frontlight, warmth = qs.show_frontlight == true, has_warmth and qs.show_warmth == true
        for _i, choice in ipairs(slider_choices) do
            if choice.frontlight == frontlight and choice.warmth == warmth then return choice end
        end
    end
    local slider_items = {}
    for _i, choice in ipairs(slider_choices) do
        if has_warmth or not choice.warmth then
            slider_items[#slider_items + 1] = {
                text = choice.text,
                radio = true,
                checked_func = function() return currentSliders() == choice end,
                callback = function()
                    local qs = config.quick_settings
                    qs.show_frontlight, qs.show_warmth, qs.unified_light_slider = choice.frontlight, choice.warmth, false
                    save_and_apply_quick_settings()
                end,
            }
        end
    end
    if can_unify_light then
        slider_items[#slider_items + 1] = {
            text = unified_choice.text,
            radio = true,
            checked_func = function() return currentSliders() == unified_choice end,
            callback = function()
                config.quick_settings.unified_light_slider = true
                save_and_apply_quick_settings()
            end,
        }
    end

    return {
        text = _("Controls"),
        _zen_search_items_func = arrange_search_items,
        sub_item_table = {
            IconItem.decorate({
                text = _("Enable"),
                checked_func = function() return config.features.quick_settings == true end,
                callback = function()
                    config.features.quick_settings = config.features.quick_settings ~= true
                    save_and_apply("quick_settings")
                end,
                separator = true,
            }, icons.enable),
            IconItem.decorate({
                zen_id = "buttons", text = _("Buttons") .. " \u{25B8}",
                keep_menu_open = true,
                callback = showButtonsArrange,
            }, icons.action),
            IconItem.decorate({
                text = _("Show labels"),
                checked_func = function() return config.quick_settings.show_labels ~= false end,
                callback = function()
                    config.quick_settings.show_labels = config.quick_settings.show_labels == false
                    save_and_apply_quick_settings()
                end,
            }, icons.keywords),
            IconItem.decorate({
                text_func = function() return _("Sliders") .. ": " .. currentSliders().text end,
                sub_title = _("Sliders"),
                sub_item_table = slider_items,
            }, icons.schedule_brightness),
            IconItem.decorate({
                text = _("Flip LH/RH icon"),
                checked_func = function() return config.quick_settings.flip_lh_rh_icon == true end,
                callback = function()
                    config.quick_settings.flip_lh_rh_icon = config.quick_settings.flip_lh_rh_icon ~= true
                    save_and_apply_quick_settings()
                end,
            }, icons.flip_lh_rh),
            IconItem.decorate({
                text = _("Reset to defaults"),
                separator = true,
                keep_menu_open = true,
                callback = function(touch_menu)
                    local ConfirmBox = require("ui/widget/confirmbox")
                    UIManager:show(ConfirmBox:new{
                        text = _("Reset Controls to defaults?"),
                        ok_text = _("Reset"),
                        ok_callback = function()
                            resetQuickSettings()
                            if touch_menu and touch_menu.updateItems then touch_menu:updateItems() end
                        end,
                    })
                end,
            }, icons.restart),
        },
    }
end

return M
