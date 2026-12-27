-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- The modules/ code common/ calls, by the names it uses (common/core/optional_provider); main.lua registers it.
return {
    annotation_viewer = "modules/reader/annotations/viewer",
    battery_stats_menu = "modules/settings/battery_stats_menu",
    bluetooth = "modules/interface/bluetooth/bluetooth",
    bluetooth_kindle = "modules/interface/bluetooth/adapters/kindle",
    entry_action = "modules/interface/app_launcher/entry_action",
    home_items = "modules/library/home/components/registry",
    incognito_mode = "modules/system/incognito_mode",
    kindle_hid = "modules/interface/bluetooth/adapters/kindle_hid",
    kindle_library = "modules/library/integrations/kindle_library",
    lockdown_mode = "modules/system/lockdown_mode",
    metadata_http = "modules/library/metadata/http",
    menu_top_swipe = "modules/system/menu_top_swipe",
    native_menu = "modules/interface/app_launcher/native_menu",
    plugin_scan = "modules/interface/app_launcher/plugin_scan",
    pin = "modules/system/lockdown_mode/pin",
    pin_lock = "modules/system/lockdown_mode/pin_lock",
    rakuyomi = "modules/library/integrations/rakuyomi",
    references_api = "modules/reader/references/api",
    settings_apply = "modules/settings/apply",
    settings_page = "modules/settings/page",
    toc_tree = "modules/reader/toc/tree",
    toc_widget = "modules/reader/toc/widget",
}
