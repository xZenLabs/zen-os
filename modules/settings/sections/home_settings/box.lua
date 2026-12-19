-- Home settings part: a widget's width, and the box around it, a border and a background colour.
return function(pctx)
    local _ = require("gettext")
    local T = require("ffi/util").template
    local Items = require("modules/settings/items")
    local Registry = require("modules/library/home/components/registry")
    local ZenCard = require("common/ui/zen_card")
    local reinit_refresh = pctx.reinit_refresh

    local WIDTH_LABELS = { [2] = _("Third"), [3] = _("Half"), [4] = _("Two thirds"), [6] = _("Full") }

    -- Nil when the widget only lays out at full width.
    function pctx.build_width_item(id)
        local comp = Registry.get(id)
        local widths = comp and Registry.widths(comp) or {}
        if #widths < 2 then return nil end
        local function mcfg(create)
            if type(pctx.dcfg.modules) ~= "table" then pctx.dcfg.modules = {} end
            local modules = pctx.dcfg.modules
            if type(modules[id]) ~= "table" and create then modules[id] = {} end
            return modules[id]
        end
        local options = {}
        for i = #widths, 1, -1 do options[#options + 1] = { widths[i], WIDTH_LABELS[widths[i]] or tostring(widths[i]) } end
        return {
            text_func = function()
                return T(_("Width: %1"), WIDTH_LABELS[Registry.itemWidth(comp, mcfg())] or "")
            end,
            help_text = _("Narrower widgets sit side by side when they fit in a row."),
            sub_item_table = Items.radios{
                cfg = mcfg, key = "width", options = options, default = 6, on_change = reinit_refresh,
            },
        }
    end

    function pctx.build_box_item(id)
        local function card(create)
            if type(pctx.dcfg.modules) ~= "table" then pctx.dcfg.modules = {} end
            local modules = pctx.dcfg.modules
            local mcfg = modules[id]
            if type(mcfg) == "table" and type(mcfg.card) == "table" then return mcfg.card end
            if not create then return nil end
            if type(mcfg) ~= "table" then mcfg = {}; modules[id] = mcfg end
            mcfg.card = {}
            return mcfg.card
        end
        local function current_color()
            local cfg = card()
            return cfg and cfg.color
        end
        -- Colours only on colour screens, unless one is already chosen.
        local colour_screen = require("common/ui/accent").isSupported()
        local options = { { "none", _("None") } }
        local labels = {}
        for _i, entry in ipairs(ZenCard.PALETTE) do
            labels[entry.key] = entry.label
            if colour_screen or not entry.color or current_color() == entry.key then
                options[#options + 1] = { entry.key, entry.label }
            end
        end
        return {
            text = _("Box"),
            sub_item_table = {
                Items.toggle{ text = _("Border"), cfg = card, key = "border", on_change = reinit_refresh },
                {
                    text_func = function()
                        return T(_("Background: %1"), labels[current_color()] or _("None"))
                    end,
                    sub_item_table = Items.radios{
                        cfg = card, key = "color", options = options, default = "none", on_change = reinit_refresh,
                    },
                },
            },
        }
    end
end
