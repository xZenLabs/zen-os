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

-- One layout entry per row: the item itself, or for side-by-side items the tallest one
-- with the largest minimum and the tallest preferred height across them. `fill` items (the edit
-- mode + tile) take the room left and never size a row they share.
local function row_component(row, gap)
    local sized = {}
    for _i, item in ipairs(row.items) do
        if not item.fill then sized[#sized + 1] = item end
    end
    if #sized == 0 then sized = row.items end
    if #sized == 1 then return sized[1] end
    -- A row of widgets with their own heights takes the tallest; any automatic one makes it automatic.
    local lead, lead_units, min_units, fixed, any_fixed = sized[1], 0, 0, 0, false
    for _i, item in ipairs(sized) do
        local units = math.max(Registry.baseSizeUnits(item), tonumber(item._home_units) or 0)
        if units > lead_units then lead, lead_units = item, units end
        min_units = math.max(min_units, Registry.minUnits(item))
        local own = tonumber(item._home_fixed)
        any_fixed = any_fixed or own ~= nil
        fixed = fixed and own and math.max(fixed, own) or nil
    end
    return setmetatable({
        _home_min_units = min_units,
        _home_fixed = fixed or false,
        _home_units = lead_units,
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
---@field items table[] items in this row, left to right
---@field component table what Registry.layoutUnits sizes the row by

-- Rows fill left to right; an item that does not fit the current row starts the next.
-- Rows whose minimum heights no longer fit `capacity` go to `overflow`, with all after them.
---@param items table[] resolved Home items; `_home_w` (columns) defaults to full width
---@param capacity number
---@param gap? number column gap in px, for side-by-side preferred heights
---@return ZenHomePackedRow[] rows, table[] overflow
function M.pack(items, capacity, gap)
    local rows, overflow = {}, {}
    local used = M.COLUMNS
    for _i, item in ipairs(items or {}) do
        local w = M.width(item._home_w)
        if used + w > M.COLUMNS then
            rows[#rows + 1] = { items = {} }
            used = 0
        end
        local row_items = rows[#rows].items
        item._home_w, item._home_col = w, used
        row_items[#row_items + 1] = item
        used = used + w
    end

    local min_total = 0
    for i, packed in ipairs(rows) do
        -- A widget narrowed for landscape takes its own width back when nothing shares its row.
        local only = #packed.items == 1 and packed.items[1]
        if only and only._home_wide then only._home_w = M.width(only._home_wide) end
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

return M
