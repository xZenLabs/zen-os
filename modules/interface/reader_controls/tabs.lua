-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Reader controls part: bottom tabs, section tabs and the book page.
return function(ctx)
    local Settings = require("common/reader/config_options")
    local Buttons = require("modules/interface/reader_controls/buttons")
    local Accent = require("common/ui/accent")
    local PluginActions = require("common/core/plugin_actions")
    local PluginPanel = require("common/ui/plugin_panel")
    local _ = require("gettext")
    local Device = require("device")
    local Screen = Device.screen
    local LeftContainer = require("ui/widget/container/leftcontainer")
    local util = require("util")
    local VerticalSpan = require("ui/widget/verticalspan")
    local Geom = require("ui/geometry")
    local BD = require("ui/bidi")
    local ZenTabBar = require("common/ui/zen_tab_bar")
    local icon_utils = require("common/ui/icons/icon_utils")
    local plugin, stock_icons, direct_action, launch = ctx.plugin, ctx.stock_icons, ctx.direct_action, ctx.launch

    -- An active plugin button: filled behind its icon, apart from the bar's gap for the open section.
    local function style_active(cell)
        local image = cell.image
        Accent.styleIcon(image, true)
        local paint = image.paintTo
        image.paintTo = function(self, bb, x, y)
            local size, pad = self:getSize(), Screen:scaleBySize(4)
            Accent.fill(bb, x - pad, y - pad, size.w + pad * 2, size.h + pad * 2, pad)
            return paint(self, bb, x, y)
        end
    end

    -- Bottom tab bar of Controls and Launcher entries, paged when they do not fit.
    local function build_bottom_tabs(p, entries, direct)
        local tm, state, w, pad, refs, track, control_icon = p.tm, p.state, p.w, p.pad, p.refs, p.track, p.control_icon
        local header_widgets = p.header_widgets
        local show_chevrons = Buttons.ensure(plugin.config).show_page_chevrons
        local inner_w = w - pad * 2
        local cols = math.max(1, math.floor(inner_w / Screen:scaleBySize(64)))
        local arrows = show_chevrons and #entries > cols
        if arrows then cols = math.max(1, math.floor((inner_w - Screen:scaleBySize(112)) / Screen:scaleBySize(64))) end
        local pages = math.max(1, math.ceil(#entries / cols))
        state.button_page = math.max(1, math.min(state.button_page, pages))
        local function header_move(delta)
            state.button_page = (state.button_page - 1 + delta) % pages + 1
            tm:updateItems(1)
        end
        local icons, visible_entries, header_layout = {}, {}, {}
        if arrows then icons[1] = icon_utils.resolveLocalIcon(stock_icons, "chevron.left") end
        for i = (state.button_page - 1) * cols + 1, math.min(#entries, state.button_page * cols) do
            local entry = entries[i]
            icons[#icons + 1] = control_icon(Buttons.icon(entry) or "lightning")
            visible_entries[#visible_entries + 1] = entry
        end
        if arrows then icons[#icons + 1] = icon_utils.resolveLocalIcon(stock_icons, "chevron.right") end
        local tab_bar
        if #icons > 0 then
            tab_bar = getmetatable(tm.bar):new{
                width = tm.width, icons = icons, show_parent = tm,
                menu = { layout = {}, switchMenuTab = function() end },
            }
            local icon_group = tab_bar.bar_icon_group
            for i = #icon_group, 1, -1 do icon_group[i] = nil end
            tab_bar.icon_seps[#icons] = nil
            local separator_width = tab_bar.icon_seps[1] and tab_bar.icon_seps[1]:getSize().w or 0
            local available = tm.width - separator_width * (#icons - 1)
            for i, cell in ipairs(tab_bar.icon_widgets) do
                local start = math.floor(available * (i - 1) / #icons)
                local width = math.floor(available * i / #icons) - start
                local padding = (width - cell.image:getSize().w) / 2
                cell.padding_left, cell.padding_right = math.floor(padding), math.ceil(padding)
                cell:update()
                cell.horizontal_group:resetLayout()
                cell.button:resetLayout()
                icon_group[#icon_group + 1] = cell
                if i < #icons then icon_group[#icon_group + 1] = tab_bar.icon_seps[i] end
                start = start + separator_width * (i - 1)
                cell.callback = function()
                    local x = BD.mirroredUILayout() and tm.width - start - width or start
                    tab_bar.bar_sep.empty_segments = {{ s = x, e = x + width }}
                    for j, separator in ipairs(tab_bar.icon_seps) do
                        separator.style = (j == i - 1 or j == i) and "solid" or "none"
                    end
                end
            end
            icon_group:resetLayout()
            local group = tab_bar[1][1]
            -- Bottom tabs open into the panel above them.
            group[1], group[2] = group[2], group[1]
            group:resetLayout()
            tab_bar.bar_sep.empty_segments = nil
            for _i, separator in ipairs(tab_bar.icon_seps) do separator.style = "none" end
            refs.tab_bar = tab_bar
        end
        local function page_arrow(index, delta)
            local cell = tab_bar.icon_widgets[index]
            cell.callback = function() header_move(delta) end
            cell._reader_button_page = delta < 0 and "previous" or "next"
            track(cell, cell.callback, nil, header_layout)
        end
        if arrows then page_arrow(1, -1) end
        for i, entry in ipairs(visible_entries) do
            local cell = tab_bar.icon_widgets[i + (arrows and 1 or 0)]
            local select = cell.callback
            local plugin_def = PluginActions.def(entry.quick_setting_id, "reader_controls")
            local disabled = plugin_def and plugin_def.disabled_func()
            local panel_id = plugin_def and plugin_def.panel and entry.quick_setting_id
            local section = panel_id or entry.control
            if disabled then
                cell.image.dim = true
            elseif plugin_def and plugin_def.active_func() then
                style_active(cell)
            end
            local function activate()
                if disabled then return end
                if panel_id or not plugin_def then select() end -- a plugin's action leaves the open section selected
                if panel_id then PluginPanel.retry(panel_id) end
                if entry.type ~= "reader_control" and not panel_id then
                    require("modules/interface/app_launcher/entry_action")(entry, tm, plugin, "reader")
                elseif direct[entry.control] then direct_action(tm, entry.control)
                else state.section = section; state.page = 1; tm:updateItems(1) end
            end
            if section ~= nil and state.section == section then select() end
            cell.callback, cell.text = activate, entry.label
            cell.dimen = cell.dimen or cell:getSize():copy()
            cell.image.dimen = cell.image.dimen or cell.image:getSize():copy()
            cell._reader_control_id = entry.control or entry.id
            track(cell, activate, entry.type == "plugin" and function()
                return require("modules/interface/app_launcher/plugin_scan").hold(entry.plugin, tm)
            end or nil, header_layout)
        end
        if arrows then page_arrow(#icons, 1) end
        for _i, widget in ipairs(header_layout) do header_widgets[widget] = true end
        refs.bottom_tabs = tab_bar or VerticalSpan:new{ width = 0 }
        refs.swipe_zones[#refs.swipe_zones + 1] = { widget = refs.bottom_tabs, move = header_move }
        refs.tab_layout = header_layout
        refs.button_page, refs.button_pages = state.button_page, pages
    end

    -- Section tabs of the embedded panel; returns its section gap and pager height.
    local function build_section_tabs(p)
        local tm, ui, state, w, pad, refs, track = p.tm, p.ui, p.state, p.w, p.pad, p.refs, p.track
        local header_widgets, section_layout = p.header_widgets, p.section_layout
        local section_gap, pager_height
        local group = Settings.group(ui)
        refs.section_order = group == "copt" and { "font", "page", "themes" }
            or { "contrast", "page", "document" }
        if not util.arrayContains(refs.section_order, state.section) then state.section = refs.section_order[1] end
        state.section_pages = state.section_pages or {}
        refs.select_section = function(section)
            if section == state.section or not util.arrayContains(refs.section_order, section) then return end
            state.section_pages[state.section] = state.page
            state.section, state.page = section, state.section_pages[section] or 1
            tm:updateItems(1)
        end
        local names = { font = _("Font"), contrast = _("Contrast"),
            page = group == "copt" and _("Layout") or _("Page"), document = _("Document"), themes = _("Themes") }
        local items, selected = {}, 1
        for i, section in ipairs(refs.section_order) do
            if section == state.section then selected = i end
            items[i] = { text = names[section], callback = function() refs.select_section(section) end }
        end
        refs.section_tabs = ZenTabBar:new{ items = items, selected = selected,
            max_width = w - pad * 2, cell_height = Screen:scaleBySize(32), font_size = 18,
            padding_h = Screen:scaleBySize(8), focusable = true }
        for i, cell in ipairs(refs.section_tabs.cells) do
            cell._reader_section = refs.section_order[i]
            track(cell, cell.callback, nil, section_layout)
            header_widgets[cell] = true
        end
        section_gap, pager_height = Screen:scaleBySize(4), Screen:scaleBySize(32)
        return section_gap, pager_height
    end

    -- Book info card or book switcher in place of the settings rows.
    local function build_book_page(p)
        local tm, ui, state, w, budget, refs, panel = p.tm, p.ui, p.state, p.w, p.budget, p.refs, p.panel
        local control_icon = p.control_icon
        local opts = {
            width = w, height = budget, config = plugin.config,
            launcher_config = require("modules/interface/app_launcher/model").ensure(), ui = ui,
            book_info = require("modules/interface/reader_controls/book_info").ensure(plugin.config),
            open_details = function()
                launch(tm, function()
                    require("modules/reader/book_details/book_details").show(ui, { config = plugin.config, plugin = plugin })
                end)
            end,
        }
        local details, detail_refs
        if state.section == "book_switcher" then
            opts.plugin = plugin
            opts.close = function() tm:closeMenu() end
            opts.refresh = function() tm:updateItems(1) end
            details, detail_refs = require("modules/interface/app_launcher/book_switcher_page").buildReader(opts)
        else
            opts.actions = {}
            for _i, id in ipairs({ "search", "bookmarks", "toc" }) do
                opts.actions[#opts.actions + 1] = { id = id, icon = control_icon(Buttons.icon{
                    type = "reader_control", control = id }), callback = function() direct_action(tm, id) end }
            end
            details, detail_refs = require("modules/interface/reader_controls/book_info_card").build(opts)
        end
        panel[#panel + 1] = details
        for _i, ref in ipairs(detail_refs.buttons) do refs.buttons[#refs.buttons + 1] = ref end
        for _i, row in ipairs(detail_refs.layout_rows) do refs.layout_rows[#refs.layout_rows + 1] = row end
        refs.page, refs.page_num = 1, 1
        panel:resetLayout()
        return LeftContainer:new{ dimen = Geom:new{ w = w, h = panel:getSize().h }, panel }
    end

    -- Another plugin's panel in place of the settings rows; nil when it can't be shown.
    local function build_plugin_page(p)
        local tm, state, w, refs, panel = p.tm, p.state, p.w, p.refs, p.panel
        local widget = PluginPanel.build(state.section, { surface = "reader_controls", width = w,
            -- Leaves half the page to look at while changing something.
            height = math.min(p.budget, math.floor(Screen:getHeight() / 2)), max_rows = 3,
            state = state, show_parent = tm.show_parent, close = PluginActions.closer(tm) })
        if not widget then return nil end
        panel[#panel + 1] = widget
        for _i, row in ipairs(widget.layout) do refs.layout_rows[#refs.layout_rows + 1] = row end
        refs.page, refs.page_num = 1, 1 -- pages itself
        refs.view, refs.view_page = state.section, state.page
        panel:resetLayout()
        return LeftContainer:new{ dimen = Geom:new{ w = w, h = panel:getSize().h }, panel }
    end

    ctx.build_bottom_tabs, ctx.build_section_tabs = build_bottom_tabs, build_section_tabs
    ctx.build_book_page, ctx.build_plugin_page = build_book_page, build_plugin_page
end
