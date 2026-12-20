-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Packs Home items into rows over a six-column grid; rows past capacity are left out.
local Registry = require("modules/library/home/components/registry")

local M = {}

M.COLUMNS = 6

---@param w any
---@return integer
function M.width(w)
    w = math.floor(tonumber(w) or M.COLUMNS)
    return math.max(1, math.min(M.COLUMNS, w))
end

-- x offset and width of a span of `w` columns starting at column `col` (0-based).
---@param content_w number
---@param gap number
---@param col integer
---@param w integer
---@return integer x, integer width
function M.columns(content_w, gap, col, w)
    local pitch = (content_w + gap) / M.COLUMNS
    local x = math.floor(col * pitch + 0.5)
    local right = col + w >= M.COLUMNS and content_w
        or math.floor((col + w) * pitch - gap + 0.5)
    return x, math.max(1, right - x)
end

local function own_units(item)
    return tonumber(item._home_fixed) or math.max(Registry.baseSizeUnits(item), tonumber(item._home_units) or 0)
end

-- One layout entry per row: the item itself, or for side-by-side items the tallest one, sized by
-- the tallest stack, with the largest minimum and the tallest preferred height across them.
local function row_component(row, gap)
    local sized = row.items
    if #sized == 1 then return sized[1] end
    -- A row of widgets with their own heights takes its tallest stack; any automatic one makes it automatic.
    local lead, lead_units, min_units, any_fixed, all_fixed = sized[1], 0, 0, false, true
    for _i, item in ipairs(sized) do
        local units = own_units(item)
        if units > lead_units then lead, lead_units = item, units end
        min_units = math.max(min_units, item._home_y + Registry.minUnits(item))
        local fixed = tonumber(item._home_fixed) ~= nil
        any_fixed, all_fixed = any_fixed or fixed, all_fixed and fixed
    end
    return setmetatable({
        size = any_fixed and { units = row.units } or nil, -- never laid out shorter than its stacks
        _home_min_units = min_units,
        _home_fixed = all_fixed and row.units or false,
        _home_units = row.units,
        preferredHeight = function(args)
            if any_fixed then return nil end -- the automatic ones grow to the fixed one's height
            local tallest = 0
            for _i, item in ipairs(sized) do
                if type(item.preferredHeight) ~= "function" then return nil end
                local item_args = setmetatable({}, { __index = args })
                item_args.width = select(2, M.columns(args.width, gap, item._home_col, item._home_w))
                local modules = type(args.config) == "table" and args.config.modules
                item_args.module_cfg = type(modules) == "table" and modules[item.id] or nil
                local ok, h = pcall(item.preferredHeight, item_args)
                if not (ok and tonumber(h)) then return nil end
                tallest = math.max(tallest, h)
            end
            return tallest
        end,
    }, { __index = lead })
end

---@class ZenHomePackedRow
---@field items table[] items in this row, in placing order
---@field units number its tallest stack, in steps
---@field component table what Registry.layoutUnits sizes the row by
---@field key number? the row its placed items name

-- The lowest flush spot `w` columns wide in a row's skyline, leftmost on a tie.
local function lowest_spot(tops, w)
    local col, y
    for c = 0, M.COLUMNS - w do
        local top, flush = tops[c], true
        for k = c + 1, c + w - 1 do flush = flush and tops[k] == top end
        if flush and (not y or top < y) then col, y = c, top end
    end
    return col, y
end

-- A placed item's row and column (`_home_at`), nil when it flows.
local function placed(item)
    local at = item._home_at
    return type(at) == "table" and tonumber(at.row) and tonumber(at.col) and at or nil
end

-- Rows fill left to right, mosaic-like: a widget with its own height also goes under a shorter one when
-- it starts above the row's bottom. Nothing goes under an automatic widget; one that fits nowhere starts
-- the next row. A placed widget (`_home_at`) keeps its column and shares a row only with those placed in
-- it, so the room around it stays blank. Rows whose minimum heights no longer fit `capacity` go to
-- `overflow`, with all after them.
---@param items table[] resolved Home items; `_home_w` (columns) defaults to full width
---@param capacity number
---@param gap? number column gap in px, for side-by-side preferred heights
---@return ZenHomePackedRow[] rows, table[] overflow
function M.pack(items, capacity, gap)
    local rows, overflow = {}, {}
    local row, tops
    for _i, item in ipairs(items or {}) do
        local w, fixed, at = M.width(item._home_w), tonumber(item._home_fixed), placed(item)
        local col, y
        if at then
            col = math.max(0, math.min(M.COLUMNS - w, math.floor(at.col)))
            if row and row.key == at.row then
                y = 0
                for k = col, col + w - 1 do y = math.max(y, tops[k]) end
            end
        elseif row and not row.key then
            col, y = lowest_spot(tops, w)
        end
        if not (y and (y == 0 or fixed and y < row.units)) then
            row, tops, col, y = { items = {}, units = 0, key = at and at.row }, {}, at and col or 0, 0
            for k = 0, M.COLUMNS - 1 do tops[k] = 0 end
            rows[#rows + 1] = row
        end
        item._home_w, item._home_col, item._home_y = w, col, y
        row.items[#row.items + 1] = item
        row.units = math.max(row.units, y + own_units(item))
        for k = col, col + w - 1 do tops[k] = fixed and y + fixed or math.huge end
    end

    local min_total = 0
    for i, packed in ipairs(rows) do
        -- A widget narrowed for landscape takes its own width back when nothing shares its row.
        local only = #packed.items == 1 and packed.items[1]
        if only and only._home_wide then
            only._home_w = M.width(only._home_wide)
            only._home_col = math.min(only._home_col, M.COLUMNS - only._home_w)
        end
        packed.component = row_component(packed, gap or 0)
        min_total = min_total + Registry.minUnits(packed.component)
        if min_total > capacity then
            for j = i, #rows do
                for _k, item in ipairs(rows[j].items) do overflow[#overflow + 1] = item end
                rows[j] = nil
            end
            break
        end
    end
    return rows, overflow
end

-- An item's y offset and height in px within its row, `row_h` tall: an automatic one fills it, one with its
-- own height takes its steps at the page's `pitch` (less when the row is squeezed), and the tallest stack
-- ends on the row's bottom.
---@param item table packed item
---@param row ZenHomePackedRow
---@param row_h integer
---@param pitch number px per step, gap included
---@param gap number
---@return integer y, integer h
function M.span(item, row, row_h, pitch, gap)
    local h = tonumber(item._home_fixed)
    if not h then return 0, row_h end
    local y = item._home_y or 0
    local p = math.min(pitch, (row_h + gap) / math.max(1, row.units))
    local top = math.min(row_h - 1, math.floor(y * p + 0.5))
    local bottom = y + h >= row.units and row_h or math.min(row_h, math.floor((y + h) * p - gap + 0.5))
    return top, math.max(1, bottom - top)
end

return M
