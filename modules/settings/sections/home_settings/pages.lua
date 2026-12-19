-- Home settings part: the Pages arrange list (add, reorder; per page its widgets, box, rename, remove).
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

    local function save(touchmenu_instance)
        pctx.save_home("reinit")
        if touchmenu_instance then touchmenu_instance:updateItems() end
    end

    local function show_pages()
        local sort_items
        local function build_sort_items()
            sort_items = {}
            for i = 1, Pages.count(pctx.dcfg) do
                -- orig_item is renumbered after a reorder, so rows read it rather than keep `i`.
                local item = { orig_item = i }
                item.text_func = function() return Pages.title(pctx.dcfg, item.orig_item) end
                item.sub_item_table_func = function()
                    return {
                        {
                            text = _("Widgets") .. " \u{25B8}",
                            keep_menu_open = true,
                            callback = function() pctx.arrange_widgets(item.orig_item) end,
                        },
                        pctx.build_box_item(function() return Pages.rows(pctx.dcfg, item.orig_item) end),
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
                                        if Pages.remove(pctx.dcfg, page) then pctx.save_home("reinit") end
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
            plugin = ctx.plugin,
            hide_footer_cancel = true,
            refresh_func = build_sort_items,
            add_callback = function(menu_proxy)
                local n = Pages.count(pctx.dcfg)
                if n >= Pages.MAX then
                    local InfoMessage = require("ui/widget/infomessage")
                    UIManager:show(InfoMessage:new{ text = T(_("Home has up to %1 pages."), Pages.MAX) })
                    return
                end
                ask_title(_("New page"), T(_("Page %1"), n + 1), function(text)
                    if Pages.add(pctx.dcfg, text, pctx.H.DEFAULT_ORDER) then save(menu_proxy) end
                end)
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
                pctx.save_home("reinit")
            end,
        }
    end

    pctx.show_pages = show_pages
end
