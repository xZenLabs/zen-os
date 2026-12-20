-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Home settings part: widget defaults and the config normalizers every part reads.
return function(H)
    local _ = require("gettext")
    local HomePresets = require("modules/library/home/presets")
    local PresetStore = require("config/preset_store")
    local Registry = require("modules/library/home/components/registry")
    local Pages = require("modules/library/home/pages")
    local library_font = require("common/ui/fonts/library_font")
    local ReadingGoals = require("common/books/reading_goals")

    local MIN_GOALS_FONT_SIZE = 10
    local DEFAULT_GOALS_FONT_SIZE = 11
    local MAX_GOALS_FONT_SIZE = 16
    local DEFAULT_DATETIME_MAX_FONT_SIZE = 36
    local MAX_DATETIME_FONT_SIZE = 160
    local DEFAULT_STATS_FONT_SIZE = 16
    local DEFAULT_STATS_MAX_FONT_SIZE = 18
    local MAX_STATS_FONT_SIZE = 64
    local DEFAULT_DATETIME_FONT_SIZES = { time = 36, date = 12 }
    local DEFAULT_STRIP_CONTROL_TEXT_STYLE = {
        font_face = "default",
        font_size = 10,
        bold = false,
    }

    local DEFAULT_ORDER = {
        "datetime",
        "featured",
        "stats_triplet",
        "reading_goals",
        "strip",
        "quotes",
    }

    local DEFAULT_ENABLED = {
        featured = true,
        quotes = true,
        stats_triplet = true,
        strip = true,
    }

    local DEFAULT_FEATURED_PROGRESS_META = {
        left = "percent",
        right = "total_pages",
    }

    local FEATURED_TEXT_STYLE_DEFAULTS = {
        title = { font_face = "default", font_size = 11, bold = true },
        author = { font_face = "default", font_size = 9, bold = false },
        series = { font_face = "default", font_size = 7, bold = false },
        description = { font_face = "default", font_size = 16, bold = false },
        progress = { font_face = "default", font_size = 7, bold = false },
    }

    local function normalize_order(order)
        if order == "reverse" then return "reverse" end
        return "default"
    end

    local function ensure_featured_text_style(mcfg, key, defaults)
        if type(mcfg.text_styles) ~= "table" then mcfg.text_styles = {} end
        defaults = defaults or FEATURED_TEXT_STYLE_DEFAULTS[key]
        if type(defaults) ~= "table" then return nil end
        if type(mcfg.text_styles[key]) ~= "table" then mcfg.text_styles[key] = {} end
        local style = mcfg.text_styles[key]
        if type(style.font_face) ~= "string" or style.font_face == "" then
            style.font_face = defaults.font_face
        end
        local size = tonumber(style.font_size)
        if not size then
            style.font_size = defaults.font_size
        else
            style.font_size = math.max(6, math.min(40, math.floor(size + 0.5)))
        end
        if style.bold == nil then
            style.bold = defaults.bold
        else
            style.bold = style.bold == true
        end
        return style
    end

    local function ensure_featured_text_styles(mcfg)
        for key, defaults in pairs(FEATURED_TEXT_STYLE_DEFAULTS) do
            if defaults then ensure_featured_text_style(mcfg, key) end
        end
    end

    local function ensure_datetime_text_style(mcfg, key)
        if type(mcfg.text_styles) ~= "table" then mcfg.text_styles = {} end
        if type(mcfg.text_styles[key]) ~= "table" then mcfg.text_styles[key] = {} end
        local style = mcfg.text_styles[key]
        if type(style.font_face) ~= "string" or style.font_face == "" then
            style.font_face = "default"
        end
        local minimum = key == "time" and 8 or 6
        local maximum = key == "time" and 160 or 80
        style.font_size = math.max(minimum, math.min(maximum, math.floor(
            (tonumber(style.font_size) or DEFAULT_DATETIME_FONT_SIZES[key]) + 0.5
        )))
        return style
    end

    local function ensure_module_cfg(dcfg, module_id)
        if type(dcfg.modules) ~= "table" then dcfg.modules = {} end
        if type(dcfg.modules[module_id]) ~= "table" then dcfg.modules[module_id] = {} end
        local mcfg = dcfg.modules[module_id]
        mcfg.show_module_title = nil
        return mcfg
    end

    local function ensure_datetime_cfg(dcfg)
        local mcfg = ensure_module_cfg(dcfg, "datetime")
        mcfg.automatic_font_size = mcfg.automatic_font_size ~= false
        mcfg.max_font_size = math.max(8, math.min(MAX_DATETIME_FONT_SIZE, math.floor(
            (tonumber(mcfg.max_font_size) or DEFAULT_DATETIME_MAX_FONT_SIZE) + 0.5
        )))
        ensure_datetime_text_style(mcfg, "time")
        ensure_datetime_text_style(mcfg, "date")
        return mcfg
    end

    local function ensure_featured_cfg(dcfg, module_id)
        local mcfg = ensure_module_cfg(dcfg, module_id)
        mcfg.order = nil
        if mcfg.show_author == nil then mcfg.show_author = true end
        if mcfg.show_series == nil then mcfg.show_series = true end
        if mcfg.show_description == nil then mcfg.show_description = true end
        if mcfg.show_progress == nil then mcfg.show_progress = true end
        if mcfg.wrap_description_text == nil then mcfg.wrap_description_text = false end
        if mcfg.justify_description_text == nil then mcfg.justify_description_text = false end
        if mcfg.format_description_html == nil then mcfg.format_description_html = false end
        if mcfg.interactive == nil then mcfg.interactive = true end
        if mcfg.show_status_bar == nil then mcfg.show_status_bar = false end
        if mcfg.status_bar_show_bottom_border == nil then mcfg.status_bar_show_bottom_border = true end
        if mcfg.status_bar_bold_text == nil then mcfg.status_bar_bold_text = true end
        ensure_featured_text_styles(mcfg)
        if type(mcfg.progress_meta) ~= "table" then mcfg.progress_meta = {} end
        if mcfg.progress_meta.left == nil and mcfg.progress_meta.right == nil then
            for key, side in pairs(mcfg.progress_meta) do
                if side == "left" and mcfg.progress_meta.left == nil then
                    mcfg.progress_meta.left = key
                elseif side == "right" and mcfg.progress_meta.right == nil then
                    mcfg.progress_meta.right = key
                end
            end
        end
        for side, metric in pairs(DEFAULT_FEATURED_PROGRESS_META) do
            if mcfg.progress_meta[side] ~= "total_pages"
                    and mcfg.progress_meta[side] ~= "current_total"
                    and mcfg.progress_meta[side] ~= "percent"
                    and mcfg.progress_meta[side] ~= "time_left"
                    and mcfg.progress_meta[side] ~= "off" then
                mcfg.progress_meta[side] = metric
            end
        end
        return mcfg
    end

    local function ensure_strip_cfg(dcfg)
        local mcfg = ensure_module_cfg(dcfg, "strip")
        mcfg.order = normalize_order(mcfg.order)
        if mcfg.interactive == nil then mcfg.interactive = true end
        if mcfg.two_rows == nil then mcfg.two_rows = false end
        if type(mcfg.count) ~= "number" then mcfg.count = mcfg.two_rows and 8 or 4 end
        if mcfg.two_rows then
            if mcfg.count < 2 then mcfg.count = 2 end
            if mcfg.count > 10 then mcfg.count = 10 end
        else
            if mcfg.count < 3 then mcfg.count = 3 end
            if mcfg.count > 5 then mcfg.count = 5 end
        end
        if mcfg.show_strip_titles == nil then mcfg.show_strip_titles = false end
        if mcfg.show_badges == nil then mcfg.show_badges = false end
        if mcfg.show_page_indicator == nil then mcfg.show_page_indicator = true end
        if mcfg.center_books == nil then mcfg.center_books = false end
        if type(mcfg.controls) ~= "table" then mcfg.controls = {} end
        if type(mcfg.controls.text_style) ~= "table" then
            mcfg.controls.text_style = {}
        end
        local style = mcfg.controls.text_style
        if type(style.font_face) ~= "string" or style.font_face == "" then
            style.font_face = DEFAULT_STRIP_CONTROL_TEXT_STYLE.font_face
        end
        style.font_size = math.max(6, math.min(24, math.floor(
            (tonumber(style.font_size) or DEFAULT_STRIP_CONTROL_TEXT_STYLE.font_size) + 0.5)))
        style.bold = style.bold == true
        return mcfg
    end

    local function ensure_home_widget_cfg(dcfg)
        ensure_datetime_cfg(dcfg)
        local featured = ensure_featured_cfg(dcfg, "featured")
        if type(featured.default_source) ~= "table" then
            featured.default_source = { kind = "recent" }
        end
        if type(featured.path) ~= "string" then featured.path = nil end
        local stats_triplet = ensure_module_cfg(dcfg, "stats_triplet")
        if stats_triplet.stat_style ~= "outline" and stats_triplet.stat_style ~= "none" then
            stats_triplet.stat_style = "divider"
        end
        stats_triplet.font_size = tonumber(stats_triplet.font_size)
        if stats_triplet.font_size then
            stats_triplet.font_size = math.max(8, math.min(MAX_STATS_FONT_SIZE, math.floor(stats_triplet.font_size + 0.5)))
        end
        stats_triplet.automatic_font_size = stats_triplet.automatic_font_size ~= false
        stats_triplet.max_font_size = math.max(8, math.min(MAX_STATS_FONT_SIZE, math.floor(
            (tonumber(stats_triplet.max_font_size) or DEFAULT_STATS_MAX_FONT_SIZE) + 0.5
        )))
        stats_triplet.font_scale = nil
        local reading_goals = ensure_module_cfg(dcfg, "reading_goals")
        local goals_font_size = tonumber(reading_goals.font_size)
        reading_goals.font_size = goals_font_size
            and math.max(MIN_GOALS_FONT_SIZE,
                math.min(MAX_GOALS_FONT_SIZE, math.floor(goals_font_size + 0.5))) or nil
        reading_goals.automatic_font_size = reading_goals.automatic_font_size ~= false
        reading_goals.max_font_size = math.max(MIN_GOALS_FONT_SIZE,
            math.min(MAX_GOALS_FONT_SIZE, math.floor(
                (tonumber(reading_goals.max_font_size) or MAX_GOALS_FONT_SIZE) + 0.5
            )))
        ensure_module_cfg(dcfg, "quotes")
        ensure_strip_cfg(dcfg)
    end

    local function normalize_legacy(view)
        HomePresets.ensurePresetState(view)
        HomePresets.normalizeFeaturedConfig(view)
        HomePresets.normalizeStripConfig(view)
        if HomePresets.normalizeLayoutGrid then HomePresets.normalizeLayoutGrid(view) end
    end

    -- A page's own settings: quotes, the stats triplet and each widget's.
    local function ensure_page_cfg(view)
        if type(view.middle_stats_triplet) ~= "table" then
            view.middle_stats_triplet = { "today_pages", "today_duration", "streak" }
        end

        if type(view.quotes) ~= "table" then view.quotes = {} end
        local quotes = view.quotes
        if quotes.show_author == nil then quotes.show_author = true end
        if quotes.show_title == nil then quotes.show_title = true end
        if type(quotes.sources) ~= "table" then quotes.sources = { default = true } end
        if quotes.rotation ~= "refresh" then quotes.rotation = "daily" end
        quotes.automatic_font_size = quotes.automatic_font_size == true
        quotes.max_font_size = math.max(4, math.min(32, tonumber(quotes.max_font_size) or 14))
        quotes.use_home_font_size = nil
        local quote_font_size = tonumber(quotes.font_size)
        local quote_font_override = quotes.font_size_override == true
        if quote_font_size == 18 and not quote_font_override then quote_font_size = nil end
        quotes.font_size = quote_font_size and (quote_font_override or quote_font_size ~= 12)
            and math.max(4, math.min(32, math.floor(quote_font_size + 0.5))) or nil
        quotes.font_size_override = quotes.font_size and true or nil

        for _i, comp in ipairs(Registry.list()) do
            ensure_module_cfg(view, comp.id)
        end
        ensure_home_widget_cfg(view)
    end

    -- Home's settings, normalized; Pages.view gives a page's.
    local function ensure_cfg(_config)
        local dcfg = PresetStore.getSettings("home")
        if type(dcfg) ~= "table" or next(dcfg) == nil then
            dcfg = HomePresets.defaultHomePage()
        end
        normalize_legacy(dcfg)
        Pages.normalize(dcfg, DEFAULT_ORDER, DEFAULT_ENABLED)

        if dcfg.show_status_bar == nil then dcfg.show_status_bar = true end
        dcfg.edit_mode = dcfg.edit_mode ~= false
        dcfg.font_size = nil
        dcfg.font_size_override = nil
        dcfg.goals = ReadingGoals.normalize(dcfg.goals)

        Pages.each(dcfg, function(view, i)
            if i > 1 then normalize_legacy(view) end
            ensure_page_cfg(view)
        end)
        return dcfg
    end

    local custom_strip_max_books = 40

    local function responsive_strip_max_books(two_rows)
        local Screen = require("device").screen
        local body_w = Screen:getWidth()
        local side_pad = math.max(2, math.min(
            Screen:scaleBySize(8), math.floor(body_w * 0.025)))
        if side_pad * 2 >= body_w then
            side_pad = math.max(0, math.floor(body_w * 0.04))
        end
        local outer_width = math.max(1, body_w - side_pad * 2)
        local StripCommon = require(
            "modules/library/home/widgets/strip_common")
        return StripCommon.max_books_for_width(outer_width, two_rows)
    end

    local function font_label(face)
        if face == nil or face == "" or face == "default" then return _("default") end
        local ok_fc, FontChooser = pcall(require, "ui/widget/fontchooser")
        return ok_fc and FontChooser.getFontNameText(face) or face
    end

    local function chooser_default_font()
        local font_name = library_font.getFontName()
        if font_name and font_name ~= "" and font_name ~= "cfont" then
            return font_name
        end
        local footer_settings = G_reader_settings:readSetting("footer") or {}
        return footer_settings.text_font_face or "NotoSans-Regular.ttf"
    end

    H.MIN_GOALS_FONT_SIZE = MIN_GOALS_FONT_SIZE
    H.DEFAULT_GOALS_FONT_SIZE = DEFAULT_GOALS_FONT_SIZE
    H.MAX_GOALS_FONT_SIZE = MAX_GOALS_FONT_SIZE
    H.DEFAULT_DATETIME_MAX_FONT_SIZE = DEFAULT_DATETIME_MAX_FONT_SIZE
    H.MAX_DATETIME_FONT_SIZE = MAX_DATETIME_FONT_SIZE
    H.DEFAULT_STATS_FONT_SIZE = DEFAULT_STATS_FONT_SIZE
    H.DEFAULT_STATS_MAX_FONT_SIZE = DEFAULT_STATS_MAX_FONT_SIZE
    H.MAX_STATS_FONT_SIZE = MAX_STATS_FONT_SIZE
    H.DEFAULT_DATETIME_FONT_SIZES = DEFAULT_DATETIME_FONT_SIZES
    H.DEFAULT_STRIP_CONTROL_TEXT_STYLE = DEFAULT_STRIP_CONTROL_TEXT_STYLE
    H.DEFAULT_ORDER = DEFAULT_ORDER
    H.DEFAULT_ENABLED = DEFAULT_ENABLED
    H.FEATURED_TEXT_STYLE_DEFAULTS = FEATURED_TEXT_STYLE_DEFAULTS
    H.ensure_featured_text_style = ensure_featured_text_style
    H.ensure_datetime_text_style = ensure_datetime_text_style
    H.ensure_module_cfg = ensure_module_cfg
    H.ensure_datetime_cfg = ensure_datetime_cfg
    H.ensure_featured_cfg = ensure_featured_cfg
    H.ensure_strip_cfg = ensure_strip_cfg
    H.ensure_cfg = ensure_cfg
    H.custom_strip_max_books = custom_strip_max_books
    H.responsive_strip_max_books = responsive_strip_max_books
    H.font_label = font_label
    H.chooser_default_font = chooser_default_font
end
