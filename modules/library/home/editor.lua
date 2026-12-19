-- Home edit mode: the changes its bar makes to a page, made in place on the Home settings.
local Layout = require("modules/library/home/layout")
local Pages = require("modules/library/home/pages")
local Registry = require("modules/library/home/components/registry")

local M = {}

local function on(rows, id)
    return rows.enabled[id] == true and Registry.get(id) ~= nil
end

local function module_cfg(dcfg, id)
    if type(dcfg.modules) ~= "table" then dcfg.modules = {} end
    if type(dcfg.modules[id]) ~= "table" then dcfg.modules[id] = {} end
    return dcfg.modules[id]
end

-- The widgets on a page, in order.
---@param dcfg table
---@param page integer
---@return string[]
function M.ids(dcfg, page)
    local rows, out = Pages.rows(dcfg, page), {}
    for _i, id in ipairs(rows.order) do
        if on(rows, id) then out[#out + 1] = id end
    end
    return out
end

-- Swaps a widget with the one before it (step -1) or after it (1).
---@param dcfg table
---@param page integer
---@param id string
---@param step integer
---@return boolean moved
function M.move(dcfg, page, id, step)
    local rows = Pages.rows(dcfg, page)
    local order, at = rows.order, nil
    for i, entry in ipairs(order) do
        if entry == id then at = i end
    end
    if not at then return false end
    local j = at + step
    while order[j] and not on(rows, order[j]) do j = j + step end
    if not order[j] then return false end
    order[at], order[j] = order[j], order[at]
    return true
end

-- The next narrower width the widget lays out at, back to full after the narrowest.
---@param dcfg table
---@param id string
---@return boolean changed
function M.nextWidth(dcfg, id)
    local comp = Registry.get(id)
    if not comp then return false end
    local widths = Registry.widths(comp)
    if #widths < 2 then return false end
    local mcfg = module_cfg(dcfg, id)
    local current, next_w = Registry.itemWidth(comp, mcfg), nil
    for _i, w in ipairs(widths) do
        if w < current and (not next_w or w > next_w) then next_w = w end
    end
    mcfg.width = next_w or 6
    return true
end

-- Whether a page has room for one more widget, packed as Home packs it (side by side included).
---@param dcfg table
---@param page integer
---@param id string
---@return boolean
function M.fits(dcfg, page, id)
    local modules = type(dcfg.modules) == "table" and dcfg.modules or {}
    local items = {}
    local function push(item_id)
        local comp = Registry.get(item_id)
        if not comp then return end
        items[#items + 1] = setmetatable({ id = item_id, type = comp.id,
            _home_units = Registry.sizeUnits(comp, modules[item_id]),
            _home_w = Registry.itemWidth(comp, modules[item_id]) }, { __index = comp })
    end
    for _i, item_id in ipairs(M.ids(dcfg, page)) do
        if item_id ~= id then push(item_id) end
    end
    push(id)
    local _rows, overflow = Layout.pack(items, Registry.capacityUnits(), 0)
    return #overflow == 0
end

-- An id for one more widget of a type with `multiple`: the type's own while no page has it.
---@param dcfg table
---@param type_id string
---@return string
function M.newId(dcfg, type_id)
    local id, n = type_id, 1
    while Pages.pageOf(dcfg, id) do
        n = n + 1
        id = type_id .. "_" .. n
    end
    return id
end

-- Puts a widget on a page, taking it off the page it was on.
---@param dcfg table
---@param page integer
---@param id string
function M.place(dcfg, page, id)
    local from = Pages.pageOf(dcfg, id)
    if from then Pages.rows(dcfg, from).enabled[id] = false end
    local rows = Pages.rows(dcfg, page)
    rows.enabled[id] = true
    for _i, entry in ipairs(rows.order) do
        if entry == id then return end
    end
    rows.order[#rows.order + 1] = id
end

-- Takes a widget off its page; the widget after it, else before it, is the one to select next.
---@param dcfg table
---@param page integer
---@param id string
---@return string? next_id
function M.remove(dcfg, page, id)
    local ids = M.ids(dcfg, page)
    local next_id
    for i, entry in ipairs(ids) do
        if entry == id then next_id = ids[i + 1] or ids[i - 1] end
    end
    Pages.rows(dcfg, page).enabled[id] = false
    return next_id
end

-- Widgets that can be added to a page: those on no page, moved, those on another, and one more
-- of each type with `multiple`.
---@param dcfg table
---@param page integer
---@return { id: string, label: string, page: integer? }[]
function M.addable(dcfg, page)
    local out = {}
    for _i, comp in ipairs(Registry.list()) do
        local at = not comp.multiple and Pages.pageOf(dcfg, comp.id) or nil
        if comp.multiple or at ~= page then
            out[#out + 1] = { id = comp.multiple and M.newId(dcfg, comp.id) or comp.id,
                label = comp.label or comp.id, page = at }
        end
    end
    return out
end

return M
