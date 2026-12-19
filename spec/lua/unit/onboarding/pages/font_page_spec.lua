describe("Quickstart font page", function()
    local original, FontPage, previews, applied, dirty, scheduled, shown, closed
    local modules = {
        "modules/onboarding/pages/font_page", "common/ui/accent", "common/ui/slider_step_button",
        "common/ui/zen_action_button", "common/ui/zen_anchored_menu", "common/ui/zen_icon_button",
        "common/ui/zen_slider", "common/core/utils", "common/ui/icons/icon_utils", "common/ui/badges", "common/core/plugin_root", "ui/widget/spinwidget",
        "device", "gettext", "ui/font", "ui/geometry",
        "ui/gesturerange", "ui/uimanager", "ui/widget/container/framecontainer",
        "ui/widget/container/inputcontainer", "ui/widget/container/leftcontainer",
        "ui/widget/container/rightcontainer", "ui/widget/horizontalgroup", "ui/widget/horizontalspan",
        "ui/widget/textwidget", "ui/widget/verticalgroup", "ui/widget/verticalspan",
    }

    before_each(function()
        original, previews, applied, dirty, scheduled, shown, closed = {}, {}, {}, 0, {}, {}, {}
        for _i, name in ipairs(modules) do original[name] = package.loaded[name] end
        local Widget = {}
        function Widget:extend(values) return setmetatable(values or {}, { __index = self }) end
        function Widget:new(values)
            local obj = self:extend(values)
            if obj.init then obj:init() end
            return obj
        end
        function Widget:getSize() return self.dimen or { w = self.width or #(self.text or "") * 10, h = 20 } end
        function Widget:setText(text) self.text = text end
        function Widget:setMaxWidth() end
        function Widget:paintTo() end
        function Widget:free() self.freed = true end
        ZenSpec.replace("common/ui/zen_action_button", Widget:extend{
            init = function(self) self.dimen = { w = self.width, h = self.height } end,
        })
        for _i, name in ipairs({ "common/ui/slider_step_button", "ui/gesturerange",
            "ui/widget/container/framecontainer", "ui/widget/container/inputcontainer",
            "ui/widget/container/leftcontainer", "ui/widget/container/rightcontainer",
            "ui/widget/horizontalgroup", "ui/widget/horizontalspan", "ui/widget/textwidget",
            "ui/widget/verticalgroup", "ui/widget/verticalspan" }) do ZenSpec.replace(name, Widget) end
        ZenSpec.replace("ui/geometry", { new = function(_self, values) return values end })
        ZenSpec.replace("device", { screen = { scaleBySize = function(_self, value) return value end } })
        ZenSpec.replace("gettext", function(text) return text end)
        ZenSpec.replace("ui/font", { getFace = function() return {} end })
        ZenSpec.replace("common/ui/accent", { isEnabled = function() return false end, color = function() end })
        ZenSpec.replace("ui/uimanager", {
            setDirty = function() dirty = dirty + 1 end,
            scheduleIn = function(_self, _delay, callback) scheduled[#scheduled + 1] = callback end,
            unschedule = function() end,
            show = function(_self, widget) shown[#shown + 1] = widget end,
            close = function(_self, widget) closed[#closed + 1] = widget end,
        })
        ZenSpec.replace("common/core/plugin_root", "/plugins/zenos.koplugin")
        ZenSpec.replace("common/ui/icons/icon_utils", { resolveIcon = function(dir, name) return dir .. name .. ".svg" end,
        })
        ZenSpec.replace("common/ui/zen_icon_button", Widget:extend{
            init = function(self) self.dimen = { x = 500, y = 400, w = 40, h = 40 } end,
        })
        ZenSpec.replace("common/ui/zen_anchored_menu", { new = function(options) return options end })
        ZenSpec.replace("ui/widget/spinwidget", { new = function(_self, options) return options end })
        -- Slider stand-in: integer positions, no gestures.
        ZenSpec.replace("common/ui/zen_slider", { refreshDrag = function() end, new = function(_self, values)
            values._value = values.value
            function values:getValue() return self._value end
            function values:setValue(v) self._value = math.max(self.value_min, math.min(self.value_max, v)) end
            function values:getSize() return { w = self.width, h = 30 } end
            function values:paintTo() end
            return values
        end })
        ZenSpec.unload("modules/onboarding/pages/font_page")
        FontPage = require("modules/onboarding/pages/font_page")
    end)

    after_each(function()
        for _i, name in ipairs(modules) do package.loaded[name] = original[name] end
    end)

    local function page(size, family)
        return FontPage:new{
            show_parent = {}, pad = 10, dimen = { w = 600, h = 500 }, size = size, family = family,
            preview = function(value, name, width, height)
                previews[#previews + 1] = { value, name, width, height }
                return {}
            end,
            on_apply = function(value, name) applied[#applied + 1] = { value, name } end,
        }
    end

    local function choose(more, text)
        more.callback()
        local menu = shown[#shown]
        for _i, row in ipairs(menu.buttons) do
            if row[1].text == text then return row[1].callback(), menu end
        end
        error("no menu item " .. text)
    end

    it("previews each step inside the box above the controls", function()
        local widget = page({ value = 18, min = 10, max = 40, step = 1 })
        assert.are.equal(30, widget.slider.value_max)
        assert.are.equal(8, widget.slider.default_value)
        assert.are.same({ 18, nil, 558, 448 }, previews[1])

        widget:step(1)
        widget:step(1)

        assert.are.equal("20", widget.number.text)
        assert.are.same({ 20, nil, 558, 448 }, previews[3])
        assert.are.equal(2, dirty)
    end)

    it("stops at the ends of the range without repainting", function()
        local widget = page({ value = 40, min = 10, max = 40, step = 1 })

        widget:step(1)

        assert.are.equal(1, #previews)
        assert.are.equal(0, dirty)
    end)

    it("keeps a size outside the usual range reachable in half steps", function()
        local widget = page({ value = 50.5, min = 12, max = 44, step = 0.5 })
        assert.are.equal(77, widget.slider.value_max)
        assert.are.equal("50.5", widget.number.text)

        widget:step(-1)

        assert.are.equal("50", widget.number.text)
        assert.are.equal(50, previews[2][1])
    end)

    it("defers the preview while the knob is dragged", function()
        local widget = page({ value = 18, min = 10, max = 40, step = 1 })
        local slider = widget.slider
        slider._dragging, slider.dimen = true, { x = 0, y = 0, w = 300, h = 30 }
        slider.dirtyDimen = function() return { combine = function(region) return region end } end
        widget.number_box.dimen = { x = 400, y = 0, w = 40, h = 20 }
        local screen = package.loaded["device"].screen
        screen.bb = { paintRect = function() end }

        slider.on_change(14)
        slider.on_change(15)

        assert.are.equal("25", widget.number.text)
        assert.are.equal(1, #previews)
        assert.are.equal(1, #scheduled)
        scheduled[1]()
        assert.are.equal(25, previews[2][1])
    end)

    it("offers an exact value and a reset from the size row's three-dot menu, without set as default", function()
        local widget = page({ value = 20, default = 23, min = 12, max = 44, limit = 255, step = 0.5 })
        assert.are.equal(22, widget.slider.default_value)
        assert.are.equal("/plugins/zenos.koplugin/icons/more_vertical.svg", widget.size_more.file)

        local _result, menu = choose(widget.size_more, "Reset")
        assert.are.same({ "Set value", "Reset" }, { menu.buttons[1][1].text, menu.buttons[2][1].text })
        assert.are.equal(2, #menu.buttons)
        assert.are.equal("Font size", menu.title)
        assert.are.equal(widget.size_more.dimen, menu.anchor)
        assert.is_true(menu.anchor_right)
        assert.are.same({ menu }, closed)
        assert.are.same({ "23", 22 }, { widget.number.text, widget.slider:getValue() })
        assert.are.equal(23, previews[#previews][1])

        choose(widget.size_more, "Set value")
        local spin = shown[#shown]
        assert.are.same({ 23, 23, 12, 255, 0.5, "%.1f" },
            { spin.value, spin.default_value, spin.value_min, spin.value_max, spin.value_step, spin.precision })
        spin.callback({ value = 60.5 })
        assert.are.same({ "60.5", 97, 97 }, { widget.number.text, widget.slider:getValue(), widget.slider.value_max })
        widget:onApply()
        assert.are.same({ { 60.5, nil } }, applied)
    end)

    it("keeps whole steps and the slider range for an interface size", function()
        local widget = page({ value = 30, default = 18, min = 10, max = 40, step = 1 })

        choose(widget.size_more, "Set value")
        local spin = shown[#shown]
        assert.are.same({ 10, 40, 1 }, { spin.value_min, spin.value_max, spin.value_step })
        assert.is_nil(spin.precision)
        choose(widget.size_more, "Reset")
        assert.are.equal("18", widget.number.text)
    end)

    it("resets the family from its three-dot menu", function()
        local widget = page({ value = 23, min = 12, max = 44, step = 0.5 }, {
            value = "Bitter", default = "Readerly R", choose = function() end,
        })

        local _result, menu = choose(widget.family_more, "Reset")

        assert.are.equal(1, #menu.buttons)
        assert.are.equal("Font family", menu.title)
        assert.are.equal("Readerly R", widget.family_button.text)
        assert.are.equal("Readerly R", previews[#previews][2])
        widget:onApply()
        assert.are.same({ { 23, "Readerly R" } }, applied)
    end)

    it("applies once when a value changed and not otherwise", function()
        local widget = page({ value = 18, min = 10, max = 40, step = 1 })
        widget:onApply()
        assert.are.same({}, applied)

        widget:step(-1)
        widget:onApply()
        widget:onApply()

        assert.are.same({ { 17, nil } }, applied)
    end)

    it("switches the family from its button and previews it", function()
        local chosen
        local widget = page({ value = 23, min = 12, max = 44, step = 0.5 }, {
            value = "Noto Serif",
            choose = function(anchor, current, set) chosen = { anchor, current, set } end,
        })
        local button = widget.family_button
        assert.are.equal("Noto Serif", button.text)

        button.callback()
        assert.are.equal(button.dimen, chosen[1])
        assert.are.equal("Noto Serif", chosen[2])
        chosen[3]("Readerly R")

        assert.are.equal("Readerly R", button.text)
        assert.are.same({ 23, "Readerly R" }, { previews[2][1], previews[2][2] })
        widget:onApply()
        assert.are.same({ { 23, "Readerly R" } }, applied)
    end)
end)
