-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Home pages: page 1 keeps its settings at the top of dcfg (as before pages, so older versions still
-- read it), the others in dcfg.pages[i]. Each page has its own widgets, box, widget settings and preset.
local _ = require("gettext")
local T = require("ffi/util").template
local Layout = require("modules/library/home/layout")
local Registry = require("modules/library/home/components/registry")
local utils = require("common/core/utils")

local M = { MAX = 5 }

-- Settings each page keeps for itself; the rest (status bar, edit mode, goals) are Home's.
M.KEYS = { "rows", "modules", "quotes", "middle_stats_triplet", "active_preset", "strip_memory", "landscape" }
local PAGE_KEY = {}
for _i, key in ipairs(M.KEYS) do PAGE_KEY[key] = true end

-- The whole Home settings behind a page view.
---@param dcfg table
---@return table
function M.root(dcfg)
    local mt = getmetatable(dcfg)
    return mt and mt.__zen_home_root or dcfg
end

---@param dcfg table
---@return integer
function M.count(dcfg)
    dcfg = M.root(dcfg)
    return type(dcfg.pages) == "table" and math.max(1, #dcfg.pages) or 1
end

---@param dcfg table
---@param i integer?
---@return integer
function M.clamp(dcfg, i)
    return math.max(1, math.min(M.count(dcfg), math.floor(tonumber(i) or 1)))
end

-- Home settings as page i sees them: its own page keys, Home's for the rest. Page 1 is dcfg itself.
-- Save M.root of a view, never the view.
---@param dcfg table
---@param i integer?
---@return table
function M.view(dcfg, i)
    dcfg = M.root(dcfg)
    i = M.clamp(dcfg, i)
    if i == 1 then return dcfg end
    -- Looked up each time, so a view follows reorders; a page since removed reads Home's.
    local function owner(key)
        local page = PAGE_KEY[key] and type(dcfg.pages) == "table" and dcfg.pages[i]
        return type(page) == "table" and page or dcfg
    end
    return setmetatable({}, {
        __zen_home_root = dcfg,
        __zen_home_page = i,
        __index = function(_t, key) return owner(key)[key] end,
        __newindex = function(_t, key, value) owner(key)[key] = value end,
    })
end

-- The page a view shows, 1 for dcfg itself.
---@param dcfg table
---@return integer
function M.pageOfView(dcfg)
    local mt = getmetatable(dcfg)
    return mt and mt.__zen_home_page or 1
end

---@param dcfg table
---@param i integer
---@return table rows `{ order, enabled, box }`
function M.rows(dcfg, i)
    return M.view(dcfg, i).rows
end

-- Landscape keeps a layout of its own once edited there (`landscape`: order, enabled, sizes[id] = { width,
-- height }, place?); until then it shows the page's portrait one, wide widgets in two columns.
---@param dcfg table
---@param i integer
---@return table layout `{ order, enabled, sizes? }`
function M.layout(dcfg, i)
    local view = M.view(dcfg, i)
    local own = Registry.isLandscape() and view.landscape
    if type(own) == "table" and type(own.order) == "table" and type(own.enabled) == "table" then return own end
    return view.rows
end

-- Where page i's widgets were put by hand on this screen (`place[id] = { row, col }`), nil while they flow.
-- Landscape follows portrait's only by its order.
---@param dcfg table
---@param i integer
---@return table<string, { row: integer, col: integer }>?
function M.places(dcfg, i)
    local layout = M.layout(dcfg, i)
    if Registry.isLandscape() and layout == M.view(dcfg, i).rows then return nil end
    return type(layout.place) == "table" and layout.place or nil
end

-- Page i's widget as this screen lays it out; `size` tries one (`{ width?, height? }`, height false for
-- automatic).
---@param dcfg table
---@param i integer
---@param id string
---@param size table?
---@return table?
function M.item(dcfg, i, id, size)
    local comp = Registry.get(id)
    if not comp then return nil end
    local mods = M.view(dcfg, i).modules
    local sizes = M.layout(dcfg, i).sizes
    if type(sizes) == "table" then
        local own = type(sizes[id]) == "table" and sizes[id] or nil
        if own or size then
            local h = own and (own.height or false) or nil
            if size and size.height ~= nil then h = size.height end
            size = { own = true, width = size and size.width or own and own.width, height = h }
        end
    end
    local item = Registry.resolveItem(id, comp, type(mods) == "table" and mods[id] or nil, size)
    local places = M.places(dcfg, i)
    item._home_at = places and places[id]
    return item
end

