-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Home settings part: a page's preset (save, switch, rename, delete).
return function(pctx, ctx)
    local _ = require("gettext")
    local UIManager = require("ui/uimanager")
    local HomePresets = require("modules/library/home/presets")
    local PresetStore = require("config/preset_store")
    local T = require("ffi/util").template
    local Pages = require("modules/library/home/pages")
    local save_home = pctx.save_home
    local unique_user_preset_name = pctx.unique_user_preset_name

    local function all_home_presets()
        local all = HomePresets.getBuiltinPresets()
        local presets = PresetStore.list("home")
        for _i, preset in ipairs(presets) do
            all[#all + 1] = preset
        end
        return all
    end

    local function set_store_preset(name)
        if pctx.page == 1 then PresetStore.setActivePreset("home", name) end
    end

    local function apply_home_preset(preset, touchmenu_instance)
        HomePresets.applyPagePreset(pctx.dcfg, preset)
        pctx.dcfg.strip_memory = nil
        set_store_preset(preset.name)
        save_home("reinit", { make_builtin_editable = false })
        pctx.reload()
        if touchmenu_instance then touchmenu_instance:updateItems() end
    end

    -- Switching overwrites the page's widgets and their settings: asks first when it shows any.
    local function switch_preset(preset, touchmenu_instance)
        if pctx.dcfg.active_preset == preset.name then return end
        local shows_any = false
        for _id, on in pairs(pctx.rows().enabled) do shows_any = shows_any or on == true end
        if not shows_any then return apply_home_preset(preset, touchmenu_instance) end
        UIManager:show(require("ui/widget/confirmbox"):new{
            text = T(_("Replace the widgets on %1 and their settings with %2?"),
                Pages.title(pctx.home, pctx.page), preset.name),
            ok_text = _("Replace"),
            ok_callback = function() apply_home_preset(preset, touchmenu_instance) end,
        })
    end

    local build_preset_items

    local function refresh_preset_menu(touchmenu_instance)
        if touchmenu_instance then
            touchmenu_instance.item_table = build_preset_items()
            touchmenu_instance:updateItems()
        end
    end

    local function show_rename_preset_dialog(preset_name, touchmenu_instance)
        if type(preset_name) ~= "string" or preset_name == "" then return end
        local InputDialog = require("ui/widget/inputdialog")
        local dlg
        dlg = InputDialog:new{
            title = _("Preset name"),
            input = preset_name,
            input_hint = _("Home page preset"),
            buttons = {{
                {
                    text = _("Cancel"),
                    id = "close",
                    callback = function() UIManager:close(dlg) end,
                },
                {
                    text = _("Rename"),
                    is_enter_default = true,
                    callback = function()
                        local name = dlg:getInputText()
                        if not name or name:match("^%s*$") then return end
                        name = name:match("^%s*(.-)%s*$")
                        if name == preset_name then
                            UIManager:close(dlg)
                            return
                        end
                        if HomePresets.isBuiltinPresetName(name) then
                            name = unique_user_preset_name(HomePresets.CUSTOM_PRESET_NAME)
                        elseif PresetStore.find("home", name) then
                            name = unique_user_preset_name(name)
                        end
                        local preset = PresetStore.find("home", preset_name)
                        if not preset then return end
                        if type(preset.home_page) == "table" then
                            preset.home_page.title = name
                        else
                            preset.title = name
                        end
                        UIManager:close(dlg)
                        PresetStore.save("home", name, preset)
                        PresetStore.delete("home", preset_name)
                        -- Every page on it follows the new name.
                        local renamed = false
                        Pages.each(pctx.home, function(view, page)
                            if view.active_preset == preset_name then
                                view.active_preset = name
                                if page == 1 then PresetStore.setActivePreset("home", name) end
                                renamed = true
                            end
                        end)
                        if renamed then save_home("reinit") end
                        refresh_preset_menu(touchmenu_instance)
                    end,
                },
            }},
        }
        UIManager:show(dlg)
        dlg:onShowKeyboard()
    end

    local function show_delete_preset_confirm(preset_name, touchmenu_instance)
        local ConfirmBox = require("ui/widget/confirmbox")
        UIManager:show(ConfirmBox:new{
            text = _("Delete preset?") .. "\n\n" .. (preset_name or ""),
            ok_text = _("Delete"),
            ok_callback = function()
                PresetStore.delete("home", preset_name)
                Pages.each(pctx.home, function(view, page)
                    if view.active_preset == preset_name then
                        view.active_preset = nil
                        if page == 1 then PresetStore.setActivePreset("home", nil) end
                    end
                end)
                save_home("reinit")
                refresh_preset_menu(touchmenu_instance)
            end,
        })
    end

    function build_preset_items(page)
        if page then pctx.set_page(page) end
        local all = all_home_presets()
        local items = {}

        items[#items + 1] = {
            text = _("Save this page as preset"),
            keep_menu_open = true,
            callback = function(touchmenu_instance)
                local InputDialog = require("ui/widget/inputdialog")
                local dlg
                dlg = InputDialog:new{
                    title = _("Preset name"),
                    input = "",
                    input_hint = _("Home page preset"),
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
                                if HomePresets.isBuiltinPresetName(name) then
                                    name = unique_user_preset_name(HomePresets.CUSTOM_PRESET_NAME)
                                end
                                UIManager:close(dlg)
                                local state = HomePresets.capturePage(pctx.dcfg)
                                state.title = name
                                PresetStore.save("home", name, state)
                                pctx.dcfg.active_preset = name
                                set_store_preset(name)
                                save_home("reinit")
                                refresh_preset_menu(touchmenu_instance)
                            end,
                        },
                    }},
                }
                UIManager:show(dlg)
                dlg:onShowKeyboard()
            end,
            separator = #all > 0,
        }

        for i, preset in ipairs(all) do
            local preset_name = preset.name
            local is_builtin = preset.builtin == true
            items[#items + 1] = {
                text_func = function()
                    return preset_name or _("Unnamed preset")
                end,
                radio = true,
                checked_func = function()
                    return pctx.dcfg.active_preset == preset_name
                end,
                callback = function(touchmenu_instance)
                    switch_preset(preset, touchmenu_instance)
                end,
                hold_callback = not is_builtin and function(touchmenu_instance)
                    local ButtonDialog = require("ui/widget/buttondialog")
                    local dialog
                    dialog = ButtonDialog:new{
                        buttons = {
                            {{
                                text = _("Rename"),
                                callback = function()
                                    UIManager:close(dialog)
                                    show_rename_preset_dialog(preset_name, touchmenu_instance)
                                end,
                            }},
                            {{
                                text = _("Delete"),
                                callback = function()
                                    UIManager:close(dialog)
                                    show_delete_preset_confirm(preset_name, touchmenu_instance)
                                end,
                            }},
                        },
                    }
                    UIManager:show(dialog)
                end or nil,
                separator = i == #all or (is_builtin and all[i + 1] and all[i + 1].builtin ~= true),
            }
        end

        return items
    end

    pctx.build_preset_items = build_preset_items
    pctx.all_home_presets, pctx.apply_home_preset = all_home_presets, apply_home_preset
end
