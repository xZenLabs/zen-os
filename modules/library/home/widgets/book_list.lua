-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- A Home widget of books shown as a mosaic of covers or as a list, with an optional title.
local _ = require("gettext")

local M = {}

local LAYOUTS = { { "mosaic", _("Mosaic") }, { "list", _("List") } }
local ALIGNS = { { "left", _("Left") }, { "center", _("Center") } }

-- A Home tile's title, shared by the book lists and Continue reading.
---@param title string
---@param width integer
---@return table
function M.header(title, width)
    return require("ui/widget/textwidget"):new{
        text = title, bold = true, max_width = width, padding = 0,
        face = require("ui/font"):getFace("smallinfofont", require("common/ui/scale").font(9)),
        fgcolor = require("ffi/blitbuffer").COLOR_BLACK,
    }
end

-- The room above a tile's title (none: the box padding or row gap is there) and under it, small so the
-- books get it.
---@return integer top
---@return integer gap
function M.titleSpacing()
    return 0, require("device").screen:scaleBySize(4)
end

---@class ZenHomeBookListMosaic
---@field n integer books shown
---@field cols integer
---@field cell_w integer
---@field cell_h integer cover height bound, without the title under it
---@field w integer cover width

-- One row of covers as tall as the box, or two once that keeps covers at least `min_w` wide and shows
-- more books, or in one column too narrow for a cover as tall as the box. `fit(max_w, max_h)` gives a
-- cover's width inside a box.
---@param count integer
---@param box_w integer
---@param box_h integer
---@param gap integer
---@param title_h integer below each cover
---@param min_w integer
---@param fit fun(max_w: integer, max_h: integer): integer
---@return ZenHomeBookListMosaic
function M.mosaic(count, box_w, box_h, gap, title_h, min_w, fit)
    count = math.max(1, count)
    -- Without `cols`, the nearest number of full-height covers to the box's width.
    local function grid(rows, cols)
        local cell_h = math.max(1, math.floor((box_h - (rows - 1) * gap) / rows) - title_h)
        if not cols then
            cols = math.floor((box_w + gap) / (fit(box_w * 2, cell_h) + gap) + 0.6)
            cols = math.max(1, math.min(cols, math.ceil(count / rows)))
        end
        local cell_w = math.max(1, math.floor((box_w - (cols - 1) * gap) / cols))
        return { n = math.min(count, rows * cols), cols = cols, cell_w = cell_w, cell_h = cell_h,
            w = fit(cell_w, cell_h) }
    end
    local one, two = grid(1), grid(2)
    if two.w < min_w or two.n <= one.n then return one end
    -- The same books in one row when that makes them no smaller, or little smaller without a gap in the second.
    local flat = grid(1, two.n)
    return flat.w >= two.w * (two.n < two.cols * 2 and 0.8 or 1) and flat or two
end

---@param mcfg table
---@param default string
---@return string "mosaic" or "list"
local function layout_of(mcfg, default)
    return (mcfg.layout == "list" or mcfg.layout == "mosaic") and mcfg.layout or default
end

---@class ZenHomeBookListWidget
---@field id string
---@field size table
---@field min_units number
---@field layout string "mosaic" or "list" by default
---@field spec ZenHomeBookListSpec

---@param o ZenHomeBookListWidget
---@return table component
function M.new(o)
    return {
        id = o.id,
        label = o.spec.title,
        size = o.size,
        min_units = o.min_units,
        widths = { 2, 3, 4, 6 },
        book_dependent = true,
        settings = function(s)
            local Items = require("modules/settings/items")
            local T = require("ffi/util").template
            local function changed(touchmenu_instance)
                s.save()
                if touchmenu_instance then touchmenu_instance:updateItems() end
            end
            -- Alignment and book titles are for the mosaic; the list always shows titles.
            local function is_mosaic() return layout_of(s.cfg, o.layout) == "mosaic" end
            local items = Items.radios{ cfg = s.cfg, key = "layout", options = LAYOUTS, default = o.layout,
                on_change = changed }
            items[#items].separator = true
            items[#items + 1] = {
                text_func = function()
                    return T(_("Alignment: %1"), s.cfg.align == "center" and ALIGNS[2][2] or ALIGNS[1][2])
                end,
                enabled_func = is_mosaic,
                sub_item_table = Items.radios{ cfg = s.cfg, key = "align", options = ALIGNS, default = "left",
                    on_change = changed },
            }
            items[#items + 1] = Items.toggle{ text = _("Title"), cfg = s.cfg, key = "show_title", default_on = true,
                on_change = changed }
            items[#items + 1] = Items.toggle{ text = _("Book titles"), cfg = s.cfg, key = "show_book_titles",
                default_on = true, enabled_func = is_mosaic, on_change = changed }
            return items
        end,
        -- Loaded with the first build: it draws covers, which needs the screen.
        build = function(ctx)
            local mcfg = type(ctx.module_cfg) == "table" and ctx.module_cfg or {}
            return require("modules/library/home/widgets/book_list_view")[layout_of(mcfg, o.layout)](ctx, o.spec)
        end,
    }
end

return M
