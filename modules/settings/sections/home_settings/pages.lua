-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Home settings part: the Pages arrange list (add blank or from a preset, reorder; per page its widgets,
-- box, spacing, preset, rename, remove).
return function(pctx, ctx)
    local _ = require("gettext")
    local T = require("ffi/util").template
    local UIManager = require("ui/uimanager")
    local Pages = require("modules/library/home/pages")

    local function ask_title(title, value, on_done)
        local InputDialog = require("ui/widget/inputdialog")
        local dialog
        dialog = InputDialog:new{
            title = title,
            input = value,
            buttons = { {
                { text = _("Cancel"), id = "close", callback = function() UIManager:close(dialog) end },
                { text = _("Save"), is_enter_default = true, callback = function()
                    local text = (dialog:getInputText() or ""):match("^%s*(.-)%s*$")
                    UIManager:close(dialog)
                    if text ~= "" then on_done(text) end
                end },
            } },
        }
        UIManager:show(dialog)
        dialog:onShowKeyboard()
    end

    -- Page operations keep each page's preset as it is.
    local function save_pages() pctx.save_home("reinit", { make_builtin_editable = false }) end
    local function save(touchmenu_instance)
        save_pages()
        if touchmenu_instance then touchmenu_instance:updateItems() end
    end

    -- opts: settings_resume opens a route in it, back_callback replaces closing.
    local function show_pages(opts)
        opts = opts or {}
        local sort_items
        local function build_sort_items()
            sort_items = {}
            for i = 1, Pages.count(pctx.dcfg) do
                -- orig_item is renumbered after a reorder, so rows read it rather than keep `i`.
                local item = { orig_item = i, _zen_settings_resume_key = "page:" .. i }
                item.text_func = function() return Pages.title(pctx.dcfg, item.orig_item) end
                item.sub_item_table_func = function()
                    pctx.set_page(item.orig_item)
                    return {
                        {
                            text = _("Widgets") .. " \u{25B8}",
                            keep_menu_open = true,
                            _zen_settings_resume_key = "widgets",
                            _zen_settings_submenu = true,
                            callback = function() pctx.arrange_widgets(item.orig_item) end,
                        },
                        pctx.build_box_item(function() return Pages.rows(pctx.dcfg, item.orig_item) end),
                        pctx.build_spacing_item(function() return Pages.rows(pctx.dcfg, item.orig_item) end),
                        {
                            text_func = function()
                                local name = Pages.view(pctx.home, item.orig_item).active_preset
                                return T(_("Preset: %1"), name or _("None"))
                            end,
                            sub_item_table_func = function() return pctx.build_preset_items(item.orig_item) end,
                        },
                        {
                            text = _("Rename"),
                            keep_menu_open = true,
                            callback = function(touchmenu_instance)
                                local page = item.orig_item
                                ask_title(_("Page name"), Pages.title(pctx.dcfg, page), function(text)
                                    if not pctx.dcfg.pages then pctx.dcfg.pages = { {} } end
                                    pctx.dcfg.pages[page].title = text
                                    save(touchmenu_instance)
                                end)
                            end,
                        },
                        {
                            text = _("Remove"),
                            enabled_func = function() return Pages.count(pctx.dcfg) > 1 end,
                            callback = function(touchmenu_instance)
                                local page = item.orig_item
                                local ConfirmBox = require("ui/widget/confirmbox")
                                UIManager:show(ConfirmBox:new{
                                    text = T(_("Remove page %1? Its widgets are turned off."),
                                        Pages.title(pctx.dcfg, page)),
                                    ok_text = _("Remove"),
                                    ok_callback = function()
                                        if Pages.remove(pctx.dcfg, page) then save_pages() end
                                        if touchmenu_instance then touchmenu_instance:backToUpperMenu() end
                                    end,
                                })
                            end,
                        },
                    }
                end
                sort_items[#sort_items + 1] = item
            end
            return sort_items
        end
        require("common/ui/zen_arrange_list").show{
            title = _("Pages"),
            item_table = build_sort_items(),
            plugin = opts.plugin or ctx.plugin,
            settings_resume = opts.settings_resume,
            back_callback = opts.back_callback,
            hide_footer_cancel = true,
            refresh_func = build_sort_items,
            add_callback = function(menu_proxy)
                local n = Pages.count(pctx.dcfg)
                if n >= Pages.MAX then
                    local InfoMessage = require("ui/widget/infomessage")
                    UIManager:show(InfoMessage:new{ text = T(_("Home has up to %1 pages."), Pages.MAX) })
                    return
                end
                -- Blank opens Home on the page in edit mode (touch screens), its + tile ready.
                local function add_page(title, preset)
                    local page = Pages.add(pctx.dcfg, title, pctx.H.DEFAULT_ORDER)
                    if not page then return end
                    if preset then
                        pctx.set_page(page)
                        return pctx.apply_home_preset(preset, menu_proxy)
                    end
                    save(menu_proxy)
                    local apply = ctx.settings_apply
                    local home = apply and apply.get_shared and apply.get_shared(ctx.plugin, "home")
                    if not (home and home.edit and require("device"):isTouchDevice()) then return end
                    require("modules/settings/page").closeActive()
                    UIManager:nextTick(function() home.edit(page) end)
                end
                local ButtonDialog = require("ui/widget/buttondialog")
                local dialog
                local function pick(preset)
                    return function()
                        UIManager:close(dialog)
                        ask_title(_("New page"), preset and preset.name or T(_("Page %1"), n + 1), function(text)
                            add_page(text, preset)
                        end)
                    end
                end
                local buttons = { { { id = "blank_page", text = _("Blank page"), callback = pick(nil) } } }
                for _i, preset in ipairs(pctx.all_home_presets()) do
                    buttons[#buttons + 1] = { { id = "preset_" .. preset.name, text = preset.name, callback = pick(preset) } }
                end
                dialog = ButtonDialog:new{ title = _("Start from"), title_align = "center", buttons = buttons }
                UIManager:show(dialog)
            end,
            callback = function()
                local order, moved = {}, false
                for i, item in ipairs(sort_items) do
                    order[i] = item.orig_item
                    moved = moved or item.orig_item ~= i
                end
                if not moved then return end
                Pages.reorder(pctx.dcfg, order)
                for i, item in ipairs(sort_items) do item.orig_item = i end
                save_pages()
            end,
        }
    end

    pctx.show_pages = show_pages
end
