-- Home settings: defaults, per-widget normalization, rows and the stats they need.
return function(ctx)
    local ConfigManager = require("config/manager")
    local HomePresets = require("modules/library/home/presets")
    local ReadingGoals = require("common/books/reading_goals")
    local PresetStore = require("config/preset_store")
    local Registry = require("modules/library/home/components/registry")
    local DEFAULT_GOALS_FONT_SIZE = 11
    local DEFAULT_STATS_FONT_SIZE = 18
    local DEFAULT_STATS_MAX_FONT_SIZE = 18
    local MAX_STATS_FONT_SIZE = 64
    local DEFAULT_DATETIME_FONT_SIZES = { time = 48, date = 18 }

    local DEFAULT_ROW_ORDER = {
        "datetime",
        "featured",
        "stats_triplet",
        "reading_goals",
        "strip",
        "quotes",
    }

    local DEFAULT_ROW_ENABLED = {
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

    local function ensure_featured_text_style(mcfg, key)
        if type(mcfg.text_styles) ~= "table" then mcfg.text_styles = {} end
        local defaults = FEATURED_TEXT_STYLE_DEFAULTS[key]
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

    local function ensure_module_cfg(dcfg, module_id)
        if type(dcfg.modules) ~= "table" then dcfg.modules = {} end
        if type(dcfg.modules[module_id]) ~= "table" then dcfg.modules[module_id] = {} end
        local mcfg = dcfg.modules[module_id]
        mcfg.show_module_title = nil
        return mcfg
    end

    local function ensure_featured_module_cfg(dcfg, module_id)
        local mcfg = ensure_module_cfg(dcfg, module_id)
        mcfg.order = normalize_order(mcfg.order)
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

    local function ensure_strip_module_cfg(dcfg)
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
        if mcfg.center_books == nil then mcfg.center_books = false end
        return mcfg
    end

    local function ensure_home_widget_cfg(dcfg)
        local datetime = ensure_module_cfg(dcfg, "datetime")
        datetime.automatic_font_size = datetime.automatic_font_size ~= false
        if type(datetime.text_styles) ~= "table" then datetime.text_styles = {} end
        for key, default_size in pairs(DEFAULT_DATETIME_FONT_SIZES) do
            if type(datetime.text_styles[key]) ~= "table" then
                datetime.text_styles[key] = {}
            end
            local style = datetime.text_styles[key]
            if type(style.font_face) ~= "string" or style.font_face == "" then
                style.font_face = "default"
            end
            local minimum = key == "time" and 8 or 6
            local maximum = key == "time" and 160 or 80
            style.font_size = math.max(minimum, math.min(
                maximum, math.floor((tonumber(style.font_size) or default_size) + 0.5)
            ))
        end
        local featured = ensure_featured_module_cfg(dcfg, "featured")
        if type(featured.default_source) ~= "table" then
            featured.default_source = { kind = "recent" }
        end
        if type(featured.path) ~= "string" then featured.path = nil end
        local stats_triplet = ensure_module_cfg(dcfg, "stats_triplet")
        if stats_triplet.stat_style ~= "outline" and stats_triplet.stat_style ~= "none" then
            stats_triplet.stat_style = "divider"
        end
        local stats_font_size = tonumber(stats_triplet.font_size)
            or tonumber(stats_triplet.font_scale) and DEFAULT_STATS_FONT_SIZE * stats_triplet.font_scale / 100
        local stats_font_override = stats_triplet.font_size_override == true
        stats_triplet.font_size = stats_font_size
            and (stats_font_override or stats_font_size ~= DEFAULT_STATS_FONT_SIZE)
            and math.max(8, math.min(MAX_STATS_FONT_SIZE, math.floor(stats_font_size + 0.5))) or nil
        stats_triplet.font_size_override = stats_triplet.font_size and true or nil
        stats_triplet.automatic_font_size = stats_triplet.automatic_font_size ~= false
        stats_triplet.max_font_size = math.max(8, math.min(MAX_STATS_FONT_SIZE, math.floor(
            (tonumber(stats_triplet.max_font_size) or DEFAULT_STATS_MAX_FONT_SIZE) + 0.5
        )))
        stats_triplet.max_font_size_override = nil
        stats_triplet.font_scale = nil
        local reading_goals = ensure_module_cfg(dcfg, "reading_goals")
        local goals_font_size = tonumber(reading_goals.font_size)
        local goals_font_override = reading_goals.font_size_override == true
        reading_goals.font_size = goals_font_size and (goals_font_override or goals_font_size ~= DEFAULT_GOALS_FONT_SIZE)
            and math.max(8, math.min(32, math.floor(goals_font_size + 0.5))) or nil
        reading_goals.font_size_override = reading_goals.font_size and true or nil
        ensure_module_cfg(dcfg, "quotes")
        ensure_strip_module_cfg(dcfg)
    end

    local function load_zen_config()
        if ctx.zen_plugin and type(ctx.zen_plugin.config) == "table" then
            return ctx.zen_plugin.config
        end
        local ok, cfg = pcall(ConfigManager.load)
        if ok and type(cfg) == "table" then
            return cfg
        end
    end

    local function ensure_home_cfg()
        local dcfg = PresetStore.getSettings("home")
        if type(dcfg) ~= "table" or next(dcfg) == nil then
            dcfg = HomePresets.defaultHomePage()
        end
        HomePresets.ensurePresetState(dcfg)
        HomePresets.normalizeFeaturedConfig(dcfg)
        HomePresets.normalizeStripConfig(dcfg)
        if type(HomePresets.normalizeLayoutGrid) == "function" then
            HomePresets.normalizeLayoutGrid(dcfg)
        end

        dcfg.rows = Registry.normalizeRows(dcfg.rows, DEFAULT_ROW_ORDER, DEFAULT_ROW_ENABLED)

        if dcfg.show_status_bar == nil then dcfg.show_status_bar = true end
        dcfg.edit_mode = dcfg.edit_mode ~= false
        dcfg.font_size = nil
        dcfg.font_size_override = nil

        if type(dcfg.middle_stats_triplet) ~= "table" then
            dcfg.middle_stats_triplet = { "today_pages", "today_duration", "streak" }
        end

        dcfg.goals = ReadingGoals.normalize(dcfg.goals)

        if type(dcfg.quotes) ~= "table" then dcfg.quotes = {} end
        if dcfg.quotes.show_author == nil then dcfg.quotes.show_author = true end
        if dcfg.quotes.show_title == nil then dcfg.quotes.show_title = true end
        if type(dcfg.quotes.sources) ~= "table" then
            dcfg.quotes.sources = { default = true }
        end
        if dcfg.quotes.rotation ~= "refresh" then dcfg.quotes.rotation = "daily" end
        dcfg.quotes.automatic_font_size = dcfg.quotes.automatic_font_size == true
        dcfg.quotes.max_font_size = math.max(
            4, math.min(32, tonumber(dcfg.quotes.max_font_size) or 14)
        )
        dcfg.quotes.use_home_font_size = nil
        local quote_font_size = tonumber(dcfg.quotes.font_size)
        local quote_font_override = dcfg.quotes.font_size_override == true
        if quote_font_size == 18 and not quote_font_override then quote_font_size = nil end
        dcfg.quotes.font_size = quote_font_size and (quote_font_override or quote_font_size ~= 12)
            and math.max(4, math.min(32, math.floor(quote_font_size + 0.5))) or nil
        dcfg.quotes.font_size_override = dcfg.quotes.font_size and true or nil

        -- Per-widget home settings.
        for _i, comp in ipairs(Registry.list()) do
            ensure_module_cfg(dcfg, comp.id)
        end
        ensure_home_widget_cfg(dcfg)

        return dcfg
    end

    local function resolve_rows(dcfg)
        local rows_cfg = dcfg.rows or {}
        local order = rows_cfg.order or DEFAULT_ROW_ORDER
        local enabled = rows_cfg.enabled or {}
        local modules = type(dcfg.modules) == "table" and dcfg.modules or {}

        local seen = {}
        local out = {}
        local selected_count = 0

        local function try_push(id)
            if seen[id] then return end
            if enabled[id] ~= true then return end
            seen[id] = true
            selected_count = selected_count + 1
            local comp = Registry.get(id)
            if not comp then return end
            local units = Registry.sizeUnits and Registry.sizeUnits(comp, modules[id]) or 2
            table.insert(out, setmetatable({ _home_units = units }, { __index = comp }))
        end

        for _i, id in ipairs(order) do
            try_push(id)
        end

        for _i, comp in ipairs(Registry.list()) do
            try_push(comp.id)
        end

        if #out == 0 and selected_count == 0 then
            for _i, id in ipairs(DEFAULT_ROW_ORDER) do
                if DEFAULT_ROW_ENABLED[id] then
                    local comp = Registry.get(id)
                    local units = comp and (Registry.sizeUnits
                        and Registry.sizeUnits(comp, modules[id]) or 2) or 0
                    if comp then
                        table.insert(out, setmetatable(
                            { _home_units = units }, { __index = comp }
                        ))
                    end
                end
            end
        end

        return out
    end

    local function collect_stats_fields(rows, dcfg, only_id)
        local fields = {}
        local needs_stats = false

        local function add(name)
            fields[name] = true
            needs_stats = true
        end

        for _i, comp in ipairs(rows or {}) do
            local id = comp and comp.id
            if only_id and id ~= only_id then id = nil end
            if id == "stats_triplet" then
                local triplet = dcfg.middle_stats_triplet or { "today_pages", "today_duration", "streak" }
                local added = false
                for _j, field in ipairs(triplet) do
                    if field == "today_pages" or field == "today_duration"
                            or field == "week_pages" or field == "week_duration"
                            or field == "streak" then
                        add(field)
                        added = true
                    else
                        add("today_pages")
                        added = true
                    end
                end
                if not added then add("today_pages") end
            elseif id == "reading_goals" then
                local goals = dcfg.goals or {}
                local metrics = type(goals.metrics) == "table" and goals.metrics or {}
                local periods = type(goals.periods) == "table" and goals.periods
                    or { goals.period == "weekly" and "weekly" or "daily" }
                for _j, period in ipairs(periods) do
                    add(period == "weekly" and "week_pages"
                        or period == "monthly" and "month_pages"
                        or period == "yearly" and "year_pages" or "today_pages")
                    add(period == "weekly" and "week_duration"
                        or period == "monthly" and "month_duration"
                        or period == "yearly" and "year_duration" or "today_duration")
                    if metrics[period] == "books" then
                        if period == "monthly" then
                            add("finished_this_month")
                        elseif period == "yearly" then
                            add("finished_this_year")
                        end
                    end
                end
            end
        end

        if not needs_stats then return nil end
        return fields
    end

    local function stats_fields_key(fields)
        if type(fields) ~= "table" then return "" end
        local order = {
            "today_pages", "today_duration", "week_pages", "week_duration",
            "month_pages", "month_duration",
            "year_pages", "year_duration", "finished_this_month", "finished_this_year", "streak",
        }
        local out = {}
        for _i, key in ipairs(order) do
            if fields[key] then out[#out + 1] = key end
        end
        return table.concat(out, ",")
    end

    ctx.normalize_order, ctx.load_zen_config = normalize_order, load_zen_config
    ctx.ensure_home_cfg, ctx.resolve_rows = ensure_home_cfg, resolve_rows
    ctx.collect_stats_fields, ctx.stats_fields_key = collect_stats_fields, stats_fields_key
end
