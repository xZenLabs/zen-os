-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

describe("Automatic font sizes", function()
    local original, home, active_preset, saved_home, stats, saved_stats
    local modules = { "modules/onboarding/pages/auto_font_sizes", "config/preset_store", "config/defaults",
        "modules/library/home/presets", "modules/library/stats/settings",
        "modules/reader/end_book/data" }

    local function default_home()
        return { modules = {
            datetime = { automatic_font_size = true, max_font_size = 36,
                text_styles = { time = { font_face = "default", font_size = 36 } } },
            stats_triplet = { automatic_font_size = true, font_size = 16, max_font_size = 18 },
            strip = { controls = { text_style = { font_face = "default", font_size = 10, bold = false } } },
        }, quotes = { automatic_font_size = true, font_size = 12, max_font_size = 14 } }
    end

    before_each(function()
        original = {}
        for _i, name in ipairs(modules) do original[name] = package.loaded[name] end
        home, active_preset, saved_home, stats, saved_stats = default_home(), "Zen Default", nil, nil, nil
        ZenSpec.replace("config/preset_store", {
            getSettings = function() return home end,
            getActivePreset = function() return active_preset end,
            saveSettings = function(_kind, settings) saved_home = settings end,
        })
        ZenSpec.replace("modules/library/home/presets", {
            defaultHomePage = default_home,
            getBuiltinPresets = function()
                local bookshelf = default_home()
                bookshelf.modules.stats_triplet.font_size = nil
                return { { name = "Zen Default", home_page = default_home() },
                    { name = "Bookshelf", home_page = bookshelf } }
            end,
        })
        stats = { font_size = 15, font_size_override = false, layout = "tabs",
            widgets = { options = { goal_progress = {} } } }
        ZenSpec.replace("modules/library/stats/settings", {
            load = function() return stats end,
            save = function(settings) saved_stats = settings end,
            defaultSettings = function() return { font_size = 15, widgets = { options = {} } } end,
        })
        ZenSpec.replace("config/defaults", {
            library_font = { font_face = "fonts/a.ttf", font_size = 18 },
            book_details = { text_styles = { description = { font_face = "default" } } },
            browser_cover_badges = { badge_size = "normal" },
            navbar = { icon_size = 34, label_size = 20 },
            reader_top_status_bar = { font_face = "default", font_size = 14 },
            page_browser = { toc_font_size = 18, bookmarks_font_size = 18, font_full_page = true },
            reader_pins = { relative_font_size = 0 },
            end_book = { quotes = { automatic_font_size = true, max_font_size = 18 }, modules = {
                featured = { navigation_actions = { "next" } },
                stats_triplet = { max_font_size = 22, label_scale = 0.7,
                    text_styles = { label = { font_face = "default", font_size = 14, bold = false } } },
            } },
        })
        ZenSpec.replace("modules/reader/end_book/data", {
            FEATURED_TEXT_STYLES = { title = { font_face = "default", font_size = 15, bold = true } },
        })
        ZenSpec.unload("modules/onboarding/pages/auto_font_sizes")
    end)

    after_each(function()
        for _i, name in ipairs(modules) do package.loaded[name] = original[name] end
    end)

    local function apply(config)
        return require("modules/onboarding/pages/auto_font_sizes").apply(config)
    end

    it("leaves shipped sizes alone without writing any store", function()
        local config = require("common/core/utils").deepcopy(require("config/defaults"))

        assert.is_false(apply(config))
        assert.are.same(require("config/defaults"), config)
        assert.is_nil(saved_home)
        assert.is_nil(saved_stats)
    end)

    it("returns interface sizes to their shipped values and keeps faces, weights and other sizes", function()
        local config = {
            library_font = { font_face = "fonts/custom.ttf", font_size = 30 },
            book_details = { text_styles = { description = { font_face = "fonts/custom.ttf", font_size = 22 } } },
            browser_cover_badges = { badge_size = "large", badge_font_size = 12 },
            opening_banner = { font_size = 9 },
            navbar = { icon_size = 40, label_size = 26 },
            reader_top_status_bar = { font_face = "fonts/custom.ttf", font_size = 20 },
            page_browser = { toc_font_size = 30, bookmarks_font_size = 12, font_full_page = false },
            reader_pins = { relative_font_size = 4, font_size = 20 },
            end_book = { quotes = { automatic_font_size = false, max_font_size = 30 }, modules = {
                featured = { text_styles = { title = { font_face = "fonts/custom.ttf", font_size = 30, bold = false } } },
                stats_triplet = { max_font_size = 40, label_scale = 0.7,
                    text_styles = { label = { font_face = "default", font_size = 20, bold = true } } },
                strip = { controls = { text_style = { font_size = 18 } } },
            } },
        }

        assert.is_true(apply(config))

        assert.are.same({ font_face = "fonts/custom.ttf", font_size = 18 }, config.library_font)
        assert.are.same({ font_face = "fonts/custom.ttf" }, config.book_details.text_styles.description)
        assert.are.same({ badge_size = "large" }, config.browser_cover_badges)
        assert.are.same({}, config.opening_banner)
        assert.are.same({ icon_size = 40, label_size = 20 }, config.navbar)
        assert.are.same({ font_face = "fonts/custom.ttf", font_size = 14 }, config.reader_top_status_bar)
        assert.are.same({ toc_font_size = 18, bookmarks_font_size = 18, font_full_page = false }, config.page_browser)
        assert.are.same({ relative_font_size = 4, font_size = 20 }, config.reader_pins)
        assert.are.same({ automatic_font_size = true, max_font_size = 18 }, config.end_book.quotes)
        local modules_cfg = config.end_book.modules
        assert.are.same({ font_face = "fonts/custom.ttf", font_size = 15, bold = false },
            modules_cfg.featured.text_styles.title)
        assert.are.equal(22, modules_cfg.stats_triplet.max_font_size)
        assert.are.same({ font_face = "default", font_size = 14, bold = true },
            modules_cfg.stats_triplet.text_styles.label)
        assert.are.same({}, modules_cfg.strip.controls.text_style)
        assert.is_nil(require("config/defaults").end_book.modules.featured.text_styles)
    end)

    it("switches Home widgets back to automatic sizing", function()
        home.modules.datetime.automatic_font_size = false
        home.modules.datetime.max_font_size = 90
        home.modules.datetime.text_styles.time = { font_face = "fonts/clock.ttf", font_size = 60 }
        home.modules.stats_triplet = { automatic_font_size = false, font_size = 24, max_font_size = 30,
            font_size_override = true }
        home.modules.strip.controls.text_style = { font_face = "default", font_size = 16, bold = true }
        home.modules.reading_goals = { font_size = 14, font_size_override = true }
        home.quotes = { font_size = 20, font_size_override = true, max_font_size = 28 }

        assert.is_true(apply({}))

        assert.are.equal(home, saved_home)
        assert.are.same({ automatic_font_size = true, max_font_size = 36,
            text_styles = { time = { font_face = "fonts/clock.ttf", font_size = 36 } } }, home.modules.datetime)
        assert.are.same({ automatic_font_size = true, font_size = 16, max_font_size = 18,
            font_size_override = true }, home.modules.stats_triplet)
        assert.are.same({ font_face = "default", font_size = 10, bold = true },
            home.modules.strip.controls.text_style)
        assert.are.same({}, home.modules.reading_goals)
        assert.are.same({ automatic_font_size = true, font_size = 12, max_font_size = 14,
            font_size_override = true }, home.quotes)
    end)

    it("treats the override flag Home stores beside a shipped size as unchanged", function()
        home.modules.stats_triplet.font_size_override = true

        assert.is_false(apply({}))
        assert.is_nil(saved_home)
    end)

    it("measures Home against the active built-in preset", function()
        active_preset = "Bookshelf"
        home.modules.stats_triplet.font_size = nil
        assert.is_false(apply({}))

        home.modules.stats_triplet.font_size = 24
        assert.is_true(apply({}))
        assert.is_nil(saved_home.modules.stats_triplet.font_size)
    end)

    it("does not create a Home store that was never set up", function()
        home = {}

        assert.is_false(apply({}))
        assert.is_nil(saved_home)
    end)

    it("clears Stats size overrides", function()
        stats.font_size = 22
        stats.widgets.options.goal_progress = { font_size = 18, font_size_override = true }

        assert.is_true(apply({}))

        assert.are.equal(stats, saved_stats)
        assert.are.equal(15, stats.font_size)
        assert.are.same({}, stats.widgets.options.goal_progress)
        assert.are.equal("tabs", stats.layout)
    end)
end)
