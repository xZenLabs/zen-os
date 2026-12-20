-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

describe("stable page statistics", function()
    local saved_plugin, saved_settings

    before_each(function()
        saved_plugin, saved_settings = _G.ZEN_SPEC_PLUGIN, G_reader_settings
        _G.ZEN_SPEC_PLUGIN = nil
        ZenSpec.unload("modules/reader/stable_page_statistics")
    end)

    after_each(function()
        _G.ZEN_SPEC_PLUGIN, _G.G_reader_settings = saved_plugin, saved_settings
    end)

    it("freezes finished books once for fresh and existing installs while preserving later choices", function()
        local existing = function()
            return { statistics = { freeze_finished_books = false, is_enabled = false, min_sec = 12, max_sec = 90 } }
        end
        -- KOReader v2026.03 has no settings_key and stores the settings under "statistics".
        for _i, case in ipairs({ { {}, "statistics" }, { existing(), "statistics" }, { {} }, { existing() } }) do
            local initial = case[1]
            local defaults = { freeze_finished_books = false, is_enabled = true, min_sec = 5, max_sec = 120 }
            local expected = initial.statistics or defaults
            local Statistics = {
                name = "statistics", settings_key = case[2], default_settings = defaults,
                insertDB = function() end,
            }
            ZenSpec.replace("pluginloader", { loadPlugins = function() return { Statistics } end })
            _G.G_reader_settings = ZenSpec.memorySettings(initial)
            local saves = 0
            local plugin = { config = { _meta = {} }, saveConfig = function() saves = saves + 1 end }
            _G.ZEN_SPEC_PLUGIN = plugin
            ZenSpec.applyFeature("modules/reader/stable_page_statistics")
            local settings = G_reader_settings:readSetting("statistics")
            assert.is_table(settings)
            assert.is_true(settings.freeze_finished_books)
            assert.equals(expected.is_enabled, settings.is_enabled)
            assert.equals(expected.min_sec, settings.min_sec)
            assert.equals(expected.max_sec, settings.max_sec)
            assert.is_true(plugin.config._meta.statistics_freeze_finished_default_applied)

            settings.freeze_finished_books = false
            Statistics._zen_stable_page_stats = nil -- Simulate the next KOReader session.
            ZenSpec.unload("modules/reader/stable_page_statistics")
            ZenSpec.applyFeature("modules/reader/stable_page_statistics")
            assert.is_false(settings.freeze_finished_books)
            assert.equals(1, saves)
        end
    end)

    it("uses the active page-map count as KOReader's statistics target", function()
        local inserted_pagecount
        local Statistics = {
            name = "statistics",
            insertDB = function(_self, pagecount)
                inserted_pagecount = pagecount
            end,
        }
        ZenSpec.replace("pluginloader", {
            loadPlugins = function() return { Statistics } end,
        })
        ZenSpec.applyFeature("modules/reader/stable_page_statistics")

        local use_labels = true
        local stats = setmetatable({
            ui = {
                document = {},
                pagemap = {
                    wantsPageLabels = function() return use_labels end,
                    getCurrentPageLabel = function() return "12", 12, 321 end,
                },
            },
        }, { __index = Statistics })

        stats:insertDB(654)
        assert.are.equal(321, inserted_pagecount)

        use_labels = false
        stats:insertDB(654)
        assert.are.equal(654, inserted_pagecount)
    end)

    it("saves statistics after the reader document is closed without changing page units", function()
        local inserted_pagecounts, label_reads = {}, 0
        local Statistics = {
            name = "statistics",
            insertDB = function(self, pagecount)
                table.insert(inserted_pagecounts, pagecount or self.data.pages)
            end,
            onSaveSettings = function(self) self:insertDB() end,
            getCurrentStat = function(self)
                self:insertDB()
                return "current statistics"
            end,
        }
        ZenSpec.replace("pluginloader", {
            loadPlugins = function() return { Statistics } end,
        })
        ZenSpec.applyFeature("modules/reader/stable_page_statistics")

        local document = {
            getPageMapCurrentPageLabel = function() return "12", 12, 321 end,
        }
        local ui = { document = document }
        ui.pagemap = {
            ui = ui,
            wantsPageLabels = function() return true end,
            getCurrentPageLabel = function(self)
                label_reads = label_reads + 1
                return self.ui.document:getPageMapCurrentPageLabel()
            end,
        }
        local stats = setmetatable({
            id_curr_book = 1,
            is_doc_not_frozen = true,
            data = { pages = 654 },
            document = document,
            ui = ui,
        }, { __index = Statistics })

        stats:onSaveSettings()
        ui.document = nil
        stats:onSaveSettings()
        assert.are.equal("current statistics", stats:getCurrentStat())
        assert.are.same({ 321, 321, 321 }, inserted_pagecounts)
        assert.are.equal(1, label_reads)
    end)

    it("keeps averages and time estimates in the database page unit", function()
        local Statistics = {
            name = "statistics",
            insertDB = function() end,
            initData = function(self) self.data.pages = 1000 end,
            onPageUpdate = function(self)
                self.mem_read_pages = 10
                self.mem_read_time = 200
            end,
            getTimeForPages = function(_self, pages) return pages end,
        }
        ZenSpec.replace("pluginloader", {
            loadPlugins = function() return { Statistics } end,
        })
        ZenSpec.applyFeature("modules/reader/stable_page_statistics")

        local stats = setmetatable({
            id_curr_book = 1,
            is_doc_not_frozen = true,
            data = { pages = 1000, _zen_statistics_page_count = 300 },
            book_read_pages = 30,
            book_read_time = 1800,
        }, { __index = Statistics })

        stats:initData()
        assert.are.equal(300, stats._zen_statistics_page_count)
        assert.are.equal(30, stats:getTimeForPages(100))

        stats:onPageUpdate(2)
        assert.is_true(math.abs(stats.avg_time - 2000 / 33) < 0.001)
    end)

    it("uses stable positions inside KOReader's current-book calculations", function()
        local inserted_pagecount
        local Statistics = {
            name = "statistics",
            insertDB = function(_self, pagecount)
                inserted_pagecount = pagecount
            end,
            getCurrentStat = function(self)
                self:insertDB()
                self.data.pages = self.document:getPageCount()
                return {
                    current = self.ui:getCurrentPage(),
                    total = self.data.pages,
                }
            end,
        }
        ZenSpec.replace("pluginloader", {
            loadPlugins = function() return { Statistics } end,
        })
        ZenSpec.applyFeature("modules/reader/stable_page_statistics")

        local document = { getPageCount = function() return 1000 end }
        local ui = {
            document = document,
            getCurrentPage = function() return 500 end,
            pagemap = {
                wantsPageLabels = function() return true end,
                getCurrentPageLabel = function() return "150", 150, 300 end,
            },
        }
        local stats = setmetatable({
            id_curr_book = 1,
            is_doc_not_frozen = true,
            data = { pages = 1000 },
            document = document,
            ui = ui,
        }, { __index = Statistics })

        assert.are.same({ current = 150, total = 300 }, stats:getCurrentStat())
        assert.are.equal(300, inserted_pagecount)
        assert.are.equal(1000, stats.data.pages)
        assert.are.equal(1000, document:getPageCount())
        assert.are.equal(500, ui:getCurrentPage())
    end)
end)
