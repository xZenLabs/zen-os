-- Home edit mode: the changes its bar makes to a page, made in place on the Home settings.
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
    local widths = comp and Registry.widths(comp) or {}
    if #widths < 2 then return false end
    local mcfg = module_cfg(dcfg, id)
    local current, next_w = Registry.itemWidth(comp, mcfg), nil
    for _i, w in ipairs(widths) do
        if w < current and (not next_w or w > next_w) then next_w = w end
    end
    mcfg.width = next_w or 6
    return true
end

-- Whether a page has room for one more widget.
---@param dcfg table
---@param page integer
---@param id string
---@return boolean
function M.fits(dcfg, page, id)
    local enabled = {}
    for key, value in pairs(Pages.rows(dcfg, page).enabled) do enabled[key] = value end
    enabled[id] = true
    return Registry.totalUnits(enabled, dcfg.modules) <= Registry.capacityUnits()
end

-- Puts a widget on a page, taking it off the page it was on.
---@param dcfg table
---@param page integer
---@param id string
function M.place(dcfg, page, id)
    local from = Pages.pageOf(dcfg, id)
    if from then Pages.rows(dcfg, from).enabled[id] = false end
    Pages.rows(dcfg, page).enabled[id] = true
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

-- Widgets that can be added to a page: those on no page and, moved, those on another.
---@param dcfg table
---@param page integer
---@return { id: string, label: string, page: integer? }[]
function M.addable(dcfg, page)
    local out = {}
    for _i, comp in ipairs(Registry.list()) do
        local at = Pages.pageOf(dcfg, comp.id)
        if at ~= page then out[#out + 1] = { id = comp.id, label = comp.label or comp.id, page = at } end
    end
    return out
end

return M
