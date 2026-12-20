-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Reader controls part: the rows of each section, as descriptors.
return function(ctx)
    local Settings = require("common/reader/config_options")
    local _ = require("gettext")
    local UIManager = require("ui/uimanager")
    local launch, Menus, plugin = ctx.launch, ctx.Menus, ctx.plugin

    local function content(tm, state, ui, section)
        section = section or state.section
        local rows, options = {}, Settings.options(ui)
        local function action(text, callback, checked, hold)
            rows[#rows + 1] = { text = text, callback = callback, checked = checked, hold = hold }
        end
        local function chooser(items, name)
            local key, count = name .. "_page", 8
            local pages = math.max(1, math.ceil(#items / count))
            state[key] = math.max(1, math.min(pages, state[key] or 1))
            state[name .. "_pages"] = pages
            local function move(delta)
                state[key] = (state[key] - 1 + delta) % pages + 1
                tm:updateItems(1)
            end
            state[name .. "_move"] = pages > 1 and move or nil
            for start = (state[key] - 1) * count + 1, math.min(#items, state[key] * count), 2 do
                local pair = {}
                for index = start, math.min(start + 1, #items) do
                    local item = items[index]
                    pair[#pair + 1] = item
                end
                rows[#rows + 1] = { pair = pair, chooser = name }
            end
            if pages > 1 then
                rows[#rows + 1] = { pager = { page = state[key], pages = pages,
                    previous = function() move(-1) end, next = function() move(1) end } }
            end
        end
        local function changed(name, value)
            if tm.onReaderSettingChanged and tm._zen_panel_refs then
                -- Replace freed thumbnails before a button forces an immediate repaint.
                tm:onReaderSettingChanged(name, value)
            end
        end
        local function apply(name, value, preview)
            if name == "trim_page" and (value == 0 or value == 2) then
                launch(tm, function() Settings.apply(ui, name, value) end)
                return
            end
            Settings.apply(ui, name, value)
            changed(name, value)
            if not preview then
                UIManager:nextTick(function() if tm._zen_panel_refs then tm:updateItems(1) end end)
            end
        end
        local function option(name, slider, label_override, side)
            local opt = options[name]
            if not Settings.available(ui, opt) then return end
            local value = ui.document.configurable[name]
            local label = label_override or Settings.label(ui, opt)
            local id = side and name .. (side == 1 and "_left" or "_right") or name
            local function hold()
                local names = { name }
                if name == "t_page_margin" and Settings.syncedMargins(ui) then
                    names[2] = "b_page_margin"
                end
                Menus.defaults(ui, names)
            end
            local more = (opt.more_options or ({ font_size = true, font_base_weight = true,
                font_gamma = true, contrast = true, word_spacing = true, word_expansion = true })[name]) and function(widget)
                    require("modules/interface/reader_controls/details").show(ui, name, apply,
                        function() if tm._zen_panel_refs then tm:updateItems(1) end end, widget.dimen, side)
                end
            local spec = slider and Settings.slider(ui, name, tm._reader_controls_embedded and 7 or nil, side)
            if spec then
                rows[#rows + 1] = { slider = spec, text = label, name = name, id = id, apply = apply, changed = changed,
                    hold = name ~= "font_size" and hold or nil, more = more }
            elseif name == "visible_pages" then
                rows[#rows + 1] = { text = label, name = name, toggle = value == opt.values[2], hold = hold,
                    callback = function() apply(name, value == opt.values[2] and opt.values[1] or opt.values[2]) end }
            elseif opt.values then
                rows[#rows + 1] = { presets = opt, text = label, name = name, apply = apply, more = more, hold = hold }
            else
                action(label .. ": " .. Settings.valueText(ui, opt, value), function()
                    local items = {}
                    for _i, val in ipairs(opt.values or {}) do
                        local choice = val
                        items[#items + 1] = {
                            text = Settings.valueText(ui, opt, val),
                            callback = function(menu)
                                apply(name, choice)
                                menu:closeMenu()
                            end,
                        }
                    end
                    require("common/ui/zen_arrange_list").show{
                        title = label, item_table = items, menu_mode = true, allow_arrange = false,
                    }
                end, nil, hold)
                rows[#rows].name = name
            end
        end
        if section == "font" or section == "contrast" then
            if ui.font then
                action(ui.font.font_face, function(_menu, widget)
                    Menus.fontFamily(ui, widget.dimen, function()
                        changed("font_face", ui.font.font_face)
                        tm:updateItems(1)
                    end)
                end)
                rows[#rows].name, rows[#rows].title = "font_face", _("Font family")
                rows[#rows].more = function(widget)
                    require("modules/interface/reader_controls/details").show(ui, "font_face", apply,
                        function() if tm._zen_panel_refs then tm:updateItems(1) end end, widget.dimen)
                end
            end
            if Settings.group(ui) == "copt" then
                option("font_size", true)
                option("font_base_weight", true, _("Weight"))
                option("line_spacing", true)
                option("word_spacing")
                option("word_expansion")
                option("font_gamma", true)
                option("font_hinting")
                option("font_kerning")
            else
                option("contrast", true)
                option("white_threshold", true)
                option("saturation", true)
                option("hw_dithering")
                option("sw_dithering")
                -- Remaining night mode, reflow and injected options follow.
                local placed = { contrast = true, white_threshold = true, saturation = true, hw_dithering = true,
                    sw_dithering = true, page_opt = true, background_cleanup = true }
                local panel = Settings.panel(ui, "appbar.contrast")
                for _i, opt in ipairs(panel and panel.options or {}) do
                    if not placed[opt.name] then option(opt.name, opt.buttonprogress) end
                end
                option("nightmode_document")
                option("font_size", true)
            end
        elseif section == "page" then
            if Settings.group(ui) == "copt" then
                if Settings.syncedMargins(ui, "h_page_margins") then
                    option("h_page_margins", true, _("Left/Right"))
                else
                    option("h_page_margins", true, _("Left"), 1)
                    option("h_page_margins", true, _("Right"), 2)
                end
                local synced = Settings.syncedMargins(ui)
                option("t_page_margin", true, synced and _("Top/Bottom") or _("Top"))
                if not synced then option("b_page_margin", true, _("Bottom")) end
                -- View mode and two columns merged: Page / Continuous / Two column.
                if Settings.available(ui, options.view_mode) then
                    local conf = ui.document.configurable
                    local columns = options.visible_pages ~= nil
                    rows[#rows + 1] = { text = Settings.label(ui, options.view_mode), name = "view_mode",
                        presets = { values = columns and { 1, 2, 3 } or { 1, 2 },
                            toggle = { _("Page"), _("Continuous"), _("Two column") } },
                        selected = conf.view_mode == 1 and 2 or columns and conf.visible_pages == 2 and 3 or 1,
                        hold = function() Menus.defaults(ui, columns and { "view_mode", "visible_pages" } or { "view_mode" }) end,
                        apply = function(_name, choice)
                            if choice == 2 or not columns then return apply("view_mode", choice == 2 and 1 or 0) end
                            if conf.view_mode == 1 then Settings.apply(ui, "view_mode", 0) end
                            apply("visible_pages", choice == 3 and 2 or 1)
                        end }
                end
                option("rakuyomi_view_mode")
                option("embedded_css")
                option("embedded_fonts") -- KOReader enables it only with embedded style and book fonts.
                option("nightmode_images") -- KOReader shows it only in night mode.
            else
                option("page_margin", true)
                option("page_scroll")
                option("rakuyomi_view_mode")
                option("auto_straighten", false, _("Straighten"))
                option("text_wrap") -- Line spacing and columns below only apply in reflow.
                option("line_spacing", true)
                option("max_columns")
            end
        elseif section == "document" then
            option("zoom_mode_genus")
            option("zoom_mode_type")
            option("trim_page", false, _("Crop"))
            option("page_opt")
            option("background_cleanup")
            for _i, name in ipairs({ "zoom_direction", "zoom_range_number", "zoom_factor" }) do
                option(name, name == "zoom_factor")
            end
            if Settings.available(ui, options.zoom_overlap_h) or Settings.available(ui, options.zoom_overlap_v) then
                rows[#rows + 1] = { heading = _("Overlap") }
                option("zoom_overlap_h", true, _("Horizontal"))
                option("zoom_overlap_v", true, _("Vertical"))
            end
            option("text_wrap") -- Zoom options above only apply outside reflow.
        elseif section == "profiles" then
            action(_("Defaults"), function() Menus.defaults(ui) end)
            if ui.profiles then
                action(_("Include reader theme"), function() state.include_theme = not state.include_theme; tm:updateItems(1) end)
                rows[#rows].toggle = state.include_theme
                action(_("Save current reader settings"), function() Menus.saveProfile(ui, plugin, state.include_theme) end)
                local names = {}
                for name in pairs(ui.profiles.data) do names[#names + 1] = name end
                table.sort(names)
                for _i, name in ipairs(names) do
                    local profile_name = name
                    local snapshot = ui.profiles.data[name].settings and ui.profiles.data[name].settings.zen_reader
                    if not snapshot or snapshot.group == Settings.group(ui) then
                        action(name, function()
                            launch(tm, function() ui.profiles:onProfileExecute(profile_name, { qm_show = false }) end)
                        end, nil, function() Menus.profileMenu(ui, plugin, profile_name, state.include_theme) end)
                    end
                end
                action(_("Manage profiles"), function()
                    require("common/ui/zen_arrange_list").show{ title = _("Profiles"), menu_mode = true,
                        allow_arrange = false, item_table = ui.profiles:getSubMenuItems(),
                        refresh_func = function() return ui.profiles:getSubMenuItems() end }
                end)
            else
                action(_("Enable KOReader's Profiles plugin to save reader profiles."), function() end)
            end
        elseif section == "themes" then
            local themes = Menus.themeRows(ui, plugin, function()
                if tm._reader_controls_embedded then changed("reader_theme") end
                tm:updateItems(1)
            end)
            for _i, theme in ipairs(themes) do theme.theme_choice = true end
            if tm._reader_controls_embedded then
                for i = 1, #themes, 2 do rows[#rows + 1] = { pair = { themes[i], themes[i + 1] } } end
            else
                chooser(themes, "themes")
            end
        end
        return rows
    end

    ctx.content = content
end
