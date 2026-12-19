-- Home settings part: the Widgets arrange list (turn on, order, open settings).
return function(pctx, ctx)
    local _ = require("gettext")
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
    local widget_ids_with_settings = pctx.widget_ids_with_settings

    local function toggle_widget_enabled(cid)
        if pctx.dcfg.rows.enabled[cid] == true then
            if enabled_widget_count() <= 1 and Registry.get(cid) then
                return false
            end
            pctx.dcfg.rows.enabled[cid] = false
        else
            local comp = Registry.get(cid)
            if not comp then return false end
            local used = used_home_units()
            local needed = component_units(cid)
            if used + needed > capacity_units then
                show_capacity_message(used, needed)
                return false
            end
            pctx.dcfg.rows.enabled[cid] = true
        end
        save_home("reinit")
        return true
    end

    local function arrange_widgets()
        local ZenArrangeList = require("common/ui/zen_arrange_list")
        pctx.dcfg.rows = Registry.normalizeRows(pctx.dcfg.rows, DEFAULT_ORDER, DEFAULT_ENABLED)
        local order = pctx.dcfg.rows.order
        local sort_items = {}
        local function should_dim_widget(id)
            local comp = Registry.get(id)
            if not comp then return true end
            return pctx.dcfg.rows.enabled[id] ~= true
                and used_home_units() + component_units(id) > capacity_units
        end
        local function update_dim_states()
            for _i, sort_item in ipairs(sort_items) do
                sort_item.dim = should_dim_widget(sort_item.orig_item)
            end
        end
        for _i, id in ipairs(order) do
            local item = {
                text = component_label(id),
                orig_item = id,
                dim = should_dim_widget(id),
                checked_func = function()
                    return pctx.dcfg.rows.enabled[id] == true
                end,
                callback = function()
                    if toggle_widget_enabled(id) then
                        update_dim_states()
                    end
                end,
            }
            if widget_ids_with_settings[id] then
                item.sub_title = component_label(id)
                item.sub_item_table_func = function()
                    return pctx.build_widget_settings_items(id)
                end
            end
            sort_items[#sort_items + 1] = item
        end
        ZenArrangeList.show{
            title = _("Widgets"),
            item_table = sort_items,
            plugin = ctx.plugin,
            callback = function()
                local new_order = {}
                for _i, item in ipairs(sort_items) do
                    new_order[#new_order + 1] = item.orig_item
                end
                pctx.dcfg.rows.order = new_order
                save_home("reinit")
            end,
        }
    end

    pctx.arrange_widgets = arrange_widgets
end
