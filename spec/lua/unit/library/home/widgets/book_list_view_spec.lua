-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

describe("home book list view", function()
    local BORDER = 3
    local View, books

    -- Widgets with real sizes: groups add up, a cover's border is around its image.
    local function sized(size)
        return { new = function(_self, o)
            o.getSize = function(self) return size(self) end
            return o
        end }
    end
    local function sum(axis, other)
        return sized(function(self)
            local s = { [axis] = 0, [other] = 0 }
            for _i, child in ipairs(self) do
                local c = child:getSize()
                s[axis], s[other] = s[axis] + (c[axis] or 0), math.max(s[other], c[other] or 0)
            end
            return s
        end)
    end

    before_each(function()
        books = 8
        ZenSpec.fake("device", { isTouchDevice = function() return false end })
        ZenSpec.replace("common/ui/background", { tile_bg = function(color) return color end })
        ZenSpec.replace("common/ui/book_open_tap", {})
        ZenSpec.replace("common/ui/chart_ink", { tint = function() end })
        ZenSpec.replace("common/ui/book_progress", { bar = function(_percent, w, h)
            return { getSize = function() return { w = w, h = h } end }
        end })
        ZenSpec.replace("common/ui/widget_resources", { free = function() end })
        ZenSpec.replace("modules/library/cover_art/cover_common", {
            BORDER_SIZE = BORDER,
            target_dims = function(_book, w, h)
                local tw = math.min(w, math.floor(h * 2 / 3))
                return tw, math.floor(tw * 3 / 2)
            end,
            make_cover_widget = function(_book, w, h)
                local tw = math.min(w, math.floor(h * 2 / 3))
                return { cover = true, getSize = function()
                    return { w = tw + BORDER * 2, h = math.floor(tw * 3 / 2) + BORDER * 2 }
                end }
            end,
        })
        ZenSpec.replace("ffi/blitbuffer", {})
        ZenSpec.replace("ui/font", { getFace = function(_self, _name, size) return { size = size } end })
        ZenSpec.replace("ui/geometry", { new = function(_self, o) return o end })
        ZenSpec.replace("ui/gesturerange", sized(function() return {} end))
        local box = sized(function(self) return self.dimen or { w = self.width or 0, h = self.height or 0 } end)
        for _i, name in ipairs({ "container/centercontainer", "container/framecontainer", "container/inputcontainer",
                "container/leftcontainer", "container/rightcontainer", "horizontalspan", "verticalspan", "iconwidget",
                "textboxwidget" }) do
            ZenSpec.replace("ui/widget/" .. name, box)
        end
        ZenSpec.replace("ui/widget/textwidget", sized(function(self)
            return { w = math.min(#self.text * 10, self.max_width or math.huge), h = 20 }
        end))
        ZenSpec.replace("ui/widget/horizontalgroup", sum("w", "h"))
        ZenSpec.replace("ui/widget/verticalgroup", sum("h", "w"))
        ZenSpec.unload("modules/library/home/widgets/book_list")
        ZenSpec.unload("modules/library/home/widgets/book_list_view")
        View = require("modules/library/home/widgets/book_list_view")
    end)

    -- The body under the title, and how many books the widget asked for and drew.
    local function body(layout, width, height, cfg)
        local paths = { "a", "b", "c", "d", "e", "f", "g", "h" }
        local frame = View[layout]({ width = width, height = height, module_cfg = cfg or { show_book_titles = false },
            data = {
                getWidgetPaths = function(_self, _kind, max)
                    local out = {}
                    for i = 1, math.min(max, books) do out[i] = paths[i] end
                    return out
                end,
                getBook = function(_self, path) return { path = path, title = path, percent = 0.5 } end,
            } }, { kind = "to_be_read", title = "To be read", empty = "None" })
        local column = frame[1][2]
        return column[#column]
    end

    it("keeps a row of bordered covers inside the widget", function()
        for width = 400, 1300, 30 do
            for height = 200, 500, 50 do
                local mosaic = body("mosaic", width, height)
                local size = mosaic:getSize()
                assert.is_true(size.w <= width - 12, width .. "x" .. height .. ": " .. size.w)
                assert.is_true(size.h <= height - 6 - 20 - 4, width .. "x" .. height .. ": " .. size.h)
            end
        end
    end)

    it("spreads a full row over the width, and leaves a part-full one to the alignment", function()
        for width = 400, 1300, 30 do
            assert.equals(width - 12, body("mosaic", width, 300):getSize().w)
        end
        -- One cover in the middle.
        local row = body("mosaic", 150, 200)[1]
        assert.equals(2, #row)
        assert.is_true(math.abs(138 - row[1].width * 2 - row[2]:getSize().w) <= 1)
        books = 2
        local part = body("mosaic", 1000, 300):getSize()
        assert.is_true(part.w < 500)
    end)

    it("centers a book's title under its mosaic cover", function()
        local cell = body("mosaic", 400, 300, {})[1][2]
        assert.equals("center", cell.align)
        assert.is_true(cell[1].cover)
        assert.equals("a", cell[2].text)
        assert.is_true(cell[2].bold) -- as in the library
    end)

    it("keeps a list's progress inside the widget", function()
        local list = body("list", 400, 300)
        for _i, item in ipairs(list) do assert.is_true(item[1][1]:getSize().w <= 400 - 12) end
    end)

    it("gives every list row room for its title and progress", function()
        for height = 80, 900, 20 do
            local list = body("list", 400, height)
            assert.is_true(#list <= 8)
            for _i, item in ipairs(list) do
                assert.is_true(item[1][1]:getSize().h <= item:getSize().h, height .. ": rows overlap")
            end
        end
    end)
end)
