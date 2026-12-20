-- Home edit mode: the changes it makes to a page, made in place on the Home settings.
local _ = require("gettext")
local Layout = require("modules/library/home/layout")
local Pages = require("modules/library/home/pages")
local Registry = require("modules/library/home/components/registry")
local utils = require("common/core/utils")

local M = {}

local WIDTH_LABELS = { [1] = _("Sixth"), [2] = _("Third"), [3] = _("Half"), [4] = _("Two thirds"), [6] = _("Full") }

---@param w integer columns of six
---@return string
function M.widthLabel(w)
    return WIDTH_LABELS[w] or tostring(w)
end

local function on(rows, id)
    return rows.enabled[id] == true and Registry.get(id) ~= nil
end

local function modules(dcfg, page)
    local view = Pages.view(dcfg, page)
    if type(view.modules) ~= "table" then view.modules = {} end
    return view.modules
end

local function module_cfg(dcfg, page, id)
    local mods = modules(dcfg, page)
    if type(mods[id]) ~= "table" then mods[id] = {} end
    return mods[id]
end

local function index_of(list, value)
    for i, entry in ipairs(list) do
        if entry == value then return i end
    end
end

-- The widgets on a page, in order.
---@param dcfg table
---@param page integer
---@return string[]
function M.ids(dcfg, page)
    local rows, out = Pages.layout(dcfg, page), {}
    for _i, id in ipairs(rows.order) do
        if on(rows, id) then out[#out + 1] = id end
    end
    return out
end

-- Puts a widget where another one is: before it when coming from below, after it from above.
---@param dcfg table
---@param page integer
---@param id string
---@param target string
---@return boolean moved
function M.moveTo(dcfg, page, id, target)
    local order = Pages.layout(dcfg, page).order
    local from, to = index_of(order, id), index_of(order, target)
    if not (from and to) or from == to then return false end
    order = Pages.editLayout(dcfg, page).order
    from, to = index_of(order, id), index_of(order, target)
    if not (from and to) or from == to then return false end
    table.remove(order, from)
    table.insert(order, to, id)
    return true
end

-- Width settings a widget lays out at, narrowest first.
---@param id string
---@return integer[]
function M.widths(id)
    local comp = Registry.get(id)
    if not comp then return {} end
    local widths = {}
    for _i, w in ipairs(Registry.widths(comp)) do widths[#widths + 1] = w end
    table.sort(widths)
    return widths
end

-- Heights in grid steps a widget can be set to.
---@param id string
---@return integer[]
function M.heights(id)
    local comp = Registry.get(id)
    return comp and Registry.heights(comp) or {}
end

---@param dcfg table
---@param page integer
---@param id string
---@return integer
function M.width(dcfg, page, id)
    local item = Pages.item(dcfg, page, id)
    return item and item._home_w or Layout.COLUMNS
end

-- Packs a page as Home packs it (side by side included); `extra` is one more widget, `override` one
-- widget's size to try (`{ id, width?, height? }`, height false for automatic).
local function packs(dcfg, page, extra, override)
    local items = {}
    local function push(item_id)
        items[#items + 1] = Pages.item(dcfg, page, item_id, override and override.id == item_id and override or nil)
    end
    for _i, item_id in ipairs(M.ids(dcfg, page)) do
        if item_id ~= extra then push(item_id) end
    end
    if extra then push(extra) end
    local _rows, overflow = Layout.pack(items, Registry.pageCapacity(), 0)
    return #overflow == 0
end

---@param dcfg table
---@param page integer
---@param id string
---@return integer? units, nil when automatic
function M.height(dcfg, page, id)
    local item = Pages.item(dcfg, page, id)
    return item and item._home_fixed or nil
end

-- Sets a widget's width and height (nil keeps one, height false for automatic) when the page still has
-- room for every widget at them.
---@param dcfg table
---@param page integer
---@param id string
---@param w integer?
---@param h integer|false|nil
---@return boolean changed, boolean fits
function M.setSize(dcfg, page, id, w, h)
    -- Landscape sizes are its own, kept with its layout (copied first, as laid out); settings keep portrait's.
    local sizes = Pages.editLayout(dcfg, page).sizes
    if w == M.width(dcfg, page, id) then w = nil end
    if h ~= nil and (h or nil) == M.height(dcfg, page, id) then h = nil end
    if w == nil and h == nil then return false, true end
    if not packs(dcfg, page, nil, { id = id, width = w, height = h }) then return false, false end
    local cfg = sizes or module_cfg(dcfg, page, id)
    if sizes then
        sizes[id] = sizes[id] or { width = M.width(dcfg, page, id), height = M.height(dcfg, page, id) }
        cfg = sizes[id]
    end
    if w then cfg.width = w end
    if h ~= nil then cfg.height = h or nil end
    return true, true
end

---@param dcfg table
---@param page integer
---@param id string
---@param w integer
---@return boolean changed, boolean fits
function M.setWidth(dcfg, page, id, w)
    return M.setSize(dcfg, page, id, w, nil)
end

-- Whether a page has room for one more widget.
---@param dcfg table
---@param page integer
---@param id string
---@return boolean
function M.fits(dcfg, page, id)
    return packs(dcfg, page, id)
end

-- An id for one more widget of a type on a page: the type's own while the page doesn't show it.
---@param dcfg table
---@param page integer
---@param type_id string
---@return string
function M.newId(dcfg, page, type_id)
    local enabled = Pages.layout(dcfg, page).enabled
    local id, n = type_id, 1
    while enabled[id] == true do
        n = n + 1
        id = type_id .. "_" .. n
    end
    return id
end

-- Puts a widget on a page, at the end unless it was ordered there before.
---@param dcfg table
---@param page integer
---@param id string
function M.place(dcfg, page, id)
    local rows = Pages.editLayout(dcfg, page)
    rows.enabled[id] = true
    if not index_of(rows.order, id) then rows.order[#rows.order + 1] = id end
end

-- Moves a widget and its settings to another page, under a new id there if that page shows its own.
---@param dcfg table
---@param from integer
---@param to integer
---@param id string
---@return string? new_id, "taken"|"full"? why not
function M.moveToPage(dcfg, from, to, id)
    local comp = Registry.get(id)
    if not comp then return nil end
    if not comp.multiple and Pages.layout(dcfg, to).enabled[id] == true then return nil, "taken" end
    local new_id = comp.multiple and M.newId(dcfg, to, comp.id) or id
    local mods = modules(dcfg, to)
    local old = mods[new_id]
    mods[new_id] = utils.deepcopy(modules(dcfg, from)[id])
    if not M.fits(dcfg, to, new_id) then
        mods[new_id] = old
        return nil, "full"
    end
    Pages.editLayout(dcfg, from).enabled[id] = false
    M.place(dcfg, to, new_id)
    return new_id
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
    Pages.editLayout(dcfg, page).enabled[id] = false
    return next_id
end

-- Widgets that can be added to a page: those it doesn't show, and one more of each type with `multiple`.
---@param dcfg table
---@param page integer
---@param fitting boolean? only those the page has room for
---@return { id: string, label: string }[]
function M.addable(dcfg, page, fitting)
    local out, enabled = {}, Pages.layout(dcfg, page).enabled
    for _i, comp in ipairs(Registry.list()) do
        if comp.multiple or enabled[comp.id] ~= true then
            local id = M.newId(dcfg, page, comp.id)
            if not fitting or M.fits(dcfg, page, id) then
                out[#out + 1] = { id = id, label = comp.label or comp.id }
            end
        end
    end
    return out
end

return M
