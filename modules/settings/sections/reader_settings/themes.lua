-- Reader settings part: the Reader themes row, theme modes and custom theme editing.
return function(pctx, ctx)
    local _ = require("gettext")
    local UIManager = require("ui/uimanager")
    local ReaderThemes = require("common/reader/themes")
    local ThemePreview = require("common/ui/theme_preview")
    local Blitbuffer = require("ffi/blitbuffer")
    local CenterContainer = require("ui/widget/container/centercontainer")
    local FrameContainer = require("ui/widget/container/framecontainer")
    local Geom = require("ui/geometry")
    local Font = require("ui/font")
    local HorizontalGroup = require("ui/widget/horizontalgroup")
    local HorizontalSpan = require("ui/widget/horizontalspan")
    local LeftContainer = require("ui/widget/container/leftcontainer")
    local LineWidget = require("ui/widget/linewidget")
    local OverlapGroup = require("ui/widget/overlapgroup")
    local RightContainer = require("ui/widget/container/rightcontainer")
    local icons = require("common/ui/icons/inline_icon_map")
    local IconItem = require("common/ui/icon_menu_item")
    local Screen = require("device").screen
    local Size = require("ui/size")
    local ColorTextWidget = require("common/ui/color_text_widget")
    local TextWidget = require("ui/widget/textwidget")
    local Items = require("modules/settings/items")
    local config, plugin, save_and_apply = ctx.config, ctx.plugin, ctx.save_and_apply
    local show_color_dialog = pctx.show_color_dialog

    local builtin_themes = ReaderThemes.builtinList()

    local function theme_settings()
        if type(config.reader_themes) ~= "table" then config.reader_themes = {} end
        if type(config.reader_themes.custom) ~= "table" then config.reader_themes.custom = {} end
        return config.reader_themes
    end

    local function save_themes()
        ReaderThemes.saveConfig(plugin)
        if config.features.reader_themes == true then ctx.apply_feature("reader_themes") end
    end

    local function get_theme(mode)
        local settings = config.reader_themes
        local default = mode == "dark_mode" and "dark_warm_gray" or "default"
        return type(settings) == "table" and settings[mode] or default
    end

    local function theme_name(key)
        for _i, theme in ipairs(builtin_themes) do
            if theme.key == key then return theme.text end
        end
        local custom = type(config.reader_themes) == "table" and config.reader_themes.custom
        local theme = type(custom) == "table" and custom[key]
        return type(theme) == "table" and type(theme.name) == "string"
            and theme.name or _("Default")
    end

    local function theme_preview_content(key, label, theme_override)
        return function(width, height, face, enabled)
            local preview_width = Screen:scaleBySize(136)
            local preview = ThemePreview.new{
                plugin = plugin, key = key, theme = theme_override, face = face,
                width = preview_width,
                height = math.max(1, height - 2 * Screen:scaleBySize(10)),
            }
            if not preview then return nil end

            local left_padding = IconItem.getSettingsLeftPadding()
            local icon_width = IconItem.SETTINGS_ICON_WIDTH + IconItem.getSettingsIconGap()
            local gap = Screen:scaleBySize(10)
            local preview_label = type(label) == "function" and label() or label
            local name_width = math.max(1,
                width - left_padding - icon_width - preview_width - gap)
            local centered_preview = CenterContainer:new{
                dimen = Geom:new{ w = preview_width, h = height },
                preview,
            }
            return OverlapGroup:new{
                dimen = Geom:new{ w = width, h = height },
                LeftContainer:new{
                    dimen = Geom:new{ w = width, h = height },
                    HorizontalGroup:new{
                        align = "center",
                        HorizontalSpan:new{ width = left_padding + icon_width },
                        TextWidget:new{
                            text = preview_label,
                            max_width = name_width,
                            face = face,
                            fgcolor = enabled and Blitbuffer.COLOR_BLACK or Blitbuffer.COLOR_DARK_GRAY,
                        },
                    },
                },
                RightContainer:new{
                    dimen = Geom:new{ w = width, h = height },
                    HorizontalGroup:new{
                        centered_preview,
                        HorizontalSpan:new{ width = gap },
                    },
                },
            }
        end
    end

    local function make_theme_mode_item(mode, label)
        return {
            zen_id = mode,
            text_func = function()
                return label .. ": " .. theme_name(get_theme(mode))
            end,
            sub_item_table_func = function()
                local theme_items = {}
                for _i, theme in ipairs(builtin_themes) do
                    local key = theme.key
                    table.insert(theme_items, {
                        text = theme.text, zen_id = key,
                        _zen_settings_content_func = theme_preview_content(key, theme.text),
                        checked_func = function() return get_theme(mode) == key end,
                        callback = function(touchmenu_instance)
                            theme_settings()[mode] = key
                            save_themes()
                            if touchmenu_instance then touchmenu_instance:updateItems() end
                        end,
                    })
                end
                local custom = theme_settings().custom
                for key, theme in pairs(custom) do
                    if type(theme) == "table" then
                        local custom_name = type(theme.name) == "string"
                            and theme.name or _("Custom theme")
                        table.insert(theme_items, {
                            text = custom_name,
                            _zen_settings_content_func = theme_preview_content(key, custom_name),
                            checked_func = function() return get_theme(mode) == key end,
                            callback = function(touchmenu_instance)
                                theme_settings()[mode] = key
                                save_themes()
                                if touchmenu_instance then touchmenu_instance:updateItems() end
                            end,
                        })
                    end
                end
                return theme_items
            end,
        }
    end

    local function show_theme_text_dialog(theme, field, title, touchmenu_instance, on_change)
        local InputDialog = require("ui/widget/inputdialog")
        local dlg
        dlg = InputDialog:new{
            title = title,
            input = theme[field] or "",
            buttons = {{
                {
                    text = _("Cancel"),
                    id = "close",
                    callback = function() UIManager:close(dlg) end,
                },
                {
                    text = _("Set"),
                    is_enter_default = true,
                    callback = function()
                        local value = dlg:getInputText()
                        if value and not value:match("^%s*$") then
                            if value == theme[field] then
                                UIManager:close(dlg)
                                return
                            end
                            UIManager:close(dlg)
                            on_change(value)
                            if touchmenu_instance then touchmenu_instance:updateItems() end
                        end
                    end,
                },
            }},
        }
        UIManager:show(dlg)
        dlg:onShowKeyboard()
    end

    local function unique_custom_theme_name(base_key)
        local custom = theme_settings().custom
        local base_name = base_key and (_("Custom") .. " " .. theme_name(base_key)) or _("Custom theme")
        local name = base_name
        local number = 2
        local in_use = true
        while in_use do
            in_use = false
            for _key, existing in pairs(custom) do
                if type(existing) == "table" and existing.name == name then
                    in_use = true
                    name = base_name .. " " .. number
                    number = number + 1
                    break
                end
            end
        end
        return name
    end

    local function create_custom_theme(theme, base_key, name)
        local custom = theme_settings().custom
        local number = 1
        local key = "custom_" .. number
        while custom[key] do
            number = number + 1
            key = "custom_" .. number
        end
        local new_theme = {
            name = name or unique_custom_theme_name(base_key),
            text = theme.text,
            background = theme.background,
            font_face = theme.font_face or "default",
        }
        custom[key] = new_theme
        return key, new_theme
    end

    local build_custom_theme_items

    local function make_theme_edit_item(key, theme, base_key)
        local editable_theme = theme
        local editable_key = key
        local function save_change(field, value)
            if editable_theme[field] == value then return end
            if not editable_key then
                editable_key, editable_theme = create_custom_theme(theme, base_key)
            end
            editable_theme[field] = value
            save_themes()
        end

        local function copy_theme(touchmenu_instance)
            local InputDialog = require("ui/widget/inputdialog")
            local dlg
            dlg = InputDialog:new{
                title = _("Copy theme"),
                input = "",
                input_hint = _("Theme name"),
                buttons = {{
                    {
                        text = _("Cancel"),
                        id = "close",
                        callback = function() UIManager:close(dlg) end,
                    },
                    {
                        text = _("Set"),
                        is_enter_default = true,
                        callback = function()
                            local name = dlg:getInputText()
                            name = type(name) == "string" and name:match("^%s*(.-)%s*$") or ""
                            if name == "" then return end
                            UIManager:close(dlg)
                            local new_key = create_custom_theme(editable_theme, nil, name)
                            save_themes()
                            if touchmenu_instance then
                                local parent_items, edit_item = build_custom_theme_items(new_key)
                                local stack = touchmenu_instance.item_table_stack
                                if type(stack) == "table" and #stack > 0 then
                                    table.remove(stack)
                                end
                                touchmenu_instance.item_table = parent_items
                                touchmenu_instance:onMenuSelect(edit_item)
                            end
                        end,
                    },
                }},
            }
            UIManager:show(dlg)
            dlg:onShowKeyboard()
        end

        local edit_items = {}
        if editable_key then
            table.insert(edit_items, {
                text_func = function() return _("Theme name") .. ": " .. (editable_theme.name or "") end,
                keep_menu_open = true,
                callback = function(touchmenu_instance)
                    show_theme_text_dialog(editable_theme, "name", _("Theme name"), touchmenu_instance,
                        function(value) save_change("name", value) end)
                end,
            })
        end
        table.insert(edit_items, {
            text_func = function() return _("Background color") .. ": " .. editable_theme.background end,
            keep_menu_open = true,
            callback = function(touchmenu_instance)
                show_color_dialog(_("Background color"), editable_theme.background,
                    function(value) save_change("background", value) end, touchmenu_instance)
            end,
        })
        table.insert(edit_items, {
            text_func = function() return _("Text color") .. ": " .. editable_theme.text end,
            keep_menu_open = true,
            callback = function(touchmenu_instance)
                show_color_dialog(_("Text color"), editable_theme.text,
                    function(value) save_change("text", value) end, touchmenu_instance)
            end,
        })
        table.insert(edit_items, {
            _zen_search_text = _("Theme font"),
            text_func = function()
                local ok, FontChooser = pcall(require, "ui/widget/fontchooser")
                local face = editable_theme.font_face
                local name = (not face or face == "default") and _("default")
                    or (ok and FontChooser.getFontNameText(face) or face)
                return _("Theme font") .. ": " .. name
            end,
            keep_menu_open = true,
            callback = function(touchmenu_instance)
                local ok, FontChooser = pcall(require, "ui/widget/fontchooser")
                if not ok then return end
                local face = editable_theme.font_face
                UIManager:show(FontChooser:new{
                    title = _("Theme font"),
                    font_file = (not face or face == "default") and "NotoSerif-Regular.ttf" or face,
                    default_font_file = "NotoSerif-Regular.ttf",
                    callback = function(file)
                        save_change("font_face", file)
                        if touchmenu_instance then touchmenu_instance:updateItems() end
                    end,
                })
            end,
            hold_callback = function(touchmenu_instance)
                save_change("font_face", "default")
                if touchmenu_instance then touchmenu_instance:updateItems() end
            end,
        })
        table.insert(edit_items, {
            text = _("Copy theme"),
            keep_menu_open = true,
            callback = copy_theme,
        })
        if editable_key then
            table.insert(edit_items, {
                text = _("Delete theme"),
                keep_menu_open = true,
                callback = function(touchmenu_instance)
                    local ConfirmBox = require("ui/widget/confirmbox")
                    UIManager:show(ConfirmBox:new{
                        text = _("Delete this custom theme?") .. "\n\n" .. (editable_theme.name or ""),
                        ok_text = _("Delete"),
                        ok_callback = function()
                            local settings = theme_settings()
                            settings.custom[editable_key] = nil
                            if settings.dark_mode == editable_key then settings.dark_mode = "dark_warm_gray" end
                            if settings.light_mode == editable_key then settings.light_mode = "default" end
                            save_themes()
                            if touchmenu_instance then
                                local refreshed_items = build_custom_theme_items()
                                local stack = touchmenu_instance.item_table_stack
                                if type(stack) == "table" and #stack > 0 then
                                    stack[#stack] = refreshed_items
                                    touchmenu_instance:backToUpperMenu()
                                else
                                    touchmenu_instance.item_table = refreshed_items
                                    touchmenu_instance:updateItems()
                                end
                            end
                        end,
                    })
                end,
            })
        end
        local preview_lines = {
            "Aa Bb Cc Dd",
            "The quick brown fox jumps over the lazy dog.",
            "0123456789",
        }
        for index, line in ipairs(preview_lines) do
            local sample_line = line
            table.insert(edit_items, {
                -- One preview over three rows; the others go by their sample line.
                text = index == 1 and _("Theme preview") or sample_line,
                _zen_settings_content_func = function(width, height, face)
                    local text_color, background_color =
                        ReaderThemes.getPreviewColors(plugin, editable_key, editable_theme)
                    if not (text_color and background_color) then return nil end
                    local font_size = face.orig_size or IconItem.getSettingsFontSize()
                    local preview_face = editable_theme.font_face
                        and editable_theme.font_face ~= "default"
                        and Font:getFace(editable_theme.font_face, font_size) or face
                    local padding = Screen:scaleBySize(12)
                    local preview = FrameContainer:new{
                        width = width,
                        height = height,
                        padding = padding,
                        margin = 0,
                        bordersize = 0,
                        background = background_color,
                        LeftContainer:new{
                            dimen = Geom:new{
                                w = math.max(1, width - 2 * padding),
                                h = height,
                            },
                            ColorTextWidget:new{
                                text = sample_line,
                                max_width = math.max(1, width - 2 * padding),
                                face = preview_face,
                                fgcolor = text_color,
                            },
                        },
                    }
                    if index == 1 then
                        return OverlapGroup:new{
                            dimen = Geom:new{ w = width, h = height },
                            preview,
                            LineWidget:new{
                                dimen = Geom:new{ w = width, h = Size.line.thin },
                                background = Blitbuffer.COLOR_LIGHT_GRAY,
                            },
                        }
                    end
                    return preview
                end,
            })
        end

        local function editable_name()
            return editable_theme.name or theme_name(base_key)
        end
        return {
            text_func = editable_name,
            _zen_settings_content_func = theme_preview_content(
                editable_key, editable_name, editable_theme),
            sub_item_table = edit_items,
        }
    end

    build_custom_theme_items = function(target_key)
        local custom_items = {
            {
                text = _("New custom theme"),
                keep_menu_open = true,
                callback = function(touchmenu_instance)
                    local new_key = create_custom_theme({
                        text = "#000000",
                        background = "#ffffff",
                        font_face = "default",
                    })
                    save_themes()
                    if touchmenu_instance then
                        local parent_items, edit_item = build_custom_theme_items(new_key)
                        touchmenu_instance.item_table = parent_items
                        touchmenu_instance:onMenuSelect(edit_item)
                    end
                end,
            },
        }
        local target_item
        for _i, builtin in ipairs(builtin_themes) do
            if builtin.key ~= "default" then
                table.insert(custom_items,
                    make_theme_edit_item(nil, ReaderThemes.BUILTIN_THEMES[builtin.key], builtin.key))
            end
        end
        for key, theme in pairs(theme_settings().custom) do
            if type(theme) == "table" then
                local item = make_theme_edit_item(key, theme)
                table.insert(custom_items, item)
                if key == target_key then target_item = item end
            end
        end
        return custom_items, target_item
    end

    local function make_custom_themes_item()
        return {
            text = _("Custom themes"),
            sub_item_table_func = build_custom_theme_items,
        }
    end


    return Items.toggle{
        icon_glyph = icons.reader_themes,
        text = _("Reader themes"),
        cfg = function() return config.features end, key = "reader_themes", checkmark = true,
        on_change = function() save_and_apply("reader_themes") end,
        sub_item_table = {
            make_theme_mode_item("dark_mode", _("Dark mode")),
            make_theme_mode_item("light_mode", _("Light mode")),
            make_custom_themes_item(),
        },
    }
end
