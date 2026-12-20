-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Slot orders (with the legacy single-position layout), the reserved header height, and tracked item values.
return function(ctx)
    local ReaderStatusBar = require("common/reader/status_bar")
    local zen_plugin, is_enabled, collectItemTexts = ctx.plugin, ctx.is_enabled, ctx.collectItemTexts

    local function getSlotOrders(cfg)
        local orders = {
            left = (type(cfg) == "table" and cfg.left_order) or {},
            center = type(cfg) == "table" and cfg.center_order or nil,
            right = (type(cfg) == "table" and cfg.right_order) or {},
        }
        if orders.center == nil then
            local pos = type(cfg) == "table" and cfg.position
            if pos == "left" then
                orders.left, orders.center, orders.right = { "time" }, {}, {}
            elseif pos == "right" then
                orders.left, orders.center, orders.right = {}, {}, { "time" }
            else
                orders.center = { "time" }
            end
        end
        return orders
    end

    local SLOTS = { "left", "center", "right" }

    local function hasItem(orders, key)
        for _i, slot in ipairs(SLOTS) do
            for _j, item in ipairs(orders[slot]) do
                if item == key then return true end
            end
        end
        return false
    end

    local function getReservedHeaderHeight()
        if not is_enabled() then return 0 end
        local cfg = zen_plugin and zen_plugin.config and zen_plugin.config.reader_top_status_bar
        local orders = getSlotOrders(cfg)
        if #orders.left == 0 and #orders.center == 0 and #orders.right == 0 then return 0 end
        return ReaderStatusBar.getHeaderHeight(cfg, hasItem(orders, "pin"))
    end

    local function slotsContaining(cfg, item_keys)
        local wanted = {}
        for _i, key in ipairs(item_keys or {}) do wanted[key] = true end
        local orders = getSlotOrders(cfg)
        local slots = {}
        for _i, slot in ipairs(SLOTS) do
            for _j, key in ipairs(orders[slot]) do
                if wanted[key] then
                    table.insert(slots, slot)
                    break
                end
            end
        end
        return slots
    end

    local function entryValue(entry)
        return entry and (entry.text .. "\0" .. tostring(entry.color)) or false
    end

    -- Current values of the given items that are configured in a slot.
    local function itemValues(view, keys)
        local orders = getSlotOrders(zen_plugin and zen_plugin.config and zen_plugin.config.reader_top_status_bar)
        local values = {}
        for _i, key in ipairs(keys) do
            if hasItem(orders, key) then values[key] = entryValue(collectItemTexts({ key }, view)[1]) end
        end
        return values
    end

    -- Items whose value differs from the painted header.
    local function changedItems(view, keys)
        local previous = view._zen_header_values
        local changed = {}
        for key, value in pairs(itemValues(view, keys)) do
            if not previous or previous[key] ~= value then changed[#changed + 1] = key end
        end
        return changed
    end

    ctx.getSlotOrders, ctx.SLOTS, ctx.getReservedHeaderHeight = getSlotOrders, SLOTS, getReservedHeaderHeight
    ctx.slotsContaining, ctx.entryValue, ctx.itemValues, ctx.changedItems = slotsContaining, entryValue, itemValues,
        changedItems
end
