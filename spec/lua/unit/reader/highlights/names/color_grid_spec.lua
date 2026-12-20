-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

describe("highlight color picker grid", function()
    local modules = { "ui/widget/buttonselector", "ui/widget/buttondialog", "ui/uimanager", "device",
        "modules/reader/highlights/names/color_grid" }
    local saved, cfg, Selector, shown

    before_each(function()
        saved = {}
        for _i, name in ipairs(modules) do saved[name] = package.loaded[name] end
        cfg, shown = {}, {}
        Selector = {
            init = function(self)
                self.buttons = {}
                for i, value in ipairs(self.values) do self.buttons[i] = { { id = value[2], text = value[1] } } end
                self.dialog_inits = (self.dialog_inits or 0) + 1
            end,
        }
        ZenSpec.replace("ui/widget/buttonselector", Selector)
        ZenSpec.replace("ui/widget/buttondialog", { init = function(self) self.grid = self.buttons end })
        ZenSpec.replace("ui/uimanager", {
            close = function() end,
            show = function(_self, widget) shown[#shown + 1] = widget end,
        })
        ZenSpec.fake("device", { screen = { getWidth = function() return 1000 end, getHeight = function() return 1400 end } })
        ZenSpec.unload("modules/reader/highlights/names/color_grid")
        require("modules/reader/highlights/names/color_grid").apply({ config = { highlight_lookup = cfg } })
    end)
    after_each(function()
        for _i, name in ipairs(modules) do package.loaded[name] = saved[name] end
    end)

    local function selector(count, current)
        local values = {}
        for i = 1, count do values[i] = { "c" .. i, "c" .. i, "swatch" } end
        local self = setmetatable({ values = values, current_value = current }, { __index = Selector })
        self:init()
        return self
    end
    local function ids(grid)
        local out = {}
        for r, row in ipairs(grid) do
            out[r] = {}
            for c, button in ipairs(row) do out[r][c] = button.id or button.text end
        end
        return out
    end

    it("keeps the stock list when one column fits", function()
        local s = selector(9)
        assert.is_nil(s.grid)
        assert.is_nil(s.width)
    end)

    it("fills column by column and drops empty columns", function()
        cfg.color_columns, cfg.color_rows = 3, 3
        local s = selector(5)
        assert.are.same({ { "c1", "c4" }, { "c2", "c5" }, { "c3", "" } }, ids(s.grid))
        assert.are.equal(650, s.width) -- two columns used
    end)

    it("pages from the current color and turns pages", function()
        cfg.color_columns, cfg.color_rows = 2, 2
        local s = selector(9, "c6")
        assert.are.same({ { "c5", "c7" }, { "c6", "c8" }, { "zen_color_prev", "2 / 3", "zen_color_next" } }, ids(s.grid))
        s.grid[3][3].callback()
        assert.are.same({ { "c9" }, { "zen_color_prev", "3 / 3", "zen_color_next" } }, ids(s.grid))
        assert.is_false(s.grid[2][3].enabled)
        assert.are.equal(s, shown[1])
    end)

    it("leaves plain and multiple choice selectors alone", function()
        cfg.color_columns, cfg.color_rows = 3, 1
        local plain = setmetatable({ values = { { "a", "a" }, { "b", "b" } } }, { __index = Selector })
        plain:init()
        local multi = setmetatable({ values = { { "a", "a", "x" }, { "b", "b", "x" } }, multi_choice = true },
            { __index = Selector })
        multi:init()
        assert.is_nil(plain.grid)
        assert.is_nil(multi.grid)
    end)
end)
