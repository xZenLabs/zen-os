-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- The Controls panel: status row, action buttons and light sliders, with refs for tap handling.
return function(ctx)
    local Blitbuffer = require("ffi/blitbuffer")
    local CenterContainer = require("ui/widget/container/centercontainer")
    local Device = require("device")
    local Font = require("ui/font")
    local Scale = require("common/ui/scale")
    local FrameContainer = require("ui/widget/container/framecontainer")
    local Geom = require("ui/geometry")
    local HorizontalGroup = require("ui/widget/horizontalgroup")
    local IconWidget = require("ui/widget/iconwidget")
    local TextWidget = require("ui/widget/textwidget")
    local UIManager = require("ui/uimanager")
    local library_font = require("common/ui/fonts/library_font")
    local VerticalGroup = require("ui/widget/verticalgroup")
    local VerticalSpan = require("ui/widget/verticalspan")
    local icon_utils = require("common/ui/icons/icon_utils")
    local SharedState = require("common/core/shared_state")
    local ButtonLabelWidth = require("modules/interface/touch_menu/button_label_width")
    local ButtonFeedback = require("common/ui/button_feedback")
    local Accent = require("common/ui/accent")
    local Bluetooth = require("modules/interface/bluetooth/bluetooth")
    local PluginActions = require("common/core/plugin_actions")
    local Screen = Device.screen
    local zen_plugin, config, _icons_dir, button_defs = ctx.plugin, ctx.config, ctx.icons_dir, ctx.button_defs
    local install_custom_button_defs = ctx.install_custom_button_defs

    local function get_shared(key)
        return SharedState.get(zen_plugin, key)
    end

    local function is_qs_hold_required()
        local features = zen_plugin.config and zen_plugin.config.features
        if not (type(features) == "table" and features.lockdown_mode == true) then return false end
        local lc = zen_plugin.config.lockdown
        return type(lc) == "table" and lc.require_hold_in_qs == true
    end

    local function createQuickSettingsPanel(touch_menu)
        local panel_width = touch_menu.item_width
        local padding = Screen:scaleBySize(10)
        local inner_width = panel_width - padding * 2
        local powerd = Device:getPowerDevice()

        local refs = {
            buttons = {},
            sliders = {},
            toggles = {},
            require_hold = is_qs_hold_required,
        }

        -- Top row: action buttons.

        install_custom_button_defs()

        -- Sync Bluetooth once per menu; rebuilds then use the cached state.
        if not touch_menu._zen_bt_synced then
            touch_menu._zen_bt_synced = true
            if config.show_buttons.bluetooth and not Bluetooth.isChanging() then Bluetooth.getState() end
        end

        local visible_buttons, plugin_ids = {}, {}
        local hide_reader_actions = touch_menu.item_table
            and touch_menu.item_table._zen_quick_settings_library == true
        for _i, id in ipairs(config.button_order) do
            local def = config.show_buttons[id] and (button_defs[id] or PluginActions.def(id, "controls"))
            if config.show_buttons[id] and PluginActions.isAction(id) then plugin_ids[#plugin_ids + 1] = id end
            if def then
                local reader_action = (config.reader_actions or {})[id]
                if reader_action == nil then reader_action = def.reader_action end
                if (not hide_reader_actions or not reader_action)
                        and (not def.visible_func or def.visible_func()) then
                    table.insert(visible_buttons, { id = id, def = def })
                end
            end
        end

        local num_buttons = #visible_buttons
        local action_btn_size = Screen:scaleBySize(64)
        local action_cell_width = ButtonLabelWidth.equalCellWidth(inner_width, num_buttons)
        local icon_size = math.floor(action_btn_size * 0.5)
        local label_size = Font.sizemap and Font.sizemap["xx_smallinfofont"] or 18
        local label_font = library_font.getFace(label_size)
        local label_side_padding = Screen:scaleBySize(ButtonLabelWidth.SIDE_PADDING)

        local normal_border = Screen:scaleBySize(2)

        local function makeActionButton(icon_name, label_text, active, disabled, dimmed)
            local icon_path = type(icon_name) == "string" and icon_name:sub(1, 1) == "/"
                and icon_name or (_icons_dir and icon_utils.resolveIcon(_icons_dir, icon_name))
            local rendered_icon_size = math.floor(
                icon_size * icon_utils.iconOpticalScale(icon_name, icon_path) + 0.5)
            local icon = IconWidget:new{
                file   = icon_path or nil,
                icon   = icon_path and nil or icon_name,
                width  = rendered_icon_size,
                height = rendered_icon_size,
                alpha  = true,
            }
            local border = normal_border
            local bg = disabled and Blitbuffer.COLOR_LIGHT_GRAY
                or dimmed and Blitbuffer.COLOR_GRAY
                or Blitbuffer.COLOR_WHITE
            local circle = FrameContainer:new{
                width      = action_btn_size,
                height     = action_btn_size,
                radius     = math.floor(action_btn_size / 2),
                bordersize = border,
                background = bg,
                padding    = 0,
                CenterContainer:new{
                    dimen = Geom:new{
                        w = action_btn_size - border * 2,
                        h = action_btn_size - border * 2,
                    },
                    icon,
                },
            }
            Accent.styleButton(circle, icon, active)
            circle.onFocus = function(self)
                self.invert = true
                if self.dimen then
                    UIManager:setDirty(nil, "ui", self.dimen)
                end
                return true
            end
            circle.onUnfocus = function(self)
                self.invert = false
                if self.dimen then
                    UIManager:setDirty(nil, "ui", self.dimen)
                end
                return true
            end
            local group = VerticalGroup:new{
                align = "center",
                circle,
            }
            if config.show_labels ~= false then
                local label_max_width = ButtonLabelWidth.maxWidth(action_cell_width, label_side_padding)
                group[#group + 1] = VerticalSpan:new{ width = Screen:scaleBySize(2) }
                group[#group + 1] = TextWidget:new{
                    text = label_text,
                    face = label_font,
                    max_width = label_max_width,
                }
            end
            return group, circle
        end

        local top_row = HorizontalGroup:new{ align = "center" }
        refs.button_layout_row = {}

        if num_buttons > 0 then
            for _i, entry in ipairs(visible_buttons) do
                local def = entry.def
                local label_text = def.label
                if def.label_func then
                    label_text = def.label_func()
                end
                local active   = def.active_func   and def.active_func()   or false
                local disabled = def.disabled_func and def.disabled_func() or false
                local dimmed   = def.dim_func      and def.dim_func()      or false
                -- Disabled takes priority: don't show active styling on a greyed-out button.
                local btn_widget, btn_circle = makeActionButton(
                    PluginActions.isAction(entry.id) and config[entry.id .. "_icon"] or def.icon, label_text, active and not disabled and not dimmed, disabled, dimmed
                )

                table.insert(refs.buttons, {
                    id = entry.id,
                    widget = btn_circle,
                    callback = not disabled and function()
                        ButtonFeedback.flash(btn_circle.dimen, btn_circle.radius)
                        def.callback(touch_menu)
                    end or nil,
                    hold_callback = def.hold_callback and function()
                        def.hold_callback(touch_menu)
                    end or nil,
                })
                table.insert(refs.button_layout_row, btn_circle)

                table.insert(top_row, CenterContainer:new{
                    dimen = Geom:new{ w = action_cell_width, h = btn_widget:getSize().h },
                    btn_widget,
                })
            end
        end

        -- Frontlight / warmth controls.

        local medium_size     = Font.sizemap and Font.sizemap["ffont"] or 24
        local medium_font     = library_font.getFace(medium_size)
        local small_btn_size  = Scale.font(14)
        local small_btn_width = Screen:scaleBySize(56)
        local slider_gap      = Screen:scaleBySize(4)
        local slider_width    = inner_width - 2 * small_btn_width - 2 * slider_gap

        local has_frontlight = Device:hasFrontlight()
        local has_warmth = Device:hasNaturalLight()
        local use_unified = has_frontlight and has_warmth
            and config.unified_light_slider ~= false
        local status_bar = zen_plugin.config.status_bar
        local status_frontlight = false
        for _i, side in ipairs({ "left_order", "center_order", "right_order" }) do
            for _j, key in ipairs(type(status_bar) == "table" and type(status_bar[side]) == "table"
                    and status_bar[side] or {}) do
                if key == "frontlight" then status_frontlight = true end
            end
        end
        local slider_opts = {
            inner_width     = inner_width,
            slider_width    = slider_width,
            small_btn_width = small_btn_width,
            slider_gap      = slider_gap,
            medium_font     = medium_font,
            small_btn_size  = small_btn_size,
            powerd          = powerd,
            refs            = refs,
            show_frontlight = has_frontlight and (use_unified or config.show_frontlight),
            show_warmth     = has_warmth and (use_unified or config.show_warmth),
            unified         = use_unified,
            status_frontlight = status_frontlight,
        }

        -- Slider builders load on first panel build, not at boot.
        local light_group
        if slider_opts.show_frontlight then
            light_group = require("modules/interface/quick_settings/brightness_slider")(touch_menu, slider_opts)
        end
        local warmth_group
        if slider_opts.show_warmth and (not slider_opts.show_frontlight or not use_unified) then
            warmth_group = require("modules/interface/quick_settings/warmth_slider")(touch_menu, slider_opts)
        end

        -- Status bar row (reuses the status_bar component when that feature is on).

        local buildStatusRow = get_shared("buildStatusRow")
        local function build_status_row()
            return type(buildStatusRow) == "function" and buildStatusRow(panel_width, {
                padding   = Screen:scaleBySize(6),
                font_name = "x_smallinfofont",
            })
        end
        local status_row = build_status_row()

        local panel = VerticalGroup:new{
            align = "center",
            VerticalSpan:new{ width = Screen:scaleBySize(8) },
        }

        if status_row then
            table.insert(panel, status_row)
            refs.status_row = { parent = panel, index = #panel, build = build_status_row }
            table.insert(panel, VerticalSpan:new{ width = Screen:scaleBySize(8) })
        end

        if num_buttons > 0 then
            table.insert(panel, CenterContainer:new{
                dimen = Geom:new{ w = panel_width, h = top_row:getSize().h },
                top_row,
            })
            table.insert(panel, VerticalSpan:new{ width = Screen:scaleBySize(8) })
        end

        if light_group then
            table.insert(panel, light_group)
        end
        if warmth_group then
            table.insert(panel, warmth_group)
        end
        table.insert(panel, VerticalSpan:new{ width = Screen:scaleBySize(8) })

        touch_menu._zen_panel_refs = refs
        PluginActions.menuDrawn("controls", touch_menu, plugin_ids)

        return panel
    end

    return createQuickSettingsPanel
end
