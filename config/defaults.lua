-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

local FontLanguage = require("common/ui/fonts/font_language")
local LibraryFontPath = require("common/ui/fonts/library_font_path")
local library_font_default = FontLanguage.supportsBundledFonts()
    and LibraryFontPath.BUNDLED_DEFAULT or "default"

---@class ZenConfig
local defaults = {
    accent_enabled = true,
    accent_color = "#000000",
    accent_opacity = 100,
    accent_night_enabled = false,
    accent_night_color = "#000000",
    accent_night_opacity = 100,
    ---@class ZenConfig.Meta
    ---@field schema_version? integer set by config/migrations once all steps ran
    ---@field migration_retry? true set by config/migrations while a one-time step keeps failing
    ---@field installed_plugins? table<string, true> nil until the first plugin scan
    _meta = {
        files_per_page_defaulted = false,
        screensaver_backup_created = false,
        footer_backup_created = false,
        quickstart_shown_for_version = false,
        quickstart_completed = false,
        quickstart_menu_tour_pending = false,
        quickstart_reader_tour_pending = false,
        reader_defaults_apply_on_next_open = false,
        sort_defaults_applied = false,
        statistics_freeze_finished_default_applied = false,
        bim_fbc_migrated = false,
        comic_info_cache_migrated = false,
        reader_footer_hide_cbz_default_migrated = false,
        context_menu_allow_delete_default_migrated = false,
        library_font_hyperreadable_default_migrated = false,
        lookup_plugin_items_default_migrated = false,
        reader_pin_header_migrated = false,
        tbr_collection_migrated = false,
        kindle_launcher_added = false,
        wrapped_shown_for = false,
        end_book_action_migrated = false,
        end_book_default_applied = false,
        reader_vertical_margins_migrated = false,
        reader_status_bar_space_migrated = false,
        home_strip_titles_seeded = false,
        zenos_brand_migration_v1 = false,
        dict_other_items_migrated = false,
        dict_plugin_items_migrated = false,
        end_book_appearance_default_migrated = false,
        end_book_stats_font_migrated = false,
        end_book_defaults_v2_migrated = false,
        navbar_bw_fill_solid_migrated = false,
    },
    ---@class ZenConfig.ReaderPins
    ---@field font_size? number nil: relative_font_size applies
    reader_pins = {
        side = "right",
        use_book_font = true,
        relative_font_size = 0,
        justify = true,
        minimap = true,
    },
    ---@class ZenConfig.Updater
    ---@field latest_version? string legacy, cleared at start
    ---@field update_dl_url? string legacy, cleared at start
    ---@field update_sha256? string legacy, cleared at start
    updater = {
        just_updated_version = "",
        last_update_check = 0,
        update_available = false,
        update_channel = "stable",
        update_auto_check = true,
    },
    ---@class ZenConfig.EndBook
    end_book = {
        edit_mode = true,
        rows = {
            order = { "stats_triplet", "featured", "rating", "quotes", "strip" },
            enabled = { stats_triplet = true, featured = true, rating = false, quotes = true, strip = true },
        },
        middle_stats_triplet = { "book_days", "book_duration", "book_daily_minutes" },
        quotes = { show_author = false, show_title = false, automatic_font_size = true, max_font_size = 18 },
        modules = {
            stats_triplet = { automatic_font_size = true, max_font_size = 22, label_scale = 0.7, stat_style = "divider", show_icons = true,
                show_label = false, label = "",
                text_styles = { label = { font_face = "default", font_size = 14, bold = false } } },
            featured = { show_status_bar = false, show_description = false, navigation_icon_size = 0,
                show_navigation_labels = true,
                navigation_icons = {},
                navigation_actions = { "library", "series", "to_be_read", "home" } },
            strip = { center_books = false, two_rows = false, controls = {
                enabled = true,
                order = { "page_left", "next_series", "author", "continue", "other_series", "page_right" },
                show_buttons = { page_left = false, page_right = false,
                    next_series = true, author = true, other_series = false, continue = true, to_be_read = false },
                custom_buttons = {}, labels = {},
            } },
        },
    },
    ---@class ZenConfig.Rakuyomi
    ---@field recent_series? table
    ---@field return_to_chapter_list_on_reader_exit? boolean legacy, still read as a fallback
    rakuyomi = {
        exclude_from_home = false,
        open_on_manga_exit = false,
        return_to_chapter_list_on_exit = false,
    },
    ---@class ZenConfig.Kindle
    kindle = {
        hide_library_folder = false,
        vivid_colors = true, -- Colorsoft: load the stock Vivid color table
    },
    ---@class ZenConfig.Kobo
    kobo = {
        vivid_colors = false, -- color Kobos: make G2 the driver's default CFA mode
    },
    ---@class ZenConfig.CustomIcons
    custom_icons = {
        active_pack = "",
        invert_with_dark_mode = true,
    },
    ---@class ZenConfig.Gestures
    gestures = {
        top_swipe_split = false,
        top_swipe_left = "quicksettings",
        top_swipe_right = "app_launcher",
        back_swipe = true,
    },
    ---@class ZenConfig.Features
    features = {
        navbar = true,
        quick_settings = true,
        app_launcher = true,
        zen_mode = true,
        status_bar = true,
        browser_hide_underline = true,
        browser_hide_up_folder = true,
        favorites = true,
        collections = true,
        history = true,
        search = true,
        browser_cover_rounded_corners = true,
        browser_cover_mosaic_uniform = true,
        automatic_series_grouping = true,
        hide_grouped_series = false,
        partial_page_repaint = false,
        reader_top_status_bar = true,
        reader_status_bar_margins = true,
        reader_themes = false,
        reader_flash_cbz = true,
        reader_light_slider = true,
        reader_bottom_menu = false,
        night_mode_schedule = false,
        warmth_schedule     = false,
        brightness_schedule = false,
        page_browser        = true,
        reader_references   = true,
        restore_library_view = false,
        highlight_lookup     = true,
        dict_quick_lookup    = true,
        custom_icons_enabled = false,
        lockdown_mode        = false,
        incognito_mode       = false,
        zen_opds             = true,
        zen_keyboard         = true,
    },
    ---@class ZenConfig.Search
    search = {
        substring = not FontLanguage.supportsWholeWordSearch(),
    },
    ---@class ZenConfig.Metadata
    metadata = {
        hardcover_enabled = true,
        google_books_enabled = true,
        open_library_enabled = true,
        hardcover_auto_match = true,
        epub_backup = false,
        comic_info = true,
        author_surname_first = false,
    },
    ---@class ZenConfig.Developer
    developer = {
        allow_modal_drag = false,
        hide_connection_alerts = false,
        double_tap = false,
        single_tap_action = "none", -- "none" | "menu" | "open"; double tap takes the other role
        show_hidden_outside_home = false,
    },
    ---@class ZenConfig.Navbar
    navbar = {
        show_tabs = {
            books = true,
            archive = false,
            folder = false,
            kindle = false,
            manga = false,
            news = false,
            continue = false,
            history = false,
            favorites = false,
            collections = false,
            authors = true,
            series = true,
            languages = false,
            home = true,
            search = true,
            stats = false,
            exit = false,
            page_left = false,
            page_right = false,
            menu = false,
        },
        tab_order = {
            "books", "authors", "series", "languages", "home", "search",
        },
        custom_tabs = {},
        show_icons = true,
        show_labels = true,
        icon_size = 34,
        label_size = 20,
        books_label = "Library",
        home_label = "Home",
        default_tab = "home",
        folder_path = "",
        folder_label = "",
        folder_icon = "tab_folder",
        manga_action = "rakuyomi",
        manga_folder = "",
        news_action = "quickrss",
        news_folder = "",
        active_tab_color = { 0, 0, 0 },
        active_tab_use_accent = true,
        active_tab_underline = true,
        active_tab_filled = false,
        active_tab_outlined = false,
        outlined_color = { 0x4F, 0x6F, 0x8F },
        filled_outline_color = { 0xFF, 0xFF, 0xFF },
        filled_background_color = { 0x4F, 0x6F, 0x8F },
        filled_background_opacity = 60,
        underline_above = false,
        show_top_border = false,
    },
    ---@class ZenConfig.QuickSettings
    quick_settings = {
        button_order = { "wifi", "night", "rotate", "restart", "sleep" },
        custom_buttons = {},
        show_buttons = {
            wifi = true,
            bluetooth = false,
            night = true,
            frontlight = false,
            gyro = false,
            rotate = true,
            zen = false,
            lockdown = false,
            incognito = false,
            pin_lock = false,
            pin_next = false,
            usb = false,
            search = false,
            quickrss = false,
            cloud = false,
            zlibrary = false,
            calibre = false,
            restart = true,
            exit = false,
            sleep = true,
            notion = false,
            streak = false,
            opds = false,
            airplanemode = false,
            zen_settings = false,
            library_home = false,
            launcher = false,
            tailscale = false,
            zenfm = false,
            zenpm = false,
            filebrowser = false,
        },
        background_hatching = false,
        show_labels = true,
        reader_actions = {},
        show_frontlight = true,
        show_warmth = true,
        unified_light_slider = true,
        flip_lh_rh_icon = false,
        gyro_label = "",
        gyro_icon = "quick_rotate",
        zen_settings_label = "",
        zen_settings_icon = "zen_ui",
        launcher_label = "",
        launcher_icon = "app_launcher",
        rotate_action = "90",
        screenshot_timer_seconds = 3,
        tailscale_toggle_wifi = false,
    },
    ---@class ZenConfig.StatusBar
    status_bar = {
        custom_text = " ",
        separator_key = "small-space",
        custom_separator = "  ",
        left_order   = { "time" },
        center_order = {},
        right_order  = { "bluetooth", "wifi", "battery" },
        date_format = "short",
        time_12h = true,
        show_bottom_border = false,
        colored = false,
        bold_text = false,
        wifi_hide_when_off = false,
        battery_hide_percent = false,
        hide_browser_bar = true,
    },
    ---@class ZenConfig.BrowserHideUpFolder
    browser_hide_up_folder = {
        hide_up_folder = true,
        lock_home_folder = "zen", -- "off" | "zen" | "on"
    },
    ---@class ZenConfig.BrowserFlatView
    browser_flat_view = {
        enabled = false,
    },
    hid_keys = {},  -- button mappings per HID device address
    folder_sort = {},
    folder_display_mode = {},
    folder_cover_paths = {},
    ---@class ZenConfig.LibraryBackground
    library_background = {
        enabled = false,
        path = "",  -- "" = none; absolute image path otherwise
        opacity = 100,
        invert_with_dark_mode = true,
    },
    additional_home_dirs = {},
    ---@class ZenConfig.BrowserListItemLayout
    browser_list_item_layout = {
        hide_list_borders = false,
        show_progress_bar = true,
        order = { "title", "authors", "series", "tags", "filename", "language", "file_size", "read_status", "pages", "filetype" },
        show = {
            title = true, authors = true, series = true, tags = true,
            filename = false, language = false, file_size = false,
            read_status = true, pages = true, filetype = false,
        },
    },
    ---@class ZenConfig.BrowserCoverBadges
    ---@field badge_font_size? number nil: sized from the tile
    ---@field badge_color? table nil: the accent colour
    browser_cover_badges = {
        show_mosaic_progress = true,
        show_native_progress_bar = false,
        show_new_banner = true,
        badge_size = "normal",
        badge_opacity = 100,
        dim_finished_books = false,
        show_favorite_badge = false,
    },
    ---@class ZenConfig.BrowserPageCount
    browser_page_count = {
        show_page_count = false,
    },
    ---@class ZenConfig.BrowserFolderCover
    browser_folder_cover = {
        cover_mode = "normal",   -- "gallery" | "stack" | "normal" | "none"
        show_folder_name = true,
        name_centered = false,    -- false = bottom placement
        name_opaque = false,      -- false = transparent bg
        show_spine_lines = false,
        show_item_count = true,
    },
    ---@class ZenConfig.BrowserSeriesBadge
    browser_series_badge = {
        show_series_badge = false,
    },
    uniform_cover_ratio = "2:3",
    ---@alias ZenPlaceholderCoverStyle "ornate"|"leather_dark"|"leather_light"|"blank"
    ---@type ZenPlaceholderCoverStyle
    placeholder_cover_style = "ornate",
    ---@class ZenConfig.Opds
    opds = {
        display_mode = "mosaic", -- "mosaic" | "list" | "classic"
        default_url = "",
        downloaded = {},
        large_covers = false,
    },
    ---@class ZenConfig.MosaicTitleStrip
    mosaic_title_strip = {
        show_title  = false,
        show_author = false,
    },
    ---@class ZenConfig.LibraryFont
    library_font = {
        font_face = library_font_default,
        font_size = 18,
    },
    ---@class ZenConfig.BookDetails
    book_details = {
        text_styles = {
            description = { font_face = "default" },
        },
        order = {
            "authors", "series", "tags", "language", "rating", "annotations",
            "note", "pages", "progress", "read_time", "time_remaining",
        },
        authors = true,
        series = true,
        tags = true,
        navigate_to_tag = false,
        language = true,
        rating = true,
        annotations = true,
        note = true,
        pages = true,
        progress = true,
        read_time = false,
        time_remaining = false,
        description = true,
    },
    ---@class ZenConfig.ZenScrollBar
    zen_scroll_bar = {
        style              = "page_number",  -- "bar" | "dots" | "page_number"
        page_number_format = "total",  -- "current" | "total"
        hold_skip          = "ends",       -- "10" | "20" | "ends"
        page_buttons       = false,        -- chevrons beside bar / dots
    },
    ---@class ZenConfig.ContextMenu
    context_menu = {
        allow_delete = true,
        show_archive = false,
        show_plugin_actions = false,
    },
    ---@class ZenConfig.ReaderControls
    ---@field show_page_chevrons? boolean nil: on for devices without touch
    reader_controls = {
        entries = {}, next_id = 0, buttons_initialized = false, annotations_merged = false, contrast_split = false,
        menu_buttons_added = false, book_switcher_added = false, book_info_actions = false,
    },
    ---@class ZenConfig.ReaderBottomSwipe
    ---@field mode? string nil: derived from the page_browser and reader_bottom_menu features
    reader_bottom_swipe = { entries = {}, next_id = 0 },

    ---@class ZenConfig.ReaderTopStatusBar
    reader_top_status_bar = {
        font_face = "default",
        font_size = 14,
        bold = false,
        left_order       = {},
        center_order     = { "time" },
        right_order      = { "pin" },
        page_separator   = "slash",
        page_count_scope = "book",
        separator_key    = "small-space",
        custom_separator = "  ",
        custom_text      = "",
        show_bottom_border = false,
        bottom_border_progress = false,
        show_chapter_marks = false,
        colored = false,
        wifi_hide_when_off = false,
        battery_hide_percent = true,
        hide_in_cbz = true,
    },
    ---@class ZenConfig.ReaderThemes
    reader_themes = {
        dark_mode = "dark_warm_gray",
        light_mode = "default",
        custom = {},
    },
    ---@class ZenConfig.ReaderFooter
    ---@field verbose_chapter_time? boolean legacy, removed by config/migrations
    ---@field last_status_bar_mode? integer nil: KOReader's saved footer mode
    reader_footer = {
        status_bar_enabled = true,
        chapter_time_format = "number",
        book_time_format = "koreader",
        hide_in_cbz = true,
        tap_hide = "both",
    },
    ---@class ZenConfig.PageBrowser
    ---@field last_tab? string nil: the first tab
    page_browser = {
        tab_order = { "browser", "aa", "bookmarks", "highlights", "toc", "annotations", "pins", "book_details",
            "book_switcher" },
        tabs = { browser = true, aa = true, bookmarks = true, highlights = true, annotations = false, pins = false,
            toc = true, book_details = false, book_switcher = false },
        show_status_bar = true,
        toc_font_size = 18,
        toc_show_page_counts = false,
        bookmarks_font_size = 18,
        font_full_page = true,
        contrast_full_page = true,
        edit_hidden_flows = false,
        edit_custom_toc = false,
    },
    ---@class ZenConfig.AnnotationViewer
    annotation_viewer = {
        preview_length = "standard",
        details = { book = "auto", author = "auto", chapter = true, page = true, date = true, label = true },
    },
    ---@class ZenConfig.HighlightLookup
    highlight_lookup = {
        show_labels         = false,
        choose_color        = false,
        color_columns       = 1, -- color picker grid, filled column by column
        color_rows          = 12,
        submenu_order       = { "style", "color", "note", "start_prev", "start_next", "end_prev", "end_next",
            "delete", "more" },
        submenu_enabled     = {},
        allow_unknown_items = false,
        color_names         = {},
        color_codes         = {},
        show_wikipedia      = false,
        show_xray           = true,
        show_koassistant    = true,
        show_ai_assistant   = true,
        show_aidictionary   = true,
    },
    ---@class ZenConfig.DictQuickLookup
    dict_quick_lookup = {
        show_labels         = false,
        bottom_sheet        = true,
        swipe_to_close      = false,
        allow_unknown_items = false,
        show_wikipedia      = false,
        show_xray           = true,
        show_koassistant    = true,
        show_ai_assistant   = true,
    },

    ---@class ZenConfig.NightModeSchedule
    night_mode_schedule = {
        night_on_h  = 20,
        night_on_m  = 0,
        night_off_h = 7,
        night_off_m = 0,
    },
    ---@class ZenConfig.WarmthSchedule
    warmth_schedule = {
        day_h       = 7,
        day_m       = 0,
        day_value   = 3,
        night_h     = 20,
        night_m     = 0,
        night_value = 8,
        use_mode_values = false,
    },
    ---@class ZenConfig.BrightnessSchedule
    brightness_schedule = {
        day_h       = 7,
        day_m       = 0,
        day_value   = 20,
        night_h     = 20,
        night_m     = 0,
        night_value = 8,
        use_mode_values = false,
    },
    ---@class ZenConfig.GroupView
    group_view = {
        include_new_in_tbr = false,
        file_updates_as_new = false,
        authors_collate = "authors",
        group_collate = {
            series = "title",
            languages = "title",
            tags = "title",
        },
        display_mode = {
            authors = "list_image_meta",
            series = "list_image_meta",
            languages = "list_image_meta",
            tags = "list_image_meta",
            to_be_read = "list_image_meta",
        },
        detail_display_mode = {
            authors = {},
            series = {},
            languages = {},
            tags = {},
        },
        group_reverse = {
            authors = false,
            series = false,
            languages = false,
            tags = false,
        },
        tags_global = {
            collate = "title",
            reverse = false,
        },
        detail_collate = {
            authors = {},
            series = {},
            languages = {},
            tags = {},
            to_be_read = {},
        },
        detail_reverse = {
            authors = {},
            series = {},
            languages = {},
            tags = {},
            to_be_read = {},
        },
    },
    ---@class ZenConfig.Pin
    ---@field salt? string
    ---@field digest? string
    ---@field length? integer
    ---@field next_lock? "ask"|"skip"
    ---@field failed? integer
    pin = {
        enabled = false,
        on_wake = true,
        on_boot = false,
        lockdown = false,
        pos_x = 50, -- 0 = left
        pos_y = 50, -- 0 = bottom
        size = 40,
        custom_image = false,
        image = "",
        message = false,
        message_mode = "below", -- "button" | "above"
        message_text = "",
        message_preview = "",
        message_align = "center",
        screenshots = false,
        flash_buttons = true,
        brightness = "off", -- "hold" | "on"
        grace = 0, -- seconds asleep that wake without the PIN
    },
    ---@class ZenConfig.Lockdown
    lockdown = {
        disable_context_menu      = false,
        disable_bottom_menu_swipe = false,
        disable_word_selection    = false,
        disable_hold_search       = false,
        require_hold_in_qs        = false,
        disable_settings_panel    = false,
        magnify_ui                = false,
    },
    ---@class ZenConfig.Incognito
    ---@field timeout_at? number nil: no timeout running
    incognito = {
        timeout_minutes = 0,
    },
}

return defaults
