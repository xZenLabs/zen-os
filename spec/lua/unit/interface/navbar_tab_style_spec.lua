-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Navbar: active tab fill, frame, label and colour styles.
describe("file browser navbar navigation", function()
    local ctx = require("fixtures/navbar_navigation")()

    it("uses the library face at the navbar's configured label size", function()
        local fm = ctx.make_instance()
        fm[1] = { fm.file_chooser }
        ctx.State.reinject_fm_navbar()
        local used_configured_size = false
        for _i, size in ipairs(ctx.library_font_sizes) do
            if size == 17 then used_configured_size = true end
        end
        assert.is_true(used_configured_size)
    end)

    it("fills the active tab black on monochrome screens unless a color was picked", function()
        local navbar = _G.ZEN_SPEC_PLUGIN.config.navbar
        navbar.show_icons = true
        navbar.active_tab_filled = true
        navbar.filled_background_opacity = 100
        local fm = ctx.make_instance()
        fm[1] = { fm.file_chooser }
        for _i, case in ipairs({ { nil, { 0, 0, 0, 255 } }, { { 12, 34, 56 }, { 12, 34, 56, 255 } } }) do
            navbar.filled_background_color = case[1]
            ctx.built_widgets = {}
            ctx.State.reinject_fm_navbar()
            local frame
            for _j, entry in ipairs(ctx.built_widgets) do
                if entry.widget.radius and entry.widget.background then frame = entry.widget end
            end
            assert.are.same(case[2], frame.background)
        end
    end)

    it("centers the active white icon and label in one blue frame", function()
        local navbar = _G.ZEN_SPEC_PLUGIN.config.navbar
        ctx.screen_is_color = true
        navbar.active_tab_use_accent = false
        navbar.show_icons = true
        navbar.active_tab_filled = true
        navbar.filled_background_opacity = 100
        navbar.colored = false
        local fm = ctx.make_instance()
        fm[1] = { fm.file_chooser }
        ctx.built_widgets = {}
        ctx.State.reinject_fm_navbar()
        local filled
        local frame
        local fill_count = 0
        local padded_count = 0
        for _i, entry in ipairs(ctx.built_widgets) do
            local widget = entry.widget
            if widget._tint_color then
                filled = entry
            end
            if widget.radius then
                padded_count = padded_count + 1
                assert.are.equal(7, widget.padding_left)
                assert.are.equal(7, widget.padding_right)
                assert.are.equal(4, widget.padding_top)
                assert.are.equal(4, widget.padding_bottom)
                assert.are.equal(11, widget.radius)
            end
            if widget.radius and widget.background then
                frame = widget
                fill_count = fill_count + 1
            end
            assert.is_nil(widget._background_color)
            assert.is_false(widget.background ~= nil and widget.dimen.h == 2)
        end
        assert.are.equal(1, fill_count)
        assert.is_true(padded_count > 1)
        assert.are.equal(filled.widget, frame[1][1])
        assert.are.equal("Home", frame[1][2].text)
        assert.are.same({ 255, 255, 255, 255 }, frame[1][2].fgcolor)
        assert.are.same({ 255, 255, 255, 255 }, filled.widget._tint_color)
        assert.are.same({ 0x4F, 0x6F, 0x8F, 255 }, frame.background)

        local icon = filled.widget
        local mask = package.loaded["ffi/blitbuffer"].new(34, 34)
        icon._tint_mask = mask
        icon._bb = { getType = function() return 1 end }
        icon._offset_x, icon._offset_y = 0, 0
        local drawing = {}
        filled.class.paintTo(icon, {
            colorblitFromRGB32 = function(_self, source, x, y, _ox, _oy, w, h, color)
                drawing[#drawing + 1] = { source, x, y, w, h, color }
            end,
        }, 10, 20)
        assert.are.same({
            { mask, 10, 20, 34, 34, { 255, 255, 255, 255 } },
        }, drawing)
    end)

    it("frames the active content with both icons and labels or either one alone", function()
        local navbar = _G.ZEN_SPEC_PLUGIN.config.navbar
        navbar.filled_background_opacity = 100
        local fm = ctx.make_instance()
        fm[1] = { fm.file_chooser }
        local FrameContainer = package.loaded["ui/widget/container/framecontainer"]
        FrameContainer.paintTo = function() end
        for _i, outlined in ipairs({ false, true }) do
            navbar.active_tab_filled = not outlined
            navbar.active_tab_outlined = outlined
            for _j, display in ipairs({ { true, true }, { true, false }, { false, true } }) do
                navbar.show_icons, navbar.show_labels = display[1], display[2]
                ctx.built_widgets = {}
                ctx.State.reinject_fm_navbar()
                local frame, selected_count = nil, 0
                for _k, entry in ipairs(ctx.built_widgets) do
                    local widget = entry.widget
                    if widget.radius and widget.paintTo ~= FrameContainer.paintTo then
                        frame = widget
                        selected_count = selected_count + 1
                    end
                end
                assert.are.equal(1, selected_count)
                local content = frame[1]
                local label_index = display[1] and 2 or 1
                if display[1] then
                    assert.are.equal(34, content[1].width)
                    assert.is_nil(content[1].radius)
                end
                if display[2] then
                    local label = content[label_index]
                    assert.are.equal("Home", label.text)
                    assert.is_true(label.max_width + frame.padding_left + frame.padding_right <= 780 / 7)
                else
                    assert.is_nil(content[label_index].text)
                end
            end
        end
    end)

    it("keeps filled and outlined frames equal, wide with labels and compact without them", function()
        local navbar = _G.ZEN_SPEC_PLUGIN.config.navbar
        navbar.tab_order = { "home", "books" }
        navbar.home_label = "H"
        navbar.books_label = string.rep("Long label ", 8)
        navbar.show_icons = true
        navbar.filled_background_opacity = 100
        local fm = ctx.make_instance()
        fm[1] = { fm.file_chooser }
        local bidi = package.loaded["ui/bidi"]
        local ui_size = package.loaded["ui/size"]
        ZenSpec.replace("ui/bidi", { mirroredUILayout = function() return false end })
        ZenSpec.replace("ui/size", { border = { window = 0 }, padding = { default = 0 } })
        for _i, name in ipairs({
            "ui/widget/verticalgroup", "ui/widget/horizontalspan", "ui/widget/verticalspan",
            "ui/widget/container/framecontainer",
        }) do
            local mock = package.loaded[name]
            ZenSpec.unload(name)
            local get_size = require(name).getSize
            ZenSpec.replace(name, mock)
            local new = mock.new
            mock.new = function(self, values)
                values.getSize = get_size
                return new(self, values)
            end
        end
        ZenSpec.replace("ui/bidi", bidi)
        ZenSpec.replace("ui/size", ui_size)
        local TextWidget = package.loaded["ui/widget/textwidget"]
        local new_text = TextWidget.new
        TextWidget.new = function(self, values)
            values.width = math.min(#(values.text or "") * 8, values.max_width or math.huge)
            return new_text(self, values)
        end
        for _i, show_labels in ipairs({ true, false }) do
            navbar.show_labels = show_labels
            local expected_size
            for _j, outlined in ipairs({ false, true }) do
                navbar.active_tab_filled = not outlined
                navbar.active_tab_outlined = outlined
                ctx.built_widgets = {}
                ctx.State.reinject_fm_navbar()
                local frames = {}
                for _k, entry in ipairs(ctx.built_widgets) do
                    if entry.widget.radius then frames[#frames + 1] = entry.widget end
                end
                assert.are.equal(2, #frames)
                for _k, frame in ipairs(frames) do
                    local size = frame:getSize()
                    expected_size = expected_size or { w = size.w, h = size.h }
                    assert.are.same(expected_size, { w = size.w, h = size.h })
                    if show_labels then
                        assert.is_true(size.w > (780 / 2) * 0.9)
                        assert.is_true(size.w <= 780 / 2)
                    else
                        local icon_size = frame[1][1]:getSize()
                        assert.is_true(size.w >= icon_size.w * 1.5)
                        assert.is_true(size.h >= icon_size.h * 1.5)
                        assert.is_true(size.w >= size.h)
                        assert.is_true(size.w < size.h * 1.2)
                    end
                end
            end
        end
    end)

    it("paints filled and outlined selections without fading icons or touching their surroundings", function()
        local mock = package.loaded["ffi/blitbuffer"]
        ZenSpec.unload("ffi/blitbuffer")
        local Blitbuffer = require("ffi/blitbuffer")
        ZenSpec.replace("ffi/blitbuffer", mock)
        mock.ColorRGB32, mock.new = Blitbuffer.ColorRGB32, Blitbuffer.new
        mock.COLOR_BLACK = Blitbuffer.COLOR_BLACK
        mock.TYPE_BBRGB32 = Blitbuffer.TYPE_BBRGB32
        local FrameContainer = package.loaded["ui/widget/container/framecontainer"]
        FrameContainer.paintTo = function(frame, bb, x, y)
            local size = frame:getSize()
            if frame.background then
                bb:paintRoundedRectRGB32(x, y, size.w, size.h, frame.background, frame.radius)
            end
            bb:paintRectRGB32(x + 8, y + 8, 4, 4, frame[1][1]._tint_color or Blitbuffer.COLOR_BLACK)
        end
        local navbar = _G.ZEN_SPEC_PLUGIN.config.navbar
        ctx.screen_is_color = true
        navbar.active_tab_use_accent = false
        navbar.show_icons = true
        navbar.outlined_color = { 12, 34, 56 }
        local fm = ctx.make_instance()
        fm[1] = { fm.file_chooser }
        assert.are.equal(60, navbar.filled_background_opacity)
        for _i, style in ipairs({ { false, 60 }, { false, 0 }, { false, 50 }, { false, 100 }, { true, 100 } }) do
            local outlined, opacity = style[1], style[2]
            navbar.active_tab_filled = not outlined
            navbar.active_tab_outlined = outlined
            navbar.filled_background_opacity = opacity
            ctx.built_widgets = {}
            ctx.State.reinject_fm_navbar()
            local frame, selected_count = nil, 0
            for _j, entry in ipairs(ctx.built_widgets) do
                if entry.widget.radius and entry.widget.paintTo ~= FrameContainer.paintTo then
                    frame = entry.widget
                    selected_count = selected_count + 1
                end
            end
            assert.are.equal(1, selected_count)
            assert.are.equal(7, frame.padding_left)
            assert.are.equal(4, frame.padding_top)
            assert.are.equal(11, frame.radius)
            if outlined then assert.is_nil(frame[1][1]._tint_color) end
            for _j, mode in ipairs({ { false, 0 }, { true, 0 }, { true, 1 }, { false, 0 } }) do
                local screen = package.loaded["device"].screen
                screen.night_mode = mode[1]
                for _k, buffer_type in ipairs({ Blitbuffer.TYPE_BBRGB32, Blitbuffer.TYPE_BB8 }) do
                    local bb = Blitbuffer.new(30, 30, buffer_type)
                    bb:setInverse(mode[2])
                    local background = Blitbuffer.ColorRGB32(40, 80, 100, 255)
                    bb:paintRectRGB32(0, 0, 30, 30, screen.night_mode and background:invert() or background)
                    frame:paintTo(bb, 4, 6)
                    bb:setInverse(0)
                    local function visiblePixel(x, y)
                        local pixel = bb:getPixel(x, y)
                        return screen.night_mode and mode[2] == 0 and pixel:invert() or pixel
                    end
                    local expected = background:getColorRGB32()
                    local alpha = math.floor((outlined and 0 or opacity) * 255 / 100 + 0.5)
                    expected:blend(Blitbuffer.ColorRGB32(0x4F, 0x6F, 0x8F,
                        alpha))
                    if buffer_type == Blitbuffer.TYPE_BB8 then
                        expected = background:getColor8()
                        expected:blend(Blitbuffer.ColorRGB32(0x4F, 0x6F, 0x8F,
                            alpha):getColor8A())
                    end
                    local pixel = visiblePixel(7, 16)
                    -- Inversion and grayscale conversion may round one level apart.
                    assert.is_true(math.abs(expected:getR() - pixel:getR()) <= 1)
                    assert.is_true(math.abs(expected:getG() - pixel:getG()) <= 1)
                    assert.is_true(math.abs(expected:getB() - pixel:getB()) <= 1)
                    assert.is_true(math.abs(background:getColor8():getR()
                        - visiblePixel(4, 6):getColor8():getR()) <= 1)
                    if outlined then
                        local outline = Blitbuffer.ColorRGB32(12, 34, 56, 255)
                        if buffer_type == Blitbuffer.TYPE_BB8 then outline = outline:getColor8() end
                        local border_pixel = visiblePixel(4, 16)
                        assert.is_true(math.abs(outline:getR() - border_pixel:getR()) <= 1)
                        assert.is_true(math.abs(outline:getG() - border_pixel:getG()) <= 1)
                        assert.is_true(math.abs(outline:getB() - border_pixel:getB()) <= 1)
                    end
                    local glyph = outlined and 0 or 255
                    assert.are.equal(screen.night_mode and 255 - glyph or glyph, visiblePixel(13, 15):getR())
                    if outlined then
                        assert.is_nil(frame.background)
                    else
                        assert.is_not_nil(frame.background)
                    end
                    bb:free()
                end
            end
            if not outlined and opacity > 0 and opacity < 100 then
                -- Translucent fill buffer is reused across paints and freed with the widget.
                local fill = frame._zen_fill
                assert.is_not_nil(fill)
                local bb = Blitbuffer.new(30, 30, Blitbuffer.TYPE_BBRGB32)
                frame:paintTo(bb, 4, 6)
                bb:free()
                assert.are.equal(fill, frame._zen_fill)
                frame:free()
                assert.is_nil(frame._zen_fill)
            end
        end
    end)

    it("measures the navbar height once per layout signature", function()
        local Menu = require("ui/widget/menu")
        local function navbars_built()
            local count = 0
            for _i, entry in ipairs(ctx.built_widgets) do
                local events = entry.widget.ges_events
                if events and events.TapNavBar then count = count + 1 end
            end
            return count
        end
        Menu.init({ name = "filemanager" })
        ctx.built_widgets = {}
        Menu.init({ name = "filemanager" })
        assert.are.equal(0, navbars_built())
        _G.ZEN_SPEC_PLUGIN.config.navbar.icon_size = 40
        Menu.init({ name = "filemanager" })
        assert.are.equal(1, navbars_built())
    end)

    it("uses accent fill opacity without applying the saved custom opacity again", function()
        local mock = package.loaded["ffi/blitbuffer"]
        ZenSpec.unload("ffi/blitbuffer")
        local Blitbuffer = require("ffi/blitbuffer")
        ZenSpec.replace("ffi/blitbuffer", mock)
        mock.ColorRGB32 = Blitbuffer.ColorRGB32
        mock.COLOR_WHITE = Blitbuffer.COLOR_WHITE
        local painted_background
        package.loaded["ui/widget/container/framecontainer"].paintTo = function(frame)
            painted_background = frame.background
        end
        ctx.screen_is_color = true
        local config = _G.ZEN_SPEC_PLUGIN.config
        config.accent_color = "#204080"
        local navbar = config.navbar
        navbar.active_tab_filled = true
        navbar.active_tab_use_accent = true
        navbar.show_icons = true
        navbar.filled_background_color = { 12, 34, 56 }
        navbar.filled_background_opacity = 0
        local fm = ctx.make_instance()
        fm[1] = { fm.file_chooser }
        for _i, entry in ipairs({
            { 100, { 32, 64, 128 } },
            { 50, { 143, 159, 191 } },
            { 0, { 255, 255, 255 } },
            { 50, { 239, 223, 191 }, true },
        }) do
            config.accent_opacity = entry[1]
            package.loaded["device"].screen.night_mode = entry[3]
            ctx.built_widgets = {}
            ctx.State.reinject_fm_navbar()
            local selected_frame
            for _j, widget_entry in ipairs(ctx.built_widgets) do
                local widget = widget_entry.widget
                if widget.background then selected_frame = widget end
            end
            assert.is_not_nil(selected_frame)
            selected_frame:paintTo({}, 0, 0)
            local rgb = entry[2]
            assert.are.equal(tostring(Blitbuffer.ColorRGB32(rgb[1], rgb[2], rgb[3], 255)),
                tostring(painted_background))
            assert.are.equal(0, navbar.filled_background_opacity)
            assert.are.same({ 12, 34, 56 }, navbar.filled_background_color)
        end
    end)

    it("updates retained navbar colors when the night accent becomes active", function()
        local mock = package.loaded["ffi/blitbuffer"]
        ZenSpec.unload("ffi/blitbuffer")
        local Blitbuffer = require("ffi/blitbuffer")
        ZenSpec.replace("ffi/blitbuffer", mock)
        mock.ColorRGB32 = Blitbuffer.ColorRGB32
        mock.COLOR_BLACK = Blitbuffer.COLOR_BLACK
        mock.COLOR_WHITE = Blitbuffer.COLOR_WHITE
        local paints = 0
        package.loaded["ui/widget/container/inputcontainer"].paintTo = function() paints = paints + 1 end
        ctx.screen_is_color = true
        local screen = package.loaded["device"].screen
        screen.night_mode = false
        local config = _G.ZEN_SPEC_PLUGIN.config
        config.accent_color = "#204080"
        config.accent_night_enabled = true
        config.accent_night_color = "#CC8844"
        config.navbar.active_tab_filled = true
        config.navbar.active_tab_use_accent = true
        local fm = ctx.make_instance()
        fm[1] = { fm.file_chooser }
        ctx.built_widgets = {}
        ctx.State.reinject_fm_navbar()
        local navbar
        for _i, entry in ipairs(ctx.built_widgets) do
            if entry.widget.getTappedTabId then navbar = entry.widget end
        end
        assert.is_not_nil(navbar)
        local freed = 0
        navbar[1].free = function() freed = freed + 1 end
        ctx.built_widgets = {}
        navbar:paintTo({}, 0, 0)
        assert.are.equal(0, #ctx.built_widgets)
        assert.are.equal(0, freed)
        screen.night_mode = true
        navbar:paintTo({}, 0, 0)
        assert.are.equal(1, freed)
        local night_frame
        for _i, entry in ipairs(ctx.built_widgets) do
            if entry.widget.background then night_frame = entry.widget end
        end
        assert.are.equal(tostring(Blitbuffer.ColorRGB32(204, 136, 68, 255)), tostring(night_frame.background))
        navbar[1].free = function() freed = freed + 1 end
        ctx.built_widgets = {}
        screen.night_mode = false
        navbar:paintTo({}, 0, 0)
        assert.are.equal(2, freed)
        local day_frame
        for _i, entry in ipairs(ctx.built_widgets) do
            if entry.widget.background then day_frame = entry.widget end
        end
        assert.are.equal(tostring(Blitbuffer.ColorRGB32(32, 64, 128, 255)), tostring(day_frame.background))
        assert.are.equal(3, paints)
    end)

    it("preserves icon and underline colors when dark mode changes without rebuilding", function()
        local mock = package.loaded["ffi/blitbuffer"]
        ZenSpec.unload("ffi/blitbuffer")
        local Blitbuffer = require("ffi/blitbuffer")
        ZenSpec.replace("ffi/blitbuffer", mock)
        mock.ColorRGB32 = Blitbuffer.ColorRGB32
        mock.COLOR_BLACK = Blitbuffer.COLOR_BLACK
        local screen = package.loaded["device"].screen
        ctx.screen_is_color = true
        local navbar = _G.ZEN_SPEC_PLUGIN.config.navbar
        navbar.show_icons = true
        navbar.active_tab_filled = true
        navbar.filled_background_opacity = 100
        navbar.filled_outline_color = { 10, 20, 30 }
        local fm = ctx.make_instance()
        fm[1] = { fm.file_chooser }
        ctx.built_widgets = {}
        ctx.State.reinject_fm_navbar()
        local icon
        for _i, entry in ipairs(ctx.built_widgets) do
            if entry.widget._tint_color then icon = entry.widget end
        end
        icon._bb = { getType = function() return 1 end }
        icon._offset_x, icon._offset_y = 0, 0
        local painted_color
        local bb = {
            colorblitFromRGB32 = function(_self, _source, _x, _y, _ox, _oy, _w, _h, color)
                painted_color = color
            end,
            paintRectRGB32 = function(_self, _x, _y, _w, _h, color) painted_color = color end,
        }
        for _i, night_mode in ipairs({ false, true, false }) do
            screen.night_mode = night_mode
            icon:paintTo(bb, 0, 0)
            assert.are.equal(night_mode and icon._tint_color:invert() or icon._tint_color, painted_color)
        end
        assert.are.same({ 10, 20, 30 }, navbar.filled_outline_color)

        navbar.active_tab_filled = false
        assert.are.same({ 0, 0, 0 }, navbar.active_tab_color)
        navbar.active_tab_color = { 0x33, 0x99, 0xFF }
        navbar.colored = false
        ctx.built_widgets = {}
        ctx.State.reinject_fm_navbar()
        local underline
        for _i, entry in ipairs(ctx.built_widgets) do
            local widget = entry.widget
            if widget.paintTo and widget.dimen.h == 2 then underline = widget end
        end
        local color = Blitbuffer.ColorRGB32(0x33, 0x99, 0xFF, 255)
        for _i, night_mode in ipairs({ false, true, false }) do
            screen.night_mode = night_mode
            underline:paintTo(bb, 0, 0)
            assert.are.equal(night_mode and color:invert() or color, painted_color)
        end
        assert.are.same({ 0x33, 0x99, 0xFF }, navbar.active_tab_color)
        assert.is_false(navbar.colored)
    end)

    it("inverts black active labels and decorations when night mode toggles", function()
        local mock = package.loaded["ffi/blitbuffer"]
        ZenSpec.unload("ffi/blitbuffer")
        local Blitbuffer = require("ffi/blitbuffer")
        ZenSpec.replace("ffi/blitbuffer", mock)
        mock.ColorRGB32, mock.isColor8 = Blitbuffer.ColorRGB32, Blitbuffer.isColor8
        mock.COLOR_BLACK = Blitbuffer.COLOR_BLACK
        local TextWidget = package.loaded["ui/widget/textwidget"]
        TextWidget.paintTo = function(widget, bb, x, y)
            bb:paintRectRGB32(x, y, 1, 1, widget.fgcolor)
        end
        local FrameContainer = package.loaded["ui/widget/container/framecontainer"]
        FrameContainer.paintTo = function() end
        local screen = package.loaded["device"].screen
        ctx.screen_is_color = true
        local navbar = _G.ZEN_SPEC_PLUGIN.config.navbar
        navbar.active_tab_color, navbar.outlined_color = { 0, 0, 0 }, { 0, 0, 0 }
        assert.is_false(navbar.active_tab_use_accent)
        local fm = ctx.make_instance()
        fm[1] = { fm.file_chooser }
        for _i, outlined in ipairs({ false, true }) do
            navbar.active_tab_underline, navbar.active_tab_outlined = not outlined, outlined
            for _j, show_icons in ipairs({ false, true }) do
                navbar.show_icons = show_icons
                ctx.built_widgets = {}
                ctx.State.reinject_fm_navbar()
                local label, decoration
                for _k, entry in ipairs(ctx.built_widgets) do
                    local widget = entry.widget
                    if widget.text == "Home" and widget.fgcolor then label = widget end
                    if widget.paintTo and (outlined and widget.radius and widget.paintTo ~= FrameContainer.paintTo
                            or not outlined and widget.dimen.h == 2) then
                        decoration = widget
                    end
                end
                assert.is_not_nil(label)
                assert.is_not_nil(decoration)
                label.updateSize = function() end
                for _k, night_mode in ipairs({ false, true, false }) do
                    screen.night_mode = night_mode
                    for _l, inverse in ipairs({ 0, 1 }) do
                        local bb = Blitbuffer.new(30, 30, Blitbuffer.TYPE_BBRGB32)
                        bb:setInverse(inverse)
                        bb:fill(Blitbuffer.COLOR_WHITE)
                        label:paintTo(bb, 0, 0)
                        decoration:paintTo(bb, 4, 6)
                        bb:setInverse(0)
                        for _m, position in ipairs({ { 0, 0 }, outlined and { 4, 16 } or { 10, 6 } }) do
                            local pixel = bb:getPixel(position[1], position[2])
                            if night_mode ~= (inverse == 1) then pixel = pixel:invert() end
                            assert.are.equal(night_mode and 255 or 0, pixel:getR())
                        end
                        bb:free()
                    end
                end
            end
        end
    end)

    it("uses the selected style's color for active labels when icons are hidden", function()
        ctx.screen_is_color = true
        local navbar = _G.ZEN_SPEC_PLUGIN.config.navbar
        navbar.active_tab_filled = true
        navbar.filled_background_opacity = 100
        navbar.filled_outline_color = { 10, 20, 30 }
        navbar.filled_background_color = { 40, 50, 60 }
        navbar.active_tab_color = { 0x33, 0x99, 0xFF }
        navbar.colored = false
        local fm = ctx.make_instance()
        fm[1] = { fm.file_chooser }
        ctx.built_widgets = {}
        ctx.State.reinject_fm_navbar()
        local filled_labels = {}
        for _i, entry in ipairs(ctx.built_widgets) do
            local widget = entry.widget
            assert.is_nil(widget._background_color)
            if widget.text == "Home" and widget.fgcolor then
                filled_labels[#filled_labels + 1] = widget
            end
        end
        assert.are.equal(1, #filled_labels)
        assert.are.same({ 10, 20, 30, 255 }, filled_labels[1].fgcolor)

        navbar.active_tab_filled = false
        navbar.active_tab_outlined = true
        navbar.outlined_color = { 70, 80, 90 }
        ctx.built_widgets = {}
        ctx.State.reinject_fm_navbar()
        local outlined_count = 0
        for _i, entry in ipairs(ctx.built_widgets) do
            local widget = entry.widget
            if widget.text == "Home" and widget.fgcolor then
                outlined_count = outlined_count + 1
                assert.are.same({ 70, 80, 90, 255 }, widget.fgcolor)
            end
        end
        assert.are.equal(1, outlined_count)

        navbar.active_tab_outlined = false
        navbar.active_tab_underline = true
        ctx.built_widgets = {}
        ctx.State.reinject_fm_navbar()
        local underline_count = 0
        for _i, entry in ipairs(ctx.built_widgets) do
            local widget = entry.widget
            assert.is_nil(widget._background_color)
            if widget.paintTo and widget.dimen.h == 2 then underline_count = underline_count + 1 end
            if widget.text == "Home" and widget.fgcolor then
                assert.are.same({ 0x33, 0x99, 0xFF, 255 }, widget.fgcolor)
            end
        end
        assert.are.equal(1, underline_count)
    end)

    it("switches every navbar style between accent and custom colors with icons or labels", function()
        local mock = package.loaded["ffi/blitbuffer"]
        ZenSpec.unload("ffi/blitbuffer")
        local Blitbuffer = require("ffi/blitbuffer")
        ZenSpec.replace("ffi/blitbuffer", mock)
        mock.ColorRGB32 = Blitbuffer.ColorRGB32
        mock.COLOR_BLACK = Blitbuffer.COLOR_BLACK
        local FrameContainer = package.loaded["ui/widget/container/framecontainer"]
        FrameContainer.paintTo = function() end
        ctx.screen_is_color = true
        local config = _G.ZEN_SPEC_PLUGIN.config
        config.accent_color = "#204080"
        local navbar = config.navbar
        navbar.filled_background_opacity = 100
        local fm = ctx.make_instance()
        fm[1] = { fm.file_chooser }
        for _i, entry in ipairs({
            { "active_tab_underline", "active_tab_color" },
            { "active_tab_outlined", "outlined_color" },
            { "active_tab_filled", "filled_background_color" },
        }) do
            local style, key = entry[1], entry[2]
            navbar.active_tab_underline = style == "active_tab_underline"
            navbar.active_tab_outlined = style == "active_tab_outlined"
            navbar.active_tab_filled = style == "active_tab_filled"
            navbar[key] = { 12, 34, 56 }
            for _j, use_accent in ipairs({ true, false, true }) do
                navbar.active_tab_use_accent = use_accent
                local expected = use_accent and Blitbuffer.ColorRGB32(32, 64, 128, 255)
                    or Blitbuffer.ColorRGB32(12, 34, 56, 255)
                for _k, show_icons in ipairs({ false, true }) do
                    navbar.show_icons = show_icons
                    ctx.built_widgets = {}
                    ctx.State.reinject_fm_navbar()
                    local checked = false
                    for _l, widget_entry in ipairs(ctx.built_widgets) do
                        local widget = widget_entry.widget
                        if style == "active_tab_underline" then
                            assert.is_nil(widget._tint_color)
                            if widget.text == "Home" and widget.fgcolor then
                                assert.are.equal(tostring(expected), tostring(widget.fgcolor))
                            end
                        end
                        if style == "active_tab_filled" and widget.text == "Home" and widget.fgcolor then
                            assert.are.equal(tostring(Blitbuffer.ColorRGB32(255, 255, 255, 255)),
                                tostring(widget.fgcolor))
                        elseif not show_icons and widget.text == "Home" and widget.fgcolor then
                            assert.are.equal(tostring(expected), tostring(widget.fgcolor))
                            checked = true
                        elseif style == "active_tab_filled" and widget.background then
                            assert.are.equal(tostring(expected), tostring(widget.background))
                            checked = true
                        elseif widget.paintTo and (
                                style == "active_tab_outlined" and widget.radius and widget.paintTo ~= FrameContainer.paintTo
                                or style == "active_tab_underline" and widget.dimen.h == 2) then
                            local color
                            local bb = {
                                paintRectRGB32 = function(_self, _x, _y, _w, _h, c) color = c end,
                                paintBorderRGB32 = function(_self, _x, _y, _w, _h, _border, c) color = c end,
                            }
                            widget:paintTo(bb, 0, 0)
                            assert.are.equal(tostring(expected), tostring(color))
                            checked = true
                        end
                    end
                    assert.is_true(checked)
                end
                assert.are.same({ 12, 34, 56 }, navbar[key])
            end
        end
    end)
end)
