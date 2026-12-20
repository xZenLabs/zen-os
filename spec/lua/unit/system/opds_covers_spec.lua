-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- OPDS browser: cover cache, prefetch and the cover worker.
describe("OPDS header", function()
    local fx = require("fixtures/opds_header")()

    it("reuses persisted covers after closing and decodes them at the requested size", function()
        local start_cover_queue = fx.patch.start_cover_queue
        local entry = { cover_url = "https://example.test/cached.jpg" }
        local updated = 0
        local item = { entry = entry, cover_w = 80, cover_h = 120,
            widget = { update = function() updated = updated + 1 end } }
        local halt = start_cover_queue({ item })
        fx.scheduled[1].callback()
        fx.scheduled[2].callback()
        assert.are.equal("image-bytes", fx.cover_bytes[entry.cover_url])
        local old_bb = entry.cover_bb
        local browser = setmetatable({ item_table = { entry }, _zen_halt = halt }, { __index = fx.Browser })
        browser:onCloseWidget()
        assert.is_true(old_bb.freed)
        assert.is_nil(entry.cover_bb)

        local width, height
        package.loaded["ui/renderimage"].renderImageData = function(_self, _bytes, _length, _animated, w, h)
            width, height = w, h
            return { free = function() end }
        end
        item.cover_w, item.cover_h = 160, 240
        halt = start_cover_queue({ item })
        fx.scheduled[#fx.scheduled].callback()
        halt()
        assert.are.equal(160, width)
        assert.are.equal(240, height)
        assert.are.equal(1, fx.subprocess_runs)
        assert.are.equal(2, updated)
        assert.are.equal(0, fx.standby)
    end)

    it("warms exactly the next local page without repainting it", function()
        local warm_next_page = fx.patch.warm_next_page
        local start_cover_queue = fx.patch.start_cover_queue
        local browser = { page = 1, perpage = 2, _zen_cover_size = { w = 80, h = 120 }, item_table = {} }
        for index = 1, 6 do browser.item_table[index] = { cover_url = "https://example.test/" .. index } end
        local queue, keep = {}, {}
        warm_next_page(browser, queue, keep)
        assert.are.equal(2, #queue)
        assert.are.equal(browser.item_table[3], queue[1].entry)
        assert.are.equal(browser.item_table[4], queue[2].entry)
        local halt = start_cover_queue(queue)
        fx.scheduled[1].callback()
        fx.scheduled[2].callback()
        fx.scheduled[3].callback()
        halt()
        assert.is_truthy(browser.item_table[3].cover_bb)
        assert.is_truthy(browser.item_table[4].cover_bb)
        assert.is_nil(browser.item_table[5].cover_bb)
        assert.are.equal(2, fx.subprocess_runs)
        assert.are.equal(0, fx.standby)
    end)

    it("prefetches one remote feed and its next-page covers without changing the visible catalog", function()
        local warm_next_page = fx.patch.warm_next_page
        local start_cover_queue = fx.patch.start_cover_queue
        local browser = setmetatable({
            page = 1, perpage = 2, _zen_cover_size = { w = 80, h = 120 },
            catalog_title = "Visible", search_url = "/visible-search", facet_groups = { visible = {} },
            item_table = { {}, {}, hrefs = { next = "/next" } },
            catalog_items = {
                { title = "Next 1", thumbnail = "https://example.test/next-1", acquisitions = {{}} },
                { title = "Next 2", thumbnail = "https://example.test/next-2", acquisitions = {{}} },
                { title = "Later", thumbnail = "https://example.test/later", acquisitions = {{}} },
            },
        }, { __index = fx.Browser })
        local queue, keep = {}, {}
        warm_next_page(browser, queue, keep)
        assert.are.equal(1, #queue)
        fx.pipe_bytes, fx.pipe_size = "{}", 2
        local halt = start_cover_queue(queue)
        fx.scheduled[1].callback()
        fx.scheduled[2].callback()
        assert.are.equal(3, #queue)
        assert.are.equal("Visible", browser.catalog_title)
        assert.are.equal("/visible-search", browser.search_url)
        assert.are.same({ visible = {} }, browser.facet_groups)
        assert.are.equal(2, #browser.item_table)
        fx.pipe_bytes, fx.pipe_size = "image-bytes", 11
        fx.scheduled[3].callback()
        fx.scheduled[4].callback()
        halt()
        assert.is_truthy(fx.cover_bytes["https://example.test/next-1"])
        assert.is_truthy(fx.cover_bytes["https://example.test/next-2"])
        assert.is_nil(fx.cover_bytes["https://example.test/later"])
        browser.fetchFeed = function() error("Prefetched feed should be used once") end
        assert.is_true(browser:parseFeed("/next").is_opds2)
        assert.is_nil(browser._zen_prefetched_feed)
    end)

    it("does not start background prefetching while offline", function()
        fx.NetworkMgr.connected = false
        local warm_next_page = fx.patch.warm_next_page
        local start_cover_queue = fx.patch.start_cover_queue
        local browser = { page = 1, perpage = 2, _zen_cover_size = { w = 80, h = 120 },
            item_table = { {}, {}, hrefs = { next = "/next" } } }
        local queue = {}
        warm_next_page(browser, queue, {})
        assert.are.equal(0, #queue)
        local halt = start_cover_queue({{
            entry = { cover_url = "https://example.test/offline" }, cover_w = 80, cover_h = 120,
        }})
        fx.scheduled[1].callback()
        halt()
        assert.are.equal(0, fx.subprocess_runs)
        assert.are.equal(0, fx.connection_requests)
        assert.are.equal(0, fx.standby)
    end)

    it("uses warmed bitmaps immediately on a page turn and retires the previous page", function()
        local entries = {}
        for index = 1, 18 do
            local url = "https://example.test/cover-" .. index
            entries[index] = { title = "Book " .. index, cover_url = url }
            fx.cover_bytes[url] = "image-bytes"
        end
        local browser = setmetatable({
            paths = {{ url = "https://example.test/opds" }}, page = 1, item_table = entries,
            inner_dimen = { w = 600, h = 800 },
            item_group = { clear = function(self) for index = #self, 1, -1 do self[index] = nil end end },
            page_info = { resetLayout = function() end },
            return_button = { resetLayout = function() end },
            content_group = { resetLayout = function() end },
            moveFocusTo = function(self, x, y) self.selected = { x = x, y = y } end,
        }, { __index = fx.Browser })
        browser:init()
        browser.title_bar.getHeight = function() return 30 end
        browser:updateItems()
        assert.are.equal(9, browser.perpage)
        assert.is_truthy(entries[1].cover_bb)
        assert.is_nil(entries[10].cover_bb)
        fx.scheduled[#fx.scheduled].callback()
        local previous_bb, warmed_bb = entries[1].cover_bb, entries[10].cover_bb
        assert.is_truthy(warmed_bb)
        browser.page = 2
        browser:updateItems()
        assert.are.equal(warmed_bb, entries[10].cover_bb)
        assert.is_false(warmed_bb.freed == true)
        assert.is_true(previous_bb.freed)
        assert.is_nil(entries[1].cover_bb)
        assert.are.equal(0, fx.subprocess_runs)
        browser:onCloseWidget()
        assert.is_true(warmed_bb.freed)
    end)

    it("respects rounded cover corners in the book popup for images and placeholders", function()
        local FrameContainer = package.loaded["ui/widget/container/framecontainer"]
        for _i, name in ipairs({
            "ui/widget/buttondialog", "ui/widget/confirmbox", "ui/widget/container/leftcontainer",
            "ui/widget/notification", "opdspse", "ui/widget/textviewer", "socket.url", "util",
        }) do
            ZenSpec.replace(name, FrameContainer)
        end
        package.loaded["ui/uimanager"].show = function() end
        function FrameContainer:paintTo(bb, x, y)
            self.dimen = { w = 82, h = 122 }
            bb:paintRect(x, y, 82, 122, 0)
            bb:paintRect(x + 1, y + 1, 80, 120, 3)
        end

        local browser = setmetatable({}, { __index = fx.Browser })
        for _i, has_cover in ipairs({ false, true }) do
            local item = { title = "Book", acquisitions = {}, cover_bb = has_cover and {} or nil }
            browser:showDownloads(item)
            local cover = browser.download_dialog._added_widgets[1][1][1]
            setmetatable(cover, { __index = FrameContainer })
            assert.are.equal(item.cover_bb, cover[1].image)
            if has_cover then assert.is_false(cover[1].image_disposable) end

            for _j, rounded in ipairs({ false, true, false }) do
                _G.ZEN_SPEC_PLUGIN.config.features = { browser_cover_rounded_corners = rounded }
                local pixels = {}
                local bb = { paintRect = function(_self, x, y, w, h, color)
                    for py = y, y + h - 1 do
                        for px = x, x + w - 1 do
                            assert.is_true(px >= 30 and px < 112 and py >= 40 and py < 162)
                            pixels[py * 1000 + px] = color
                        end
                    end
                end }
                cover:paintTo(bb, 30, 40)
                for _k, corner in ipairs({ {30, 40}, {111, 40}, {30, 161}, {111, 161} }) do
                    assert.are.equal(rounded and 4 or 0, pixels[corner[2] * 1000 + corner[1]])
                end
                assert.are.equal(0, pixels[40 * 1000 + 71])
                assert.are.equal(0, pixels[100 * 1000 + 30])
                assert.are.equal(rounded and 0 or 3, pixels[42 * 1000 + 32])
                assert.are.equal(3, pixels[100 * 1000 + 71])
            end
        end
    end)

    it("loads covers through a subprocess and keeps only the visible page cache", function()
        local start_cover_queue = fx.patch.start_cover_queue
        local prune_cover_cache = fx.patch.prune_cover_cache
        local cover_cache = fx.patch.cover_cache
        local updated = 0
        local entry = { cover_url = "https://example.test/current.jpg" }

        start_cover_queue({{
            entry = entry,
            widget = { update = function() updated = updated + 1 end },
            cover_w = 80,
            cover_h = 120,
        }})
        fx.scheduled[1].callback()
        assert.are.equal(0, updated)
        fx.scheduled[2].callback()

        assert.are.equal(0, fx.trapper_wraps)
        assert.are.equal(1, fx.subprocess_runs)
        assert.are.equal(1, updated)
        assert.are.equal(1, fx.fd_closes)
        assert.are.equal(0, fx.standby)
        assert.is_table(entry.cover_bb)

        local stale = { free = function(self) self.freed = true end }
        local stale_entry = {
            cover_url = "https://example.test/stale.jpg",
            cover_bb = stale,
        }
        cover_cache[stale_entry.cover_url] = { bb = stale }
        prune_cover_cache({ [entry.cover_url] = true }, { entry, stale_entry })

        assert.is_true(stale.freed)
        assert.is_nil(stale_entry.cover_bb)
        assert.are.equal(entry.cover_bb, cover_cache[entry.cover_url].bb)
    end)

    it("leaves header taps available while a slow cover is downloading", function()
        fx.process_done, fx.pipe_size = false, 0
        local start_cover_queue = fx.patch.start_cover_queue
        local updated = 0
        local entry = { cover_url = "https://example.test/slow.jpg" }
        local browser = setmetatable({
            paths = {{ url = "/catalog" }},
            search_url = "/search",
            onReturn = function() fx.returned = fx.returned + 1 end,
            searchCatalog = function() fx.searched = fx.searched + 1 end,
        }, { __index = fx.Browser })
        browser:init()
        local halt = start_cover_queue({{
            entry = entry,
            widget = { update = function() updated = updated + 1 end },
            cover_w = 80, cover_h = 120,
        }})
        fx.scheduled[1].callback()
        fx.scheduled[2].callback()
        browser._zen_opds_header_buttons[1].callback()
        browser._zen_opds_header_buttons[3].callback()

        assert.are.equal(0, fx.trapper_wraps)
        assert.are.equal(0, fx.pipe_reads)
        assert.are.equal(0, updated)
        assert.are.equal(1, fx.returned)
        assert.are.equal(1, fx.searched)
        assert.are.equal(1, fx.standby)

        fx.pipe_size = #fx.pipe_bytes -- The child can still be writing a cover larger than the pipe.
        fx.scheduled[3].callback()
        assert.are.equal(1, updated)
        assert.are.equal(1, fx.pipe_reads)
        assert.are.equal(0, fx.standby)
        fx.process_done = true
        fx.scheduled[4].callback() -- Reap the child after its output was read.
        halt()
    end)

    it("cancels pending covers on close without repainting stale widgets", function()
        fx.process_done, fx.pipe_size = false, 0
        local start_cover_queue = fx.patch.start_cover_queue
        local cover_cache = fx.patch.cover_cache
        local updated = 0
        local entry = { cover_url = "https://example.test/cancelled.jpg" }
        local browser = setmetatable({ item_table = { entry } }, { __index = fx.Browser })
        browser._zen_halt = start_cover_queue({{
            entry = entry,
            widget = { update = function() updated = updated + 1 end },
            cover_w = 80, cover_h = 120,
        }})
        fx.scheduled[1].callback()
        local poll = fx.scheduled[2].callback
        browser:onCloseWidget()
        poll() -- Even an already queued callback must ignore the closed page.

        assert.is_true(fx.unscheduled[poll])
        assert.are.equal(1, fx.terminated)
        assert.are.equal(1, fx.fd_closes)
        assert.are.equal(0, fx.standby)
        assert.are.equal(0, updated)
        assert.are.equal(0, fx.pipe_reads)
        assert.is_nil(cover_cache[entry.cover_url])
        assert.is_nil(browser._zen_halt)
        fx.process_done = true
        fx.scheduled[3].callback()
    end)

    it("can cancel before the first cover worker starts", function()
        local start_cover_queue = fx.patch.start_cover_queue
        local halt = start_cover_queue({{
            entry = { cover_url = "https://example.test/not-started.jpg" },
        }})
        halt()
        fx.scheduled[1].callback()
        assert.are.equal(0, fx.subprocess_runs)
        assert.are.equal(0, fx.standby)
    end)

    it("reads a large cover from a real background process after a slow fetch", function()
        local start_cover_queue = fx.patch.start_cover_queue
        local worker_util = package.loaded["ffi/util"]
        for name in pairs(worker_util) do worker_util[name] = fx.native_util[name] end
        worker_util.writeToFD = fx.native_util.writeToFD
        package.loaded.ffi.C.close = fx.native_ffi.C.close
        local bytes = string.rep("cover", 128 * 1024)
        local function sink(chunks)
            return function(chunk) if chunk then chunks[#chunks + 1] = chunk end; return 1 end
        end
        ZenSpec.replace("ltn12", { sink = { table = sink } })
        ZenSpec.replace("socketutil", { set_timeout = function() end, reset_timeout = function() end, table_sink = sink })
        ZenSpec.replace("socket.http", { request = function(request)
            fx.native_util.usleep(200000)
            request.sink(bytes)
            return 1, 200, {}
        end })
        local updated, received = 0, nil
        local entry = { cover_url = "https://example.test/large.jpg" }
        package.loaded["ui/renderimage"].renderImageData = function(_, data)
            received = data
            return { free = function() end }
        end
        local halt = start_cover_queue({{
            entry = entry,
            widget = { update = function() updated = updated + 1 end },
            cover_w = 80, cover_h = 120,
        }})
        fx.scheduled[1].callback()
        local poll = fx.scheduled[2].callback
        poll()
        assert.are.equal(0, updated)
        assert.are.equal(1, fx.standby)
        for _i = 1, 20 do
            fx.native_util.usleep(50000)
            poll()
            if updated > 0 then break end
        end
        halt()
        assert.are.equal(1, updated)
        assert.are.equal(#bytes, received and #received)
        assert.are.equal(bytes, received)
        assert.are.equal(0, fx.standby)
    end)

    it("skips failed workers and empty responses without holding standby", function()
        local start_cover_queue = fx.patch.start_cover_queue
        local cover_cache = fx.patch.cover_cache
        local updated = 0
        for _i, failure in ipairs({ "fork", "http" }) do
            fx.spawn_failed = failure == "fork"
            fx.pipe_bytes, fx.pipe_size = "", 0
            local entry = { cover_url = "https://example.test/" .. failure .. ".jpg" }
            start_cover_queue({{
                entry = entry,
                widget = { update = function() updated = updated + 1 end },
                cover_w = 80, cover_h = 120,
            }})
            fx.scheduled[#fx.scheduled].callback()
            if not fx.spawn_failed then fx.scheduled[#fx.scheduled].callback() end
            assert.is_true(cover_cache[entry.cover_url].failed)
            assert.is_nil(entry.cover_bb)
            assert.are.equal(0, fx.standby)
        end
        -- Each failure repaints its item so the generated placeholder replaces the grey box.
        assert.are.equal(2, updated)
        assert.are.equal(2, fx.subprocess_runs)

        -- Another book with the same broken cover reuses the cached failure and repaints too.
        start_cover_queue({{
            entry = { cover_url = "https://example.test/http.jpg" },
            widget = { update = function() updated = updated + 1 end },
            cover_w = 80, cover_h = 120,
        }})
        fx.scheduled[#fx.scheduled].callback()
        assert.are.equal(3, updated)
        assert.are.equal(2, fx.subprocess_runs)
    end)

    it("draws a title and author placeholder for books without a usable cover", function()
        local build_cover_widget = fx.patch.build_cover_widget
        local cover_cache = fx.patch.cover_cache
        local function content(widget) return widget[1][1] end

        local missing = content(build_cover_widget({ title = "Book", author = "Author" }, 82, 122))
        assert.are.same({ title = "Book", authors = "Author" }, missing.image.metadata)
        assert.is_true(missing.image.no_fallback)
        assert.are.equal(80, missing.image.w)
        assert.are.equal(120, missing.image.h)
        assert.is_true(missing.image_disposable)

        local entry = { text = "Untitled", cover_url = "https://example.test/broken.jpg" }
        assert.is_nil(content(build_cover_widget(entry, 82, 122)).image) -- Still loading.
        cover_cache[entry.cover_url] = { failed = true }
        local failed = content(build_cover_widget(entry, 82, 122))
        assert.are.same({ title = "Untitled", authors = "" }, failed.image.metadata)
        cover_cache[entry.cover_url] = nil
    end)
end)
