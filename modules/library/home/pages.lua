-- Home pages: page 1 keeps its widgets in dcfg.rows (as before pages, so older versions still read
-- it), the others in dcfg.pages[i].rows. A widget is on one page at most.
local _ = require("gettext")
local T = require("ffi/util").template
local Registry = require("modules/library/home/components/registry")

local M = { MAX = 5 }

---@param dcfg table
---@return integer
function M.count(dcfg)
    return type(dcfg.pages) == "table" and math.max(1, #dcfg.pages) or 1
end

---@param dcfg table
---@param i integer?
---@return integer
function M.clamp(dcfg, i)
    return math.max(1, math.min(M.count(dcfg), math.floor(tonumber(i) or 1)))
end

---@param dcfg table
---@param i integer
---@return table rows `{ order, enabled }`
function M.rows(dcfg, i)
    i = M.clamp(dcfg, i)
    if i == 1 then return dcfg.rows end
    return dcfg.pages[i].rows
end

---@param dcfg table
---@param i integer
---@return string
function M.title(dcfg, i)
    local page = type(dcfg.pages) == "table" and dcfg.pages[M.clamp(dcfg, i)]
    local title = type(page) == "table" and page.title
    if type(title) == "string" and title ~= "" then return title end
    return i == 1 and _("Home") or T(_("Page %1"), i)
end

-- The page a widget is on, or nil.
---@param dcfg table
---@param id string
---@return integer?
function M.pageOf(dcfg, id)
    for i = 1, M.count(dcfg) do
        local rows = M.rows(dcfg, i)
        if rows and rows.enabled and rows.enabled[id] == true then return i end
    end
end

-- Well-formed pages; a widget on more than one page stays on the first. A sole page with no
-- widget gets `default_enabled`; with several pages an empty page stays empty.
---@param dcfg table
---@param default_order string[]
---@param default_enabled table<string, boolean>?
function M.normalize(dcfg, default_order, default_enabled)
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
        if i > 1 then out.rows = Registry.normalizeRows(page.rows, default_order, {}) end
        pages[i] = out
    end
    dcfg.pages = pages
    local seen = {}
    for i = 1, #pages do
        local enabled = M.rows(dcfg, i).enabled
        for id, on in pairs(enabled) do
            if on == true then
                if seen[id] then enabled[id] = false else seen[id] = true end
            end
        end
    end
end

---@param dcfg table
---@param title string
---@param default_order string[]
---@return integer? index of the new page, nil when there are MAX already
function M.add(dcfg, title, default_order)
    local n = M.count(dcfg)
    if n >= M.MAX then return nil end
    if type(dcfg.pages) ~= "table" or #dcfg.pages == 0 then dcfg.pages = { {} } end
    dcfg.pages[n + 1] = { title = title, rows = Registry.normalizeRows(nil, default_order, {}) }
    return n + 1
end

---@param dcfg table
---@param i integer
---@return boolean
function M.remove(dcfg, i)
    local n = M.count(dcfg)
    if n < 2 or i < 1 or i > n then return false end
    if i == 1 then
        dcfg.rows = dcfg.pages[2].rows
        dcfg.pages[2].rows = nil
    end
    table.remove(dcfg.pages, i)
    if #dcfg.pages < 2 then dcfg.pages = dcfg.pages[1].title and { { title = dcfg.pages[1].title } } or nil end
    return true
end

-- Puts the pages in `order` (old indexes), keeping the first page's rows in dcfg.rows.
---@param dcfg table
---@param order integer[]
function M.reorder(dcfg, order)
    local n = M.count(dcfg)
    if n < 2 or #order ~= n then return end
    local old = {}
    for i = 1, n do old[i] = { title = dcfg.pages[i].title, rows = M.rows(dcfg, i) } end
    local pages = {}
    for i, from in ipairs(order) do pages[i] = old[from] end
    dcfg.rows = pages[1].rows
    pages[1].rows = nil
    dcfg.pages = pages
end

return M
