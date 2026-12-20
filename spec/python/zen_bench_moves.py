# SPDX-License-Identifier: AGPL-3.0-only
# Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

"""The layout move (phase 1 of the 5.0.0 refactor) as it ran: old path -> new path, frozen.

zen_bench reads it to rename module names in baselines taken before the move. Later phases
moved more files; this table records only the move.
"""

# (old path, new path, kind), grouped by target folder.
# Kinds: feature (returns apply), part (one feature's own file), lib (library file),
# entry (area entry file, removed by phase 2), common, plain (settings and onboarding,
# not manifest-driven), asset (non-Lua).
MAP = [
    # common/books/  (common)
    ("common/archive_actions.lua",                                     "common/books/archive_actions.lua", "common"),
    ("common/author_sort.lua",                                         "common/books/author_sort.lua", "common"),
    ("common/book_sources.lua",                                        "common/books/book_sources.lua", "common"),
    ("common/book_sources_kindle.lua",                                 "common/books/book_sources_kindle.lua", "common"),
    ("common/book_status.lua",                                         "common/books/book_status.lua", "common"),
    ("common/book_walker.lua",                                         "common/books/book_walker.lua", "common"),
    ("common/comic_info.lua",                                          "common/books/comic_info.lua", "common"),
    ("common/cover_utils.lua",                                         "common/books/cover_utils.lua", "common"),
    ("common/folder_cover_files.lua",                                  "common/books/folder_cover_files.lua", "common"),
    ("common/language_name.lua",                                       "common/books/language_name.lua", "common"),
    ("common/reading_goals.lua",                                       "common/books/reading_goals.lua", "common"),
    ("common/reading_wrapped.lua",                                     "common/books/reading_wrapped.lua", "common"),
    ("common/sort_key.lua",                                            "common/books/sort_key.lua", "common"),
    ("common/tbr_index.lua",                                           "common/books/tbr_index.lua", "common"),
    ("common/title_sort.lua",                                          "common/books/title_sort.lua", "common"),

    # common/core/  (common)
    ("common/brand_migration.lua",                                     "common/core/brand_migration.lua", "common"),
    ("common/clock_schedule.lua",                                      "common/core/clock_schedule.lua", "common"),
    ("common/clock_timer.lua",                                         "common/core/clock_timer.lua", "common"),
    ("common/constants.lua",                                           "common/core/constants.lua", "common"),
    ("common/date_format.lua",                                         "common/core/date_format.lua", "common"),
    ("common/dispatch_action.lua",                                     "common/core/dispatch.lua", "common"),
    ("common/dispatcher_menu.lua",                                     "common/core/dispatcher_menu.lua", "common"),
    ("common/gestures.lua",                                            "common/core/gestures.lua", "common"),
    ("common/i18n.lua",                                                "common/core/i18n.lua", "common"),
    ("common/on_require.lua",                                          "common/core/on_require.lua", "common"),
    ("common/optional_provider.lua",                                   "common/core/optional_provider.lua", "common"),
    ("common/paths.lua",                                               "common/core/paths.lua", "common"),
    ("common/plugin_root.lua",                                         "common/core/plugin_root.lua", "common"),
    ("common/restart.lua",                                             "common/core/restart.lua", "common"),
    ("common/shared_state.lua",                                        "common/core/shared_state.lua", "common"),
    ("common/shutdown.lua",                                            "common/core/shutdown.lua", "common"),
    ("common/utils.lua",                                               "common/core/utils.lua", "common"),
    ("common/zen_logger.lua",                                          "common/core/zen_logger.lua", "common"),

    # common/data/  (common)
    ("common/cover_decode_cache.lua",                                  "common/data/cover_decode_cache.lua", "common"),
    ("common/cover_render_cache.lua",                                  "common/data/cover_render_cache.lua", "common"),
    ("common/db_bookinfo.lua",                                         "common/data/db_bookinfo.lua", "common"),
    ("common/db_connection.lua",                                       "common/data/db_connection.lua", "common"),
    ("common/db_library.lua",                                          "common/data/db_library.lua", "common"),
    ("common/db_stats.lua",                                            "common/data/db_stats.lua", "common"),
    ("common/docprops_cache.lua",                                      "common/data/docprops_cache.lua", "common"),
    ("common/memory_policy.lua",                                       "common/data/memory_policy.lua", "common"),
    ("common/sort_key_cache.lua",                                      "common/data/sort_key_cache.lua", "common"),

    # common/device/  (common)
    ("common/battery_stats.lua",                                       "common/device/battery_stats.lua", "common"),
    ("common/color_style.lua",                                         "common/device/color_style.lua", "common"),
    ("common/hid_keys.lua",                                            "common/device/hid_keys.lua", "common"),
    ("common/hid_pads.lua",                                            "common/device/hid_pads.lua", "common"),
    ("common/kindle_launcher.lua",                                     "common/device/kindle_launcher.lua", "common"),
    ("common/wifi_state.lua",                                          "common/device/wifi_state.lua", "common"),
    ("common/wifi_wait.lua",                                           "common/device/wifi_wait.lua", "common"),

    # common/reader/  (common)
    ("common/reader_bottom_swipe.lua",                                 "common/reader/bottom_swipe.lua", "common"),
    ("common/reader_default_sync.lua",                                 "common/reader/default_sync.lua", "common"),
    ("common/reader_defaults.lua",                                     "common/reader/defaults.lua", "common"),
    ("common/reader_font.lua",                                         "common/reader/font.lua", "common"),
    ("modules/reader/patches/reader_footer_presets.lua",               "common/reader/footer_presets.lua", "common"),
    ("common/library_navigation.lua",                                  "common/reader/library_navigation.lua", "common"),
    ("common/reader_status_bar.lua",                                   "common/reader/status_bar.lua", "common"),
    ("common/reader_themes.lua",                                       "common/reader/themes.lua", "common"),

    # common/ui/  (common)
    ("common/arrange_state.lua",                                       "common/ui/arrange_state.lua", "common"),
    ("common/book_open_tap.lua",                                       "common/ui/book_open_tap.lua", "common"),
    ("common/library_destination.lua",                                 "common/ui/library_destination.lua", "common"),
    ("common/library_list_fields.lua",                                 "common/ui/library_list_fields.lua", "common"),
    ("common/nav_button_model.lua",                                    "common/ui/nav_button_model.lua", "common"),
    ("common/settings_transition.lua",                                 "common/ui/settings_transition.lua", "common"),
    ("common/status_bar_registry.lua",                                 "common/ui/status_bar_registry.lua", "common"),
    ("common/widget_resources.lua",                                    "common/ui/widget_resources.lua", "common"),

    # common/ui/fonts/  (common)
    ("common/font_language.lua",                                       "common/ui/fonts/font_language.lua", "common"),
    ("modules/filebrowser/patches/library_font.lua",                   "common/ui/fonts/library_font.lua", "common"),
    ("common/library_font_path.lua",                                   "common/ui/fonts/library_font_path.lua", "common"),

    # common/ui/icons/  (common)
    ("common/badge_icon.lua",                                          "common/ui/icons/badge_icon.lua", "common"),
    ("common/icon_packs.lua",                                          "common/ui/icons/icon_packs.lua", "common"),
    ("common/inject_icons.lua",                                        "common/ui/icons/inject_icons.lua", "common"),
    ("common/inline_icon_map.lua",                                     "common/ui/icons/inline_icon_map.lua", "common"),

    # modules/interface/  (area root: features and the entry file)
    ("modules/menu/patches/app_launcher.lua",                          "modules/interface/app_launcher.lua", "feature"),
    ("modules/menu/menu.lua",                                          "modules/interface/interface.lua", "entry"),
    ("modules/filebrowser/patches/navbar.lua",                         "modules/interface/navbar.lua", "feature"),
    ("modules/menu/patches/quick_settings.lua",                        "modules/interface/quick_settings.lua", "feature"),
    ("modules/menu/patches/reader_controls.lua",                       "modules/interface/reader_controls.lua", "feature"),
    ("modules/menu/patches/top_menu_swipe_zones.lua",                  "modules/interface/top_menu_swipe_zones.lua", "feature"),
    ("modules/menu/patches/touch_menu_footer.lua",                     "modules/interface/touch_menu_footer.lua", "feature"),
    ("modules/menu/patches/zen_mode.lua",                              "modules/interface/zen_mode.lua", "feature"),

    # modules/interface/app_launcher/  (parts of modules/interface/app_launcher.lua)
    ("modules/menu/app_launcher/action_filter.lua",                    "modules/interface/app_launcher/action_filter.lua", "part"),
    ("modules/menu/app_launcher/book_switcher_page.lua",               "modules/interface/app_launcher/book_switcher_page.lua", "part"),
    ("modules/menu/app_launcher/entry_action.lua",                     "modules/interface/app_launcher/entry_action.lua", "part"),
    ("common/ui/launcher_cell.lua",                                    "modules/interface/app_launcher/launcher_cell.lua", "part"),
    ("modules/menu/app_launcher/menu_host.lua",                        "modules/interface/app_launcher/menu_host.lua", "part"),
    ("modules/menu/app_launcher/model.lua",                            "modules/interface/app_launcher/model.lua", "part"),
    ("modules/menu/app_launcher/native_menu.lua",                      "modules/interface/app_launcher/native_menu.lua", "part"),
    ("modules/menu/app_launcher/page_plan.lua",                        "modules/interface/app_launcher/page_plan.lua", "part"),
    ("modules/menu/app_launcher/plugin_scan.lua",                      "modules/interface/app_launcher/plugin_scan.lua", "part"),
    ("modules/menu/app_launcher/store.lua",                            "modules/interface/app_launcher/store.lua", "part"),
    ("modules/menu/app_launcher/zenpm_pending.lua",                    "modules/interface/app_launcher/zenpm_pending.lua", "part"),

    # modules/interface/bluetooth/  (library)
    ("modules/menu/bluetooth/bluetooth.lua",                           "modules/interface/bluetooth/bluetooth.lua", "lib"),
    ("modules/menu/bluetooth/bluez.lua",                               "modules/interface/bluetooth/bluez.lua", "lib"),
    ("modules/menu/bluetooth_keys.lua",                                "modules/interface/bluetooth/keys.lua", "lib"),
    ("modules/menu/bluetooth/kobo_agent.lua",                          "modules/interface/bluetooth/kobo_agent.lua", "lib"),
    ("modules/menu/bluetooth/kobo_bluetooth.lua",                      "modules/interface/bluetooth/kobo_bluetooth.lua", "lib"),
    ("modules/menu/bluetooth_switcher.lua",                            "modules/interface/bluetooth/switcher.lua", "lib"),

    # modules/interface/bluetooth/adapters/  (library)
    ("modules/menu/bluetooth_adapters/common.lua",                     "modules/interface/bluetooth/adapters/common.lua", "lib"),
    ("modules/menu/bluetooth_adapters/kindle.lua",                     "modules/interface/bluetooth/adapters/kindle.lua", "lib"),
    ("modules/menu/bluetooth_adapters/kindle_ace_cli.lua",             "modules/interface/bluetooth/adapters/kindle_ace_cli.lua", "lib"),
    ("modules/menu/bluetooth_adapters/kindle_hid.lua",                 "modules/interface/bluetooth/adapters/kindle_hid.lua", "lib"),
    ("modules/menu/bluetooth_adapters/kobo.lua",                       "modules/interface/bluetooth/adapters/kobo.lua", "lib"),
    ("modules/menu/bluetooth_adapters/pocketbook.lua",                 "modules/interface/bluetooth/adapters/pocketbook.lua", "lib"),

    # modules/interface/network/  (library)
    ("modules/menu/network_switcher.lua",                              "modules/interface/network/switcher.lua", "lib"),

    # modules/interface/network/adapters/  (library)
    ("modules/menu/network_adapters/kindle.lua",                       "modules/interface/network/adapters/kindle.lua", "lib"),
    ("modules/menu/network_adapters/kobo.lua",                         "modules/interface/network/adapters/kobo.lua", "lib"),

    # modules/interface/quick_settings/  (parts of modules/interface/quick_settings.lua)
    ("modules/menu/patches/brightness_slider.lua",                     "modules/interface/quick_settings/brightness_slider.lua", "part"),
    ("modules/menu/patches/countdown_screenshot.lua",                  "modules/interface/quick_settings/countdown_screenshot.lua", "part"),
    ("modules/menu/patches/warmth_slider.lua",                         "modules/interface/quick_settings/warmth_slider.lua", "part"),

    # modules/interface/reader_controls/  (parts of modules/interface/reader_controls.lua)
    ("modules/menu/reader_controls/book_info.lua",                     "modules/interface/reader_controls/book_info.lua", "part"),
    ("modules/menu/reader_controls/book_info_card.lua",                "modules/interface/reader_controls/book_info_card.lua", "part"),
    ("modules/menu/reader_controls/buttons.lua",                       "modules/interface/reader_controls/buttons.lua", "part"),
    ("modules/menu/reader_controls/details.lua",                       "modules/interface/reader_controls/details.lua", "part"),
    ("modules/menu/reader_controls/menus.lua",                         "modules/interface/reader_controls/menus.lua", "part"),
    ("modules/menu/reader_controls/profiles.lua",                      "modules/interface/reader_controls/profiles.lua", "part"),
    ("modules/menu/reader_controls/settings.lua",                      "modules/interface/reader_controls/settings.lua", "part"),

    # modules/interface/touch_menu/  (library)
    ("common/ui/button_label_width.lua",                               "modules/interface/touch_menu/button_label_width.lua", "lib"),
    ("modules/menu/patches/touch_menu_panel.lua",                      "modules/interface/touch_menu/panel.lua", "lib"),

    # modules/library/  (area root: features and the entry file)
    ("modules/filebrowser/patches/add_sort_title_natural.lua",         "modules/library/add_sort_title_natural.lua", "feature"),
    ("modules/filebrowser/patches/automatic_series_grouping.lua",      "modules/library/automatic_series_grouping.lua", "feature"),
    ("modules/filebrowser/patches/book_double_tap.lua",                "modules/library/book_double_tap.lua", "feature"),
    ("modules/filebrowser/patches/cache_bookinfo_get_doc_props.lua",   "modules/library/cache_bookinfo_get_doc_props.lua", "feature"),
    ("modules/filebrowser/patches/collections.lua",                    "modules/library/collections.lua", "feature"),
    ("modules/filebrowser/patches/context_menu.lua",                   "modules/library/context_menu.lua", "feature"),
    ("modules/filebrowser/patches/disable_modal_drag.lua",             "modules/library/disable_modal_drag.lua", "feature"),
    ("modules/filebrowser/patches/empty_library.lua",                  "modules/library/empty_library.lua", "feature"),
    ("modules/filebrowser/patches/favorites.lua",                      "modules/library/favorites.lua", "feature"),
    ("modules/filebrowser/patches/group_view.lua",                     "modules/library/group_view.lua", "feature"),
    ("modules/filebrowser/patches/history.lua",                        "modules/library/history.lua", "feature"),
    ("modules/filebrowser/patches/home_page.lua",                      "modules/library/home.lua", "feature"),
    ("modules/filebrowser/filebrowser.lua",                            "modules/library/library.lua", "entry"),
    ("modules/filebrowser/patches/library_background.lua",             "modules/library/library_background.lua", "feature"),
    ("modules/filebrowser/patches/menu_single_page_scroll_guard.lua",  "modules/library/menu_single_page_scroll_guard.lua", "feature"),
    ("modules/filebrowser/patches/metadata_editor.lua",                "modules/library/metadata_editor.lua", "feature"),
    ("modules/filebrowser/patches/partial_page_repaint.lua",           "modules/library/partial_page_repaint.lua", "feature"),
    ("modules/filebrowser/patches/search.lua",                         "modules/library/search.lua", "feature"),
    ("modules/filebrowser/patches/stats_page.lua",                     "modules/library/stats.lua", "feature"),
    ("modules/filebrowser/patches/status_bar.lua",                     "modules/library/status_bar.lua", "feature"),
    ("modules/filebrowser/patches/status_on_open.lua",                 "modules/library/status_on_open.lua", "feature"),
    ("modules/filebrowser/patches/zen_renderer.lua",                   "modules/library/zen_renderer.lua", "feature"),
    ("common/ui/zen_scroll_bar.lua",                                   "modules/library/zen_scroll_bar.lua", "feature"),

    # modules/library/browser/  (group)
    ("modules/filebrowser/patches/browser_display_mode_by_path.lua",   "modules/library/browser/display_mode_by_path.lua", "feature"),
    ("modules/filebrowser/patches/browser_flat_view_compat.lua",       "modules/library/browser/flat_view_compat.lua", "feature"),
    ("modules/filebrowser/patches/browser_folder_sort.lua",            "modules/library/browser/folder_sort.lua", "feature"),
    ("modules/filebrowser/patches/browser_hide_underline.lua",         "modules/library/browser/hide_underline.lua", "feature"),
    ("modules/filebrowser/patches/browser_hide_up_folder.lua",         "modules/library/browser/hide_up_folder.lua", "feature"),
    ("modules/filebrowser/patches/browser_item_table_cache.lua",       "modules/library/browser/item_table_cache.lua", "feature"),
    ("modules/filebrowser/patches/browser_list_item_layout.lua",       "modules/library/browser/list_item_layout.lua", "feature"),
    ("modules/filebrowser/patches/browser_show_hidden.lua",            "modules/library/browser/show_hidden.lua", "feature"),

    # modules/library/context_menu/  (parts of modules/library/context_menu.lua)
    ("modules/filebrowser/patches/context_menu_file_dialog.lua",       "modules/library/context_menu/file_dialog.lua", "part"),
    ("common/ui/folder_cover_picker.lua",                              "modules/library/context_menu/folder_cover_picker.lua", "part"),

    # modules/library/cover_art/  (library)
    ("common/ui/corner_banner.lua",                                    "modules/library/cover_art/corner_banner.lua", "lib"),
    ("modules/filebrowser/patches/home/widgets/cover_common.lua",      "modules/library/cover_art/cover_common.lua", "lib"),
    ("modules/filebrowser/folder_cover.lua",                           "modules/library/cover_art/folder_cover.lua", "lib"),

    # modules/library/covers/  (group)
    ("modules/filebrowser/patches/cover_decode_cache.lua",             "modules/library/covers/cover_decode_cache.lua", "feature"),
    ("modules/filebrowser/patches/cover_preload.lua",                  "modules/library/covers/cover_preload.lua", "feature"),

    # modules/library/group_view/  (parts of modules/library/group_view.lua)
    ("common/metadata_indexer.lua",                                    "modules/library/group_view/metadata_indexer.lua", "part"),

    # modules/library/home/  (parts of modules/library/home.lua)
    ("modules/filebrowser/patches/home/home_presets.lua",              "modules/library/home/presets.lua", "part"),
    ("modules/filebrowser/patches/home/quote_list.lua",                "modules/library/home/quote_list.lua", "part"),
    ("modules/filebrowser/patches/home/home_quotes.lua",               "modules/library/home/quotes.lua", "part"),

    # modules/library/home/components/  (parts of modules/library/home.lua)
    ("modules/filebrowser/patches/home/components/registry.lua",       "modules/library/home/components/registry.lua", "part"),

    # modules/library/home/widgets/  (parts of modules/library/home.lua)
    ("modules/filebrowser/patches/home/widgets/datetime.lua",          "modules/library/home/widgets/datetime.lua", "part"),
    ("modules/filebrowser/patches/home/widgets/featured.lua",          "modules/library/home/widgets/featured.lua", "part"),
    ("modules/filebrowser/patches/home/widgets/featured_common.lua",   "modules/library/home/widgets/featured_common.lua", "part"),
    ("modules/filebrowser/patches/home/widgets/quotes.lua",            "modules/library/home/widgets/quotes.lua", "part"),
    ("modules/filebrowser/patches/home/widgets/reading_goals.lua",     "modules/library/home/widgets/reading_goals.lua", "part"),
    ("modules/filebrowser/patches/home/widgets/stats_triplet.lua",     "modules/library/home/widgets/stats_triplet.lua", "part"),
    ("modules/filebrowser/patches/home/widgets/strip.lua",             "modules/library/home/widgets/strip.lua", "part"),
    ("modules/filebrowser/patches/home/widgets/strip_common.lua",      "modules/library/home/widgets/strip_common.lua", "part"),
    ("modules/filebrowser/patches/home/widgets/strip_controls.lua",    "modules/library/home/widgets/strip_controls.lua", "part"),

    # modules/library/integrations/  (group)
    ("modules/filebrowser/patches/coverbrowser_check.lua",             "modules/library/integrations/coverbrowser_check.lua", "feature"),
    ("modules/filebrowser/patches/coverbrowser_subprocess_compat.lua", "modules/library/integrations/coverbrowser_subprocess_compat.lua", "feature"),
    ("modules/filebrowser/patches/incompatible_plugins_check.lua",     "modules/library/integrations/incompatible_plugins_check.lua", "feature"),
    ("modules/filebrowser/patches/kindle_virtual_library.lua",         "modules/library/integrations/kindle_library.lua", "feature"),
    ("modules/filebrowser/patches/rakuyomi.lua",                       "modules/library/integrations/rakuyomi.lua", "feature"),

    # modules/library/metadata/  (library)
    ("modules/filebrowser/metadata/LICENSES.md",                       "modules/library/metadata/LICENSES.md", "asset"),
    ("modules/filebrowser/metadata/ca-bundle.crt",                     "modules/library/metadata/ca-bundle.crt", "asset"),
    ("modules/filebrowser/metadata/epub.lua",                          "modules/library/metadata/epub.lua", "lib"),
    ("modules/filebrowser/metadata/google_books.lua",                  "modules/library/metadata/google_books.lua", "lib"),
    ("modules/filebrowser/metadata/hardcover.lua",                     "modules/library/metadata/hardcover.lua", "lib"),
    ("modules/filebrowser/metadata/http.lua",                          "modules/library/metadata/http.lua", "lib"),
    ("modules/filebrowser/metadata/isbn.lua",                          "modules/library/metadata/isbn.lua", "lib"),
    ("modules/filebrowser/metadata/match.lua",                         "modules/library/metadata/match.lua", "lib"),
    ("modules/filebrowser/metadata/open_library.lua",                  "modules/library/metadata/open_library.lua", "lib"),
    ("modules/filebrowser/metadata/service.lua",                       "modules/library/metadata/service.lua", "lib"),

    # modules/library/metadata/vendor/  (library)
    ("modules/filebrowser/metadata/vendor/slaxdom.lua",                "modules/library/metadata/vendor/slaxdom.lua", "lib"),
    ("modules/filebrowser/metadata/vendor/slaxml.lua",                 "modules/library/metadata/vendor/slaxml.lua", "lib"),

    # modules/library/metadata_editor/  (parts of modules/library/metadata_editor.lua)
    ("modules/filebrowser/metadata_editor.lua",                        "modules/library/metadata_editor/screen.lua", "part"),

    # modules/library/pages/  (library)
    ("modules/filebrowser/patches/standalone_page.lua",                "modules/library/pages/standalone_page.lua", "lib"),

    # modules/library/sorting/  (library)
    ("common/history_index.lua",                                       "modules/library/sorting/history_index.lua", "lib"),

    # modules/library/stats/  (parts of modules/library/stats.lua)
    ("modules/filebrowser/patches/stats_settings.lua",                 "modules/library/stats/settings.lua", "part"),
    ("common/ui/zen_line_graph.lua",                                   "modules/library/stats/zen_line_graph.lua", "part"),

    # modules/library/stats/tabs/  (parts of modules/library/stats.lua)
    ("modules/filebrowser/patches/stats_tabs/books.lua",               "modules/library/stats/tabs/books.lua", "part"),
    ("modules/filebrowser/patches/stats_tabs/data.lua",                "modules/library/stats/tabs/data.lua", "part"),
    ("modules/filebrowser/patches/stats_tabs/source.lua",              "modules/library/stats/tabs/source.lua", "part"),
    ("modules/filebrowser/patches/stats_tabs/view.lua",                "modules/library/stats/tabs/view.lua", "part"),

    # modules/onboarding/  (area root (not manifest-driven))
    ("common/quickstart/quickstart_pages.lua",                         "modules/onboarding/pages.lua", "plain"),
    ("common/quickstart/quickstart_screen.lua",                        "modules/onboarding/screen.lua", "plain"),

    # modules/onboarding/pages/  (parts of modules/onboarding/pages.lua)
    ("common/auto_font_sizes.lua",                                     "modules/onboarding/pages/auto_font_sizes.lua", "part"),
    ("common/quickstart/book_sample.lua",                              "modules/onboarding/pages/book_sample.lua", "part"),
    ("common/quickstart/font_page.lua",                                "modules/onboarding/pages/font_page.lua", "part"),

    # modules/onboarding/tours/  (library)
    ("common/quickstart/menu_coachmark.lua",                           "modules/onboarding/tours/menu_coachmark.lua", "lib"),
    ("common/quickstart/menu_tour.lua",                                "modules/onboarding/tours/menu_tour.lua", "lib"),
    ("common/quickstart/reader_tour.lua",                              "modules/onboarding/tours/reader_tour.lua", "lib"),

    # modules/reader/  (area root: features)
    ("modules/reader/patches/reader_bar_refresh.lua",                  "modules/reader/bar_refresh.lua", "feature"),
    ("modules/reader/patches/book_status.lua",                         "modules/reader/book_status.lua", "feature"),
    ("modules/reader/patches/bookmarks.lua",                           "modules/reader/bookmarks.lua", "feature"),
    ("modules/reader/patches/dict_quick_lookup.lua",                   "modules/reader/dict_quick_lookup.lua", "feature"),
    ("modules/reader/patches/end_book.lua",                            "modules/reader/end_book.lua", "feature"),
    ("modules/reader/patches/reader_flash_cbz.lua",                    "modules/reader/flash_cbz.lua", "feature"),
    ("modules/reader/patches/library_navigation.lua",                  "modules/reader/library_navigation.lua", "feature"),
    ("modules/reader/patches/margin_hold_guard.lua",                   "modules/reader/margin_hold_guard.lua", "feature"),
    ("modules/reader/patches/opening_banner.lua",                      "modules/reader/opening_banner.lua", "feature"),
    ("modules/reader/patches/page_browser.lua",                        "modules/reader/page_browser.lua", "feature"),
    ("modules/reader/patches/reader_references.lua",                   "modules/reader/references.lua", "feature"),
    ("modules/reader/patches/screensaver_cover.lua",                   "modules/reader/screensaver_cover.lua", "feature"),
    ("modules/reader/patches/stable_page_statistics.lua",              "modules/reader/stable_page_statistics.lua", "feature"),
    ("modules/reader/patches/reader_top_status_bar.lua",               "modules/reader/status_bar.lua", "feature"),
    ("modules/reader/patches/status_on_open.lua",                      "modules/reader/status_on_open.lua", "feature"),
    ("modules/reader/patches/reader_themes.lua",                       "modules/reader/themes.lua", "feature"),

    # modules/reader/annotations/  (library)
    ("modules/reader/annotations.lua",                                 "modules/reader/annotations/annotations.lua", "lib"),
    ("modules/reader/book_note.lua",                                   "modules/reader/annotations/book_note.lua", "lib"),
    ("modules/reader/annotation_viewer.lua",                           "modules/reader/annotations/viewer.lua", "lib"),

    # modules/reader/book_details/  (library)
    ("modules/reader/book_details.lua",                                "modules/reader/book_details/book_details.lua", "lib"),
    ("modules/reader/book_info_widget.lua",                            "modules/reader/book_details/book_info_widget.lua", "lib"),

    # modules/reader/end_book/  (parts of modules/reader/end_book.lua)
    ("modules/reader/end_book_data.lua",                               "modules/reader/end_book/data.lua", "part"),
    ("modules/reader/end_book.lua",                                    "modules/reader/end_book/screen.lua", "part"),

    # modules/reader/footer/  (group)
    ("modules/reader/patches/reader_footer_cbz_hide.lua",              "modules/reader/footer/cbz_hide.lua", "feature"),
    ("modules/reader/patches/reader_footer.lua",                       "modules/reader/footer/layout.lua", "feature"),
    ("modules/reader/patches/reader_footer_time_format.lua",           "modules/reader/footer/time_format.lua", "feature"),

    # modules/reader/highlights/  (group)
    ("modules/reader/patches/highlight_menu.lua",                      "modules/reader/highlights/menu.lua", "feature"),
    ("modules/reader/patches/highlight_names.lua",                     "modules/reader/highlights/names.lua", "feature"),
    ("modules/reader/patches/night_highlights.lua",                    "modules/reader/highlights/night_highlights.lua", "feature"),

    # modules/reader/highlights/menu/  (parts of modules/reader/highlights/menu.lua)
    ("modules/reader/highlight_handles.lua",                           "modules/reader/highlights/menu/handles.lua", "part"),

    # modules/reader/highlights/names/  (parts of modules/reader/highlights/names.lua)
    ("modules/reader/highlight_colors.lua",                            "modules/reader/highlights/names/colors.lua", "part"),

    # modules/reader/page_browser/  (parts of modules/reader/page_browser.lua)
    ("modules/reader/page_actions.lua",                                "modules/reader/page_browser/page_actions.lua", "part"),
    ("modules/reader/page_browser_panels.lua",                         "modules/reader/page_browser/panels.lua", "part"),
    ("modules/reader/page_browser_tabs.lua",                           "modules/reader/page_browser/tabs.lua", "part"),
    ("modules/reader/page_browser_widget.lua",                         "modules/reader/page_browser/widget.lua", "part"),

    # modules/reader/references/  (parts of modules/reader/references.lua)
    ("modules/reader/references.lua",                                  "modules/reader/references/api.lua", "part"),
    ("modules/reader/reference_drawer.lua",                            "modules/reader/references/drawer.lua", "part"),
    ("modules/reader/pin_footer.lua",                                  "modules/reader/references/pin_footer.lua", "part"),
    ("modules/reader/pin_settings.lua",                                "modules/reader/references/pin_settings.lua", "part"),
    ("modules/reader/return_button.lua",                               "modules/reader/references/return_button.lua", "part"),

    # modules/reader/selection/  (library)
    ("modules/reader/highlight_menu_items.lua",                        "modules/reader/selection/highlight_menu_items.lua", "lib"),
    ("modules/reader/highlight_viewport.lua",                          "modules/reader/selection/highlight_viewport.lua", "lib"),
    ("modules/reader/lookup_plugin_items.lua",                         "modules/reader/selection/lookup_plugin_items.lua", "lib"),

    # modules/reader/toc/  (library)
    ("modules/reader/toc_tree.lua",                                    "modules/reader/toc/tree.lua", "lib"),
    ("modules/reader/zen_toc_widget.lua",                              "modules/reader/toc/widget.lua", "lib"),

    # modules/reader/widgets/  (library)
    ("common/ui/bottom_sheet.lua",                                     "modules/reader/widgets/bottom_sheet.lua", "lib"),
    ("common/ui/color_icon_widget.lua",                                "modules/reader/widgets/color_icon_widget.lua", "lib"),
    ("modules/reader/page_browser_preview.lua",                        "modules/reader/widgets/page_browser_preview.lua", "lib"),

    # modules/settings/  (area root (not manifest-driven))
    ("modules/settings/zen_settings_apply.lua",                        "modules/settings/apply.lua", "plain"),
    ("modules/settings/zen_settings_page.lua",                         "modules/settings/page.lua", "plain"),
    ("modules/settings/zen_settings.lua",                              "modules/settings/settings.lua", "plain"),
    ("modules/settings/zen_settings_utils.lua",                        "modules/settings/utils.lua", "plain"),
    ("common/ui/zen_icon_picker.lua",                                  "modules/settings/zen_icon_picker.lua", "plain"),
    ("common/ui/zen_slider_dialog.lua",                                "modules/settings/zen_slider_dialog.lua", "plain"),

    # modules/settings/sections/library_settings/  (library)
    ("common/ui/mosaic_layout_dialog.lua",                             "modules/settings/sections/library_settings/mosaic_layout_dialog.lua", "lib"),

    # modules/system/  (area root: features and the entry file)
    ("modules/global/patches/cloud_storage_home.lua",                  "modules/system/cloud_storage_home.lua", "feature"),
    ("modules/global/patches/frontlight_bar.lua",                      "modules/system/frontlight_bar.lua", "feature"),
    ("modules/global/patches/incognito_mode.lua",                      "modules/system/incognito_mode.lua", "feature"),
    ("modules/global/patches/responsive_keyboard.lua",                 "modules/system/keyboard.lua", "feature"),
    ("modules/global/patches/kobo_bluetooth_fix.lua",                  "modules/system/kobo_bluetooth_fix.lua", "feature"),
    ("modules/global/patches/lockdown_mode.lua",                       "modules/system/lockdown_mode.lua", "feature"),
    ("modules/global/patches/menu_top_swipe.lua",                      "modules/system/menu_top_swipe.lua", "feature"),
    ("modules/global/patches/opds.lua",                                "modules/system/opds.lua", "feature"),
    ("modules/global/global.lua",                                      "modules/system/system.lua", "entry"),

    # modules/system/kindle/  (group)
    ("modules/global/patches/kindle_autosuspend_resume.lua",           "modules/system/kindle/autosuspend_resume.lua", "feature"),
    ("modules/global/patches/kindle_battery_capacity.lua",             "modules/system/kindle/battery_capacity.lua", "feature"),
    ("modules/global/patches/kindle_exit_message.lua",                 "modules/system/kindle/exit_message.lua", "feature"),
    ("modules/global/patches/kindle_network_profile_guard.lua",        "modules/system/kindle/network_profile_guard.lua", "feature"),
    ("modules/global/patches/kindle_wakeup_recovery.lua",              "modules/system/kindle/wakeup_recovery.lua", "feature"),

    # modules/system/kindle/exit_message/  (parts of modules/system/kindle/exit_message.lua)
    ("modules/global/kindle_restore_screen.sh",                        "modules/system/kindle/exit_message/kindle_restore_screen.sh", "asset"),

    # modules/system/opds/  (parts of modules/system/opds.lua)
    ("modules/global/patches/opds_browser.lua",                        "modules/system/opds/browser.lua", "part"),
    ("common/opds_cover_cache.lua",                                    "modules/system/opds/cover_cache.lua", "part"),

    # modules/system/schedules/  (group)
    ("modules/global/patches/brightness_schedule.lua",                 "modules/system/schedules/brightness_schedule.lua", "feature"),
    ("modules/global/patches/night_mode_schedule.lua",                 "modules/system/schedules/night_mode_schedule.lua", "feature"),
    ("modules/global/patches/warmth_schedule.lua",                     "modules/system/schedules/warmth_schedule.lua", "feature"),

    # modules/system/style/  (group)
    ("modules/global/patches/button_feedback.lua",                     "modules/system/style/button_feedback.lua", "feature"),
    ("modules/global/patches/glyph_fallback.lua",                      "modules/system/style/glyph_fallback.lua", "feature"),
    ("modules/global/patches/menu_font.lua",                           "modules/system/style/menu_font.lua", "feature"),
    ("modules/global/patches/raw_rounded_fill.lua",                    "modules/system/style/raw_rounded_fill.lua", "feature"),
    ("modules/global/patches/rounded_scrollbars.lua",                  "modules/system/style/rounded_scrollbars.lua", "feature"),
    ("modules/global/patches/unified_title_style.lua",                 "modules/system/style/unified_title_style.lua", "feature"),

    # modules/system/wifi/  (group)
    ("modules/global/patches/connection_alerts.lua",                   "modules/system/wifi/connection_alerts.lua", "feature"),
    ("modules/global/patches/nonblocking_wifi.lua",                    "modules/system/wifi/nonblocking_wifi.lua", "feature"),
]