-- The layout an edit on this screen changes. Landscape's own starts as a copy of what landscape shows.
---@param dcfg table
---@param i integer
---@return table layout `{ order, enabled, sizes? }`
function M.editLayout(dcfg, i)
    local view = M.view(dcfg, i)
    local layout = M.layout(dcfg, i)
    if layout ~= view.rows or not Registry.isLandscape() then return layout end
    local items = {}
    for _k, id in ipairs(layout.order) do
        items[#items + 1] = layout.enabled[id] == true and M.item(dcfg, i, id) or nil
    end
    local own = { order = utils.deepcopy(layout.order), enabled = {}, sizes = {} }
    for _k, row in ipairs((Layout.pack(items, Registry.pageCapacity(), 0))) do
        for _j, item in ipairs(row.items) do
            own.enabled[item.id] = true
            own.sizes[item.id] = { width = item._home_w, height = item._home_fixed or nil }
        end
    end
    view.landscape = own
    return own
end

---@param dcfg table
---@param i integer
---@return string
function M.title(dcfg, i)
    dcfg = M.root(dcfg)
    local page = type(dcfg.pages) == "table" and dcfg.pages[M.clamp(dcfg, i)]
    local title = type(page) == "table" and page.title
    if type(title) == "string" and title ~= "" then return title end
    return i == 1 and _("Home") or T(_("Page %1"), i)
end

-- The first page a widget is on, or nil.
---@param dcfg table
---@param id string
---@return integer?
function M.pageOf(dcfg, id)
    for i = 1, M.count(dcfg) do
        local rows = M.rows(dcfg, i)
        if rows and rows.enabled and rows.enabled[id] == true then return i end
    end
end

-- A page's own settings, moved as one when pages are reordered or removed.
local function take(dcfg, i)
    local src = i == 1 and dcfg or dcfg.pages[i]
    local out = { title = dcfg.pages[i].title }
    for _k, key in ipairs(M.KEYS) do out[key] = src[key] end
    return out
end

local function put(dcfg, pages)
    for _k, key in ipairs(M.KEYS) do
        dcfg[key] = pages[1][key]
        pages[1][key] = nil
    end
    dcfg.pages = pages
end

-- Well-formed pages. A sole page with no widget gets `default_enabled`; with several pages an empty
-- page stays empty. A page from before pages had their own settings copies its widgets' from page 1.
---@param dcfg table
---@param default_order string[]
---@param default_enabled table<string, boolean>?
function M.normalize(dcfg, default_order, default_enabled)
    dcfg = M.root(dcfg)
    local several = type(dcfg.pages) == "table" and #dcfg.pages > 1
    dcfg.rows = Registry.normalizeRows(dcfg.rows, default_order, not several and default_enabled or {})
    if not several then
        dcfg.pages = type(dcfg.pages) == "table" and type(dcfg.pages[1]) == "table"
            and { { title = dcfg.pages[1].title } } or nil
        return
    end
    local pages = {}
    for i = 1, math.min(M.MAX, #dcfg.pages) do
        local page = type(dcfg.pages[i]) == "table" and dcfg.pages[i] or {}
        local out = { title = type(page.title) == "string" and page.title or nil }
        if i > 1 then
            for _k, key in ipairs(M.KEYS) do out[key] = page[key] end
            out.rows = Registry.normalizeRows(page.rows, default_order, {})
            if type(out.modules) ~= "table" then
                out.modules = {}
                local from = type(dcfg.modules) == "table" and dcfg.modules or {}
                for id, on in pairs(out.rows.enabled) do
                    if on == true and from[id] ~= nil then out.modules[id] = utils.deepcopy(from[id]) end
                end
                if out.quotes == nil then out.quotes = utils.deepcopy(dcfg.quotes) end
                if out.middle_stats_triplet == nil then
                    out.middle_stats_triplet = utils.deepcopy(dcfg.middle_stats_triplet)
                end
            end
        end
        pages[i] = out
    end
    dcfg.pages = pages
end

-- Calls fn with the view of each page.
---@param dcfg table
---@param fn fun(view: table, i: integer)
function M.each(dcfg, fn)
    for i = 1, M.count(dcfg) do fn(M.view(dcfg, i), i) end
end

---@param dcfg table
---@param title string
---@param default_order string[]
---@return integer? index of the new page, nil when there are MAX already
function M.add(dcfg, title, default_order)
    dcfg = M.root(dcfg)
    local n = M.count(dcfg)
    if n >= M.MAX then return nil end
    if type(dcfg.pages) ~= "table" or #dcfg.pages == 0 then dcfg.pages = { {} } end
    dcfg.pages[n + 1] = { title = title, rows = Registry.normalizeRows(nil, default_order, {}), modules = {} }
    return n + 1
end

---@param dcfg table
---@param i integer
---@return boolean
function M.remove(dcfg, i)
    dcfg = M.root(dcfg)
    local n = M.count(dcfg)
    if n < 2 or i < 1 or i > n then return false end
    local pages = {}
    for j = 1, n do
        if j ~= i then pages[#pages + 1] = take(dcfg, j) end
    end
    put(dcfg, pages)
    if #pages < 2 then dcfg.pages = pages[1].title and { { title = pages[1].title } } or nil end
    return true
end

-- Puts the pages in `order` (old indexes), keeping the first page's settings at the top.
---@param dcfg table
---@param order integer[]
function M.reorder(dcfg, order)
    dcfg = M.root(dcfg)
    local n = M.count(dcfg)
    if n < 2 or #order ~= n then return end
    local old = {}
    for i = 1, n do old[i] = take(dcfg, i) end
    local pages = {}
    for i, from in ipairs(order) do pages[i] = old[from] end
    put(dcfg, pages)
end

return M
