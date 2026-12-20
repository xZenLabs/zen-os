-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- General settings part: the Sleep row (KOReader's sleep screen menu, presets, auto dim and suspend).
return function()
    local _ = require("gettext")
    local UIManager = require("ui/uimanager")
    local ConfirmBox = require("ui/widget/confirmbox")
    local PresetStore = require("config/preset_store")
    local utils = require("modules/settings/utils")
    local icons = require("common/ui/icons/inline_icon_map")

    local function choose_sleep_screen_image()
        local images_dir = require("datastorage"):getFullDataDir() .. "/resources/screensavers"
        local current_path = G_reader_settings:readSetting("screensaver_document_cover")
        local path = images_dir
        if type(current_path) == "string" and current_path ~= "" then
            local current_dir = select(1, require("util").splitFilePathName(current_path))
            if current_dir ~= "" then path = current_dir end
        end
        UIManager:show(utils.newImagePathChooser{
            select_directory = false,
            select_file = true,
            show_files = true,
            file_filter = function(filename)
                return require("document/documentregistry"):hasProvider(filename)
            end,
            path = path,
            goHome = function(chooser)
                chooser:changeToPath(images_dir)
                return true
            end,
            onConfirm = function(file_path)
                G_reader_settings:saveSetting("screensaver_document_cover", file_path)
            end,
        })
    end

    local function install_sleep_screen_image_picker(items)
        local stock_callback = require("ui/screensaver").chooseFile
        local function replace(item_table)
            for _i, item in ipairs(item_table) do
                if type(item) == "table" then
                    if item.callback == stock_callback then
                        item.callback = choose_sleep_screen_image
                        return true
                    end
                    if type(item.sub_item_table) == "table" and replace(item.sub_item_table) then
                        return true
                    end
                end
            end
            return false
        end
        replace(items)
    end

    -- Sleep screen helpers

    local _icons_dir = require("common/ui/icons/icon_utils").pluginDir()
    if _icons_dir and require("libs/libkoreader-lfs").attributes(_icons_dir .. "zen_ui.svg", "mode") ~= "file" then
        _icons_dir = nil
    end

    local builtin_presets = {}
    if _icons_dir then
        builtin_presets = require("config/screensaver_presets").get(_icons_dir)
    end

    local function get_all_presets()
        local user = PresetStore.list("screensaver")
        local all = {}
        for _i, p in ipairs(builtin_presets) do table.insert(all, p) end
        for _i, p in ipairs(user) do table.insert(all, p) end
        return all
    end

    local function capture_sleep_screen_state()
        return {
            screensaver_type = G_reader_settings:readSetting("screensaver_type"),
            screensaver_message = G_reader_settings:readSetting("screensaver_message"),
            screensaver_show_message = G_reader_settings:isTrue("screensaver_show_message"),
            screensaver_img_background = G_reader_settings:readSetting("screensaver_img_background"),
            screensaver_document_cover = G_reader_settings:readSetting("screensaver_document_cover"),
            screensaver_stretch_images = G_reader_settings:isTrue("screensaver_stretch_images"),
            screensaver_stretch_limit_percentage = G_reader_settings:readSetting("screensaver_stretch_limit_percentage"),
        }
    end

    local function sleep_screen_state_matches(expected)
        local current = capture_sleep_screen_state()
        for _i, key in ipairs({
            "screensaver_type",
            "screensaver_message",
            "screensaver_show_message",
            "screensaver_img_background",
            "screensaver_document_cover",
            "screensaver_stretch_images",
            "screensaver_stretch_limit_percentage",
        }) do
            if current[key] ~= expected[key] then return false end
        end
        return true
    end

    local function apply_sleep_screen_preset(preset)
        if type(preset) ~= "table" then return end
        if preset.screensaver_type then
            G_reader_settings:saveSetting("screensaver_type", preset.screensaver_type)
        end
        if preset.screensaver_message ~= nil then
            G_reader_settings:saveSetting("screensaver_message", preset.screensaver_message)
        end
        if preset.screensaver_show_message ~= nil then
            if preset.screensaver_show_message then
                G_reader_settings:makeTrue("screensaver_show_message")
            else
                G_reader_settings:makeFalse("screensaver_show_message")
            end
        end
        if preset.screensaver_img_background then
            G_reader_settings:saveSetting("screensaver_img_background", preset.screensaver_img_background)
        end
        if preset.screensaver_document_cover ~= nil then
            G_reader_settings:saveSetting("screensaver_document_cover", preset.screensaver_document_cover)
        end
        -- "cover" type uses the last book; stale document_cover paths are irrelevant.
        if preset.screensaver_type == "cover" then
            G_reader_settings:delSetting("screensaver_document_cover")
        end
        if preset.screensaver_stretch_images ~= nil then
            if preset.screensaver_stretch_images then
                G_reader_settings:makeTrue("screensaver_stretch_images")
            else
                G_reader_settings:makeFalse("screensaver_stretch_images")
            end
        end
        if preset.screensaver_stretch_limit_percentage ~= nil then
            G_reader_settings:saveSetting(
                "screensaver_stretch_limit_percentage",
                preset.screensaver_stretch_limit_percentage)
        end
        PresetStore.saveSettings("screensaver", capture_sleep_screen_state())
    end

    local function build_preset_items()
        local all = get_all_presets()
        local preset_items = {}
        if PresetStore.getActivePreset("screensaver")
                and not sleep_screen_state_matches(PresetStore.getSettings("screensaver")) then
            PresetStore.setActivePreset("screensaver", nil)
        end

        table.insert(preset_items, {
            text = _("Save current settings as preset"),
            keep_menu_open = true,
            callback = function(touchmenu_instance)
                local InputDialog = require("ui/widget/inputdialog")
                local dlg
                dlg = InputDialog:new{
                    title = _("Preset name"),
                    input = "",
                    buttons = {{
                        {
                            text = _("Cancel"),
                            id = "close",
                            callback = function() UIManager:close(dlg) end,
                        },
                        {
                            text = _("Save"),
                            is_enter_default = true,
                            callback = function()
                                local name = dlg:getInputText()
                                if not name or name:match("^%s*$") then return end
                                name = name:match("^%s*(.-)%s*$")
                                UIManager:close(dlg)
                                local state = capture_sleep_screen_state()
                                PresetStore.save("screensaver", name, state)
                                PresetStore.saveSettings("screensaver", state)
                                PresetStore.setActivePreset("screensaver", name)
                                if touchmenu_instance then
                                    touchmenu_instance.item_table = build_preset_items()
                                    touchmenu_instance:updateItems()
                                end
                            end,
                        },
                    }},
                }
                UIManager:show(dlg)
                dlg:onShowKeyboard()
            end,
            separator = #all > 0,
        })

        for i, preset in ipairs(all) do
            local pname = preset.name
            local is_builtin = preset.builtin == true
            local is_last = (i == #all)
            table.insert(preset_items, {
                text = pname,
                radio = true,
                checked_func = function()
                    return PresetStore.getActivePreset("screensaver") == pname
                end,
                callback = function(touchmenu_instance)
                    apply_sleep_screen_preset(preset)
                    PresetStore.setActivePreset("screensaver", pname)
                    if touchmenu_instance then touchmenu_instance:updateItems() end
                end,
                hold_callback = not is_builtin and function(touchmenu_instance)
                    UIManager:show(ConfirmBox:new{
                        text = _("Delete preset?") .. "\n\n" .. pname,
                        ok_text = _("Delete"),
                        ok_callback = function()
                            PresetStore.delete("screensaver", pname)
                            if PresetStore.getActivePreset("screensaver") == pname then
                                PresetStore.setActivePreset("screensaver", nil)
                            end
                            if touchmenu_instance then
                                touchmenu_instance.item_table = build_preset_items()
                                touchmenu_instance:updateItems()
                            end
                        end,
                    })
                end or nil,
                separator = is_last
                    or (is_builtin and all[i + 1] ~= nil and not all[i + 1].builtin),
            })
        end

        return preset_items
    end

    return {
        icon_glyph = icons.settings_sleep,
        text = _("Sleep"), zen_id = "sleep",
        enabled_func = function()
            local ok, Dev = pcall(require, "device")
            return ok and Dev and type(Dev.supportsScreensaver) == "function"
                and Dev:supportsScreensaver()
        end,
        sub_item_table_func = function()
            local ok, screen_items = pcall(dofile, "frontend/ui/elements/screensaver_menu.lua")
            local sub = (ok and type(screen_items) == "table") and screen_items or {}
            if ok then install_sleep_screen_image_picker(sub) end
            table.insert(sub, {
                text = _("Presets"),
                sub_item_table_func = build_preset_items,
            })
            -- find current UI instance to access plugin instances
            local ok_r, ReaderUI = pcall(require, "apps/reader/readerui")
            local ok_f, FileManager = pcall(require, "apps/filemanager/filemanager")
            local ui = (ok_r and ReaderUI and ReaderUI.instance)
                     or (ok_f and FileManager and FileManager.instance)
            -- Automatic dimmer (autodim.koplugin)
            if ui and ui.autodim and type(ui.autodim.getAutoDimMenu) == "function" then
                local autodim_item = ui.autodim:getAutoDimMenu()
                if autodim_item then table.insert(sub, autodim_item) end
            end
            -- Automatic suspend (autosuspend.koplugin)
            if ui and ui.autosuspend and type(ui.autosuspend.addToMainMenu) == "function" then
                local menu_items = {}
                ui.autosuspend:addToMainMenu(menu_items)
                local suspend_sub = {}
                for _i, key in ipairs({ "autosuspend", "autoshutdown", "autostandby" }) do
                    if menu_items[key] then table.insert(suspend_sub, menu_items[key]) end
                end
                if #suspend_sub > 0 then
                    table.insert(sub, {
                        text = _("Automatic suspend"),
                        sub_item_table = suspend_sub,
                    })
                end
            end
            return sub
        end,
    }
end
