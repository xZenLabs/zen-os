-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Migrations part: one-time moves to new defaults, each marked done in _meta.
---@param ctx table
return function(ctx)
    local defaults = require("config/defaults")
    local PresetStore = require("config/preset_store")
    local FontLanguage = require("common/ui/fonts/font_language")
    local LibraryFontPath = require("common/ui/fonts/library_font_path")
    local HYPERREADABLE_LIBRARY_FONT = LibraryFontPath.BUNDLED_DEFAULT

    local function migrate_changed_defaults(cfg)
        if type(cfg) ~= "table" then
            return false
        end

        local changed = false
        if type(cfg._meta) ~= "table" then
            cfg._meta = {}
            changed = true
        end

        local top_bar = type(cfg.reader_top_status_bar) == "table" and cfg.reader_top_status_bar
        if cfg._meta.reader_pin_header_migrated ~= true and top_bar then
            local has_pin = false
            for _i, slot in ipairs({ "left_order", "center_order", "right_order" }) do
                if type(top_bar[slot]) ~= "table" then top_bar[slot] = {} end
                for _j, key in ipairs(top_bar[slot]) do
                    if key == "pin" then has_pin = true end
                end
            end
            if not has_pin then table.insert(top_bar.right_order, "pin") end
            cfg._meta.reader_pin_header_migrated = true
            changed = true
        end

        if cfg._meta.reader_vertical_margins_migrated ~= true then
            local ReaderDefaults = require("common/reader/defaults")
            if ReaderDefaults.isZenPreset(PresetStore.getActivePreset("reader")) then
                local g = rawget(_G, "G_reader_settings")
                if g then
                    g:saveSetting("copt_t_page_margin", ReaderDefaults.DEFAULT_VERTICAL_MARGIN)
                    g:saveSetting("copt_b_page_margin", ReaderDefaults.DEFAULT_VERTICAL_MARGIN)
                end
            end
            cfg._meta.reader_vertical_margins_migrated = true
            changed = true
        end

        if cfg._meta.reader_status_bar_space_migrated ~= true then
            local store = PresetStore.loadStore("reader")
            local footer = store.settings.footer
            if type(footer) == "table" and footer.reclaim_height ~= false then
                footer.reclaim_height = false
                PresetStore.saveStore("reader", store)
            end
            cfg._meta.reader_status_bar_space_migrated = true
            changed = true
        end

        if cfg._meta.reader_footer_hide_cbz_default_migrated ~= true then
            if type(cfg.reader_footer) ~= "table" then
                cfg.reader_footer = {}
            end
            if cfg.reader_footer.hide_in_cbz ~= true then
                cfg.reader_footer.hide_in_cbz = true
            end
            cfg._meta.reader_footer_hide_cbz_default_migrated = true
            changed = true
        end

        if cfg._meta.context_menu_allow_delete_default_migrated ~= true then
            if type(cfg.context_menu) ~= "table" then
                cfg.context_menu = {}
            end
            if cfg.context_menu.allow_delete ~= true then
                cfg.context_menu.allow_delete = true
            end
            cfg._meta.context_menu_allow_delete_default_migrated = true
            changed = true
        end

        if cfg._meta.lookup_plugin_items_default_migrated ~= true then
            if type(cfg.highlight_lookup) ~= "table" then
                cfg.highlight_lookup = {}
            end
            cfg.highlight_lookup.show_xray = true
            cfg.highlight_lookup.show_koassistant = true
            cfg.highlight_lookup.show_ai_assistant = true
            cfg._meta.lookup_plugin_items_default_migrated = true
            changed = true
        end

        if cfg._meta.dict_other_items_migrated ~= true then
            -- Dictionary used to share the highlight menu's toggle.
            if type(cfg.highlight_lookup) == "table" and cfg.highlight_lookup.allow_unknown_items == true then
                if type(cfg.dict_quick_lookup) ~= "table" then cfg.dict_quick_lookup = {} end
                cfg.dict_quick_lookup.allow_unknown_items = true
            end
            cfg._meta.dict_other_items_migrated = true
            changed = true
        end

        if cfg._meta.dict_plugin_items_migrated ~= true then
            -- Lookup used to share the highlight menu's plugin toggles.
            local hl = type(cfg.highlight_lookup) == "table" and cfg.highlight_lookup
            if hl then
                if type(cfg.dict_quick_lookup) ~= "table" then cfg.dict_quick_lookup = {} end
                for _i, key in ipairs({ "show_wikipedia", "show_xray", "show_koassistant", "show_ai_assistant" }) do
                    if hl[key] ~= nil then cfg.dict_quick_lookup[key] = hl[key] end
                end
            end
            cfg._meta.dict_plugin_items_migrated = true
            changed = true
        end

        local end_book = type(cfg.end_book) == "table" and cfg.end_book or nil
        local end_modules = end_book and type(end_book.modules) == "table" and end_book.modules
        if cfg._meta.end_book_appearance_default_migrated ~= true and end_modules then
            if type(end_modules.featured) == "table" then end_modules.featured.show_description = false end
            if type(end_modules.strip) == "table" then end_modules.strip.center_books = false end
            cfg._meta.end_book_appearance_default_migrated = true
            changed = true
        end

        if cfg._meta.end_book_stats_font_migrated ~= true and end_modules then
            local stats = end_modules.stats_triplet
            if type(stats) == "table" and stats.max_font_size == 24 then stats.max_font_size = 22 end
            cfg._meta.end_book_stats_font_migrated = true
            changed = true
        end

        if cfg._meta.end_book_defaults_v2_migrated ~= true and end_book then
            -- Apply new 4.3.0 defaults where untouched; keep custom values.
            local featured_styles = end_modules and type(end_modules.featured) == "table" and end_modules.featured.text_styles
            if type(featured_styles) == "table" then
                for key, sizes in pairs({ title = { 14, 15 }, author = { 12, 13 }, progress = { 9, 11 }, status = { 9, 11 } }) do
                    local style = featured_styles[key]
                    if type(style) == "table" and style.font_size == sizes[1] then style.font_size = sizes[2] end
                end
            end
            if type(end_book.quotes) == "table" and end_book.quotes.show_title == true then end_book.quotes.show_title = false end
            cfg._meta.end_book_defaults_v2_migrated = true
            changed = true
        end

        local end_rows = end_book and type(end_book.rows) == "table" and end_book.rows
        if end_rows and type(end_rows.order) == "table" then
            local has_rating = false
            for _i, id in ipairs(end_rows.order) do
                if id == "rating" then has_rating = true; break end
            end
            if not has_rating then
                table.insert(end_rows.order, "rating")
                changed = true
            end
        end

        if cfg._meta.library_font_hyperreadable_default_migrated ~= true then
            if type(cfg.library_font) ~= "table" then
                cfg.library_font = {}
            end
            local font_face = cfg.library_font.font_face
            if type(font_face) ~= "string" or font_face == "" or font_face == "default" then
                cfg.library_font.font_face = defaults.library_font.font_face
            end
            cfg._meta.library_font_hyperreadable_default_migrated = true
            changed = true
        end
        if type(cfg.library_font) == "table" then
            local font_face = cfg.library_font.font_face
            local portable_face = LibraryFontPath.toConfig(font_face)
            if portable_face ~= font_face then
                cfg.library_font.font_face = portable_face
                changed = true
            end
        end
        if type(cfg.library_font) == "table"
                and not FontLanguage.supportsBundledFonts()
                and cfg.library_font.font_face == HYPERREADABLE_LIBRARY_FONT then
            cfg.library_font.font_face = "default"
            changed = true
        end

        -- Monochrome active tab renders gray from partial fill opacity or custom colors; force solid black once.
        if cfg._meta.navbar_bw_fill_solid_migrated ~= true then
            local Device = require("device")
            if Device.screen and not require("common/ui/accent").isSupported()
                    and type(cfg.navbar) == "table" then
                cfg.navbar.active_tab_color = { 0, 0, 0 }
                cfg.navbar.outlined_color = { 0, 0, 0 }
                cfg.navbar.filled_background_color = { 0, 0, 0 }
                cfg.navbar.filled_background_opacity = 100
            end
            cfg._meta.navbar_bw_fill_solid_migrated = true
            changed = true
        end

        return changed
    end

    ctx.migrate_changed_defaults = migrate_changed_defaults
end
