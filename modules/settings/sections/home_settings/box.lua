-- Home settings part: the box around one widget, a border and a background colour.
return function(pctx)
    local _ = require("gettext")
    local T = require("ffi/util").template
    local Items = require("modules/settings/items")
    local ZenCard = require("common/ui/zen_card")
    local reinit_refresh = pctx.reinit_refresh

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
