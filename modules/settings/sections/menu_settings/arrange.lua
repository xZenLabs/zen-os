-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Controls settings part: the Buttons arrange list.
return function(pctx, ctx)
    local _ = require("gettext")
    local T = require("ffi/util").template
    local icons = require("common/ui/icons/inline_icon_map")
    local IconItem = require("common/ui/icon_menu_item")
    local plugin_root = require("common/core/plugin_root")
    local config = ctx.config
    local countEnabledButtons, quick_buttons_max = pctx.countEnabledButtons, pctx.quick_buttons_max
    local quick_button_label_by_id, toggleQuickButton = pctx.quick_button_label_by_id, pctx.toggleQuickButton
    local getZenSettingsLabel, getLauncherLabel = pctx.getZenSettingsLabel, pctx.getLauncherLabel
    local getAutorotateLabel, getRotateActionLabel = pctx.getAutorotateLabel, pctx.getRotateActionLabel
    local getScreenshotTimerSeconds = pctx.getScreenshotTimerSeconds
    local quick_button_custom_by_id, addControlButton = pctx.quick_button_custom_by_id, pctx.addControlButton
    local addActionButton, addFolderButton = pctx.addActionButton, pctx.addFolderButton
    local addTagButton, addPluginButton = pctx.addTagButton, pctx.addPluginButton
    local addKoreaderMenuButton = pctx.addKoreaderMenuButton
    local save_and_apply_quick_settings = pctx.save_and_apply_quick_settings

    local function showButtonsArrange()
        local ZenArrangeList = require("common/ui/zen_arrange_list")
        local sort_items
        local function shouldDimButton(id)
            return config.quick_settings.show_buttons[id] ~= true
                and countEnabledButtons() >= quick_buttons_max
        end
        local function updateDimStates()
            for _i, sort_item in ipairs(sort_items) do
                sort_item.dim = shouldDimButton(sort_item.orig_item)
            end
        end
        local function build_sort_items()
            local items = {}
            for _i, id in ipairs(config.quick_settings.button_order) do
                local label = quick_button_label_by_id[id]
                if label then
                    local item = {
                        text = label,
                        orig_item = id,
                        dim = shouldDimButton(id),
                        checked_func = function()
                            return config.quick_settings.show_buttons[id] == true
                        end,
                        callback = function()
                            if toggleQuickButton(id) then
                                updateDimStates()
                            end
                        end,
                    }
                    if id == "library_home" then
                        item.checked_func = nil
                        item.callback = nil
                        item.sub_title = label
                        item.sub_item_table_func = function()
                            return pctx.build_control_sub_items(id)
                        end
                    elseif id == "zen_settings" then
                        item.checked_func = nil
                        item.callback = nil
                        item.text_func = getZenSettingsLabel
                        item.sub_title = getZenSettingsLabel()
                        item.sub_item_table_func = function()
                            return pctx.build_control_sub_items(id)
                        end
                    elseif id == "launcher" then
                        item.checked_func = nil
                        item.callback = nil
                        item.text_func = getLauncherLabel
                        item.sub_title = getLauncherLabel()
                        item.sub_item_table_func = function()
                            return pctx.build_control_sub_items(id)
                        end
                    elseif id == "gyro" then
                        item.text_func = getAutorotateLabel
                        item.sub_title = getAutorotateLabel()
                        item.sub_item_table_func = function()
                            return pctx.build_control_sub_items(id)
                        end
                    elseif id == "rotate" then
                        item.text_func = function()
                            return _("Rotate") .. ": " .. getRotateActionLabel() .. " \u{25B8}"
                        end
                        item.sub_title = _("Rotate")
                        item.sub_item_table_func = function()
                            return pctx.build_control_sub_items(id)
                        end
                    elseif id == "tailscale" then
                        item.text_func = function()
                            return _("Tailscale") .. " \u{25B8}"
                        end
                        item.sub_title = _("Tailscale")
                        item.sub_item_table_func = function()
                            return pctx.build_control_sub_items(id)
                        end
                    elseif id == "screenshot" then
                        item.text_func = function()
                            return T(_("Screenshot: %1 s"), getScreenshotTimerSeconds()) .. " \u{25B8}"
                        end
                        item.sub_title = _("Screenshot")
                        item.sub_item_table_func = function()
                            return pctx.build_control_sub_items(id)
                        end
                    elseif quick_button_custom_by_id[id] then
                        local cb = quick_button_custom_by_id[id]
                        item.text_func = function()
                            return pctx.get_cb_label(cb)
                        end
                        item.sub_title = pctx.get_cb_label(cb)
                        item.sub_item_table_func = function()
                            return pctx.build_cb_sub_items(cb)
                        end
                    else
                        item.sub_title = label
                        item.sub_item_table_func = function()
                            return pctx.build_control_sub_items(id)
                        end
                    end
                    table.insert(items, item)
                end
            end
            sort_items = items
            return items
        end
        sort_items = build_sort_items()
        ZenArrangeList.show{
            title = _("Buttons"),
            item_table = sort_items,
            add_title = _("Add"),
            hide_footer_cancel = true,
            add_item_table = {
                IconItem.decorate({
                    text = _("Control"),
                    keep_menu_open = true,
                    callback = addControlButton,
                }, icons.settings_quick),
                IconItem.decorate({
                    text = _("Action"), zen_id = "action",
                    keep_menu_open = true,
                    callback = addActionButton,
                }, icons.action),
                IconItem.decorate({
                    text = _("Folder"),
                    keep_menu_open = true,
                    callback = addFolderButton,
                }, icons.settings_folders),
                IconItem.decorate({
                    text = _("Specific tag"),
                    keep_menu_open = true,
                    callback = addTagButton,
                }, icons.keywords),
                IconItem.decorate({
                    text = _("Plugin Menu"),
                    keep_menu_open = true,
                    callback = addPluginButton,
                }, icons.plugin),
                {
                    text = _("KOReader menu"),
                    icon_file = plugin_root .. "/icons/koreader.png",
                    keep_menu_open = true,
                    callback = addKoreaderMenuButton,
                },
            },
            callback = function()
                -- Replace the table to avoid leaving stale trailing entries
                local new_order = {}
                local in_sort = {}
                for _i, item in ipairs(sort_items) do
                    table.insert(new_order, item.orig_item)
                    in_sort[item.orig_item] = true
                end
                -- Preserve any orphaned entries not shown in the sort widget
                for _i, id in ipairs(config.quick_settings.button_order) do
                    if not in_sort[id] then
                        table.insert(new_order, id)
                    end
                end
                config.quick_settings.button_order = new_order
                save_and_apply_quick_settings()
            end,
            refresh_func = build_sort_items,
        }
    end

    pctx.showButtonsArrange = showButtonsArrange
end
