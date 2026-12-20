-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

require("ffi/loadlib")
require("util") -- as luasettings does; without it a lone run of this file segfaulted on exit
describe("home notes widget", function()
    local lfs = require("libs/libkoreader-lfs")
    local root, Notes, Store, created, dialogs
    local glyph_extra -- px a box outgrows its height by, as with glyphs taller than the line spacing

    local function line_h(face) return face.size + 4 end

    local function geom_new(_, values)
        values = values or {}
        values.x, values.y = values.x or 0, values.y or 0
        function values:contains(pos)
            return pos.x >= (self.x or 0) and pos.x < (self.x or 0) + (self.w or 0)
                and pos.y >= (self.y or 0) and pos.y < (self.y or 0) + (self.h or 0)
        end
        return values
    end

    local function widget_class(kind, init)
        return {
            new = function(_, values)
                values = values or {}
                values.kind = kind
                if init then init(values) end
                values.dimen = values.dimen or { x = 0, y = 0, w = values.width or 10, h = values.height or 10 }
                values.getSize = function(self) return self.dimen end
                values.paintTo = values.paintTo or function(self, _bb, x, y)
                    self.paint_x, self.paint_y = x, y
                end
                values.free = function(self) self.freed = true end
                created[#created + 1] = values
                return values
            end,
        }
    end

    -- 6 px per byte, wrapped at the width; a given height wins, at least one line, like TextBoxWidget.
    local function textbox_init(values)
        local lh = line_h(values.face)
        values.plain = values.text:gsub("^\239\191\177", ""):gsub("\239\191[\178\179]", "")
        local natural = 0
        for line in (values.plain .. "\n"):gmatch("([^\n]*)\n") do
            natural = natural + math.max(1, math.ceil(#line * 6 / values.width)) * lh
        end
        values.dimen = { x = 0, y = 0, w = values.width,
            h = (values.height and math.max(values.height, lh) or natural) + glyph_extra }
        values.getLineHeight = function() return lh end
        values.getBaseline = function() return lh - 4 end
    end

    local function boxes()
        local result = {}
        for _i, widget in ipairs(created) do
            if widget.kind == "ui/widget/textboxwidget" and widget.paint_y and not widget.freed then
                result[#result + 1] = widget
            end
        end
        table.sort(result, function(a, b) return a.paint_y < b.paint_y end)
        return result
    end

    local function build(ctx)
        ctx.width = ctx.width or 300
        ctx.height = ctx.height or 200
        ctx.component_id = ctx.component_id or "notes_2"
        ctx.module_cfg = ctx.module_cfg or { automatic_font_size = false, font_size = 14 }
        local widget = Notes.build(ctx)
        widget[1][1]:paintTo({}, 0, 0)
        return widget
    end

    local function tap(widget, y)
        return widget:onTapNote(nil, { pos = { x = 10, y = y } })
    end

    before_each(function()
        root = os.tmpname()
        os.remove(root)
        assert.is_true(lfs.mkdir(root))
        created, dialogs, glyph_extra = {}, {}, 0
        ZenSpec.replace("config/preset_store", { rootDir = function() return root end })
        ZenSpec.replace("common/ui/background", { tile_bg = function(color) return color end })
        ZenSpec.replace("common/ui/scale", { font = function(n) return n end })
        ZenSpec.replace("ffi/blitbuffer", { COLOR_BLACK = "black", COLOR_DARK_GRAY = "darkgray", COLOR_WHITE = "white" })
        ZenSpec.fake("device")
        ZenSpec.replace("ui/font", { getFace = function(_, name, size) return { name = name, size = size } end })
        ZenSpec.replace("ui/geometry", { new = geom_new })
        ZenSpec.replace("ui/gesturerange", widget_class("gesture"))
        ZenSpec.replace("ui/widget/container/framecontainer", widget_class("frame"))
        ZenSpec.replace("ui/widget/container/inputcontainer", widget_class("input"))
        ZenSpec.replace("ui/widget/textboxwidget", widget_class("ui/widget/textboxwidget", textbox_init))
        ZenSpec.replace("ui/widget/textwidget", widget_class("ui/widget/textwidget", function(values)
            values.dimen = { x = 0, y = 0, w = 50, h = line_h(values.face) }
        end))
        ZenSpec.replace("ui/widget/checkmark", widget_class("checkmark", function(values)
            values.dimen = { x = 0, y = 0, w = 12, h = line_h(values.face) }
            values.baseline = line_h(values.face) - 4
        end))
        ZenSpec.replace("ui/widget/inputdialog", {
            new = function(_, values)
                values.getInputText = function() return values.typed end
                values.onShowKeyboard = function() end
                dialogs[#dialogs + 1] = values
                return values
            end,
        })
        ZenSpec.fake("ui/uimanager")
        ZenSpec.fake("gettext")
        for _i, name in ipairs({ "common/ui/widget_resources", "common/ui/markdown_text",
                "modules/library/home/notes_store", "modules/library/home/widgets/notes" }) do
            ZenSpec.unload(name)
        end
        Store = require("modules/library/home/notes_store")
        Notes = require("modules/library/home/widgets/notes")
    end)

    after_each(function()
        for _i, id in ipairs({ "notes", "notes_2" }) do os.remove(Store.path(id)) end
        lfs.rmdir(root .. "/notes")
        lfs.rmdir(root)
    end)

    it("shows a placeholder without creating a file", function()
        build({})
        local shown = boxes()
        assert.are.equal(1, #shown)
        assert.are.equal("Tap to write a note", shown[1].text)
        assert.is_nil(lfs.attributes(root .. "/notes"))
    end)

    it("renders tasks as tick boxes and the rest as markdown", function()
        assert.is_true(Store.write("notes_2", "\n# Shop\n- [ ] milk\n- [x] **eggs**\n\n"))
        build({})
        local shown = boxes()
        assert.are.same({ "Shop", "milk", "eggs" }, { shown[1].plain, shown[2].plain, shown[3].plain })
        assert.are.equal("darkgray", shown[3].fgcolor)
        local checks = {}
        for _i, widget in ipairs(created) do
            if widget.kind == "checkmark" then checks[#checks + 1] = widget.checked end
        end
        assert.are.same({ false, true }, checks)
    end)

    it("toggles only the tapped task line and rebuilds", function()
        local text = "Shop\r\n- [ ] milk\r\n- [X] eggs\r\nend"
        assert.is_true(Store.write("notes_2", text))
        local rebuilds = 0
        local ctx = { rebuildItem = function() rebuilds = rebuilds + 1 end }
        local widget = build(ctx)
        -- 4 px top padding, 18 px rows at size 14: Shop 0, milk 18, eggs 36, end 54
        assert.is_true(tap(widget, 4 + 18 + 5))
        assert.are.equal("Shop\r\n- [x] milk\r\n- [X] eggs\r\nend", Store.read("notes_2"))
        assert.is_true(tap(widget, 4 + 36 + 5))
        assert.are.equal("Shop\r\n- [x] milk\r\n- [ ] eggs\r\nend", Store.read("notes_2"))
        assert.are.equal(2, rebuilds)
        assert.are.equal(0, #dialogs)
    end)

    it("opens the editor on other taps and saves the text", function()
        assert.is_true(Store.write("notes_2", "Shop\r\n- [ ] milk"))
        local rebuilds = 0
        local widget = build({ rebuildItem = function() rebuilds = rebuilds + 1 end })
        assert.is_true(tap(widget, 4 + 5))
        assert.is_true(tap(widget, 150))
        assert.are.equal(2, #dialogs)
        local dialog = dialogs[1]
        assert.is_true(dialog.fullscreen and dialog.allow_newline and dialog.cursor_at_end)
        assert.are.equal("Shop\n- [ ] milk", dialog.input)
        dialog.typed = "Shop\n- [ ] milk\n- [ ] tea"
        dialog.buttons[1][2].callback()
        assert.are.equal("Shop\r\n- [ ] milk\r\n- [ ] tea", Store.read("notes_2"))
        assert.are.equal(1, rebuilds)
    end)

    it("leaves top menu taps and taps outside alone", function()
        assert.is_true(Store.write("notes_2", "- [ ] milk"))
        local widget = build({ openTopMenu = function(ges) return ges.pos.y < 10 end })
        assert.is_true(tap(widget, 5))
        assert.is_false(tap(widget, 500))
        assert.are.equal("- [ ] milk", Store.read("notes_2"))
        assert.are.equal(0, #dialogs)
    end)

    it("keeps rows inside a small cell and cuts the last one with an ellipsis", function()
        local lines = {}
        for i = 1, 20 do lines[i] = "- [ ] task " .. i end
        assert.is_true(Store.write("notes_2", table.concat(lines, "\n")))
        build({ width = 100, height = 60 })
        local shown = boxes()
        assert.is_true(#shown >= 1 and #shown < 20)
        for _i, box in ipairs(shown) do
            assert.is_true(box.paint_y >= 0 and box.paint_y + box.dimen.h <= 60)
        end
        assert.are.equal("task " .. #shown .. "…", shown[#shown].plain)
    end)

    it("cuts a wrapped line that only partly fits", function()
        assert.is_true(Store.write("notes_2", "a\nb\n" .. string.rep("x", 40) .. "\nd"))
        -- 66 px inside: a and b take 36, the 3-line third row gets the 30 px left
        build({ width = 116, height = 74 })
        local shown = boxes()
        assert.are.equal(3, #shown)
        assert.are.equal(30, shown[3].height)
        assert.is_true(shown[3].height_overflow_show_ellipsis)
        assert.are.equal(70, shown[3].paint_y + shown[3].dimen.h)
    end)

    it("keeps boxes that outgrow their height inside the cell", function()
        glyph_extra = 3
        assert.is_true(Store.write("notes_2", "a\nb\nc"))
        -- 52 px inside: rows are 21 px, so c has no room and b takes the ellipsis
        build({ width = 100, height = 60 })
        local shown = boxes()
        assert.are.equal(2, #shown)
        assert.are.equal("b…", shown[2].plain)
        assert.is_true(shown[2].paint_y + shown[2].dimen.h <= 56)
    end)

    it("steps a fixed size down until the title and one line fit", function()
        assert.is_true(Store.write("notes_2", "a\nb"))
        build({ height = 40, module_cfg = { automatic_font_size = false, font_size = 32, show_title = true } })
        local shown = boxes()
        assert.are.equal(1, #shown)
        -- 32 px inside: title and one line of size + 4 fit up to size 12
        assert.are.equal(12, shown[1].face.size)
        assert.are.equal("a…", shown[1].plain)
    end)

    it("picks the largest automatic size that shows every line", function()
        assert.is_true(Store.write("notes_2", "a\nb\nc"))
        -- 92 px inside 4 px padding: three lines of size + 4 fit up to size 26
        build({ height = 100, module_cfg = { max_font_size = 32 } })
        local shown = boxes()
        assert.are.equal(26, shown[1].face.size)
        assert.is_true(shown[1].paint_y + shown[1].dimen.h <= 96)
    end)

    it("shows the title and the note file path in settings", function()
        local cfg = { show_title = true, title = "Groceries" }
        build({ module_cfg = cfg })
        local titles = {}
        for _i, widget in ipairs(created) do
            if widget.kind == "ui/widget/textwidget" and widget.paint_y then titles[#titles + 1] = widget.text end
        end
        assert.are.same({ "Groceries" }, titles)
        local saves = 0
        local items = Notes.settings({ id = "notes_2", cfg = cfg, save = function() saves = saves + 1 end })
        assert.are.equal(Store.path("notes_2"), items[#items].help_text)
        items[1].callback()
        assert.is_false(cfg.automatic_font_size)
        assert.are.equal(1, saves)
    end)
end)
