-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Home edit mode: the changes it makes to a page, made in place on the Home settings.
local _ = require("gettext")
local Layout = require("modules/library/home/layout")
local Pages = require("modules/library/home/pages")
local Registry = require("modules/library/home/components/registry")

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

---@param dcfg table
---@param page integer
---@param id string
---@return integer? units, nil when automatic
function M.height(dcfg, page, id)
    local item = Pages.item(dcfg, page, id)
    return item and item._home_fixed or nil
end

-- Packs a page as Home packs it (side by side included); `extra` is one more widget, `overrides` sizes
-- to try by id (`{ width?, height? }`, height false for automatic).
local function pack(dcfg, page, extra, overrides)
    local items = {}
    local function push(item_id)
        items[#items + 1] = Pages.item(dcfg, page, item_id, overrides and overrides[item_id])
    end
    for _i, item_id in ipairs(M.ids(dcfg, page)) do
        if item_id ~= extra then push(item_id) end
    end
    if extra then push(extra) end
    return Layout.pack(items, Registry.pageCapacity(), 0)
end

local function packs(dcfg, page, extra, overrides)
    local _rows, overflow = pack(dcfg, page, extra, overrides)
    return #overflow == 0
end

-- Each packed widget's row and column.
local function pins_of(rows)
    local pins = {}
    for r, row in ipairs(rows) do
        for _k, item in ipairs(row.items) do pins[item.id] = { row = r, col = item._home_col } end
    end
    return pins
end

-- Packs a page with each widget placed at `pins`, in page order within a row unless `rank` gives one;
-- `extra` is one more widget.
local function pack_placed(dcfg, page, pins, overrides, rank, extra)
    local list, ids = {}, M.ids(dcfg, page)
    if extra and not index_of(ids, extra) then ids[#ids + 1] = extra end
    for i, item_id in ipairs(ids) do
        local item, pin = Pages.item(dcfg, page, item_id, overrides and overrides[item_id]), pins[item_id]
        if item then
            item._home_at = pin
            list[#list + 1] = { item = item, row = pin and pin.row or math.huge, rank = rank and rank[item_id] or i }
        end
    end
    table.sort(list, function(a, b)
        if a.row ~= b.row then return a.row < b.row end
        return a.rank < b.rank
    end)
    local items = {}
    for i, entry in ipairs(list) do items[i] = entry.item end
    return Layout.pack(items, Registry.pageCapacity(), 0)
end

-- Keeps every widget where `rows` packs it: its row and column, the page's order following.
local function keep(dcfg, page, rows)
    local layout = Pages.editLayout(dcfg, page)
    local order, seen = {}, {}
    for _r, row in ipairs(rows) do
        for _k, item in ipairs(row.items) do
            order[#order + 1], seen[item.id] = item.id, true
        end
    end
    for _k, item_id in ipairs(layout.order) do
        if not seen[item_id] then order[#order + 1] = item_id end
    end
    layout.order, layout.place = order, pins_of(rows)
end

local function store_size(dcfg, page, id, size)
    -- Landscape sizes are its own, kept with its layout (copied first, as laid out); settings keep portrait's.
    local sizes = Pages.editLayout(dcfg, page).sizes
    local cfg
    if sizes then
        sizes[id] = sizes[id] or { width = M.width(dcfg, page, id), height = M.height(dcfg, page, id) }
        cfg = sizes[id]
    else
        cfg = module_cfg(dcfg, page, id)
    end
    if size.width then cfg.width = size.width end
    if size.height ~= nil then cfg.height = size.height or nil end
end

-- Puts a widget where another one is. Flowing, it goes before it when coming from below, after it from
-- above; on a page placed by hand the two trade places.
---@param dcfg table
---@param page integer
---@param id string
---@param target string
---@return boolean moved, boolean fits
function M.moveTo(dcfg, page, id, target)
    if Pages.places(dcfg, page) then
        local pins = pins_of((pack(dcfg, page)))
        local a, b = pins[id], pins[target]
        if not (a and b) or id == target then return false, true end
        pins[id], pins[target] = b, a
        local ids = M.ids(dcfg, page)
        local rows, overflow = pack_placed(dcfg, page, pins, nil,
            { [id] = index_of(ids, target), [target] = index_of(ids, id) })
        if #overflow > 0 then return false, false end
        keep(dcfg, page, rows)
        return true, true
    end
    local order = Pages.layout(dcfg, page).order
    local from, to = index_of(order, id), index_of(order, target)
    if not (from and to) or from == to then return false, true end
    order = Pages.editLayout(dcfg, page).order
    from, to = index_of(order, id), index_of(order, target)
    if not (from and to) or from == to then return false, true end
    table.remove(order, from)
    table.insert(order, to, id)
    return true, true
end

-- The widget `id` as packed at row `row` and column `col`, nil when it landed elsewhere, moved another
-- widget or left one out.
local function landed(rows, overflow, id, row, col)
    if #overflow > 0 then return nil end
    local found, key
    for r, packed in ipairs(rows) do
        if r > 1 and packed.key == key then return nil end
        key = packed.key
        for _j, item in ipairs(packed.items) do
            if item.id == id and packed.key == row and item._home_col == col then found = item end
        end
    end
    return found
end

local function overlaps(item, col, w)
    return item._home_col < col + w and col < item._home_col + item._home_w
end

-- Keep the stacks above the finger. Push the rest into the next row, inserting one if occupied.
local function drop(dcfg, page, rows, id, row, col, w, level)
    local pins, rank = pins_of(rows), { [id] = math.huge }
    local pushed, dest = {}, row + 1
    for i, item in ipairs(rows[row] and rows[row].items or {}) do
        if item.id ~= id and overlaps(item, col, w)
                and item._home_y + (item._home_fixed or math.huge) > level then
            pushed[#pushed + 1] = item.id
            rank[item.id] = i - #rows[row].items - 1
            for _j, other in ipairs(rows[row + 1] and rows[row + 1].items or {}) do
                if other.id ~= id and overlaps(other, item._home_col, item._home_w) then dest = row + 0.5 end
            end
        end
    end
    for _i, other in ipairs(pushed) do pins[other].row = dest end
    pins[id] = { row = level == math.huge and row + 0.5 or row, col = col }
    return pack_placed(dcfg, page, pins, { [id] = { width = w } }, rank)
end

---@param dcfg table
---@param page integer
---@param id string
---@param row integer
---@param center number
---@param level? number steps down the row
---@return { row: integer, col: integer, w: integer, level: number, y: number, units: number?, below: boolean }?
function M.spot(dcfg, page, id, row, center, level)
    local rows = pack(dcfg, page)
    local from = pins_of(rows)[id]
    if not from then return nil end
    level = level or 0
    local widths, current = M.widths(id), M.width(dcfg, page, id)
    for k = #widths, 1, -1 do
        local w = widths[k]
        local col = math.max(0, math.min(Layout.COLUMNS - w, math.floor(center - w / 2 + 0.5)))
        if w <= current and not (row == from.row and col == from.col and w == current) then
            local packed, overflow = drop(dcfg, page, rows, id, row, col, w, level)
            if #overflow == 0 then
                for r, group in ipairs(packed) do
                    for _j, item in ipairs(group.items) do
                        if item.id == id then
                            return { row = row, col = col, w = w, level = level, y = item._home_y,
                                units = tonumber(item._home_fixed), below = r > 1 and packed[r - 1].key == row }
                        end
                    end
                end
            end
        end
    end
end

---@param dcfg table
---@param page integer
---@param id string
---@param spot table
---@return boolean moved
function M.moveToSpot(dcfg, page, id, spot)
    local rows = pack(dcfg, page)
    if not pins_of(rows)[id] then return false end
    local packed, overflow = drop(dcfg, page, rows, id, spot.row, spot.col, spot.w, spot.level or 0)
    if #overflow > 0 then return false end
    if spot.w ~= M.width(dcfg, page, id) then store_size(dcfg, page, id, { width = spot.w }) end
    keep(dcfg, page, packed)
    return true
end

-- Moves a widget one step, `dx` columns' way or `dy` rows' way (-1, 0 or 1). Sideways: into the blank room
-- beside it, else past the widget there. Up or down: past what is stacked or in the next row there; from
-- the page's first or last row, out of a shared row into one of its own.
---@param dcfg table
---@param page integer
---@param id string
---@param dx integer
---@param dy integer
---@return boolean moved, boolean fits
function M.step(dcfg, page, id, dx, dy)
    local rows = pack(dcfg, page)
    local pins = pins_of(rows)
    local r, item = pins[id] and pins[id].row, nil
    for _i, other in ipairs(r and rows[r].items or {}) do
        if other.id == id then item = other end
    end
    if not item then return false, true end
    local col, w = item._home_col, item._home_w
    local function apply(packed, overflow)
        if #overflow > 0 then return false, false end
        keep(dcfg, page, packed)
        return true, true
    end

    local function bottom(other) return other._home_y + (other._home_fixed or math.huge) end
    local near, dist
    for _i, other in ipairs(rows[r].items) do
        local gap
        if dx ~= 0 and other._home_y < bottom(item) and item._home_y < bottom(other) then
            gap = dx > 0 and other._home_col - col - w or dx < 0 and col - other._home_col - other._home_w
        elseif dy ~= 0 and overlaps(other, col, w) then
            gap = (other._home_y - item._home_y) * dy - 1
        end
        if other ~= item and gap and gap >= 0 and (not dist or gap < dist) then near, dist = other, gap end
    end

    if dx ~= 0 then
        local free = dist or dx > 0 and Layout.COLUMNS - col - w or dx < 0 and col or 0
        if free > 0 then
            pins[id].col = col + dx * math.min(free, w)
            return apply(pack_placed(dcfg, page, pins))
        elseif not near then
            return false, true
        elseif not Pages.places(dcfg, page) then
            return M.moveTo(dcfg, page, id, near.id)
        end
        pins[id].col, pins[near.id].col = col + dx * near._home_w, near._home_col - dx * w
        return apply(pack_placed(dcfg, page, pins))
    end

    if near then return M.moveTo(dcfg, page, id, near.id) end
    local alone, beyond = #rows[r].items == 1, rows[r + dy]
    if not beyond then
        if alone then return false, true end
        pins[id].row = r + dy / 2
        return apply(pack_placed(dcfg, page, pins))
    end
    local placed = Pages.places(dcfg, page) ~= nil
    local first, last
    for _i, other in ipairs(beyond.items) do
        if overlaps(other, col, w) then first, last = first or other, other end
    end
    if first and placed and alone then -- the two rows trade places
        for _i, other in ipairs(beyond.items) do pins[other.id].row = r end
        pins[id].row = r + dy
        return apply(pack_placed(dcfg, page, pins))
    end
    if first and (not placed or first == last and first._home_w == w) then
        return M.moveTo(dcfg, page, id, (dy > 0 and last or first).id)
    end
    return apply(drop(dcfg, page, rows, id, r + dy, col, w, 0))
end

-- Narrower widths for the widgets beside `id` that keep them in its row at `w` columns: those on its line
-- to its right first, each by as little as its widths allow, and those stacked in the same columns with
-- them. Nil when they can't narrow enough.
local function make_room(dcfg, page, id, w)
    for _i, row in ipairs((pack(dcfg, page))) do
        local target
        for _k, item in ipairs(row.items) do
            if item.id == id then target = item end
        end
        if target then
            local line, at = {}, nil
            for _k, item in ipairs(row.items) do
                if item._home_y == target._home_y then
                    line[#line + 1] = item
                    if item == target then at = #line end
                end
            end
            local excess = w - target._home_w - Layout.COLUMNS
            for _k, item in ipairs(line) do excess = excess + item._home_w end
            local order, room = {}, {}
            for k = at + 1, #line do order[#order + 1] = line[k] end
            for k = at - 1, 1, -1 do order[#order + 1] = line[k] end
            for _k, item in ipairs(order) do
                if excess <= 0 then break end
                -- The widest width that makes all the room, else the narrowest.
                local pick
                for _j, nw in ipairs(M.widths(item.id)) do
                    if nw < item._home_w and (not pick or nw <= item._home_w - excess) then pick = nw end
                end
                if pick then
                    excess = excess - (item._home_w - pick)
                    room[item.id] = pick
                end
            end
            if excess > 0 then return nil end
            for _k, item in ipairs(row.items) do
                for _j, narrowed in ipairs(line) do
                    local nw = room[narrowed.id]
                    if nw and item._home_y ~= narrowed._home_y and item._home_col == narrowed._home_col
                            and item._home_w == narrowed._home_w and index_of(M.widths(item.id), nw) then
                        room[item.id] = nw
                    end
                end
            end
            return room
        end
    end
end

-- On a page placed by hand: where its widgets go with `overrides`, those on `id`'s line moved aside so
-- `id` and the narrowed ones beside it sit side by side, `id` kept within the page.
local function placed_aside(dcfg, page, id, overrides)
    local rows = pack(dcfg, page)
    local pins = pins_of(rows)
    for _i, row in ipairs(rows) do
        local line, at = {}, nil
        for _k, item in ipairs(row.items) do
            if item.id == id then at = item end
        end
        if at then
            for _k, item in ipairs(row.items) do
                if item._home_y == at._home_y then line[#line + 1] = item end
            end
            table.sort(line, function(a, b) return a._home_col < b._home_col end)
            local function w(item) return overrides[item.id] and overrides[item.id].width or item._home_w end
            local k0 = index_of(line, at)
            local cols = { [k0] = math.min(at._home_col, Layout.COLUMNS - w(at)) }
            for k = k0 + 1, #line do cols[k] = math.max(line[k]._home_col, cols[k - 1] + w(line[k - 1])) end
            for k = k0 - 1, 1, -1 do cols[k] = math.min(line[k]._home_col, cols[k + 1] - w(line[k])) end
            for k, item in ipairs(line) do pins[item.id].col = cols[k] end
            break
        end
    end
    return pack_placed(dcfg, page, pins, overrides)
end

-- Sets a widget's width and height (nil keeps one, height false for automatic) when the page still has
-- room for every widget at them. Widening it narrows the widgets beside it when they can make room.
---@param dcfg table
---@param page integer
---@param id string
---@param w integer?
---@param h integer|false|nil
---@return boolean changed, boolean fits
function M.setSize(dcfg, page, id, w, h)
    if w == M.width(dcfg, page, id) then w = nil end
    if h ~= nil and (h or nil) == M.height(dcfg, page, id) then h = nil end
    if w == nil and h == nil then return false, true end
    local placed = Pages.places(dcfg, page) ~= nil
    local function try(overrides)
        local rows, overflow
        if placed then rows, overflow = placed_aside(dcfg, page, id, overrides)
        else rows, overflow = pack(dcfg, page, nil, overrides) end
        return #overflow == 0 and rows or nil
    end
    local overrides = { [id] = { width = w, height = h } }
    local room = w and w > M.width(dcfg, page, id) and make_room(dcfg, page, id, w)
    local rows
    if room then
        for other, ow in pairs(room) do overrides[other] = { width = ow } end
        rows = try(overrides)
        if not rows then overrides = { [id] = overrides[id] } end
    end
    rows = rows or try(overrides)
    if not rows then return false, false end
    for item_id, size in pairs(overrides) do store_size(dcfg, page, item_id, size) end
    if placed then keep(dcfg, page, rows) end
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

-- Where a widget joining a page goes: the first blank room, top to bottom and left to right (a row of its
-- own at the end included), at its own width, else the widest of its widths that fits one. Returns the
-- spot and the page packed with it there.
local function room(dcfg, page, id)
    local item = Pages.item(dcfg, page, id)
    if not item then return nil end
    local rows = pack(dcfg, page)
    local pins = pins_of(rows)
    local widths, all = { item._home_w }, M.widths(id)
    for k = #all, 1, -1 do
        if all[k] < item._home_w then widths[#widths + 1] = all[k] end
    end
    for _k, w in ipairs(widths) do
        for r = 1, #rows + 1 do
            -- Columns a widget starts at the top of: nothing new goes there.
            local taken = {}
            for _j, other in ipairs(rows[r] and rows[r].items or {}) do
                if other._home_y == 0 then
                    for c = other._home_col, other._home_col + other._home_w - 1 do taken[c] = true end
                end
            end
            for col = 0, rows[r] and Layout.COLUMNS - w or 0 do
                local free = true
                for c = col, col + w - 1 do free = free and not taken[c] end
                if free then
                    pins[id] = { row = r, col = col }
                    local packed, overflow = pack_placed(dcfg, page, pins,
                        w ~= item._home_w and { [id] = { width = w } } or nil, { [id] = math.huge }, id)
                    if landed(packed, overflow, id, r, col) then
                        return { row = r, col = col, w = w, last = r > #rows }, packed
                    end
                end
            end
        end
    end
end

-- Whether a page has room for one more widget.
---@param dcfg table
---@param page integer
---@param id string
---@return boolean
function M.fits(dcfg, page, id)
    return packs(dcfg, page, id) or room(dcfg, page, id) ~= nil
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

-- A widget forgets where it was put, so it comes back at the end.
local function unplace(dcfg, page, id)
    local places = Pages.places(dcfg, page)
    if places then places[id] = nil end
end

-- Puts a widget on a page in blank room (see room); a row of its own at the end leaves a page that flows
-- flowing, other room keeps the page placed by hand.
---@param dcfg table
---@param page integer
---@param id string
function M.place(dcfg, page, id)
    unplace(dcfg, page, id)
    local spot, rows = room(dcfg, page, id)
    local layout = Pages.editLayout(dcfg, page)
    layout.enabled[id] = true
    if not index_of(layout.order, id) then layout.order[#layout.order + 1] = id end
    if not spot then return end
    local own = spot.w == M.width(dcfg, page, id)
    if own and spot.last and not Pages.places(dcfg, page) and packs(dcfg, page) then return end
    if not own then store_size(dcfg, page, id, { width = spot.w }) end
    keep(dcfg, page, rows)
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
    unplace(dcfg, page, id)
    return next_id
end

-- Whether any more widget fits on a page.
---@param dcfg table
---@param page integer
---@return boolean
function M.canAdd(dcfg, page)
    for _i, entry in ipairs(M.addable(dcfg, page)) do
        if M.fits(dcfg, page, entry.id) then return true end
    end
    return false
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
