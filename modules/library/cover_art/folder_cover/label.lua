-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Folder cover part: the folder name label over a cover.
---@param ctx table
return function(ctx)
    local CoverUtils = require("common/books/cover_utils")
    local M = ctx.M
    local label_strip_cache = {}
    local LABEL_FIT_CACHE_MAX = 256
    local label_fit_cache, label_fit_count = {}, 0
    local label_ui
    local cached_label_strip

    local function get_config(config)
        if type(config) == "table" then return config end
        return require("config/manager").get() or {}
    end

    local function get_label_ui()
        if label_ui then return label_ui end
        local BlitbufferUI = require("ffi/blitbuffer")
        local CenterContainer = require("ui/widget/container/centercontainer")
        local WidgetContainer = require("ui/widget/container/widgetcontainer")
        local LabelStrip = WidgetContainer:extend{}

        function LabelStrip:paintTo(bb, x, y)
            local config = get_config(self.config)
            local features = type(config.features) == "table" and config.features or {}
            local folder = type(config.browser_folder_cover) == "table"
                and config.browser_folder_cover or {}
            local label_max_radius = math.floor(
                (math.min(self.dimen.w, self.dimen.h) - 1) / 2)
            local radius = features.browser_cover_rounded_corners == true
                and folder.name_centered ~= true
                and math.min(self.ui.Screen:scaleBySize(8), self.max_radius,
                    label_max_radius) or 0
            local opaque = folder.name_opaque == true
            if self._zen_strip_radius ~= radius or self._zen_strip_opaque ~= opaque then
                self.strip, self._zen_strip_radius, self.alpha = cached_label_strip(
                    self.ui, self.dimen.w, self.dimen.h, radius, opaque)
                self._zen_strip_opaque = opaque
                self.radius = self._zen_strip_radius
            end
            bb:colorblitFromRGB32(self.strip.background_mask, x, y, 0, 0,
                self.dimen.w, self.dimen.h, BlitbufferUI.COLOR_WHITE)
            bb:colorblitFromRGB32(self.strip.border_mask, x, y, 0, 0,
                self.dimen.w, self.dimen.h, BlitbufferUI.COLOR_BLACK)
        end

        label_ui = {
            BD = require("ui/bidi"),
            Blitbuffer = BlitbufferUI,
            BottomContainer = require("ui/widget/container/bottomcontainer"),
            CenterContainer = CenterContainer,
            Geom = require("ui/geometry"),
            OverlapGroup = require("ui/widget/overlapgroup"),
            Screen = require("device").screen,
            TextBoxWidget = require("ui/widget/textboxwidget"),
            TextWidget = require("ui/widget/textwidget"),
            LabelStrip = LabelStrip,
            library_font = require("common/ui/fonts/library_font"),
        }
        return label_ui
    end

    cached_label_strip = function(ui, width, height, radius, opaque)
        radius = math.max(0, math.min(radius,
            math.floor((math.min(width, height) - 1) / 2)))
        local alpha = opaque and 0xFF or math.floor(0.75 * 0xFF + 0.5)
        local key = table.concat({ width, height, radius, alpha }, ":")
        if label_strip_cache[key] then return label_strip_cache[key], radius, alpha end

        local BlitbufferUI = ui.Blitbuffer
        local background_mask = BlitbufferUI.new(width, height, BlitbufferUI.TYPE_BB8)
        local border_mask = BlitbufferUI.new(width, height, BlitbufferUI.TYPE_BB8)
        local background = BlitbufferUI.Color8(alpha)
        local border = math.max(1, math.min(CoverUtils.BORDER_SIZE,
            math.floor(math.min(width, height) / 2)))
        background_mask:fill(BlitbufferUI.COLOR_BLACK)
        border_mask:fill(BlitbufferUI.COLOR_BLACK)
        background_mask:paintRect(0, 0, width, height, background)

        if radius >= 2 then
            local inner_radius = math.max(0, radius - border)
            for row = 0, radius - 1 do
                local y = height - radius + row
                for column = 0, radius - 1 do
                    local dx = radius - column - 0.5
                    local dy = row + 0.5
                    local distance = math.sqrt(dx * dx + dy * dy)
                    if distance > radius then
                        background_mask:paintRect(column, y, 1, 1, BlitbufferUI.COLOR_BLACK)
                        background_mask:paintRect(
                            width - 1 - column, y, 1, 1, BlitbufferUI.COLOR_BLACK)
                    elseif distance >= inner_radius then
                        border_mask:paintRect(column, y, 1, 1, BlitbufferUI.COLOR_WHITE)
                        border_mask:paintRect(
                            width - 1 - column, y, 1, 1, BlitbufferUI.COLOR_WHITE)
                    end
                end
            end
            border_mask:paintRect(0, 0, width, border, BlitbufferUI.COLOR_WHITE)
            border_mask:paintRect(0, 0, border, height - radius, BlitbufferUI.COLOR_WHITE)
            border_mask:paintRect(
                width - border, 0, border, height - radius, BlitbufferUI.COLOR_WHITE)
            border_mask:paintRect(
                radius, height - border, width - 2 * radius, border, BlitbufferUI.COLOR_WHITE)
        else
            border_mask:paintRect(0, 0, width, border, BlitbufferUI.COLOR_WHITE)
            border_mask:paintRect(0, height - border, width, border, BlitbufferUI.COLOR_WHITE)
            border_mask:paintRect(0, 0, border, height, BlitbufferUI.COLOR_WHITE)
            border_mask:paintRect(width - border, 0, border, height, BlitbufferUI.COLOR_WHITE)
        end

        local strip = { background_mask = background_mask, border_mask = border_mask }
        label_strip_cache[key] = strip
        return strip, radius, alpha
    end

    local function transparent_folder_label(ui, label)
        local original_free = label.free
        function label:paintTo(bb, x, y)
            if not self._bb then self:_updateLayout() end
            local width = self.width
            local height = self._bb:getHeight()
            if not self._zen_folder_label_mask
                    or self._zen_folder_label_mask:getWidth() ~= width
                    or self._zen_folder_label_mask:getHeight() ~= height then
                if self._zen_folder_label_mask then self._zen_folder_label_mask:free() end
                self._zen_folder_label_mask = ui.Blitbuffer.new(
                    width, height, ui.Blitbuffer.TYPE_BB8)
            end
            local mask = self._zen_folder_label_mask
            mask:fill(ui.Blitbuffer.COLOR_WHITE)
            mask:blitFrom(self._bb, 0, 0, 0, 0, width, height)
            mask:invertRect(0, 0, width, height)
            bb:colorblitFromRGB32(mask, x, y, 0, 0, width, height, self.fgcolor)
        end
        function label:free(...)
            if self._zen_folder_label_mask then
                self._zen_folder_label_mask:free()
                self._zen_folder_label_mask = nil
            end
            return original_free(self, ...)
        end
        return label
    end

    function M.overlayName(cover, options)
        options = options or {}
        local full_config = get_config(options.config)
        local config = full_config.browser_folder_cover or {}
        if config.show_folder_name == false or (tonumber(options.strip_height) or 0) > 0 then
            return cover
        end

        local ui = get_label_ui()
        local border = CoverUtils.BORDER_SIZE
        local item_width = math.max(1, tonumber(options.width) or 1)
        local content_h = math.max(1, tonumber(options.height) or 1)
        local cover_dimen = options.cover_dimen
        local cover_w = math.max(1, cover_dimen and cover_dimen.w or item_width)
        local cover_h = math.max(1, cover_dimen and cover_dimen.h or content_h)
        local features = full_config.features or {}
        local rounded = features.browser_cover_rounded_corners == true
            and config.name_centered ~= true
        local corner_radius = rounded and math.min(ui.Screen:scaleBySize(8),
            math.floor((math.min(cover_w, cover_h) - 1) / 2)) or 0
        local label_pad_h = ui.Screen:scaleBySize(5)
        local label_pad_v = 0
        local label_w = math.max(1, cover_w - 2 * border - 2 * label_pad_h)
        local label_h = math.max(1, cover_h - 2 * border)
        local text = ui.BD.directory(options.title or "")
        local max_font_size = ui.library_font.getBaseSize() + 1
        local min_font_size = ui.library_font.scaleValue(14)
        local function make_label(size, height)
            return ui.TextBoxWidget:new{
                text = text,
                face = ui.library_font.getFace(size),
                width = label_w,
                height = height,
                height_adjust = height ~= nil,
                height_overflow_show_ellipsis = height ~= nil,
                alignment = "center",
                bold = true,
                fgcolor = ui.Blitbuffer.COLOR_BLACK,
            }
        end

        -- Fitting shapes up to one probe per font size; tiles repeat it every rebuild.
        local fit_key = table.concat({ text, label_w, label_h,
            tostring(ui.library_font.getFontName and ui.library_font.getFontName()),
            max_font_size, min_font_size }, "\30")
        local fit = label_fit_cache[fit_key]
        if not fit then
            local badge_probe = ui.TextWidget:new{
                text = "0",
                face = ui.library_font.getFace(ui.library_font.scaleValue(15)),
                bold = true,
                padding = 0,
            }
            local available_h = math.max(1,
                label_h - 2 * badge_probe:getSize().h - 2 * label_pad_v)
            badge_probe:free()

            local height_probe = make_label(max_font_size)
            local two_line_h = math.min(available_h, 2 * height_probe:getLineHeight())
            height_probe:free()

            local font_size = max_font_size
            while font_size >= min_font_size do
                local probe = make_label(font_size)
                local line_count = #probe.vertical_string_list
                local line_h = probe:getLineHeight()
                probe:free()
                if line_count <= 2 and line_count * line_h <= two_line_h then break end
                font_size = font_size - 1
            end
            if font_size < min_font_size then font_size = min_font_size end
            if label_fit_count >= LABEL_FIT_CACHE_MAX then
                label_fit_cache, label_fit_count = {}, 0
            end
            fit = { font_size = font_size, two_line_h = two_line_h }
            label_fit_cache[fit_key] = fit
            label_fit_count = label_fit_count + 1
        end
        local two_line_h = fit.two_line_h
        local label = transparent_folder_label(ui, make_label(fit.font_size, two_line_h))
        local label_dimen = ui.Geom:new{
            w = label_w + 2 * (label_pad_h + CoverUtils.BORDER_SIZE),
            h = two_line_h + 2 * (label_pad_v + CoverUtils.BORDER_SIZE),
        }
        local strip, strip_radius, strip_alpha = cached_label_strip(
            ui, label_dimen.w, label_dimen.h, corner_radius, config.name_opaque == true)
        local label_widget = ui.OverlapGroup:new{
            dimen = label_dimen,
            ui.LabelStrip:new{
                dimen = label_dimen,
                strip = strip,
                config = full_config,
                max_radius = math.floor((math.min(cover_w, cover_h) - 1) / 2),
                ui = ui,
                radius = strip_radius,
                _zen_strip_radius = strip_radius,
                _zen_strip_opaque = config.name_opaque == true,
                alpha = strip_alpha,
            },
            ui.CenterContainer:new{
                dimen = label_dimen,
                label,
            },
        }
        local PositionContainer = config.name_centered == true
            and ui.CenterContainer or ui.BottomContainer
        return ui.OverlapGroup:new{
            dimen = ui.Geom:new{ w = item_width, h = content_h },
            cover,
            ui.CenterContainer:new{
                dimen = ui.Geom:new{ w = item_width, h = content_h },
                PositionContainer:new{
                    dimen = ui.Geom:new{ w = cover_w, h = cover_h },
                    label_widget,
                },
            },
        }
    end

    ctx.get_config = get_config
end
