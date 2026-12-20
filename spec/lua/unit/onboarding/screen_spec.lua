-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

local State = require("common/core/state")
describe("Quickstart embedded color picker", function()
    local Screen, saved_modules, closed, applied, freed
    local module_names = {
        "modules/onboarding/screen", "common/ui/zen_button", "common/ui/zen_title_style",
        "device", "device/input", "gettext", "ui/font", "ui/geometry", "ui/uimanager",
        "ui/widget/container/inputcontainer", "ui/widget/iconwidget", "ui/widget/imagewidget",
        "ui/widget/textboxwidget", "ui/widget/textwidget",
        "common/ui/color_wheel_widget",
    }

    before_each(function()
        saved_modules = {}
        for _i, name in ipairs(module_names) do saved_modules[name] = package.loaded[name] end
        closed, applied, freed = 0, 0, 0
        local Widget = {}
        function Widget:extend(values) return setmetatable(values, { __index = self }) end
        function Widget:new(values)
            values = self:extend(values)
            if values.init then values:init() end
            return values
        end
        function Widget:registerTouchZones() end
        function Widget:getSize() return { w = self.width or 120, h = self.height or 24 } end
        function Widget:paintTo() end
        function Widget:free() end
        for _i, name in ipairs({
            "ui/widget/container/inputcontainer", "ui/widget/textboxwidget", "ui/widget/textwidget",
            "ui/widget/iconwidget", "ui/widget/imagewidget",
        }) do ZenSpec.replace(name, Widget) end
        ZenSpec.fake("device")
        ZenSpec.replace("device/input", {})
        ZenSpec.fake("gettext")
        ZenSpec.replace("ui/font", { getFace = function() return {} end })
        ZenSpec.replace("ui/geometry", { new = function(_self, values) return values end })
        ZenSpec.fake("ui/uimanager", {
            close = function() closed = closed + 1 end,
        })
        ZenSpec.replace("common/ui/zen_button", {
            paintFilled = function(_bb, x, y, w, h, text)
                return { x = x, y = y, w = w, h = h, text = text }
            end,
        })
        ZenSpec.replace("common/ui/color_wheel_widget", {
            new = function(_self, values)
                values.paintTo = function() end
                values.onApply = function() applied = applied + 1 end
                values.free = function() freed = freed + 1 end
                return values
            end,
        })
        ZenSpec.replace("common/ui/zen_title_style", {
            HEADER_CONTENT_HEIGHT = 60, DIVIDER_HEIGHT = 1,
            VERTICAL_PADDING = 10, ROW_HEIGHT = 40,
            DIVIDER_COLOR = require("ffi/blitbuffer").COLOR_BLACK,
            getTitleFace = function() return {} end,
        })
        ZenSpec.unload("modules/onboarding/screen")
        Screen = require("modules/onboarding/screen")
    end)

    after_each(function()
        for _i, name in ipairs(module_names) do package.loaded[name] = saved_modules[name] end
        State.quickstart_just_closed = nil
    end)

    local function screen()
        return Screen:new{
            pages = {{
                title = "Accent color",
                description = "Choose a color",
                color_picker = { hex = "#0088FF", opacity = 75 },
            }, { title = "You're All Set", finale = true }},
        }
    end

    local function paint(widget)
        local Blitbuffer = require("ffi/blitbuffer")
        local bb = Blitbuffer.new(600, 800, Blitbuffer.TYPE_BBRGB32)
        widget:paintTo(bb, 0, 0)
        bb:free()
    end

    it("embeds the picker below the description without an accent button", function()
        local widget = screen()
        paint(widget)
        local picker = assert(widget[1])
        assert.is_true(picker.embedded)
        assert.are.equal(widget, picker.show_parent)
        assert.are.equal("#0088FF", picker.hex)
        assert.are.equal(75, picker.opacity)
        assert.is_true(picker.dimen.h < widget._L.dot_y - widget._L.img_y)
        assert.is_nil(widget._finale_btn)
        assert.are.equal(1, widget._page_idx)
        assert.are.equal(0, closed)
    end)

    it("applies and frees the embedded picker when continuing", function()
        local widget = screen()
        paint(widget)
        widget:_onTap({ pos = { x = 500, y = widget._L.nav_y + 1 } })

        assert.are.equal(2, widget._page_idx)
        assert.is_nil(widget[1])
        assert.are.equal(1, applied)
        assert.are.equal(1, freed)
    end)

    it("applies the embedded selection when closing the quickstart", function()
        local widget = screen()
        paint(widget)

        widget:onClose()

        assert.are.equal(1, applied)
        assert.are.equal(1, closed)
    end)

    it("runs page after_close hooks on the tick after the guide closes", function()
        local ticks, order = {}, {}
        package.loaded["ui/uimanager"].nextTick = function(_self, callback) ticks[#ticks + 1] = callback end
        local widget = screen()
        widget.pages[2].after_close = function() order[#order + 1] = "after_close" end
        widget.on_close = function() order[#order + 1] = "on_close" end
        paint(widget)

        widget:onClose()

        assert.are.same({ "on_close" }, order)
        assert.are.equal(1, #ticks)
        ticks[1]()
        assert.are.same({ "on_close", "after_close" }, order)
    end)

    it("embeds a page-built widget and steps it with the arrow keys", function()
        local steps, built = {}, nil
        local widget = Screen:new{ pages = { {
            title = "Reading Font", description = "Pick a size",
            embed = function(opts)
                built = opts
                return { paintTo = function() end, free = function() freed = freed + 1 end,
                    onApply = function() applied = applied + 1 end,
                    step = function(_self, delta) steps[#steps + 1] = delta end }
            end,
        }, { title = "You're All Set", finale = true } } }
        paint(widget)
        paint(widget)

        assert.are.equal(widget, built.show_parent)
        assert.are.equal(widget._L.pad, built.pad)
        assert.are.equal(600, built.dimen.w)
        assert.is_true(built.dimen.h < widget._L.dot_y - widget._L.img_y)
        widget:onQsFocusRight()
        widget:onQsFocusLeft()
        assert.are.same({ 1, -1 }, steps)
        assert.are.equal(1, widget._page_idx)

        widget:onQsNextPage()
        assert.are.equal(2, widget._page_idx)
        assert.are.equal(1, applied)
        assert.are.equal(1, freed)
        widget:onQsFocusLeft()
        assert.are.equal(1, widget._page_idx)
    end)

    it("opens an embedded font family menu with the select key", function()
        local opened = 0
        local widget = Screen:new{ pages = { {
            title = "Reading Font", description = "Pick a font",
            embed = function()
                return { paintTo = function() end, free = function() end, onApply = function() end,
                    family_button = { callback = function() opened = opened + 1 end } }
            end,
        }, { title = "You're All Set", finale = true } } }
        paint(widget)

        widget:onQsConfirm()

        assert.are.equal(1, opened)
        assert.are.equal(1, widget._page_idx)
    end)

    it("keeps the finale Get Started button closing the quickstart", function()
        local widget = screen()
        widget:onQsNextPage()
        paint(widget)
        local button = widget._finale_btn
        assert.are.equal("Get Started", button.text)

        widget:_onTap({ pos = { x = button.x + 1, y = button.y + 1 } })

        assert.are.equal(1, closed)
        assert.are.equal(0, applied)
    end)

    it("applies a page's choice when a dot jumps forward, not back", function()
        local chosen = {}
        local widget = Screen:new{ pages = {
            { title = "Time Format", choice_type = "radio", choices = { { id = "12h", checked = true } },
                on_apply = function(sel) chosen[#chosen + 1] = sel["12h"] end },
            { title = "Next" },
        } }
        local L = widget._L
        local function tap_dot(i)
            widget:_onTap({ pos = { x = L.dot_start_x + (i - 1) * (L.dot_r * 2 + L.dot_gap) + 1, y = L.dot_y + 1 } })
        end

        tap_dot(2)
        assert.are.same({ true }, chosen)
        tap_dot(1)
        assert.are.same({ true }, chosen)
        assert.are.equal(1, widget._page_idx)
    end)
end)
