-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Page browser: thumbnail rendering and keeping the live reader intact.
describe("page browser entry", function()
    local ctx = require("fixtures/page_browser")()

    it("renders Android EPUB thumbnails without changing the live reader", function()
        local ReaderThumbnail, buffer = ctx.install_android_thumbnail_dependencies()
        local inserted, generated, save_calls
        local statistics = {}
        local position, drawn_page = 160, nil
        local document = {
            getCurrentPos = function() return position end,
            gotoPos = function(_, pos) position = pos end,
            getHeaderHeight = function() return 20 end,
            drawCurrentViewByPage = function(_, bb, x, y, rect, page)
                ctx.expect(bb.w == 600 and bb.h == 800 and x == 0 and y == 0)
                ctx.expect(rect.w == 600 and rect.h == 800)
                drawn_page, position = page, 560
            end,
        }
        local rendering_state = {}
        local ui = setmetatable({
            statistics = statistics,
            document = document,
            rolling = { rendering_state = rendering_state },
            view = { footer_visible = true, state = { page = 2, zoom = 3, rotation = 4 } },
        }, {
            __index = {
                saveSettings = function() save_calls = (save_calls or 0) + 1 end,
            },
        })
        local thumbnail = {
            ui = ui,
            tile_cache = { insert = function(_, hash, tile) inserted = { hash, tile } end },
            _getPageImage = function(self, page)
                self.ui.view.footer_visible = false
                self.ui.view.state.page = page
                self.ui.rolling.rendering_state = nil
                local bb = buffer(600, 800)
                document:drawCurrentViewByPage(bb, 0, 0, { w = 600, h = 800 }, page)
                return bb
            end,
        }
        local request = {
            page = 7, width = 300, height = 200, hash = "page-7", batch_id = 5,
            when_generated_callback = function(tile, batch_id, delayed)
                generated = { tile, batch_id, delayed }
            end,
        }

        ctx.expect(ReaderThumbnail.startTileGeneration(thumbnail, request) == true)
        ctx.expect(position == 160 and drawn_page == 7)
        ctx.expect(ui.rolling.rendering_state == rendering_state)
        ctx.expect(thumbnail.ui.view.footer_visible == true)
        ctx.expect(thumbnail.ui.view.state.page == 2)
        ctx.expect(thumbnail.ui.view.state.zoom == 3)
        ctx.expect(thumbnail.ui.view.state.rotation == 4)
        ctx.expect(rawget(ui, "saveSettings") == nil)
        ui:saveSettings()
        ctx.expect(save_calls == 1)
        ctx.expect(ui.statistics == statistics)
        ctx.expect(ReaderThumbnail.checkTileGeneration(thumbnail, request) == false)
        ctx.expect(inserted[1] == "page-7")
        ctx.expect(generated[1] == inserted[2])
        ctx.expect(generated[2] == 5 and generated[3] == true)
        ctx.expect(not generated[1].bb.freed)
        ctx.expect(generated[1].bb.h <= 200)
        ctx.expect(math.abs(generated[1].bb.w / generated[1].bb.h - 600 / 780) < 0.01)
    end)

    it("renders Android PDF thumbnails at native size and restores reflow settings on failure", function()
        local ReaderThumbnail, buffer = ctx.install_android_thumbnail_dependencies()
        local configurable = { text_wrap = 1, trim_page = 2, auto_straighten = 5 }
        local dimen, visible_area, bbox = { w = 600, h = 800 }, {}, {}
        local highlight = { lighten_factor = 0.2, page_boxes = {}, visible_boxes = {} }
        local original_page_boxes, original_visible_boxes = highlight.page_boxes, highlight.visible_boxes
        local highlighted, bookmarked = 0, 0
        local rendered, fail
        local ui = {
            paging = {},
            bookmark = { isPageBookmarked = function(_, page) return page == 7 end },
            view = {
                dimen = dimen, visible_area = visible_area, page_scroll = true, hinting = true,
                footer_visible = true, flipping_visible = true,
                state = { page = 2, zoom = 3, rotation = 90, gamma = 1.2, saturation = 0.8, bbox = bbox },
                highlight_visible = true, highlight = highlight,
                drawSavedHighlight = function(self, bb)
                    ctx.expect(self.highlight ~= highlight and self.state.page == 7 and self.state.zoom == 0.5)
                    ctx.expect(self.state.offset.x == 0 and self.visible_area.w == bb.w)
                    ctx.expect(self.highlight.lighten_factor == 0.3)
                    self.highlight.page_boxes[7], self.highlight.visible_boxes = {}, { 7 }
                    highlighted = highlighted + 1
                end,
                dogear = {
                    dogear_y_offset = 8,
                    icon = {
                        getWidth = function() return 20 end,
                        paintTo = function(_, bb, x, y)
                            ctx.expect(x == bb.w - 20 and y == 8)
                            bookmarked = bookmarked + 1
                        end,
                    },
                },
            },
            document = {
                configurable = configurable,
                getPageDimensions = function(_, page, zoom, rotation)
                    ctx.expect(page == 7 and zoom == 1 and rotation == 0)
                    ctx.expect(configurable.text_wrap == false and configurable.trim_page == 3)
                    ctx.expect(configurable.auto_straighten == 0)
                    return { w = 1200, h = 600 }
                end,
                drawPage = function(_, bb, x, y, rect, page, zoom, rotation, gamma, saturation)
                    rendered = bb
                    ctx.expect(bb.w == 600 and bb.h == 300 and x == 0 and y == 0)
                    ctx.expect(rect.w == 600 and rect.h == 300)
                    ctx.expect(page == 7 and zoom == 0.5 and rotation == 0)
                    ctx.expect(gamma == 1.2 and saturation == 0.8)
                    if fail then error("render failed") end
                end,
            },
        }
        local thumbnail = {
            ui = ui,
            _getPageImage = function(self, page)
                configurable.text_wrap, configurable.trim_page, configurable.auto_straighten = false, 3, 0
                local view = self.ui.view
                view.dimen, view.visible_area = { w = 600, h = 300 }, {}
                view.page_scroll, view.hinting, view.footer_visible, view.flipping_visible = false, false, false, false
                view.state.page, view.state.zoom, view.state.rotation, view.state.bbox = page, 0.5, 0, nil
                local bb = buffer(600, 300)
                self.ui.document:drawPage(bb, 0, 0, { w = 600, h = 300 }, page, 0.5, 0, 1.2, 0.8)
                return bb
            end,
        }
        local request = { page = 7, width = 300, height = 200 }
        for _i = 1, 2 do
            ctx.expect(ReaderThumbnail.startTileGeneration(thumbnail, request) == not fail)
            ctx.expect(configurable.text_wrap == 1 and configurable.trim_page == 2)
            ctx.expect(configurable.auto_straighten == 5)
            ctx.expect(ui.view.state.page == 2 and ui.view.state.zoom == 3)
            ctx.expect(ui.view.state.rotation == 90)
            ctx.expect(ui.view.dimen == dimen and ui.view.visible_area == visible_area and ui.view.state.bbox == bbox)
            ctx.expect(ui.view.page_scroll and ui.view.hinting and ui.view.footer_visible and ui.view.flipping_visible)
            ctx.expect(highlight.page_boxes == original_page_boxes and highlight.page_boxes[7] == nil)
            ctx.expect(highlight.visible_boxes == original_visible_boxes and highlight.lighten_factor == 0.2)
            if fail then ctx.expect(rendered.freed) end
            request._zen_sync_tile = nil
            fail = true
        end
        ctx.expect(highlighted == 1 and bookmarked == 1)
    end)

    it("restores the Android EPUB position after a render error", function()
        local ReaderThumbnail = ctx.install_android_thumbnail_dependencies()
        local position, rendered = 0, nil
        local thumbnail = {
            ui = {
                rolling = {},
                document = {
                    getCurrentPos = function() return position end,
                    gotoPos = function(_, pos) position = pos end,
                    drawCurrentViewByPage = function(_, bb)
                        rendered, position = bb, 560
                        error("render failed")
                    end,
                },
            },
        }
        local request = { page = 7, width = 300, height = 200 }
        ctx.expect(ReaderThumbnail.startTileGeneration(thumbnail, request) == false)
        ctx.expect(position == 0 and rendered and rendered.freed)
        ctx.expect(request._zen_sync_tile == nil)
    end)

    it("renders Android PDF Aa thumbnails with reading settings and leaves the live reader intact", function()
        local ReaderThumbnail, buffer = ctx.install_android_thumbnail_dependencies()
        local configurable = { text_wrap = 1, trim_page = 1, auto_straighten = 5 }
        local ui = {
            paging = {}, document = { configurable = configurable },
            view = { highlight_visible = true },
        }
        local rendered
        ZenSpec.replace("modules/reader/widgets/page_browser_preview", { new = function(_self, spec)
            spec.render = function(self)
                ctx.expect(self.ui == ui and self.page == 7 and self.width == 600 and self.height == 800)
                ctx.expect(self.bb_type == "thumbnail type")
                ctx.expect(configurable.text_wrap == 1 and configurable.trim_page == 1 and configurable.auto_straighten == 5)
                self.bb = buffer(self.width, self.height)
                rendered = self.bb
            end
            return spec
        end })
        local thumbnail = setmetatable({ ui = ui, _zen_settings_preview = true, bb_type = "thumbnail type" },
            { __index = ReaderThumbnail })
        local request = { page = 7, width = 150, height = 200 }
        ctx.expect(thumbnail:startTileGeneration(request))
        local tile = request._zen_sync_tile
        ctx.expect(rendered.freed and tile.bb.w == 150 and tile.bb.h == 200 and tile.pageno == 7)
        ctx.expect(configurable.text_wrap == 1 and configurable.trim_page == 1 and configurable.auto_straighten == 5)
    end)

    it("isolates PDF Aa thumbnails from overview thumbnails on tab changes and close", function()
        local PageBrowserWidget = { new = function(_self, spec) return spec end, onClose = function() end }
        ctx.install_widget_dependencies(PageBrowserWidget)
        ZenSpec.replace("apps/reader/modules/readermenu", {})
        ZenSpec.replace("apps/reader/modules/readerconfig", {})
        ZenSpec.applyFeature("modules/reader/page_browser")
        require("apps/reader/modules/readerthumbnail"):onShowPageBrowser()
        local cancelled, cleared, layouts = 0, 0, 0
        local request = { hash = "p1-w150_h200" }
        local thumbnail = {
            req_in_progress = request,
            cancelPageThumbnailRequests = function() cancelled = cancelled + 1 end,
            resetCache = function() cleared = cleared + 1 end,
        }
        local browser = setmetatable({
            _zen_active_tab = "browser", _zen_layout_mode = "carousel", grid = {},
            ui = { paging = {}, thumbnail = thumbnail },
            _zenBuildHeaderTabs = function() end,
            updateLayout = function(self)
                ctx.expect(not self._zen_panel_only_rebuild)
                layouts = layouts + 1
            end,
        }, { __index = PageBrowserWidget })
        browser:_zenSelectTab("aa")
        ctx.expect(thumbnail._zen_settings_preview and cancelled == 1 and cleared == 1)
        ctx.expect(request.hash ~= "p1-w150_h200")
        browser:_zenSelectTab("browser")
        ctx.expect(not thumbnail._zen_settings_preview and cancelled == 2 and cleared == 2)
        browser:_zenSelectTab("aa")
        browser:onClose()
        ctx.expect(not thumbnail._zen_settings_preview and cancelled == 4 and cleared == 4 and layouts == 3)
    end)

    it("invalidates in-flight thumbnails and preserves the preview location after reflow", function()
        local PageBrowserWidget = { new = function(_self, spec) return spec end }
        ctx.install_widget_dependencies(PageBrowserWidget)
        ZenSpec.replace("apps/reader/modules/readermenu", {})
        ZenSpec.replace("apps/reader/modules/readerconfig", {})
        ZenSpec.applyFeature("modules/reader/page_browser")
        require("apps/reader/modules/readerthumbnail"):onShowPageBrowser()
        local request, cancelled, cleared, updated = { hash = "p4-w200_h300" }, false, false, 0
        local panel = {}
        local browser = setmetatable({
            _zen_active_tab = "aa", _zen_preview_xpointer = "paragraph-4", _zen_row_panel = panel,
            focus_page = 4, cur_page = 2, nb_pages = 8, _zen_tile_size = {},
            ui = {
                thumbnail = {
                    req_in_progress = request,
                    cancelPageThumbnailRequests = function(_self, batch) cancelled = batch == nil end,
                    resetCache = function() cleared = true end,
                },
                document = {
                    getPageCount = function() return 12 end,
                    getPageFromXPointer = function(_self, xp) ctx.expect(xp == "paragraph-4"); return 6 end,
                },
                getCurrentPage = function() return 3 end,
            },
            updateEditableStuff = function() end,
            update = function() updated = updated + 1 end,
        }, { __index = PageBrowserWidget })
        browser:_zenRefreshPreview()
        ctx.expect(request.hash ~= "p4-w200_h300" and cancelled and cleared)
        ctx.expect(browser.nb_pages == 12 and browser.cur_page == 3 and browser.focus_page == 6)
        ctx.expect(browser._zen_row_panel == panel and browser._zen_tile_size == nil and updated == 1)
        browser._zen_closed = true
        browser:_zenRefreshPreview()
        ctx.expect(updated == 1)
    end)
end)
