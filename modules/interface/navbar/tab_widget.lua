-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- One tab: its icon, tinted or not, and its label at a size every tab shares.
return function(ctx)
    local Blitbuffer = require("ffi/blitbuffer")
    local Geom = require("ui/geometry")
    local HorizontalSpan = require("ui/widget/horizontalspan")
    local IconWidget = require("ui/widget/iconwidget")
    local TextWidget = require("ui/widget/textwidget")
    local ColorTextWidget = require("common/ui/color_text_widget")
    local VerticalGroup = require("ui/widget/verticalgroup")
    local VerticalSpan = require("ui/widget/verticalspan")
    local library_font = require("common/ui/fonts/library_font")
    local icon_utils = require("common/ui/icons/icon_utils")
    local Screen = require("device").screen
    local _icons_dir, config_default = ctx._icons_dir, ctx.config_default
    local underline_thickness, zen_plugin = ctx.underline_thickness, ctx.zen_plugin

    local ok_disp_ct, Dispatcher_ct = pcall(require, "dispatcher")

    -- Colored icon: build a mask from the icon, then color-blit through it.

    local ColorIconWidget = IconWidget:extend{
        _tint_color = nil,
    }

    function ColorIconWidget:paintTo(bb, x, y)
        if not self._tint_color then
            IconWidget.paintTo(self, bb, x, y)
            return
        end

        if self.hide then return end
        local size = self:getSize()
        if not self.dimen then
            self.dimen = Geom:new{ x = x, y = y, w = size.w, h = size.h }
        else
            self.dimen.x = x
            self.dimen.y = y
        end
        if not self._tint_mask
                or self._tint_mask:getWidth() ~= size.w
                or self._tint_mask:getHeight() ~= size.h then
            if self._tint_mask then
                self._tint_mask:free()
            end
            self._tint_mask = Blitbuffer.new(size.w, size.h, Blitbuffer.TYPE_BB8)
        end
        local mask = self._tint_mask
        mask:fill(Blitbuffer.COLOR_WHITE)

        local bbtype = self._bb:getType()
        if self.alpha == true
                and (bbtype == Blitbuffer.TYPE_BB8A or bbtype == Blitbuffer.TYPE_BBRGB32) then
            if self._is_straight_alpha then
                mask:alphablitFrom(self._bb, 0, 0, self._offset_x, self._offset_y, size.w, size.h)
            else
                mask:pmulalphablitFrom(self._bb, 0, 0, self._offset_x, self._offset_y, size.w, size.h)
            end
        else
            mask:blitFrom(self._bb, 0, 0, self._offset_x, self._offset_y, size.w, size.h)
        end
        mask:invertRect(0, 0, size.w, size.h)
        local color = Screen.night_mode and self._tint_color:invert() or self._tint_color
        bb:colorblitFromRGB32(mask, x, y, 0, 0, size.w, size.h, color)
    end

    function ColorIconWidget:free()
        if self._tint_mask then
            self._tint_mask:free()
            self._tint_mask = nil
        end
        return IconWidget.free(self)
    end

    -- Build a single tab (visual only).

    ctx.navbar_font_size_steps = {20, 18, 16, 14}

    local function buildFontSizeSteps(base_size)
        local steps = {}
        for i = 0, 3 do
            local size = math.max(8, base_size - i * 2)
            if steps[#steps] ~= size then
                steps[#steps + 1] = size
            end
        end
        return steps
    end

    -- Returns the largest size from navbar_font_size_steps where every label fits within max_w.
    local function getSharedFontSize(labels, max_w)
        for _i, size in ipairs(ctx.navbar_font_size_steps) do
            local face = library_font.getFace(size)
            local all_fit = true
            for _j, text in ipairs(labels) do
                local probe = TextWidget:new{ text = text, face = face }
                local fits = probe:getSize().w <= max_w
                probe:free()
                if not fits then all_fit = false; break end
            end
            if all_fit then return size end
        end
        return ctx.navbar_font_size_steps[#ctx.navbar_font_size_steps]
    end

    local function createTabWidget(tab, label_max_w, is_active, font_size, is_focused)
        local Accent = require("common/ui/accent")
        local styled = is_active and tab.dim ~= true
        local filled = styled and ctx.config.active_tab_filled == true
        local outlined = styled and ctx.config.active_tab_outlined == true and not filled
        local use_color = styled and not outlined and ctx.config.active_tab_underline and Screen:isColorScreen()
        local active_color
        local fill_color
        local fill_solid -- accent fill already carries its own opacity
        if filled then
            local c = ctx.config.filled_outline_color
            active_color = Blitbuffer.ColorRGB32(c[1], c[2], c[3], 0xFF)
            c, fill_solid = Accent.navbarColor(zen_plugin.config, "filled_background_color",
                config_default.filled_background_color)
            fill_color = Blitbuffer.ColorRGB32(c[1], c[2], c[3], 0xFF)
        elseif outlined then
            local c = Accent.navbarColor(zen_plugin.config, "outlined_color", config_default.outlined_color)
            fill_color = Blitbuffer.ColorRGB32(c[1], c[2], c[3], 0xFF)
        elseif use_color then
            local c = Accent.navbarColor(zen_plugin.config, "active_tab_color", config_default.active_tab_color)
            if c and type(c) == "table" then
                active_color = Blitbuffer.ColorRGB32(c[1], c[2], c[3], 0xFF)
            end
        end

        local show_icon = ctx.config.show_icons ~= false
        local show_label = ctx.config.show_labels == true or not show_icon

        local icon
        if show_icon then
            local icon_path = tab.icon:sub(1, 1) == "/" and tab.icon
                or icon_utils.resolveIcon(_icons_dir, tab.icon)
            if filled then
                icon = ColorIconWidget:new{
                    icon   = icon_path and nil or tab.icon,
                    file   = icon_path or nil,
                    width  = ctx.navbar_icon_size,
                    height = ctx.navbar_icon_size,
                    alpha  = true,
                    _tint_color = active_color,
                }
            else
                icon = IconWidget:new{
                    icon   = icon_path and nil or tab.icon,
                    file   = icon_path or nil,
                    width  = ctx.navbar_icon_size,
                    height = ctx.navbar_icon_size,
                    alpha  = true,
                    dim = tab.dim == true,
                }
            end
        end

        local label_size = font_size or ctx.navbar_font_size_steps[1]
        local label_face = library_font.getFace(label_size)
        local label
        local label_color = active_color or outlined and not show_icon and fill_color
        if not filled and label_color and label_color == Blitbuffer.COLOR_BLACK then label_color = nil end
        if label_color then
            label = ColorTextWidget:new{
                text = tab.label,
                face = label_face,
                max_width = label_max_w,
                fgcolor = label_color,
            }
        else
            label = TextWidget:new{
                text = tab.label,
                face = label_face,
                max_width = label_max_w,
                fgcolor = tab.dim == true and Blitbuffer.COLOR_DARK_GRAY or Blitbuffer.COLOR_BLACK,
            }
        end

        local show_underline = styled and ctx.config.active_tab_underline and not filled and not outlined
        -- Home's tab shows a dot per Home page in the underline's place, read at paint so it follows them.
        local home_dots = is_active and tab.id == "home"
        local underline
        if show_underline or home_dots then
            local underline_color
            if show_underline then
                underline_color = Blitbuffer.COLOR_BLACK
                local c = Accent.navbarColor(zen_plugin.config, "active_tab_color", config_default.active_tab_color)
                if c and type(c) == "table" then
                    underline_color = Blitbuffer.ColorRGB32(c[1], c[2], c[3], 0xFF)
                end
            end
            local Widget = require("ui/widget/widget")
            local color_line = Widget:new{
                dimen = Geom:new{ w = show_label and label:getSize().w or icon:getSize().w, h = underline_thickness },
            }
            function color_line:paintTo(bb, x, y)
                if home_dots then
                    local home = ctx.get_shared("home")
                    local page, pages = 1, 1
                    if home and home.pages then page, pages = home.pages() end
                    if pages > 1 then -- taller than the slot: pushed away from the icon into the tab's padding
                        local gap = Screen:scaleBySize(3)
                        return require("common/ui/zen_pager").paint(bb, x,
                            y + (ctx.config.underline_above and -gap or gap), self.dimen.w, self.dimen.h,
                            page, pages, "dots", nil, Screen:scaleBySize(5))
                    end
                end
                if not underline_color then return end
                local color = Screen.night_mode and underline_color ~= Blitbuffer.COLOR_BLACK
                    and underline_color:invert() or underline_color
                bb:paintRectRGB32(x, y, self.dimen.w, self.dimen.h, color)
            end
            underline = color_line
        else
            underline = VerticalSpan:new{ width = underline_thickness }
        end

        local icon_label_children = { align = "center" }
        if ctx.config.underline_above then
            table.insert(icon_label_children, underline)
        end
        if show_icon and icon then
            table.insert(icon_label_children, icon)
        end
        if show_label then
            table.insert(icon_label_children, label)
        end
        if not ctx.config.underline_above then
            table.insert(icon_label_children, underline)
        end
        if show_label and (ctx.config.active_tab_filled or ctx.config.active_tab_outlined) then
            table.insert(icon_label_children, HorizontalSpan:new{ width = label_max_w })
        end

        local icon_label_group = VerticalGroup:new(icon_label_children)
        if ctx.config.active_tab_filled or ctx.config.active_tab_outlined then
            local h_pad = math.floor(ctx.navbar_icon_size / (show_label and 5 or 3) + 0.5)
            local v_pad = math.floor(ctx.navbar_icon_size / (show_label and 8 or 4) + 0.5)
            icon_label_group = require("ui/widget/container/framecontainer"):new{
                background = filled and fill_color or nil,
                bordersize = 0,
                padding = 0,
                margin = 0,
                padding_left = h_pad,
                padding_right = h_pad,
                padding_top = v_pad,
                padding_bottom = v_pad,
                radius = math.floor((ctx.navbar_icon_size + v_pad * 2) / 4 + 0.5),
                icon_label_group,
            }
            local opacity = math.max(0, math.min(100,
                tonumber(ctx.config.filled_background_opacity) or 60))
            if fill_solid then opacity = 100 end
            if filled or outlined then
                local paint = icon_label_group.paintTo
                local color = fill_color
                if filled and opacity < 100 then
                    color = color:getColorRGB32()
                    color.alpha = math.floor(opacity * 255 / 100 + 0.5)
                end
                function icon_label_group:paintTo(bb, x, y)
                    local background = Screen.night_mode and (filled or color ~= Blitbuffer.COLOR_BLACK)
                        and color:invert() or color
                    if outlined then
                        local size = self:getSize()
                        require("common/ui/raw_paint").run(bb, bb.paintBorderRGB32, bb, x, y, size.w, size.h,
                            Screen:scaleBySize(2), background, self.radius)
                    elseif opacity > 0 and opacity < 100 then
                        local size = self:getSize()
                        -- Cached per size/night mode; color is fixed per widget.
                        local fill = self._zen_fill
                        if not fill or fill:getWidth() ~= size.w or fill:getHeight() ~= size.h
                                or self._zen_fill_night ~= Screen.night_mode then
                            if fill then fill:free() end
                            fill = Blitbuffer.new(size.w, size.h, Blitbuffer.TYPE_BBRGB32)
                            fill:paintRectRGB32(0, 0, size.w, size.h, Blitbuffer.ColorRGB32(0, 0, 0, 0))
                            fill:paintRoundedRectRGB32(0, 0, size.w, size.h, background, self.radius)
                            self._zen_fill, self._zen_fill_night = fill, Screen.night_mode
                        end
                        bb:alphablitFrom(fill, x, y, 0, 0, size.w, size.h)
                    end
                    self.background = filled and opacity == 100 and background or nil
                    paint(self, bb, x, y)
                    self.background = filled and fill_color or nil
                end
                if filled and opacity > 0 and opacity < 100 then
                    local free = icon_label_group.free
                    function icon_label_group:free(...)
                        if self._zen_fill then
                            self._zen_fill:free()
                            self._zen_fill = nil
                        end
                        return free(self, ...)
                    end
                end
            end
        end

        local v_pad = show_label and ctx.navbar_v_padding or ctx.navbar_v_padding * 2

        local children = {
            align = "center",
            VerticalSpan:new{ width = v_pad },
            icon_label_group,
            VerticalSpan:new{ width = v_pad },
        }

        local widget = VerticalGroup:new(children)
        if is_focused then
            local FrameContainer = require("ui/widget/container/framecontainer")
            return FrameContainer:new{
                background = Blitbuffer.COLOR_LIGHT_GRAY,
                bordersize = 0,
                padding = 0,
                margin = 0,
                widget,
            }
        end
        return widget
    end

    ctx.ok_disp_ct, ctx.Dispatcher_ct, ctx.buildFontSizeSteps = ok_disp_ct, Dispatcher_ct, buildFontSizeSteps
    ctx.getSharedFontSize, ctx.createTabWidget = getSharedFontSize, createTabWidget
end
