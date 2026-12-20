-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- The reader rows of the manifest through the loader. feature_order_spec pins the full order.
local State = require("common/core/state")
describe("reader features at boot", function()
    local LOGGER, READERUI = "common/core/zen_logger", "apps/reader/readerui"
    local BOOT = {
        "stable_page_statistics", "opening_banner", "book_status", "end_book", "screensaver_cover",
        "dict_quick_lookup",
    }
    local LAZY = {
        "reader_references", "library_navigation", "page_browser", "reader_status_on_open",
        "reader_footer", "reader_footer_time_format", "reader_footer_cbz_hide", "reader_flash_cbz",
        "reader_bar_refresh", "margin_hold_guard", "bookmarks", "highlight_names", "night_highlights",
        "highlight_menu",
    }
    local THEMES = { "reader_themes" }
    local calls, given, warnings, real_logger

    local function both(first, second)
        local all = {}
        for _i, id in ipairs(first) do all[#all + 1] = id end
        for _i, id in ipairs(second) do all[#all + 1] = id end
        return all
    end

    -- Every reader feature replaced by one that records its id; ReaderUI counts as loaded.
    local function prepare(failing_id)
        calls, given = {}, {}
        ZenSpec.replace(READERUI, {})
        ZenSpec.unload("common/core/on_require")
        local boot, rows = ZenSpec.featureBoot("stable_page_statistics", "reader_themes")
        ZenSpec.replace("modules/interface/reader_controls/profiles", { install = function() end })
        for _i, row in ipairs(rows) do
            if row.file then
                ZenSpec.replace(row.file, { apply = function(plugin)
                    calls[#calls + 1] = row.id
                    if row.id == failing_id then error("failed " .. row.id) end
                    given[#given + 1] = plugin
                end })
            end
        end
        -- Started in a book: with ReaderUI loaded, only a reader's instance applies the rows on the spot.
        return function(plugin)
            plugin.ui = { document = {} }
            return boot(plugin)
        end
    end

    before_each(function()
        _G.__ZEN_UI_PLUGIN = nil
        State.runtime_patches = nil
        warnings, real_logger = {}, package.loaded[LOGGER]
        ZenSpec.replace(LOGGER, { new = function()
            return { warn = function(...) warnings[#warnings + 1] = { ... } end }
        end })
        ZenSpec.fake("device")
    end)

    after_each(function()
        package.loaded[LOGGER] = real_logger
        _G.__ZEN_UI_PLUGIN = nil
        State.runtime_patches = nil
    end)

    it("applies the core features once and skips the status bar while its flag is off", function()
        local boot = prepare()
        local plugin = { config = { features = { reader_top_status_bar = false } } }

        boot(plugin)
        assert.same(both(both(BOOT, LAZY), THEMES), calls)
        assert.are.equal(#calls, #given)
        for _i, applied_with in ipairs(given) do assert.are.equal(plugin, applied_with) end
        assert.is_nil(_G.__ZEN_UI_PLUGIN)
        assert.is_nil(State.runtime_patches.reader_top_status_bar)

        boot(plugin)
        assert.are.equal(21, #calls)
    end)

    it("records the status bar once its flag is on", function()
        local boot = prepare()

        boot({ config = { features = { reader_top_status_bar = true } } })
        assert.same({ "reader_top_status_bar", "reader_themes" }, { calls[#calls - 1], calls[#calls] })
        assert.is_true(State.runtime_patches.reader_top_status_bar)
    end)

    -- Themes read their flag when they paint, and a theme picked in a book switches them on.
    it("loads themes and records them once, whatever their flag says", function()
        prepare()({ config = { features = { reader_themes = false } } })
        assert.are.equal("reader_themes", calls[#calls])
        assert.is_true(State.runtime_patches.reader_themes)

        State.runtime_patches = nil
        prepare()({ config = { features = { reader_themes = true } } })
        assert.are.equal("reader_themes", calls[#calls])
        assert.is_true(State.runtime_patches.reader_themes)
    end)

    it("loads themes on colour Kindles with the flag off, for their refresh handling", function()
        local boot = prepare()
        ZenSpec.fake("device", {
            isKindle = function() return true end,
            hasColorScreen = function() return true end,
        })

        boot({ config = { features = { reader_themes = false } } })
        assert.are.equal("reader_themes", calls[#calls])
        assert.is_true(State.runtime_patches.reader_themes)
    end)

    it("isolates a feature that fails, leaves the global alone and carries on", function()
        local boot = prepare("book_status")
        local previous = { marker = "previous" }
        _G.__ZEN_UI_PLUGIN = previous

        boot({ config = { features = {} } })
        assert.are.equal(previous, _G.__ZEN_UI_PLUGIN)
        assert.are.equal("end_book", calls[4])
        assert.are.equal(21, #calls)
        assert.are.equal(1, #warnings)
        assert.are.equal("book_status", warnings[1][2])
        assert.matches("failed book_status", warnings[1][3])
    end)

    it("holds the ReaderUI-only features until KOReader first requires ReaderUI", function()
        local boot = prepare()
        ZenSpec.unload(READERUI)

        boot({ config = { features = { reader_top_status_bar = true } } })
        assert.same(BOOT, calls)

        local searchers = package.loaders
        local reader_ui = {}
        package.loaders = { searchers[1], function(name)
            if name == READERUI then return function() return reader_ui end end
        end }
        local ok, loaded = pcall(require, READERUI)
        package.loaders = searchers
        ZenSpec.unload(READERUI)
        assert.is_true(ok, loaded)
        assert.are.equal(reader_ui, loaded)
        assert.are.equal(22, #calls)
        assert.are.equal("reader_top_status_bar", calls[21])
        assert.is_nil(package.preload[READERUI])
    end)
end)
