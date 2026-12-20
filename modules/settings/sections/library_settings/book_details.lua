-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Library book details editor; shared with the page browser Book details tab.
return function(config, plugin)
    local _ = require("gettext")
    local UIManager = require("ui/uimanager")
    local defaults = require("config/defaults")
    local LibraryFontPath = require("common/ui/fonts/library_font_path")
    local BOOK_DETAIL_ORDER = defaults.book_details.order
    local BOOK_DETAIL_TEXT_STYLE_DEFAULTS = defaults.book_details.text_styles
    local resolved_library_font = LibraryFontPath.resolveConfigured
    local font_name_text = LibraryFontPath.nameText
    local find_registered_font_file = LibraryFontPath.findRegistered
    local picker_default = LibraryFontPath.pickerDefault
    local ensure_library_font_cfg = LibraryFontPath.ensureConfig

    local detail_labels = {
        authors = _("Authors"),
        series = _("Series"),
        tags = _("Tags"),
        language = _("Language"),
        rating = _("Rating"),
        annotations = _("Annotations"),
        note = _("Note"),
        navigate_to_tag = _("Navigate to tag"),
        pages = _("Pages"),
        progress = _("Progress"),
        read_time = _("Read time"),
        time_remaining = _("Time remaining"),
        description = _("Description"),
    }
    local function normalize_detail_order(order)
        local normalized, seen, valid = {}, {}, {}
        for _i, id in ipairs(BOOK_DETAIL_ORDER) do valid[id] = true end
        for _i, id in ipairs(type(order) == "table" and order or {}) do
            if valid[id] and not seen[id] then
                normalized[#normalized + 1], seen[id] = id, true
            end
        end
        for _i, id in ipairs(BOOK_DETAIL_ORDER) do
            if not seen[id] then normalized[#normalized + 1] = id end
        end
        return normalized
    end
    local function detail_toggle(id)
        local default_enabled = defaults.book_details[id] == true
        local function is_enabled()
            local cfg = type(config.book_details) == "table"
                and config.book_details or {}
            if type(cfg[id]) == "boolean" then return cfg[id] end
            return default_enabled
        end
        return {
            text = detail_labels[id],
            orig_item = id,
            checked_func = is_enabled,
            callback = function()
                if type(config.book_details) ~= "table" then
                    config.book_details = {}
                end
                config.book_details[id] = not is_enabled()
                plugin:saveConfig()
            end,
        }
    end

    local function ensure_book_detail_description_style()
        if type(config.book_details) ~= "table" then config.book_details = {} end
        local cfg = config.book_details
        if type(cfg.text_styles) ~= "table" then cfg.text_styles = {} end
        local style = type(cfg.text_styles.description) == "table"
            and cfg.text_styles.description or {}
        cfg.text_styles.description = style
        local style_defaults = BOOK_DETAIL_TEXT_STYLE_DEFAULTS.description
        if type(style.font_face) ~= "string" or style.font_face == "" then
            style.font_face = style_defaults.font_face
        end
        local size = tonumber(style.font_size)
        style.font_size = size and math.max(6, math.min(40,
            math.floor(size + 0.5))) or nil
        return style
    end

    local function description_font_size(style)
        return style.font_size or ensure_library_font_cfg(config).font_size
    end

    local function save_book_detail_description_style(touchmenu_instance)
        plugin:saveConfig()
        if touchmenu_instance and touchmenu_instance.updateItems then
            touchmenu_instance:updateItems()
        end
    end

    local function book_detail_default_font(FontChooser)
        local face = resolved_library_font(ensure_library_font_cfg(config).font_face)
        if type(FontChooser.isFontRegistered) ~= "function"
                or FontChooser.isFontRegistered(face) then
            return face
        end
        return find_registered_font_file(face) or select(2, picker_default(FontChooser))
    end

    local function build_book_detail_description_font_items()
        return {
            {
                _zen_search_text = _("Font"),
                text_func = function()
                    local style = ensure_book_detail_description_style()
                    local ok_fc, FontChooser = pcall(require, "ui/widget/fontchooser")
                    local face_text = style.font_face == "default" and _("default")
                        or (ok_fc and font_name_text(style, FontChooser) or style.font_face)
                    return string.format("%s %s", _("Font") .. ":", face_text)
                end,
                keep_menu_open = true,
                callback = function(touchmenu_instance)
                    local ok_fc, FontChooser = pcall(require, "ui/widget/fontchooser")
                    if not ok_fc then return end
                    local style = ensure_book_detail_description_style()
                    local default_font = book_detail_default_font(FontChooser)
                    local display_face = style.font_face == "default"
                        and default_font or resolved_library_font(style.font_face)
                    if type(FontChooser.isFontRegistered) == "function"
                            and not FontChooser.isFontRegistered(display_face) then
                        display_face = find_registered_font_file(display_face)
                            or default_font
                    end
                    if not display_face then return end
                    UIManager:show(FontChooser:new{
                        title = _("Description") .. " " .. _("font"),
                        font_file = display_face,
                        default_font_file = default_font,
                        callback = function(file)
                            local portable_file = LibraryFontPath.toConfig(file)
                            if style.font_face ~= portable_file then
                                style.font_face = portable_file
                                save_book_detail_description_style(touchmenu_instance)
                            end
                        end,
                    })
                end,
            },
            {
                text_func = function()
                    local style = ensure_book_detail_description_style()
                    return string.format("%s %s", _("Font size") .. ":",
                        tostring(description_font_size(style)))
                end,
                keep_menu_open = true,
                callback = function(touchmenu_instance)
                    local SpinWidget = require("ui/widget/spinwidget")
                    local style = ensure_book_detail_description_style()
                    UIManager:show(SpinWidget:new{
                        title_text = _("Description") .. " " .. _("font size"),
                        value = description_font_size(style),
                        value_min = 6,
                        value_max = 40,
                        default_value = ensure_library_font_cfg(config).font_size,
                        callback = function(spin)
                            style.font_size = math.max(6, math.min(40, spin.value))
                            save_book_detail_description_style(touchmenu_instance)
                        end,
                    })
                end,
            },
            {
                text = _("Use default style"),
                callback = function(touchmenu_instance)
                    config.book_details.text_styles.description = {
                        font_face = BOOK_DETAIL_TEXT_STYLE_DEFAULTS.description.font_face,
                    }
                    save_book_detail_description_style(touchmenu_instance)
                end,
            },
        }
    end

    local function show_book_details()
        if type(config.book_details) ~= "table" then config.book_details = {} end
        local cfg = config.book_details
        cfg.order = normalize_detail_order(cfg.order)
        local sort_items = {}
        for _i, id in ipairs(cfg.order) do
            local item = detail_toggle(id)
            if id == "tags" then
                item.sub_title = detail_labels[id]
                item.sub_item_table = { detail_toggle("navigate_to_tag") }
            end
            sort_items[#sort_items + 1] = item
        end
        local description_item = detail_toggle("description")
        description_item.arrange_pinned_last = true
        description_item.sub_title = detail_labels.description
        description_item.checkmark_callback = description_item.callback
        description_item.callback = nil
        description_item.sub_item_table_func = build_book_detail_description_font_items
        sort_items[#sort_items + 1] = description_item
        require("common/ui/zen_arrange_list").show{
            title = _("Book details"),
            item_table = sort_items,
            plugin = plugin,
            callback = function()
                local order = {}
                for _i, item in ipairs(sort_items) do
                    if item.orig_item ~= "description" then
                        order[#order + 1] = item.orig_item
                    end
                end
                cfg.order = normalize_detail_order(order)
                plugin:saveConfig()
            end,
        }
    end

    local function detail_search_items()
        local search_items = {}
        local function add(id)
            search_items[#search_items + 1] = {
                text = detail_labels[id],
                orig_item = id,
                _zen_search_open = show_book_details,
            }
        end
        for _i, id in ipairs(BOOK_DETAIL_ORDER) do add(id) end
        for _i, id in ipairs({ "navigate_to_tag", "description" }) do
            add(id)
        end
        return search_items
    end
    return show_book_details, detail_search_items
end
