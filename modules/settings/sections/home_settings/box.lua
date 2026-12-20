-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Home settings part: a widget's width and height, a page's box (border, background colour and opacity, padding), and
-- its spacing (margin, gap).
return function(pctx)
    local _ = require("gettext")
    local T = require("ffi/util").template
    local Items = require("modules/settings/items")
    local Registry = require("modules/library/home/components/registry")
    local ZenCard = require("common/ui/zen_card")
    local reinit_refresh = pctx.reinit_refresh

    local Editor = require("modules/library/home/editor")
    local Pages = require("modules/library/home/pages")
    -- Touch screens size widgets with edit mode's corner handle; these menus are for key-only devices.
    local sized_by_menu = not require("device"):isTouchDevice()

    -- A widget's size on this screen. Landscape's comes from its own layout, which the first change made in
    -- landscape creates; until then landscape shows what it lays out. Portrait's is in the widget's settings.
    local function size_cfg(id)
        return function(create)
            if Registry.isLandscape() then
                local layout = (create and Pages.editLayout or Pages.layout)(pctx.dcfg, pctx.page)
                local item = Pages.item(pctx.dcfg, pctx.page, id)
                local shown = item and { width = item._home_w, height = item._home_fixed or false }
                if not layout.sizes then return shown end
                if create and not layout.sizes[id] then layout.sizes[id] = shown end
                return layout.sizes[id] or shown
            end
            if type(pctx.dcfg.modules) ~= "table" then pctx.dcfg.modules = {} end
            local modules = pctx.dcfg.modules
            if type(modules[id]) ~= "table" and create then modules[id] = {} end
            return modules[id]
        end
    end

    -- Nil when the widget only lays out at full width.
    function pctx.build_width_item(id)
        local comp = sized_by_menu and Registry.get(id)
        if not comp then return nil end
        local widths = Registry.widths(comp)
        if #widths < 2 then return nil end
        local mcfg = size_cfg(id)
        local options = {}
        for i = #widths, 1, -1 do options[#options + 1] = { widths[i], Editor.widthLabel(widths[i]) } end
        return {
            text_func = function()
                return T(_("Width: %1"), Editor.widthLabel(Registry.itemWidth(comp, mcfg())))
            end,
            help_text = _("Narrower widgets sit side by side when they fit in a row. Set in landscape, it applies to landscape only."),
            sub_item_table = Items.radios{
                cfg = mcfg, key = "width", options = options, default = 6, on_change = reinit_refresh,
            },
        }
    end

    -- Automatic grows the widget to fill the page; a number of steps keeps it that tall.
    function pctx.build_height_item(id)
        local comp = sized_by_menu and Registry.get(id)
        if not comp then return nil end
        local mcfg = size_cfg(id)
        local options = { { false, _("Automatic") } }
        for _i, units in ipairs(Registry.heights(comp)) do options[#options + 1] = { units, tostring(units) } end
        return {
            text_func = function()
                local units = Registry.itemHeight(comp, mcfg())
                return T(_("Height: %1"), units and tostring(units) or _("Automatic"))
            end,
            help_text = _("Automatic grows the widget to fill the page. A number keeps it that many steps tall. Set in landscape, it applies to landscape only."),
            sub_item_table = Items.radios{
                cfg = mcfg, key = "height", options = options, default = false, on_change = reinit_refresh,
            },
        }
    end

    -- A page's spacing in dp, stored once set (rows.spacing); hold resets it to Home's default.
    local SPACING = {
        margin = { _("Margin"), 8, 32 },
        gap = { _("Gap"), 8, 32 },
        padding = { _("Padding"), 8, 16 },
    }
    local function spacing_item(page_rows, key, enabled_func)
        local label, default, max = unpack(SPACING[key])
        local function value()
            local spacing = page_rows().spacing
            return type(spacing) == "table" and tonumber(spacing[key]) or nil
        end
        local function set(dp, touchmenu_instance)
            local rows = page_rows()
            if type(rows.spacing) ~= "table" then rows.spacing = {} end
            rows.spacing[key] = dp
            if next(rows.spacing) == nil then rows.spacing = nil end
            reinit_refresh(touchmenu_instance)
        end
        return {
            text_func = function()
                local dp = value()
                return T(_("%1: %2"), label, dp and tostring(dp) or _("Default"))
            end,
            enabled_func = enabled_func,
            keep_menu_open = true,
            callback = function(touchmenu_instance)
                require("modules/settings/utils").show_value_picker(label, value() or default, function(dp)
                    set(math.floor(math.max(0, math.min(max, dp)) + 0.5), touchmenu_instance)
                end, 0, max)
            end,
            hold_callback = function(touchmenu_instance) set(nil, touchmenu_instance) end,
        }
    end

    -- Margin around a page and the gap between its widgets.
    ---@param page_rows fun(): table the page's rows, which hold its `spacing`
    ---@return table item
    function pctx.build_spacing_item(page_rows)
        return {
            text = _("Spacing"),
            help_text = _("Space around the page and between its widgets. Hold a value to reset it."),
            sub_item_table = { spacing_item(page_rows, "margin"), spacing_item(page_rows, "gap") },
        }
    end

    -- The box around every widget of a page: a border, a background colour and the padding inside.
    ---@param page_rows fun(): table the page's rows, which hold its `box`
    ---@return table item
    function pctx.build_box_item(page_rows)
        local function box(create)
            local rows = page_rows()
            if type(rows.box) ~= "table" and create then rows.box = {} end
            return type(rows.box) == "table" and rows.box or nil
        end
        local function current_color()
            local cfg = box()
            return cfg and cfg.color
        end
        local function opacity()
            local cfg = box()
            return math.floor(math.max(0, math.min(100, cfg and tonumber(cfg.opacity) or 100)) + 0.5)
        end
        local function has_color()
            local color = current_color()
            return color ~= nil and color ~= "none"
        end
        local function is_custom(color) return type(color) == "string" and color:sub(1, 1) == "#" end
        -- Colours only on colour screens, unless one is already chosen.
        local Accent = require("common/ui/accent")
        local colour_screen = Accent.isSupported()
        local options = { { "none", _("None") }, { "mixed", _("Mixed") } }
        local labels = { mixed = _("Mixed") }
        for _i, entry in ipairs(ZenCard.PALETTE) do
            labels[entry.key] = entry.label
            if colour_screen or not entry.color or current_color() == entry.key then
                options[#options + 1] = { entry.key, entry.label }
            end
        end
        local color_items = Items.radios{
            cfg = box, key = "color", options = options, default = "none", on_change = reinit_refresh,
        }
        color_items[#color_items + 1] = {
            text_func = function()
                local color = current_color()
                return is_custom(color) and T(_("Custom: %1"), color) or _("Custom…")
            end,
            show_func = function() return colour_screen or is_custom(current_color()) end,
            checked_func = function() return is_custom(current_color()) end,
            keep_menu_open = true,
            callback = function(touchmenu_instance)
                local color = current_color()
                require("ui/uimanager"):show(require("common/ui/color_wheel_widget"):new{
                    title_text = _("Box background"),
                    hex = is_custom(color) and color or "#CCD8F4",
                    opacity = opacity(),
                    callback = function(hex, value)
                        local cfg = box(true)
                        cfg.color, cfg.opacity = hex, value
                        reinit_refresh(touchmenu_instance)
                    end,
                })
            end,
        }
        local border_options = { { false, _("None") }, { true, _("Black") }, { "darker", _("Darker color") } }
        local border_labels = {}
        for _i, option in ipairs(border_options) do border_labels[option[1]] = option[2] end
        return {
            text = _("Box"),
            help_text = _("A rounded box around each widget on this page. Mixed gives each box its own color. Lower opacity lets the wallpaper show through."),
            sub_item_table = {
                {
                    text_func = function()
                        local cfg = box()
                        return T(_("Border: %1"), border_labels[cfg and cfg.border or false] or _("None"))
                    end,
                    sub_item_table = Items.radios{
                        cfg = box, key = "border", options = border_options, default = false, on_change = reinit_refresh,
                    },
                },
                {
                    text_func = function()
                        local color = current_color()
                        return T(_("Background: %1"), is_custom(color) and _("Custom")
                            or labels[color] or _("None"))
                    end,
                    sub_item_table = color_items,
                },
                {
                    text_func = function() return string.format("%s: %d%%", _("Opacity"), opacity()) end,
                    enabled_func = has_color,
                    keep_menu_open = true,
                    callback = function(touchmenu_instance)
                        require("modules/settings/utils").show_value_picker(_("Box") .. " - " .. _("Opacity"),
                            opacity(), function(value)
                                box(true).opacity = math.floor(math.max(0, math.min(100, value)) + 0.5)
                                reinit_refresh(touchmenu_instance)
                            end, 0, 100)
                    end,
                },
                spacing_item(page_rows, "padding", function() return ZenCard.active(box()) ~= nil end),
            },
        }
    end
end
