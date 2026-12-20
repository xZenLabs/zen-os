-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- OPDS browser: list rows, downloads and menus.
describe("OPDS header", function()
    local fx = require("fixtures/opds_header")()

    it("remembers existing downloads by their generated filename", function()
        fx.existing_files["/downloads/Author - Book.epub"] = {
            mode = "file", size = 123,
        }
        local browser = setmetatable({
            catalog_items = {{
                title = "Book",
                author = "Author",
                acquisitions = {{ href = "https://example.test/book", filetype = "epub" }},
            }},
        }, { __index = fx.Browser })

        local items = browser:genItemTableFromCatalog({}, "https://example.test/feed")
        assert.is_true(items[1]._zen_opds_downloaded)
        assert.is_true(_G.ZEN_SPEC_PLUGIN.config.opds.downloaded["Author - Book"])
        assert.are.equal(1, fx.saved)

        fx.existing_files["/downloads/Author - Book.epub"] = nil
        browser.catalog_items = {{
            title = "Book",
            author = "Author",
            acquisitions = {{ href = "https://example.test/book", filetype = "epub" }},
        }}
        items = browser:genItemTableFromCatalog({}, "https://example.test/feed")
        assert.is_true(items[1]._zen_opds_downloaded)
        assert.are.equal(1, fx.saved)
    end)

    it("finds an existing download anywhere in the Zen home directories", function()
        fx.inventory_paths = { "/extra-library/series/Author - Book.epub" }
        local browser = setmetatable({
            catalog_items = {{
                title = "Book",
                author = "Author",
                acquisitions = {{ href = "https://example.test/book", filetype = "epub" }},
            }},
        }, { __index = fx.Browser })

        local items = browser:genItemTableFromCatalog({}, "https://example.test/feed")
        assert.is_true(items[1]._zen_opds_downloaded)
        assert.is_true(_G.ZEN_SPEC_PLUGIN.config.opds.downloaded["Author - Book"])
        assert.are.equal(1, fx.saved)
    end)

    it("downloads in the background one at a time and offers Read now afterwards", function()
        local Base = package.loaded["ui/widget/container/framecontainer"]
        for _i, name in ipairs({
            "ui/widget/buttondialog", "ui/widget/container/leftcontainer", "ui/widget/confirmbox",
            "ui/widget/notification", "opdspse", "ui/widget/textviewer", "util",
        }) do
            ZenSpec.replace(name, Base)
        end
        ZenSpec.replace("socket.url", { unescape = function(value) return value end })
        local UIManager = package.loaded["ui/uimanager"]
        local shown = {}
        UIManager.show = function(_self, widget)
            if widget.text then shown[#shown + 1] = widget end -- Popups, not the book dialog.
        end
        local FFIUtil = package.loaded["ffi/util"]
        local children = {}
        FFIUtil.runInSubProcess = function(child, with_pipe)
            assert.is_true(with_pipe)
            children[#children + 1] = child
            return #children, 10
        end
        fx.process_done, fx.pipe_size, fx.pipe_bytes = false, 0, "ok"

        local browser = setmetatable({}, { __index = fx.Browser })
        browser:init()
        browser.catalog_items = {
            { title = "Book 1", acquisitions = {{ filetype = "epub", href = "/book1" }} },
            { title = "Book 2", acquisitions = {{ filetype = "epub", href = "/book2" }} },
        }
        local items = browser:genItemTableFromCatalog({}, "/feed")
        local updates = 0
        browser.item_table = items
        browser.layout = {{
            { entry = items[1], update = function() updates = updates + 1 end },
            { entry = items[2], update = function() updates = updates + 1 end },
        }}

        for _i, item in ipairs(items) do
            browser:showDownloads(item)
            assert.are.equal(40, browser.download_dialog.buttons[1][1].font_size)
            assert.are.equal("library", browser.download_dialog.buttons[1][1].font_face)
            browser.download_dialog.buttons[1][1].callback()
        end
        assert.are.same({}, shown)
        assert.is_true(items[1]._zen_opds_downloading)
        assert.is_true(items[2]._zen_opds_downloading)
        assert.are.equal(2, updates)
        assert.are.equal(1, #children)
        assert.are.equal(1, fx.standby)
        browser:showDownloads(items[2])
        assert.is_false(browser.download_dialog.buttons[1][1].enabled)

        fx.scheduled[#fx.scheduled].callback()
        assert.are.equal(1, #children) -- Still running.
        fx.process_done = true
        fx.scheduled[#fx.scheduled].callback()
        assert.is_nil(items[1]._zen_opds_downloading)
        assert.is_true(items[1]._zen_opds_downloaded)
        assert.are.equal("/downloads/Book 1.epub", _G.ZEN_SPEC_PLUGIN.config.opds.downloaded["Book 1"])
        assert.are.equal(2, #children)

        fx.pipe_bytes = "err:Could not save file"
        fx.scheduled[#fx.scheduled].callback()
        assert.are.equal("Could not save file", shown[1].text)
        assert.is_nil(items[2]._zen_opds_downloading)
        assert.is_falsy(items[2]._zen_opds_downloaded)
        assert.are.equal(0, fx.standby)
        assert.are.equal(4, updates)

        fx.existing_files["/downloads/Book 1.epub"] = { mode = "file", size = 1 }
        local opened, closed_by_callback
        browser._manager = { ui = { openFile = function(_self, file) opened = file end } }
        browser.close_callback = function() closed_by_callback = true end
        browser:showDownloads(items[1])
        local read_now = browser.download_dialog.buttons[1][1]
        assert.are.equal(require("common/ui/icons/inline_icon_map").reading .. "  Read now", read_now.text)
        read_now.callback()
        assert.is_true(closed_by_callback)
        assert.are.equal("/downloads/Book 1.epub", opened)
        browser:showDownloads(items[2])
        assert.is_truthy(browser.download_dialog.buttons[1][1].text:find("Download", 1, true))

        local written
        FFIUtil.writeToFD = function(_fd, data) written = data end
        browser.downloadFile = function(_self, path, url)
            assert.are.equal("/downloads/Book 2.epub", path)
            assert.are.equal("/book2", url)
            UIManager:show({ text = "network unreachable" })
            return false
        end
        children[2](2, 11)
        assert.are.equal("err:network unreachable", written)
    end)

    it("scales the catalog, facet, and catalog entry menus with the library font", function()
        local Base = package.loaded["ui/widget/container/framecontainer"]
        for _i, name in ipairs({
            "ui/widget/buttondialog", "ui/widget/container/leftcontainer", "ui/widget/confirmbox",
        }) do
            ZenSpec.replace(name, Base)
        end
        ZenSpec.replace("socket.url", { absolute = function(_base, href) return href end })
        local dialog
        package.loaded["ui/uimanager"].show = function(_self, widget) dialog = widget end
        package.loaded["ffi/util"].orderedPairs = pairs

        local function assert_library_font()
            local scaled = 0
            for _i, row in ipairs(dialog.buttons) do
                if row[1] then
                    assert.are.equal(40, row[1].font_size)
                    assert.are.equal("library", row[1].font_face)
                    scaled = scaled + 1
                end
            end
            assert.is_true(scaled > 0)
        end

        local browser = setmetatable({}, { __index = fx.Browser })
        browser:init()
        browser:showOPDSMenu()
        assert_library_font()

        assert.is_true(browser:onMenuHold({ idx = 2, text = "Catalog", url = "/catalog" }))
        assert_library_font()

        browser.paths = { { url = "/feed" } }
        browser.facet_groups = { Sort = { { title = "Newest", href = "/newest" } } }
        browser:showFacetMenu()
        assert_library_font()
    end)

    it("sizes list row and mosaic strip text with the library font scale", function()
        local sizes = {}
        package.loaded["ui/font"].getFace = function(_self, _name, size)
            sizes[#sizes + 1] = size
            return {}
        end
        local entry = { title = "Title", author = "Author", mandatory = "3" }

        local row = fx.patch.OPDSItem:new{
            entry = entry, cover_w = 40, cover_h = 60, item_w = 400, item_h = 64,
        }
        row:init()
        assert.are.same({ 36, 28, 24 }, sizes) -- title, author, count at twice the stock size

        sizes = {}
        package.loaded["ui/bidi"].auto = function(value) return value end
        local cell = fx.patch.OPDSMosaicItem:new{
            entry = entry, cover_w = 100, cover_h = 150, cell_w = 140, cell_h = 200,
            strip_h = 20, show_title = true, show_author = true,
        }
        cell:init()
        assert.are.same({ 32, 26 }, sizes)
    end)

    it("drops list row metadata that no longer fits under the title", function()
        local function texts(widget, found)
            if type(widget) ~= "table" then return found end
            if widget.text then found[#found + 1] = widget.text end
            for _i, child in ipairs(widget) do texts(child, found) end
            return found
        end
        local OPDSItem = fx.patch.OPDSItem
        local function row_texts(item_h)
            local row = OPDSItem:new{
                entry = { title = "Title", author = "Author", mandatory = "3" },
                cover_w = 20, cover_h = 30, item_w = 400, item_h = item_h,
            }
            row:init()
            return texts(row[1], {})
        end

        -- Stub lines are 10 high with a 1 gap; rows keep 6 of padding on each side.
        assert.are.same({ "Title", "Author", "3" }, row_texts(44))
        assert.are.same({ "Title", "Author" }, row_texts(43))
        assert.are.same({ "Title" }, row_texts(32))
    end)

    it("paints a top-right circle and finished check only for downloaded covers in both layouts", function()
        local classes = {
            fx.patch.OPDSItem,
            fx.patch.OPDSMosaicItem,
        }
        for _i, class in ipairs(classes) do
            for _j, rounded in ipairs({ false, true }) do
                _G.ZEN_SPEC_PLUGIN.config.features = { browser_cover_rounded_corners = rounded }
                local item = class:new{
                    entry = {}, cover_w = 100, cover_h = 150,
                    cell_w = 140, cell_h = 200, strip_h = 20,
                    _zen_cover_widget = { dimen = { x = 50, y = 55 } },
                }
                local pixels, dimmed = {}, false
                local bb = {
                    paintRect = function() end,
                    lightenRect = function() dimmed = true end,
                    paintRectRGB32 = function(_self, x, y, width, height, color)
                        assert.is_true(dimmed)
                        for py = y, y + height - 1 do
                            for px = x, x + width - 1 do
                                assert.is_true(px >= 122 and px <= 147 and py >= 58 and py <= 82)
                                pixels[py * 1000 + px] = color
                            end
                        end
                    end,
                }
                item:paintTo(bb, 30, 40)
                assert.are.same({}, pixels)
                assert.is_false(dimmed)

                item.entry._zen_opds_downloaded = true
                item:paintTo(bb, 30, 40)
                assert.are.equal(4, pixels[58 * 1000 + 136]) -- White outline.
                assert.are.equal(0, pixels[69 * 1000 + 127]) -- Black circle.
                assert.are.equal(4, pixels[69 * 1000 + 136]) -- White checkmark.
                assert.are.equal(0, pixels[66 * 1000 + 134])

                local glyph = {}
                item.entry = { _zen_opds_downloading = true }
                item:paintTo({
                    paintRect = function() end,
                    lightenRect = function() error("downloading covers stay undimmed") end,
                    paintRectRGB32 = function(_self, x, y, _w, _h, color) glyph[y * 1000 + x] = color end,
                }, 30, 40)
                assert.are.equal(4, glyph[66 * 1000 + 134]) -- White download arrow.
            end
        end
    end)
end)
