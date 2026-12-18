#!/usr/bin/env python3
"""Phase 1 of the layout refactor: the old path -> new path table and the path-string rewriter.

    python3 tools/refactor/move_map.py --check      validate the map against the tree, change nothing
    python3 tools/refactor/move_map.py --report     dry run: counts, and every path string left for a hand fix
    python3 tools/refactor/move_map.py --apply      git mv every row, rewrite every path string, stage, report
    python3 tools/refactor/move_map.py --markdown   the map as a readable document

Temporary: deleted once the move has landed. Python 3 standard library only.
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

# Runtime files that do not move. Listed one by one so a new file fails --check until it is placed.
STAY = (
    # common/ui/
    "common/ui/accent.lua",
    "common/ui/background.lua",
    "common/ui/battery_icon.lua",
    "common/ui/book_progress.lua",
    "common/ui/button_feedback.lua",
    "common/ui/button_labels.lua",
    "common/ui/color_text_widget.lua",
    "common/ui/color_wheel_widget.lua",
    "common/ui/glyph_icons.lua",
    "common/ui/hatching.lua",
    "common/ui/icon_menu_item.lua",
    "common/ui/library_button_font.lua",
    "common/ui/markdown_text.lua",
    "common/ui/pill.lua",
    "common/ui/raw_paint.lua",
    "common/ui/refresh.lua",
    "common/ui/scale.lua",
    "common/ui/slider_step_button.lua",
    "common/ui/theme_preview.lua",
    "common/ui/truncated_text_message.lua",
    "common/ui/wrapped_backdrops.lua",
    "common/ui/wrapped_screen.lua",
    "common/ui/zen_action_button.lua",
    "common/ui/zen_anchored_menu.lua",
    "common/ui/zen_arrange_list.lua",
    "common/ui/zen_button.lua",
    "common/ui/zen_dialog.lua",
    "common/ui/zen_icon_button.lua",
    "common/ui/zen_menu_picker.lua",
    "common/ui/zen_modal_close.lua",
    "common/ui/zen_pager.lua",
    "common/ui/zen_screen.lua",
    "common/ui/zen_settings_titlebar.lua",
    "common/ui/zen_slider.lua",
    "common/ui/zen_solid_circle.lua",
    "common/ui/zen_stroke.lua",
    "common/ui/zen_tab_bar.lua",
    "common/ui/zen_title_style.lua",
    "common/ui/zen_toggle.lua",

    # common/
    "common/zen_screen.lua",

    # config/
    "config/changelog.lua",
    "config/credential_file.lua",
    "config/defaults.lua",
    "config/google_books_key.lua",
    "config/hardcover_token.lua",
    "config/manager.lua",
    "config/preset_store.lua",
    "config/screensaver_presets.lua",

    # modules/reader/
    "modules/reader/reader.lua",

    # modules/
    "modules/registry.lua",

    # modules/settings/
    "modules/settings/battery_page.lua",
    "modules/settings/battery_stats_menu.lua",
    "modules/settings/koreader_layout.lua",
    "modules/settings/koreader_settings.lua",

    # modules/settings/sections/
    "modules/settings/sections/about_settings.lua",
    "modules/settings/sections/advanced_settings.lua",
    "modules/settings/sections/annotation_settings.lua",
    "modules/settings/sections/app_launcher_settings.lua",
    "modules/settings/sections/end_book_settings.lua",
    "modules/settings/sections/extras_settings.lua",
    "modules/settings/sections/general_settings.lua",
    "modules/settings/sections/global_settings.lua",
    "modules/settings/sections/interface_settings.lua",
    "modules/settings/sections/library_settings.lua",

    # modules/settings/sections/library_settings/
    "modules/settings/sections/library_settings/home_settings.lua",
    "modules/settings/sections/library_settings/metadata_settings.lua",
    "modules/settings/sections/library_settings/navbar_settings.lua",
    "modules/settings/sections/library_settings/status_bar_settings.lua",

    # modules/settings/sections/
    "modules/settings/sections/menu_settings.lua",
    "modules/settings/sections/reader_controls_settings.lua",
    "modules/settings/sections/reader_settings.lua",
    "modules/settings/sections/stats_settings.lua",
    "modules/settings/sections/updates_settings.lua",

    # modules/settings/
    "modules/settings/zen_bugreporter.lua",
    "modules/settings/zen_support.lua",
    "modules/settings/zen_updater.lua",
    "modules/settings/zenpm_installer.lua",
)


# Folders that are not a feature's parts: the named list for ARCHITECTURE.md.
# group = independent features, no entry file; lib = support code, no apply.
FOLDERS = {
    "modules/library/browser": "group",
    "modules/library/covers": "group",
    "modules/library/integrations": "group",
    "modules/library/cover_art": "lib",
    "modules/library/metadata": "lib",
    "modules/library/pages": "lib",
    "modules/library/sorting": "lib",
    "modules/reader/footer": "group",
    "modules/reader/highlights": "group",
    "modules/reader/annotations": "lib",
    "modules/reader/book_details": "lib",
    "modules/reader/selection": "lib",
    "modules/reader/toc": "lib",
    "modules/reader/widgets": "lib",
    "modules/interface/bluetooth": "lib",
    "modules/interface/network": "lib",
    "modules/interface/touch_menu": "lib",
    "modules/system/kindle": "group",
    "modules/system/schedules": "group",
    "modules/system/style": "group",
    "modules/system/wifi": "group",
    "modules/settings/sections": "lib",
    "modules/onboarding/tours": "lib",
}

# Constraint 1. A frozen path never moves.
FROZEN = ("_meta.lua", "main.lua", "common/ui/zen_screen.lua", "modules/settings/zen_updater.lua")
# Moved, but the old path keeps a file: commit B turns it into a one-line shim.
KEEP_OLD = ("common/restart.lua",)

FEATURE_AREAS = ("library", "reader", "interface", "system")
COMMON_FOLDERS = ("common/core", "common/data", "common/books", "common/device", "common/reader",
                  "common/ui", "common/ui/icons", "common/ui/fonts")
DEAD_FOLDERS = ("modules/filebrowser", "modules/global", "modules/menu", "common/quickstart")

# Module names owned by other plugins that ZenOS probes for; never rewritten, never a target.
FOREIGN_MODULES = ("modules/vos", "modules/ui/feed_view", "modules/ui/article_item")

# Constraint 4: what commit B has to do for each self-locating file (keyed by new path).
HAND_FIXES = [
    ("common/core/plugin_root.lua",
     "pattern `^(.*)/common/[^/]+$` no longer matches one folder deeper: use `^(.*)/common/core/[^/]+$`. "
     "Every file that asks for the plugin root breaks until this is fixed"),
    ("common/core/zen_logger.lua",
     "its own-path pattern is rewritten by the script (`common/core/zen_logger%.lua`), check it; "
     "`feature_from_source` tags a line with the caller's basename, and basenames now repeat "
     "(status_bar, screen, settings, ...): derive the tag from the path relative to the plugin root"),
    ("common/core/i18n.lua",
     "`_dir .. \"../locales/\"` is one level short: `../../locales/`, or build it from plugin_root"),
    ("common/restart.lua",
     "left in place with its full body beside the new common/core/restart.lua: replace the body with "
     "`return require(\"common/core/restart\")`"),
    ("common/zen_screen.lua",
     "old shim (v1.4.0 betas only): delete it, its runtime-modules.txt row, and the eviction "
     "`package.loaded[\"common/zen_screen\"] = nil` in common/ui/zen_screen.lua"),
    ("modules/onboarding/screen.lua",
     "onClose evicts `common/quickstart_screen` and `common/quickstart_pages`, names that never "
     "existed: evict `modules/onboarding/screen` and `modules/onboarding/pages`, and drop the two rows "
     "that excuse them in spec/lua/unit/load_everything_spec.lua; the usage comment at the top names "
     "the same two"),
    ("modules/library/metadata/http.lua",
     "finds ca-bundle.crt beside itself; both moved together, nothing to fix"),
    ("modules/system/kindle/exit_message.lua",
     "the script rewrites the kindle_restore_screen.sh path; the helper now sits in the feature's "
     "parts folder. build.sh's `--include` line is rewritten too, check the zip still carries it"),
    ("modules/interface/bluetooth/adapters/kindle_hid.lua",
     "the script rewrites the kindle_ace_cli.lua path it hands to luajit; both moved together"),
    ("translation_utils.py",
     "line 160 gives the settings context to `modules/settings/` and `*_settings.lua`: "
     "library/stats/settings.lua (was stats_settings.lua) no longer matches; phase 11 moves the file "
     "and updates its path heuristics"),
    ("modules/interface/quick_settings/brightness_slider.lua, modules/library/metadata_editor.lua, "
     "modules/library/stats.lua, modules/library/home/widgets/stats_triplet.lua, "
     "modules/library/home/widgets/strip_controls.lua, modules/system/frontlight_bar.lua",
     "each finds the root with `^(.*)/modules/`, which still matches; switch them to "
     "common/core/plugin_root while there (constraint 4)"),
]

# Found by the trial run (line numbers as of dev 34f2fc56): path pieces no rewriter can see.
# With these plus the plugin_root and i18n fixes below, `./spec/run lua` passes.
SPEC_FIXES = [
    ("spec/lua/unit/brand_migration_main_lifecycle_spec.lua:91",
     "before_each builds the legacy plugin folder by hand with `mkdir(join(legacy_plugin, \"common\"))`: "
     "add `mkdir(join(legacy_plugin, \"common/core\"))`. Until then its teardown sets package.path to "
     "nil and about 900 later tests fail with \"'package.path' must be a string\""),
    ("spec/lua/unit/home_component_registry_spec.lua:22",
     "`\"modules/filebrowser/patches/home/widgets/\" .. id` -> `\"modules/library/home/widgets/\" .. id` "
     "(the folder is not rewritten because cover_common left it)"),
    ("spec/lua/unit/frontlight_slider_hold_spec.lua:302, :337, :393",
     "three `require(\"modules/menu/patches/\" .. module)` -> `\"modules/interface/quick_settings/\" .. module`"),
    ("spec/lua/unit/reader_module_spec.lua:60",
     "`ZenSpec.replace(\"modules/reader/patches/\" .. name, ...)`: the names no longer map to one folder; "
     "give it a name -> path table (references, footer/layout, footer/time_format, footer/cbz_hide, "
     "flash_cbz, bar_refresh, highlights/names, highlights/night_highlights, highlights/menu, status_bar, "
     "themes; the rest are `modules/reader/<name>`)"),
    ("spec/python/tests/test_zen_bench.py:77, :78",
     "the fixture file is built from path pieces (`\"common\" / \"utils.lua\"`) while the module name "
     "beside it is rewritten to `common/core/utils`: add the `\"core\"` piece to both lines"),
]

# What the rewriter must and must not touch: (text, expected). Checked by --check before the move.
PROBES = [
    ('require("common/utils")', 'require("common/core/utils")'),
    ('require "common/utils"', 'require "common/core/utils"'),
    ('pcall(require, "common/utils")', 'pcall(require, "common/core/utils")'),
    ('package.loaded["common/utils"]', 'package.loaded["common/core/utils"]'),
    ('root .. "/common/utils.lua"', 'root .. "/common/core/utils.lua"'),
    ('"common/utils_x"', '"common/utils_x"'),
    ('"^@(.+)/common/zen_logger%.lua$"', '"^@(.+)/common/core/zen_logger%.lua$"'),
    # A patch takes its helper's old path: one pass, never rewritten twice.
    ('"modules/reader/patches/end_book" "modules/reader/end_book" "modules/reader/end_book_data"',
     '"modules/reader/end_book" "modules/reader/end_book/screen" "modules/reader/end_book/data"'),
    ('"modules/menu/bluetooth_adapters/" .. name', '"modules/interface/bluetooth/adapters/" .. name'),
    ('"modules/reader/patches/" .. name', '"modules/reader/patches/" .. name'),
    ('require("common/restart") "common/restart.lua"', 'require("common/core/restart") "common/restart.lua"'),
    ('"common/ui/zen_screen.lua" "modules/settings/zen_updater"', '"common/ui/zen_screen.lua" "modules/settings/zen_updater"'),
    ('require("apps/reader/modules/readermenu")', 'require("apps/reader/modules/readermenu")'),
    ('"modules/vos" "modules/ui/feed_view" "config.lua.old"', '"modules/vos" "modules/ui/feed_view" "config.lua.old"'),
]

DECISIONS = [
    ("Rules beat the tree's tags",
     "The plan says its (g)/(lib) tags are a first reading; where the require graph disagrees the "
     "graph rules win and the difference is listed under \"Could not honour\""),
    ("Files in a folder the tree names as a feature's parts stay its parts",
     "app_launcher/, reader_controls/, home/, stats/, references/ (the plan sends reference_drawer there, "
     "and it requires references/api) keep their files even where another feature calls one. Those "
     "callers are listed under \"Parts required from outside their feature\" for phases 7 and 10. "
     "Loose helpers the tree does not place follow the graph: one feature makes a part, several a library"),
    ("Settings counts as an area; main.lua and config/ do not",
     "A common/ file used by one feature area plus its settings section has two areas and stays in "
     "common/; a file only main.lua requires (inject_icons, kindle_launcher) stays where the tree puts it"),
    ("A common/ file another common/ file requires stays in common/",
     "Moving it out would add an upward require (cover_decode_cache, cover_render_cache, hid_pads, "
     "sort_key, wrapped_screen, zen_toggle)"),
    ("Features and their parts never move down into common/",
     "The three-area rule is applied to helpers and libraries only; kindle_library, rakuyomi, "
     "incognito_mode, menu_top_swipe and the home and app_launcher parts are used from three or more "
     "areas and stay, with their upward requires listed for phase 7"),
    ("A three-area library stays put when moving it would add upward requires",
     "interface/bluetooth (5 areas) and interface/network (3) require their switcher screens and "
     "settings/page; reader/book_details (3) requires system/menu_top_swipe through book_info_widget"),
    ("Area entry files keep the `<area>/<area>.lua` shape",
     "filebrowser.lua -> library/library.lua, menu.lua -> interface/interface.lua, global.lua -> "
     "system/system.lua; kind `entry`, removed by phase 2. Registry ids are untouched"),
    ("common/restart.lua is copied, not moved",
     "Constraint 1 keeps the path alive in every commit. Every require is rewritten to common/core/restart, "
     "zen_updater.lua's too (since 47365bba it loads the helper before the swap, from the running tree); "
     "the file-path form `common/restart.lua` is left alone because it names the frozen path "
     "(package-check's list, the updater spec's fixture trees, the runtime-modules.txt row)"),
    ("common/dispatch_action.lua -> common/core/dispatch.lua",
     "The tree names the file `dispatch`; dispatcher_menu.lua keeps its name beside it"),
    ("reader_top_status_bar.lua -> reader/status_bar.lua",
     "The tree's name; the bottom bar is the footer/ group and the shared logic is common/reader/status_bar"),
    ("reader_footer.lua -> reader/footer/layout.lua",
     "Dropping the echoed prefix leaves footer/footer.lua, which reads as the entry file a group may "
     "not have; named after what it does (the left/centre/right layout)"),
    ("reader_footer_presets.lua -> common/reader/footer_presets.lua",
     "Plain data with no apply; its only callers are common/reader/defaults and a settings section, "
     "so it cannot be a footer/ group member, and moving it removes an upward require"),
    ("library_font.lua -> common/ui/fonts/library_font.lua",
     "A helper (no apply) used by 30 files in six areas; requires only common/ and config/"),
    ("Name-clash parts: metadata_editor/screen, end_book/screen, references/api",
     "The loose helper and the patch shared a basename; the patch becomes the feature entry and the "
     "helper is named for what it holds (the Menu screen, the full-screen widget, the shared functions)"),
    ("kindle_virtual_library.lua -> library/integrations/kindle_library.lua",
     "The tree's name"),
    ("incompatible_plugins_check stays in the library area, in integrations/",
     "main.lua calls it, no entry applies it; moving it to system/ would be an area change no rule asks for"),
    ("browser/ holds exactly the eight `browser_*` files",
     "The mechanical reading of the tree; other FileChooser patches stay one-file features at the area root"),
    ("New libraries: library/cover_art, library/pages, library/sorting, reader/widgets, interface/touch_menu",
     "Each holds helpers several features in the area require and no feature owns by name: "
     "folder_cover + cover_common + corner_banner; standalone_page; history_index; "
     "bottom_sheet + color_icon_widget (+ page_browser_preview); touch_menu_panel + button_label_width"),
    ("One-area zen_* widgets leave common/ui",
     "The one-area rule is explicit; zen_scroll_bar is a feature the library entry applies, "
     "zen_line_graph is a stats part, zen_icon_picker and zen_slider_dialog go to settings. They keep "
     "their names"),
    ("auto_font_sizes -> onboarding/pages/",
     "Only the setup guide's pages require it; the tree lists it under common/ui/fonts, where it would "
     "keep three upward requires"),
    ("stats_tabs/ -> stats/tabs/, home/components and home/widgets keep their subfolders",
     "No flattening: the move changes paths, not structure"),
    ("Suffixes are kept",
     "The rule drops prefixes only: schedules/night_mode_schedule.lua, tours/menu_tour.lua"),
    ("Non-Lua files keep their basenames",
     "build.sh filters `kindle_restore_screen.sh` and `LICENSES.md` by name"),
    ("New library reader/selection",
     "highlight_menu_items (highlights/menu, page_browser, references), highlight_viewport "
     "(highlights/menu, status_bar) and lookup_plugin_items (dict_quick_lookup, highlights/menu) each "
     "serve several reader features and all act on selected text; page_browser_preview (page_browser, "
     "references) joins reader/widgets. All four keep their names"),
    ("zen_toc_widget.lua -> reader/toc/widget.lua",
     "`zen_toc_` is read as the echoed prefix, as in the plan's page_browser_widget example; zen_ is "
     "kept only on common/ files and on widgets that keep their whole name"),
    ("The tree's `caches`, `sorting`, `dispatch` and `providers`",
     "`caches` (common/data) and `sorting` (common/books) are read as several files that keep their "
     "names; `providers` (library/metadata) as the three provider files, kept flat; `dispatch` as a file name"),
    ("Settings sections are not regrouped",
     "sections/library_settings/navbar_settings.lua and the others stay; phase 12 owns that"),
]

# Where the plan's tree could not be followed, and why.
NOT_HONOURED = [
    ("common/ui/fonts: auto_font_sizes", "one-area rule: moved to modules/onboarding/pages/"),
    ("\"common/ui: zen_* widgets (names unchanged)\"",
     "four one-area zen_* files moved out: zen_scroll_bar, zen_line_graph, zen_icon_picker, zen_slider_dialog"),
    ("\"common/ never requires modules/\"",
     "not reachable by a move alone: see \"Upward requires\""),
    ("\"Parts are files only that feature uses\"",
     "not reachable by a move alone: see \"Parts required from outside their feature\""),
    ("\"at three areas a library moves down into common/\"",
     "interface/bluetooth, interface/network and reader/book_details stay (see Decisions)"),
    ("metadata/ (lib: epub, providers, http, vendor/)",
     "read `providers` as the three provider files, kept flat: google_books, hardcover, open_library"),
    ("interface/navbar.lua navbar/", "navbar has no parts yet; the folder appears when phase 10 splits it"),
    ("settings: items, zen_updater/; onboarding: first_run, flow; interface: menu_tabs",
     "new files of later phases, not part of the move"),
]

# Feature folder and Zen Settings section differ. The map follows the tree; phase 12 revisits.
SECTION_MISMATCHES = [
    ("modules/interface/reader_controls.lua", "Reader"),
    ("modules/system/lockdown_mode.lua", "Extras (Interface if G5 is picked)"),
    ("modules/system/keyboard.lua", "Extras (Interface if G4 is picked)"),
    ("modules/library/search.lua", "Extras (Interface if G4 is picked)"),
    ("modules/system/style/", "Interface (Interface > Appearance if G2 is picked)"),
    ("modules/library/stats.lua", "Extras"),
    ("modules/library/integrations/rakuyomi.lua", "Extras"),
    ("modules/system/opds.lua", "Extras"),
    ("modules/system/schedules/", "General"),
    ("modules/interface/navbar.lua", "Interface, built by sections/library_settings/navbar_settings.lua"),
]

# ---------------------------------------------------------------------------------------------

import argparse
import collections
import os
import re
import subprocess
import sys

ROOTS = ("common", "config", "modules")
SELF = "tools/refactor/"
# Reported, never rewritten: docs, and fixture trees that may hold old paths on purpose.
DOC_PREFIXES = ("docs/", "spec/fixtures/", "spec/lua/fixtures/")
DOC_FILES = ("README.md", "CONTRIBUTING.md")
# Never read: assets, catalogs (their `#:` lines are basenames), and this script.
SKIP_PREFIXES = (SELF, "locales/", "icons/", "fonts/", "images/", "spec/goldens/")
TOKEN_LEFT = r"(?<![A-Za-z0-9_.\-])"


def git(*args, check=True):
    done = subprocess.run(("git",) + args, capture_output=True, text=True)
    if check and done.returncode != 0:
        sys.exit("git %s failed:\n%s" % (" ".join(args), done.stderr.strip()))
    return done.stdout


def is_runtime(path):
    return path.split("/", 1)[0] in ROOTS


def module_name(path):
    return path[:-4] if path.endswith(".lua") else path


def file_class(path):
    if path in DOC_FILES or path.startswith(DOC_PREFIXES):
        return "docs and fixtures (reported, not rewritten)"
    if is_runtime(path) or path in ("main.lua", "_meta.lua"):
        return "runtime code"
    if path.startswith("spec/lua/"):
        return "spec/lua"
    if path.startswith("spec/python/zen_ui_test_driver.koplugin/"):
        return "test driver plugin"
    if path.startswith("spec/python/"):
        return "spec/python"
    if path.startswith("spec/"):
        return "spec (run, manifest, other)"
    return "tooling (lint, hooks, CI, build)"


class Tree:
    """The tracked files, the map applied to them, and the text of each file after the move."""

    def __init__(self):
        self.tracked = [p for p in git("ls-files", "-z").split("\0") if p]
        self.present = set(p for p in self.tracked if os.path.lexists(p))
        self.old_of = {new: old for old, new, _kind in MAP}
        self.new_of = {old: new for old, new, _kind in MAP}
        self.kind_of = {new: kind for _old, new, kind in MAP}
        olds = [old for old, _new, _kind in MAP]
        if all(old in self.present for old in olds):
            self.state = "before"
        elif all(new in self.present for new in self.new_of.values()) and not any(
                old in self.present and old not in self.old_of and old not in KEEP_OLD for old in olds):
            self.state = "after"
        else:
            self.state = "mixed"
        self._text = {}
        self._rewriter = None
        self.rewrites = collections.Counter()   # file class -> strings rewritten
        self.rewritten_files = collections.Counter()
        self.kept_old = []                      # (path, line, text): KEEP_OLD references left alone

    # -- file sets -------------------------------------------------------------------------

    def runtime_before(self):
        return sorted(p for p in self.present if is_runtime(p))

    def final_path(self, path):
        return self.new_of.get(path, path) if self.state == "before" else path

    def final_files(self):
        """Every tracked path as it is after the move, mapped to the path its text is read from."""
        files = {}
        for path in self.present:
            files[self.final_path(path)] = path
        if self.state == "before":
            for old in KEEP_OLD:
                if old in self.present:
                    files[old] = old
        return files

    def final_runtime(self):
        return sorted(p for p in self.final_files() if is_runtime(p))

    # -- rewriting -------------------------------------------------------------------------

    def uniform_folders(self):
        """Old folders whose every file keeps its relative path under one new folder."""
        files = {old: self.new_of.get(old, old) for old in self.runtime_before()}
        folders = set()
        for old in files:
            parts = old.split("/")
            for depth in range(2, len(parts)):
                folders.add("/".join(parts[:depth]))
        result = {}
        for folder in folders:
            targets = set()
            for old, new in files.items():
                if old.startswith(folder + "/"):
                    rest = old[len(folder):]
                    targets.add(new[:-len(rest)] if new.endswith(rest) else None)
            if len(targets) == 1 and None not in targets and folder not in targets:
                result[folder] = targets.pop()
        return result

    def rewriter(self):
        if self._rewriter:
            return self._rewriter
        names = {module_name(old): module_name(new) for old, new, _kind in MAP}
        folders = self.uniform_folders()
        keep = set(module_name(p) for p in KEEP_OLD)
        keys = sorted(set(names) | set(folders), key=len, reverse=True)
        pattern = re.compile(TOKEN_LEFT + "(" + "|".join(re.escape(k) for k in keys) + r")(\.lua)?(?![A-Za-z0-9_])")

        def rewrite(path, text):
            count = [0]

            def swap(match):
                token, suffix = match.group(1), match.group(2) or ""
                as_folder = text[match.end():match.end() + 1] == "/" or token not in names
                if as_folder:
                    target = folders.get(token)
                elif token in keep and suffix:
                    # The file path, not the module: it names the frozen path itself.
                    if path != "spec/runtime-modules.txt":
                        line = text.count("\n", 0, match.start()) + 1
                        self.kept_old.append((path, line, token + suffix))
                    target = None
                else:
                    target = names[token]
                if target is None or target == token:
                    return match.group(0)
                count[0] += 1
                return target + suffix

            return pattern.sub(swap, text), count[0]

        self._rewriter = rewrite
        return rewrite

    def readable(self, path):
        return not path.startswith(SKIP_PREFIXES)

    def is_doc(self, path):
        return path in DOC_FILES or path.startswith(DOC_PREFIXES)

    def text(self, final):
        """Text of a file after the move, rewritten unless it is a doc. None for binary files."""
        if final in self._text:
            return self._text[final]
        source = self.final_files()[final]
        try:
            with open(source, encoding="utf-8", newline="") as handle:
                text = handle.read()
        except (UnicodeDecodeError, IsADirectoryError, FileNotFoundError):
            text = None
        if text is not None and self.state == "before" and not self.is_doc(final):
            text, count = self.rewriter()(final, text)
            if final == "spec/runtime-modules.txt":
                text = self.sorted_manifest(text)
            if count:
                self.rewrites[file_class(final)] += count
                self.rewritten_files[file_class(final)] += 1
        self._text[final] = text
        return text

    def sorted_manifest(self, text):
        lines = [line for line in text.split("\n") if line]
        layers = dict(line.split("|", 1) for line in lines if "|" in line)
        for old in KEEP_OLD:   # both paths hold a file until commit B
            if old in layers and self.new_of[old] not in layers:
                lines.append(self.new_of[old] + "|" + layers[old])
        return "\n".join(sorted(set(lines))) + "\n"

    def all_texts(self):
        for final in sorted(self.final_files()):
            if self.readable(final):
                text = self.text(final)
                if text is not None:
                    yield final, text


# -- validation ------------------------------------------------------------------------------

def plugins_dir():
    explicit = os.environ.get("KOREADER_PLUGINS")
    if explicit:
        return explicit
    common = os.path.abspath(git("rev-parse", "--git-common-dir").strip())
    return os.path.join(os.path.dirname(os.path.dirname(common)), "koreader", "plugins")


def reserved_modules(tree):
    """Module names other plugins own: KOReader's bundled and installed plugins, and the
    sentinels of the incompatible-plugins list."""
    reserved = {name: "probed by ZenOS" for name in FOREIGN_MODULES}
    folder = plugins_dir()
    if not os.path.isdir(folder):
        return reserved, "KOReader plugins folder not found: %s (set KOREADER_PLUGINS)" % folder
    for plugin in sorted(os.listdir(folder)):
        # An installed copy of ZenOS is this tree, not another plugin.
        if not plugin.endswith(".koplugin") or plugin in ("zenos.koplugin", "zen_ui.koplugin"):
            continue
        base = os.path.join(folder, plugin)
        for where, _dirs, names in os.walk(base):
            for name in names:
                if name.endswith(".lua"):
                    rel = os.path.relpath(os.path.join(where, name), base)[:-4].replace(os.sep, "/")
                    reserved.setdefault(rel, plugin)
    sentinel = re.compile(r'sentinel\s*=\s*"([^"]+)"')
    found = 0
    for final, text in tree.all_texts():
        if final.endswith(".lua") and is_runtime(final) and "AUTO_DISABLE" in text:
            for name in sentinel.findall(text):
                reserved.setdefault(name, "incompatible-plugins list")
                found += 1
    return reserved, None if found else "incompatible-plugins list not found (no `sentinel = ` rows)"


def check_shapes(tree, errors):
    files = tree.final_runtime()
    kinds = dict(tree.kind_of)
    present = set(files)

    def kind(path):
        return kinds.get(path, "stay")

    for path in files:
        if "/patches/" in path:
            errors.append("patches/ folder in target: " + path)
        if path.startswith(tuple(folder + "/" for folder in DEAD_FOLDERS)):
            errors.append("target inside a folder that should be gone: " + path)
        if path in tree.kind_of and not re.fullmatch(r"[a-z0-9_/]+\.lua|[A-Za-z0-9_/.\-]+\.(crt|sh|md)", path):
            errors.append("unexpected characters in target: " + path)
        if path.startswith("common/") and os.path.dirname(path) not in COMMON_FOLDERS \
                and path not in KEEP_OLD + ("common/zen_screen.lua",):
            errors.append("common/ file outside the tree's subfolders: " + path)
    for folder in FOLDERS:
        if not any(p.startswith(folder + "/") for p in files):
            errors.append("named folder has no files: " + folder)
    for area in FEATURE_AREAS:
        root = "modules/%s/" % area
        for path in files:
            if not path.startswith(root):
                continue
            rest = path[len(root):].split("/")
            what = kind(path)
            if len(rest) == 1:
                if what == "entry":
                    if rest[0] != area + ".lua":
                        errors.append("entry file is not <area>.lua: " + path)
                elif what != "feature" and path != "modules/reader/reader.lua":
                    errors.append("area root holds a %s, not a feature: %s" % (what, path))
                continue
            folder = root + rest[0]
            tag = FOLDERS.get(folder)
            if tag == "lib":
                if what not in ("lib", "asset"):
                    errors.append("library %s holds a %s: %s" % (folder, what, path))
            elif tag == "group":
                if len(rest) == 2:
                    if what != "feature":
                        errors.append("group %s holds a %s at its root: %s" % (folder, what, path))
                else:
                    owner = "%s/%s.lua" % (folder, rest[1])
                    if kind(owner) != "feature" or owner not in present:
                        errors.append("parts folder without its feature %s: %s" % (owner, path))
                    if what not in ("part", "asset"):
                        errors.append("parts folder holds a %s: %s" % (what, path))
            else:
                owner = folder + ".lua"
                if owner not in present or kind(owner) != "feature":
                    errors.append("folder is neither a feature's parts nor a named group or library: " + path)
                if what not in ("part", "asset"):
                    errors.append("parts folder holds a %s: %s" % (what, path))
    for folder, tag in FOLDERS.items():
        if tag == "group":
            members = [p for p in files if os.path.dirname(p) == folder and kind(p) == "feature"]
            if len(members) < 2:
                errors.append("group with fewer than two members: " + folder)
            if folder + ".lua" in present:
                errors.append("group has an entry file: %s.lua" % folder)
        elif folder + ".lua" in present and folder.split("/")[1] in FEATURE_AREAS:
            errors.append("library shares its name with a feature: %s.lua" % folder)


def check(tree):
    errors, warnings = [], []
    if tree.state == "mixed":
        errors.append("the tree is half moved: some old paths and some new paths exist")
        return errors, warnings
    olds = [old for old, _new, _kind in MAP]
    news = [new for _old, new, _kind in MAP]
    for label, paths in (("old path", olds), ("target", news), ("staying path", list(STAY))):
        for path, count in collections.Counter(paths).items():
            if count > 1:
                errors.append("%s listed %d times: %s" % (label, count, path))
    for path in set(olds) & set(STAY):
        errors.append("both mapped and staying: " + path)
    for new in news:
        if new in STAY or (tree.state == "before" and new not in tree.new_of and os.path.lexists(new)):
            errors.append("target is already taken: " + new)
        if not is_runtime(new):
            errors.append("target outside common/, config/, modules/ (constraint 5): " + new)
    for old, new, kind in MAP:
        if old == new:
            errors.append("row moves nothing: " + old)
        if old.endswith(".lua") != new.endswith(".lua") or (kind == "asset") == new.endswith(".lua"):
            errors.append("kind and extension disagree: %s -> %s (%s)" % (old, new, kind))
    for path in FROZEN:
        if path in tree.new_of or path not in tree.present:
            errors.append("frozen path moved or missing (constraint 1): " + path)
        if is_runtime(path) and path not in STAY:
            errors.append("frozen path not listed as staying: " + path)
    for path in KEEP_OLD:
        if path not in tree.new_of:
            errors.append("KEEP_OLD path has no row: " + path)
    if tree.state == "before":
        known = set(olds) | set(STAY)
        for path in tree.runtime_before():
            if path not in known:
                errors.append("unmapped runtime file: " + path)
        for path in sorted(known):
            if path not in tree.present:
                errors.append("listed but not in the tree: " + path)
    else:
        known = set(news) | set(STAY) | set(KEEP_OLD)
        for path in tree.final_runtime():
            if path not in known:
                errors.append("runtime file that is neither a target nor staying: " + path)
    others = git("ls-files", "--others", "--exclude-standard", "--", *ROOTS).split("\n")
    for path in others:
        if path.endswith(".lua"):
            warnings.append("untracked runtime file, not covered: " + path)
    check_shapes(tree, errors)
    if tree.state == "before":
        for text, expected in PROBES:
            got = tree.rewriter()("probe", text)[0]
            if got != expected:
                errors.append("rewriter probe: %s -> %s, expected %s" % (text, got, expected))
        del tree.kept_old[:]
    reserved, problem = reserved_modules(tree)
    if problem:
        errors.append(problem)
    moved = set(news)
    for path in tree.final_runtime():
        owner = reserved.get(module_name(path)) if path.endswith(".lua") else None
        if owner and path in moved:
            errors.append("module name collides with %s (constraint 5): %s" % (owner, path))
        elif owner:
            warnings.append("existing module name also exists in %s: %s" % (owner, path))
    return errors, warnings


# -- require graph ---------------------------------------------------------------------------

def area_of(path):
    parts = path.split("/")
    return parts[1] if parts[0] == "modules" and len(parts) > 2 else parts[0].replace(".lua", "")


def owner_of(tree, path):
    """The feature or named folder a modules/ file belongs to."""
    parts = path.split("/")
    if parts[0] != "modules" or len(parts) < 4:
        return path
    for depth in range(len(parts) - 1, 2, -1):
        if FOLDERS.get("/".join(parts[:depth])) == "lib":
            return "/".join(parts[:depth]) + "/"
    folder = "/".join(parts[:3])
    if FOLDERS.get(folder) == "group":
        return path if len(parts) == 4 else "/".join(parts[:4]) + ".lua"
    return folder + ".lua"


class Graph:
    """Requires between runtime files, by string literal and by folder concatenation, in new names."""

    def __init__(self, tree):
        self.tree = tree
        files = tree.final_runtime() + ["main.lua"]
        names = {module_name(p): p for p in files}
        literal = re.compile(r"""(["'])/?((?:common|config|modules)/[A-Za-z0-9_/.\-]*?)(\.lua)?\1""")
        self.edges = collections.defaultdict(list)   # target -> [(source, line, how)]
        self.foreign = []
        for path in files:
            if not path.endswith(".lua"):
                continue
            text = tree.text(path)
            if text is None:
                continue
            for match in literal.finditer(text):
                token = match.group(2)
                line = text.count("\n", 0, match.start()) + 1
                if token in names:
                    if names[token] != path:
                        self.edges[names[token]].append((path, line, "literal"))
                elif token.endswith("/") and token.count("/") > 1:
                    for target in files:
                        if target.startswith(token) and target != path:
                            self.edges[target].append((path, line, "concatenated"))
                else:
                    self.foreign.append((path, line, token))

    def requirers(self, target):
        return sorted(set(source for source, _line, _how in self.edges.get(target, ())))

    def upward(self):
        rows = []
        for target in sorted(self.edges):
            if target.startswith("modules/"):
                for source, line, how in sorted(set(self.edges[target])):
                    if source.startswith(("common/", "config/")):
                        rows.append((source, line, target, how))
        return sorted(rows)

    def outside_parts(self):
        """Parts some other feature, library or area requires."""
        rows = []
        for target in sorted(self.edges):
            if self.tree.kind_of.get(target) != "part":
                continue
            owner = owner_of(self.tree, target)
            others = [s for s in self.requirers(target) if owner_of(self.tree, s) != owner]
            if others:
                rows.append((target, owner, others))
        return rows

    def library_users(self):
        rows = []
        for folder, tag in sorted(FOLDERS.items()):
            if tag != "lib":
                continue
            users = set()
            for target in self.edges:
                if target.startswith(folder + "/"):
                    users.update(s for s in self.requirers(target) if not s.startswith(folder + "/"))
            owners = sorted(set(owner_of(self.tree, s) for s in users))
            areas = sorted(set(area_of(s) for s in users if s.startswith("modules/")))
            rows.append((folder, areas, owners))
        return rows

    def one_area_common(self):
        """common/ files that no other common/ file, config/ or main.lua requires and one area uses."""
        rows = []
        for path in self.tree.final_runtime():
            if not path.startswith("common/") or path in KEEP_OLD or path in STAY and path in FROZEN:
                continue
            users = self.requirers(path)
            if any(not s.startswith("modules/") for s in users):
                continue
            areas = sorted(set(area_of(s) for s in users))
            if len(areas) < 2:
                rows.append((path, areas, users))
        return rows

    def unapplied_features(self):
        loaders = set(p for p in self.tree.final_runtime()
                      if self.tree.kind_of.get(p) == "entry" or p in ("modules/reader/reader.lua",))
        rows = []
        for path, kind in sorted(self.tree.kind_of.items()):
            if kind == "feature" and not loaders & set(self.requirers(path)):
                rows.append((path, self.requirers(path)))
        return rows


# -- leftovers -------------------------------------------------------------------------------

PATH_TOKEN = re.compile(TOKEN_LEFT + r"(?:common|config|modules)/[A-Za-z0-9_/.\-%]*")
DOTTED = re.compile(r"""["'](?:common|config|modules)\.(?!lua\b)[a-z_]+(?:\.[a-z_]+)*["']""")
TAG = re.compile(r"""zen_logger["']\)\.new\(\s*["']([^"']+)["']""")
LOCATOR = re.compile(r"""debug\.getinfo\(1|\(\.\*\)/(?:modules|common)/|\(\[\^/\]\+\)%\.lua\$""")
# A folder in quotes: the module name is finished at run time.
DYNAMIC = re.compile(r"""["']/?(?:common|config|modules)/[A-Za-z0-9_/]*/["']""")


def leftovers(tree):
    """Path strings that still name something the move removed, by kind."""
    finals = tree.final_files()
    live = set(finals)
    live_names = set(module_name(p) for p in live)
    live_folders = set()
    for path in live:
        parts = path.split("/")
        for depth in range(1, len(parts)):
            live_folders.add("/".join(parts[:depth]))
    old_names = set(module_name(old) for old, _n, _k in MAP) | set(old for old, _n, _k in MAP)
    old_folders = set()
    for old, _new, _kind in MAP:
        parts = old.split("/")
        for depth in range(2, len(parts)):
            old_folders.add("/".join(parts[:depth]))
    found = collections.defaultdict(list)
    for path, text in tree.all_texts():
        lines = text.split("\n")
        runtime = is_runtime(path) and path.endswith(".lua")
        for number, line in enumerate(lines, 1):
            where = "%s:%d" % (path, number)
            for match in PATH_TOKEN.finditer(line):
                raw = match.group(0)
                plain = raw.replace("%", "").rstrip("./-")
                bare = plain[:-4] if plain.endswith(".lua") else plain
                if bare in live_names or plain in live or bare in live_folders or bare in ROOTS:
                    continue
                if os.path.dirname(plain) in live_folders and any(p.startswith(plain) for p in live):
                    continue   # the start of a live file name, e.g. a Lua pattern cut at its escape
                if bare in FOREIGN_MODULES or line[:match.start()].endswith(("apps/reader/", "apps/filemanager/")):
                    continue
                if bare in old_names:
                    kind = "old path"
                elif bare in old_folders or bare.startswith(tuple(f + "/" for f in old_folders - live_folders)):
                    kind = "old folder"
                else:
                    kind = "names no file (concatenation piece, test double or example)"
                if tree.is_doc(path):
                    kind = "docs: " + kind
                found[kind].append((where, raw, line.strip()))
            for match in DOTTED.finditer(line):
                found["dotted module name (not rewritten)"].append((where, match.group(0), line.strip()))
            if runtime and LOCATOR.search(line):
                found["self-locating code"].append((where, "", line.strip()))
            if DYNAMIC.search(line) and (runtime or path.startswith("spec/")):
                found["module name built at run time"].append((where, "", line.strip()))
    for path, line, token in tree.kept_old:
        found["frozen path, left as written"].append(("%s:%d" % (path, line), token, ""))
    return found


def logger_tags(tree):
    """Hand-written logger tags that named the file, where the file's basename changed or now repeats."""
    rows, by_tag = [], collections.defaultdict(list)
    for path, text in tree.all_texts():
        if not (is_runtime(path) and path.endswith(".lua")):
            continue
        base = os.path.basename(path)[:-4]
        by_tag[base].append(path)
        old = tree.old_of.get(path)
        for number, line in enumerate(text.split("\n"), 1):
            for tag in TAG.findall(line):
                if old and tag == os.path.basename(old)[:-4] and tag != base:
                    rows.append(("%s:%d" % (path, number), tag, base))
    repeats = {base: paths for base, paths in by_tag.items() if len(paths) > 1}
    return rows, repeats


# -- output ----------------------------------------------------------------------------------

def folder_counts():
    counts = collections.Counter(os.path.dirname(new) for _old, new, _kind in MAP)
    return sorted(counts.items())


def folder_tag(folder):
    parts = folder.split("/")
    if parts[0] == "common":
        return "common"
    if len(parts) == 2:
        return "area root"
    for depth in range(len(parts), 2, -1):
        tag = FOLDERS.get("/".join(parts[:depth]))
        if tag == "group":
            return "group" if depth == len(parts) else "parts of %s.lua" % "/".join(parts[:depth + 1])
        if tag:
            return "library"
    return "parts of %s.lua" % "/".join(parts[:3])


def report(tree, applied=False, out=sys.stdout):
    def say(text=""):
        out.write(text + "\n")

    for _path, _text in tree.all_texts():
        pass   # fills the rewrite counters
    moved = applied or tree.state == "after"
    say("%d rows %s, %d files stay." % (len(MAP), "moved" if moved else "to move (dry run)", len(STAY)))
    if tree.state == "before":
        say("\nStrings rewritten, by file class:")
        for name in sorted(tree.rewrites):
            say("  %-36s %5d in %3d files" % (name, tree.rewrites[name], tree.rewritten_files[name]))
        say("  %-36s %5d in %3d files" % ("total", sum(tree.rewrites.values()), sum(tree.rewritten_files.values())))
    found = leftovers(tree)
    say("\nRemaining path strings (the hand-fix list for commit B; docs are listed, not rewritten):")
    if not found:
        say("  none")
    for kind in sorted(found):
        say("\n  %s (%d)" % (kind, len(found[kind])))
        for where, token, line in found[kind]:
            say("    %s  %s%s" % (where, token, ("    | " + line[:140]) if line and line != token else ""))
    rows, repeats = logger_tags(tree)
    say("\nLogger tags that named the old file (%d):" % len(rows))
    for where, tag, base in rows:
        say("    %s  tag \"%s\", file is now %s.lua" % (where, tag, base))
    say("\nBasenames that now repeat (zen_logger tags a line by the caller's basename) (%d):" % len(repeats))
    for base in sorted(repeats):
        say("    %s: %s" % (base, ", ".join(sorted(repeats[base]))))
    renamed = sorted((old, new) for old, new, _k in MAP if os.path.basename(old) != os.path.basename(new))
    say("\nRenamed basenames (%d): the `#:` lines in locales/*.po go stale until the next --sync." % len(renamed))


def markdown(tree, out=sys.stdout):
    def say(text=""):
        out.write(text + "\n")

    graph = Graph(tree)
    head = git("rev-parse", "--short", "HEAD").strip()
    say("# ZenOS layout move map (phase 1)")
    say()
    say("Generated by `python3 tools/refactor/move_map.py --markdown` from the map in that file, against "
        "`%s`. %d files move, %d stay. Kinds: `feature` (returns apply), `part` (belongs to one feature), "
        "`lib` (library file), `entry` (area entry file, removed by phase 2), `common`, `plain` "
        "(settings and onboarding files, not manifest-driven), `asset` (non-Lua)." % (head, len(MAP), len(STAY)))
    say()
    say("## Counts per target folder")
    say()
    say("| Folder | Kind | Files moved in |")
    say("|---|---|---|")
    for folder, count in folder_counts():
        say("| `%s/` | %s | %d |" % (folder, folder_tag(folder), count))
    say()
    say("## Groups and libraries (the named list for ARCHITECTURE.md)")
    say()
    finals = tree.final_runtime()
    for area in FEATURE_AREAS + ("settings", "onboarding"):
        named = sorted((f, t) for f, t in FOLDERS.items() if f.split("/")[1] == area)
        if not named:
            continue
        say("**%s**" % area)
        say()
        for folder, tag in named:
            direct = sorted(os.path.basename(p)[:-4] for p in finals
                            if os.path.dirname(p) == folder and p.endswith(".lua"))
            sub = sorted(set(p[len(folder) + 1:].split("/")[0] + "/" for p in finals
                             if p.startswith(folder + "/") and "/" in p[len(folder) + 1:]))
            say("- `%s/` (%s): %s" % (folder[len("modules/"):], "group" if tag == "group" else "library",
                                      ", ".join(direct + sub)))
        say()
    say("## The map")
    for folder, _count in folder_counts():
        say()
        say("### `%s/` (%s)" % (folder, folder_tag(folder)))
        say()
        say("| Old | New | Kind |")
        say("|---|---|---|")
        for old, new, kind in sorted(MAP, key=lambda row: row[1]):
            if os.path.dirname(new) == folder:
                say("| `%s` | `%s` | %s |" % (old, new, kind))
    say()
    say("## Staying (%d)" % len(STAY))
    say()
    say("Frozen by constraint 1: %s. `common/restart.lua` also keeps a file (shim, commit B). "
        "`common/zen_screen.lua` is the old shim commit B deletes." % ", ".join("`%s`" % p for p in FROZEN))
    say()
    by_folder = collections.defaultdict(list)
    for path in STAY:
        by_folder[os.path.dirname(path)].append(os.path.basename(path))
    for folder in sorted(by_folder):
        say("- `%s/`: %s" % (folder, ", ".join(sorted(by_folder[folder]))))
    say()
    say("## Decisions")
    say()
    for title, why in DECISIONS:
        say("- **%s.** %s." % (title, why))
    say()
    say("## Could not honour from the plan's tree")
    say()
    for what, why in NOT_HONOURED:
        say("- %s: %s." % (what, why))
    say()
    say("## Constraint 4: files that locate themselves (commit B)")
    say()
    for path, fix in HAND_FIXES:
        say("- `%s`: %s." % (path, fix))
    say()
    say("## Hand fixes the trial run found (commit B)")
    say()
    for path, fix in SPEC_FIXES:
        say("- `%s`: %s." % (path, fix))
    say()
    say("## Feature folder and Zen Settings section differ (phase 12)")
    say()
    say("| Feature | Configured under |")
    say("|---|---|")
    for path, section in SECTION_MISMATCHES:
        say("| `%s` | %s |" % (path, section))
    say()
    upward = graph.upward()
    say("## Upward requires left after the move (%d): the phase 5 and 7 list" % len(upward))
    say()
    say("`common/` and `config/` files that still require `modules/`, in new names.")
    say()
    say("| From | Line | Requires |")
    say("|---|---|---|")
    for source, line, target, how in upward:
        say("| `%s` | %d | `%s`%s |" % (source, line, module_name(target), "" if how == "literal" else " (%s)" % how))
    say()
    say("## Parts required from outside their feature")
    say()
    say("| Part | Outside requirers |")
    say("|---|---|")
    for target, _owner, others in graph.outside_parts():
        say("| `%s` | %s |" % (target, ", ".join("`%s`" % module_name(s) for s in others)))
    say()
    say("## Libraries and who requires them")
    say()
    say("| Library | Areas | Owners that require it |")
    say("|---|---|---|")
    for folder, areas, owners in graph.library_users():
        say("| `%s/` | %s | %s |" % (folder, ", ".join(areas) or "none", ", ".join("`%s`" % o for o in owners)))
    say()
    say("## common/ files with fewer than two areas")
    say()
    rows = graph.one_area_common()
    if not rows:
        say("None.")
    for path, areas, users in rows:
        say("- `%s`: %s (%s)" % (path, ", ".join(areas) or "no area", ", ".join(users) or "no requirer"))
    say()
    say("## Features no area entry file applies")
    say()
    for path, users in graph.unapplied_features():
        say("- `%s`: required by %s" % (path, ", ".join("`%s`" % module_name(u) for u in users) or "nothing"))


def apply(tree):
    if tree.state != "before":
        sys.exit("refusing to apply: the tree is %s the move" % tree.state)
    dirty = [line for line in git("status", "--porcelain", "--untracked-files=no").split("\n") if line]
    if dirty:
        sys.exit("refusing to apply: tracked files have changes\n" + "\n".join(dirty[:10]))
    texts = dict(tree.all_texts())   # read and rewrite everything before a file moves
    rows = [(old, new) for old, new, _kind in MAP]
    holding = ".move_map_tmp"
    os.makedirs(holding, exist_ok=True)
    copies = {}
    for old in KEEP_OLD:
        with open(old, "rb") as handle:
            copies[old] = handle.read()
    # Two steps: some targets are another row's old path.
    for index, (old, _new) in enumerate(rows):
        git("mv", old, "%s/%d" % (holding, index))
    for index, (_old, new) in enumerate(rows):
        os.makedirs(os.path.dirname(new), exist_ok=True)
        git("mv", "%s/%d" % (holding, index), new)
    os.rmdir(holding)
    for old, data in copies.items():
        with open(old, "wb") as handle:
            handle.write(data)
    changed = list(KEEP_OLD)
    for final, text in texts.items():
        with open(final, encoding="utf-8", newline="") as handle:
            before = handle.read()
        if before != text:
            with open(final, "w", encoding="utf-8", newline="") as handle:
                handle.write(text)
            changed.append(final)
    for start in range(0, len(changed), 200):
        git("add", "--", *changed[start:start + 200])
    for root in ROOTS:
        for where, _dirs, _names in os.walk(root, topdown=False):
            if not os.listdir(where):
                os.rmdir(where)
    print("Moved %d files, rewrote %d. Staged; nothing committed." % (len(rows), len(changed) - len(KEEP_OLD)))


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--check", action="store_true", help="validate the map against the tree; change nothing")
    mode.add_argument("--apply", action="store_true", help="git mv every row and rewrite every path string")
    mode.add_argument("--report", action="store_true", help="counts and every path string left to fix by hand")
    mode.add_argument("--markdown", action="store_true", help="print the map as a readable document")
    args = parser.parse_args()
    os.chdir(git("rev-parse", "--show-toplevel").strip())
    tree = Tree()
    errors, warnings = check(tree)
    for line in warnings:
        print("warning: " + line, file=sys.stderr)
    if errors:
        for line in errors:
            print("error: " + line, file=sys.stderr)
        sys.exit("%d problem(s): map and tree disagree" % len(errors))
    if args.check:
        print("ok: %d rows, %d staying, tree is %s the move" % (len(MAP), len(STAY), tree.state))
    elif args.markdown:
        markdown(tree)
    elif args.apply:
        apply(tree)
        report(tree, applied=True)
    else:
        report(tree)


if __name__ == "__main__":
    main()
