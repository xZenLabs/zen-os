-- Home settings: defaults, per-widget normalization, rows and the stats they need.
return function(ctx)
    local ConfigManager = require("config/manager")
    local HomePresets = require("modules/library/home/presets")
    local ReadingGoals = require("common/books/reading_goals")
    local PresetStore = require("config/preset_store")
    local Registry = require("modules/library/home/components/registry")
    local Pages = require("modules/library/home/pages")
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

    -- Older layouts and widget shapes, page 1's from before pages included.
    local function normalize_legacy(view)
        HomePresets.ensurePresetState(view)
        HomePresets.normalizeFeaturedConfig(view)
        HomePresets.normalizeStripConfig(view)
        if HomePresets.normalizeLayoutGrid then HomePresets.normalizeLayoutGrid(view) end
    end

    -- A page's own settings: quotes, the stats triplet and each widget's, numbered copies included.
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

        local defaulted = {}
        local function widget_defaults(id, comp)
            if defaulted[id] or not comp then return end
            defaulted[id] = true
            local mcfg = ensure_module_cfg(view, id)
            if type(comp.defaults) == "function" then pcall(comp.defaults, mcfg) end
        end
        for _i, comp in ipairs(Registry.list()) do widget_defaults(comp.id, comp) end
        for _i, id in ipairs(view.rows.order) do widget_defaults(id, Registry.get(id)) end
        ensure_home_widget_cfg(view)
    end

    local function ensure_home_cfg()
        local dcfg = PresetStore.getSettings("home")
        if type(dcfg) ~= "table" or next(dcfg) == nil then
            dcfg = HomePresets.defaultHomePage()
        end
        normalize_legacy(dcfg)
        Pages.normalize(dcfg, DEFAULT_ROW_ORDER, DEFAULT_ROW_ENABLED)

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

    -- A Home item: its widget definition under the item's id, with `type` naming the widget.
    local function resolve_item(id, comp, module_cfg)
        local units = Registry.sizeUnits and Registry.sizeUnits(comp, module_cfg) or 2
        return setmetatable({ id = id, type = comp.id, _home_units = units,
            _home_w = Registry.itemWidth(comp, module_cfg) }, { __index = comp })
    end

    -- The items of a page, by default the one Home shows.
    local function resolve_rows(dcfg, page)
        page = Pages.clamp(dcfg, page or ctx.home_page)
        local rows_cfg = Pages.rows(dcfg, page) or {}
        local order = rows_cfg.order or DEFAULT_ROW_ORDER
        local enabled = rows_cfg.enabled or {}
        local view_modules = Pages.view(dcfg, page).modules
        local modules = type(view_modules) == "table" and view_modules or {}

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
            out[#out + 1] = resolve_item(id, comp, modules[id])
        end

        for _i, id in ipairs(order) do
            try_push(id)
        end

        for _i, comp in ipairs(Registry.list()) do
            try_push(comp.id)
        end

        if #out == 0 and selected_count == 0 and Pages.count(dcfg) == 1 then
            for _i, id in ipairs(DEFAULT_ROW_ORDER) do
                if DEFAULT_ROW_ENABLED[id] then
                    local comp = Registry.get(id)
                    if comp then out[#out + 1] = resolve_item(id, comp, modules[id]) end
                end
            end
        end

        return out
    end

    -- Stats fields the items read, from each widget's stats_fields; only_type/skip_type filter by widget.
    local function collect_stats_fields(rows, dcfg, only_type, skip_type)
        local fields = {}
        local needs_stats = false
        local modules = type(dcfg) == "table" and type(dcfg.modules) == "table" and dcfg.modules or {}
        for _i, comp in ipairs(rows or {}) do
            local kind = comp.type or comp.id
            if type(comp.stats_fields) == "function" and kind ~= skip_type
                    and (not only_type or kind == only_type) then
                local ok, names = pcall(comp.stats_fields, modules[comp.id], dcfg)
                for _j, name in ipairs(ok and type(names) == "table" and names or {}) do
                    fields[name] = true
                    needs_stats = true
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
            "year_pages", "year_duration", "lifetime_pages", "lifetime_duration",
            "finished_this_month", "finished_this_year", "finished_total", "reading_books", "library_books", "streak",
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
