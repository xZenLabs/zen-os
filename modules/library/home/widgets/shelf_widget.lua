-- A Home widget of books shown as covers or as a list, with an optional title.
local _ = require("gettext")

local M = {}

local LAYOUTS = { { "covers", _("Grid") }, { "list", _("List") } }
local ALIGNS = { { "left", _("Left") }, { "center", _("Center") } }

-- A Home tile's title, shared by the shelves and Continue reading.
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

---@class ZenHomeShelfGrid
---@field n integer books shown
---@field cols integer
---@field cell_w integer
---@field cell_h integer cover height bound, without the title under it
---@field w integer cover width

-- The columns that show the most books, all `count` when their covers stay at least `min_w` wide,
-- at the largest size. `fit(max_w, max_h)` gives a cover's width inside a box.
---@param count integer
---@param box_w integer
---@param box_h integer
---@param gap integer
---@param title_h integer below each cover
---@param min_w integer
---@param fit fun(max_w: integer, max_h: integer): integer
---@return ZenHomeShelfGrid
function M.grid(count, box_w, box_h, gap, title_h, min_w, fit)
    local best
    for n = math.max(1, count), 1, -1 do
        best = nil
        for cols = 1, n do
            local rows = math.ceil(n / cols)
            local cell_w = math.floor((box_w - (cols - 1) * gap) / cols)
            local cell_h = math.floor((box_h - (rows - 1) * gap) / rows) - title_h
            local w = cell_w > 0 and cell_h > 0 and fit(cell_w, cell_h) or 0
            if not best or w > best.w then best = { n = n, cols = cols, cell_w = cell_w, cell_h = cell_h, w = w } end
        end
        if best.w >= min_w then break end
    end
    return best
end

---@param mcfg table
---@param default string
---@return string "covers" (a grid) or "list"
local function layout_of(mcfg, default)
    return (mcfg.layout == "list" or mcfg.layout == "covers") and mcfg.layout or default
end

---@class ZenHomeShelfWidget
---@field id string
---@field size table
---@field min_units number
---@field layout string "covers" or "list" by default
---@field spec ZenHomeShelfSpec

---@param o ZenHomeShelfWidget
---@return table component
function M.new(o)
    return {
        id = o.id,
        label = o.spec.title,
        size = o.size,
        min_units = o.min_units,
        widths = { 2, 3, 4, 6 },
        own_hold = true,
        book_dependent = true,
        settings = function(s)
            local Items = require("modules/settings/items")
            local T = require("ffi/util").template
            local function changed(touchmenu_instance)
                s.save()
                if touchmenu_instance then touchmenu_instance:updateItems() end
            end
            -- Alignment and book titles are for the grid; the list always shows titles.
            local function is_grid() return layout_of(s.cfg, o.layout) == "covers" end
            local items = Items.radios{ cfg = s.cfg, key = "layout", options = LAYOUTS, default = o.layout,
                on_change = changed }
            items[#items].separator = true
            items[#items + 1] = {
                text_func = function()
                    return T(_("Alignment: %1"), s.cfg.align == "center" and ALIGNS[2][2] or ALIGNS[1][2])
                end,
                enabled_func = is_grid,
                sub_item_table = Items.radios{ cfg = s.cfg, key = "align", options = ALIGNS, default = "left",
                    on_change = changed },
            }
            items[#items + 1] = Items.toggle{ text = _("Title"), cfg = s.cfg, key = "show_title", default_on = true,
                on_change = changed }
            items[#items + 1] = Items.toggle{ text = _("Book titles"), cfg = s.cfg, key = "show_book_titles",
                default_on = true, enabled_func = is_grid, on_change = changed }
            return items
        end,
        -- Loaded with the first build: it draws covers, which needs the screen.
        build = function(ctx)
            local mcfg = type(ctx.module_cfg) == "table" and ctx.module_cfg or {}
            return require("modules/library/home/widgets/book_shelf")[layout_of(mcfg, o.layout)](ctx, o.spec)
        end,
    }
end

return M
