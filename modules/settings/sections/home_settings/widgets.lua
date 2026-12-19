-- Home settings part: the Widgets arrange list of a page (turn on, order, open settings).
return function(pctx, ctx)
    local _ = require("gettext")
    local T = require("ffi/util").template
    local Pages = require("modules/library/home/pages")
    local Registry = require("modules/library/home/components/registry")
    local DEFAULT_ORDER = pctx.H.DEFAULT_ORDER
    local DEFAULT_ENABLED = pctx.H.DEFAULT_ENABLED
    local save_home = pctx.save_home
    local component_label = pctx.component_label
    local used_home_units = pctx.used_home_units
    local enabled_widget_count = pctx.enabled_widget_count
    local component_units = pctx.component_units
    local show_capacity_message = pctx.show_capacity_message
    local capacity_units = pctx.capacity_units

    -- On another page (not in the end-of-book screen, which has one).
    local function other_page(cid)
        if ctx.widget_config then return nil end
        local page = Pages.pageOf(pctx.dcfg, cid)
        return page ~= pctx.page and page or nil
    end

    -- Turning a widget on that is on another page moves it here.
    local function toggle_widget_enabled(cid)
        local rows = pctx.rows()
        if rows.enabled[cid] == true then
            if (ctx.widget_config or Pages.count(pctx.dcfg) == 1)
                    and enabled_widget_count() <= 1 and Registry.get(cid) then
                return false
            end
            rows.enabled[cid] = false
        else
            local comp = Registry.get(cid)
            if not comp then return false end
            local used = used_home_units()
            local needed = component_units(cid)
            if used + needed > capacity_units then
                show_capacity_message(used, needed)
                return false
            end
            local from = other_page(cid)
            if from then Pages.rows(pctx.dcfg, from).enabled[cid] = false end
            rows.enabled[cid] = true
        end
        save_home("reinit")
        return true
    end

    -- `page` defaults to the one Home shows.
    local function arrange_widgets(page)
        local ZenArrangeList = require("common/ui/zen_arrange_list")
        if ctx.widget_config then
            pctx.dcfg.rows = Registry.normalizeRows(pctx.dcfg.rows, DEFAULT_ORDER, DEFAULT_ENABLED)
        else
            Pages.normalize(pctx.dcfg, DEFAULT_ORDER, DEFAULT_ENABLED)
        end
        pctx.page = Pages.clamp(pctx.dcfg, page or pctx.shown_page())
        local rows = pctx.rows()
        local order = rows.order
        local sort_items = {}
        local function should_dim_widget(id)
            local comp = Registry.get(id)
            if not comp then return true end
            return rows.enabled[id] ~= true
                and used_home_units() + component_units(id) > capacity_units
        end
        local function update_dim_states()
            for _i, sort_item in ipairs(sort_items) do
                sort_item.dim = should_dim_widget(sort_item.orig_item)
            end
        end
        for _i, id in ipairs(order) do
            local item = {
                text_func = function()
                    local from = other_page(id)
                    return from and T(_("%1 (on %2)"), component_label(id), Pages.title(pctx.dcfg, from))
                        or component_label(id)
                end,
                orig_item = id,
                dim = should_dim_widget(id),
                checked_func = function()
                    return rows.enabled[id] == true
                end,
                callback = function()
                    if toggle_widget_enabled(id) then
                        update_dim_states()
                    end
                end,
            }
            item.sub_title = component_label(id)
            item.sub_item_table_func = function()
                return pctx.build_home_widget_items(id)
            end
            sort_items[#sort_items + 1] = item
        end
        ZenArrangeList.show{
            title = Pages.count(pctx.dcfg) > 1 and ctx.widget_config == nil
                and T(_("Widgets: %1"), Pages.title(pctx.dcfg, pctx.page)) or _("Widgets"),
            item_table = sort_items,
            plugin = ctx.plugin,
            callback = function()
                local new_order = {}
                for _i, item in ipairs(sort_items) do
                    new_order[#new_order + 1] = item.orig_item
                end
                rows.order = new_order
                save_home("reinit")
            end,
        }
    end

    pctx.arrange_widgets = arrange_widgets
end
