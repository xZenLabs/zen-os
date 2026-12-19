-- A Home widget of books shown as covers or as a list, with an optional title.
local _ = require("gettext")

local M = {}

local LAYOUTS = { { "covers", _("Covers") }, { "list", _("List") } }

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
            local function changed(touchmenu_instance)
                s.save()
                if touchmenu_instance then touchmenu_instance:updateItems() end
            end
            local items = Items.radios{ cfg = s.cfg, key = "layout", options = LAYOUTS, default = o.layout,
                on_change = changed }
            items[#items].separator = true
            items[#items + 1] = Items.toggle{ text = _("Title"), cfg = s.cfg, key = "show_title", default_on = true,
                on_change = changed }
            return items
        end,
        -- Loaded with the first build: it draws covers, which needs the screen.
        build = function(ctx)
            local mcfg = type(ctx.module_cfg) == "table" and ctx.module_cfg or {}
            local layout = (mcfg.layout == "list" or mcfg.layout == "covers") and mcfg.layout or o.layout
            return require("modules/library/home/widgets/book_shelf")[layout](ctx, o.spec)
        end,
    }
end

return M
