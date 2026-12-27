-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- The bar itself: visible tabs, cached layout and the widget.
return function(ctx)
    local Blitbuffer = require("ffi/blitbuffer")
    local FileManager = require("apps/filemanager/filemanager")
    local Geom = require("ui/geometry")
    local GestureRange = require("ui/gesturerange")
    local HorizontalGroup = require("ui/widget/horizontalgroup")
    local HorizontalSpan = require("ui/widget/horizontalspan")
    local InputContainer = require("ui/widget/container/inputcontainer")
    local LineWidget = require("ui/widget/linewidget")
    local UIManager = require("ui/uimanager")
    local VerticalGroup = require("ui/widget/verticalgroup")
    local VerticalSpan = require("ui/widget/verticalspan")
    local library_font = require("common/ui/fonts/library_font")
    local paths = require("common/core/paths")
    local ButtonModel = require("common/ui/nav_button_model")
    local NativeMenu = require("modules/interface/app_launcher/native_menu")
    local PluginActions = require("common/core/plugin_actions")
    local PluginScan = require("modules/interface/app_launcher/plugin_scan")
    local _ = require("gettext")
    local State = require("common/core/state")
    local Screen = require("device").screen
    local Dispatcher_ct, buildFontSizeSteps = ctx.Dispatcher_ct, ctx.buildFontSizeSteps
    local corner_dead_zone, createTabWidget = ctx.corner_dead_zone, ctx.createTabWidget
    local getBooksLabel, getFolderIcon, getFolderLabel = ctx.getBooksLabel, ctx.getFolderIcon, ctx.getFolderLabel
    local getHomeLabel, getSharedFontSize = ctx.getHomeLabel, ctx.getSharedFontSize
    local is_navbar_enabled, is_tab_enabled, loadConfig = ctx.is_navbar_enabled, ctx.is_tab_enabled, ctx.loadConfig
    local ok_disp_ct, onCustomFolderTab, openStatus = ctx.ok_disp_ct, ctx.onCustomFolderTab, ctx.openStatus
    local openTag, runTabCallback, setActiveTab = ctx.openTag, ctx.runTabCallback, ctx.setActiveTab
    local shouldTrackActiveTab, tab_callbacks, tabs = ctx.shouldTrackActiveTab, ctx.tab_callbacks, ctx.tabs
    local tabs_by_id, zen_plugin = ctx.tabs_by_id, ctx.zen_plugin

    local navbar_h_padding = Screen:scaleBySize(10)

    local function getVisibleTabs()
        local visible = {}
        for _i, id in ipairs(ctx.config.tab_order) do
            if is_tab_enabled(id) and tabs_by_id[id] and not tabs_by_id[id].hidden then
                table.insert(visible, tabs_by_id[id])
                if #visible >= 7 then break end -- max tabs
            end
        end
        return visible
    end

    -- Bounded memo of shared label sizes + last measured navbar height.
    local navbar_layout_cache = { font_sizes = {}, font_count = 0 }

    -- A plugin button changed: the bars on screen are rebuilt, nothing else.
    local function redrawPluginTabs()
        for _i, window in ipairs(UIManager._window_stack or {}) do
            local widget = window.widget
            if widget and widget._zen_rebuild_navbar_in_place then
                widget:_zen_rebuild_navbar_in_place()
                UIManager:setDirty(widget, "ui")
            end
        end
        local fm = FileManager.instance
        if fm and fm._navbar_injected then
            ctx.injectNavbar(fm)
            UIManager:setDirty(fm, "ui")
        end
    end

    -- Syncs config/tabs and computes the shared layout inputs (no widgets).
    local function prepareNavBar()
        if not is_navbar_enabled() then
            return nil
        end
        ctx.config = loadConfig()

        -- Recompute layout constants so magnify_ui takes effect on each build.
        local lc = zen_plugin.config and zen_plugin.config.lockdown
        local ft = zen_plugin.config and zen_plugin.config.features
        if type(ft) == "table" and ft.lockdown_mode == true
                and type(lc) == "table" and lc.magnify_ui == true then
            ctx.navbar_icon_size       = Screen:scaleBySize(math.floor(ctx.config.icon_size * 1.25 + 0.5))
            ctx.navbar_v_padding       = Screen:scaleBySize(5)    -- 4 * 1.25
            ctx.navbar_font_size_steps = buildFontSizeSteps(math.floor(ctx.config.label_size * 1.25 + 0.5))
        else
            ctx.navbar_icon_size       = Screen:scaleBySize(ctx.config.icon_size)
            ctx.navbar_v_padding       = Screen:scaleBySize(4)
            ctx.navbar_font_size_steps = buildFontSizeSteps(ctx.config.label_size)
        end

        tabs_by_id["books"].label = getBooksLabel()
        tabs_by_id["home"].label = getHomeLabel()
        tabs_by_id["folder"].label = getFolderLabel()
        tabs_by_id["folder"].icon = getFolderIcon()

        -- Sync custom tabs from config so add/remove/edit takes effect on every reinject
        local known_custom, plugin_ids = {}, {}
        if type(ctx.config.custom_tabs) == "table" then
            for _i, ct in ipairs(ctx.config.custom_tabs) do
                if type(ct.id) == "string" then
                    known_custom[ct.id] = true
                    local entry = tabs_by_id[ct.id]
                    if not entry then
                        entry = { id = ct.id }
                        table.insert(tabs, entry)
                        tabs_by_id[ct.id] = entry
                    end
                    entry.label = (ct.label ~= nil and ct.label ~= "") and ct.label
                        or ct.tag
                        or (ct.type == "status" and ButtonModel.statusLabel(ct.status))
                        or (ct.type == "folder" and ButtonModel.label(nil, ct))
                        or ct.plugin_title
                        or (ct.koreader_menu and ct.koreader_menu.title)
                        or _("Custom")
                    entry.icon  = ct.icon or "zen_ui"
                    entry.dim, entry.hidden, entry.active = false, nil, nil
                    if ct.type == "koreader_menu" and type(ct.koreader_menu) == "table" then
                        local target = ct.koreader_menu
                        entry.dim = not NativeMenu.exists(target.id, "filemanager")
                        tab_callbacks[ct.id] = function()
                            local launch = NativeMenu.resolve(target.id, "filemanager")
                            if launch then
                                UIManager:nextTick(function() pcall(launch) end)
                            end
                        end
                    elseif ct.type == "plugin" and type(ct.plugin) == "table" then
                        local plugin = ct.plugin
                        tab_callbacks[ct.id] = function()
                            local launch = PluginScan.resolve(plugin.key, plugin.method)
                            if launch then pcall(launch) end
                        end
                    elseif ct.type == "quick_setting" then
                        local quick_setting_id = ct.quick_setting_id
                        if PluginActions.isAction(quick_setting_id) then
                            local def = PluginActions.def(quick_setting_id, "navbar")
                            local label, icon = PluginActions.display(ct)
                            entry.label = label or entry.label
                            entry.icon = icon or PluginActions.DEFAULT_ICON
                            if def and def.visible_func() then
                                entry.dim = def.disabled_func()
                                entry.active = not entry.dim and def.active_func()
                            else
                                entry.hidden = true
                            end
                            if is_tab_enabled(ct.id) then plugin_ids[#plugin_ids + 1] = quick_setting_id end
                        end
                        tab_callbacks[ct.id] = function()
                            local controls = State.quick_settings
                            if controls and controls.activate then
                                controls.activate(quick_setting_id, nil, "navbar")
                            end
                        end
                    elseif ct.type == "tag" and type(ct.tag) == "string" and ct.tag ~= "" then
                        local tag_name = ct.tag
                        local tab_id = ct.id
                        tab_callbacks[ct.id] = function()
                            openTag(tag_name, tab_id)
                        end
                    elseif ct.type == "status" and ButtonModel.statusLabel(ct.status) then
                        local status = ct.status
                        local label = entry.label
                        local tab_id = ct.id
                        tab_callbacks[tab_id] = function()
                            openStatus(status, label, tab_id)
                        end
                    elseif ct.type == "folder" and type(ct.folder) == "string"
                            and ct.folder ~= "" then
                        local folder_path = ct.folder
                        local tab_id = ct.id
                        tab_callbacks[tab_id] = function()
                            onCustomFolderTab(folder_path, tab_id)
                        end
                    elseif ct.type == "action" then
                        local folder_path = ButtonModel.getFolderActionPath(ct.action)
                        if folder_path then
                            local tab_id = ct.id
                            tab_callbacks[tab_id] = function()
                                onCustomFolderTab(folder_path, tab_id)
                            end
                        elseif ok_disp_ct and ct.action and next(ct.action) then
                            local action = ct.action
                            tab_callbacks[ct.id] = function() Dispatcher_ct:execute(action) end
                        else
                            tab_callbacks[ct.id] = function() end
                        end
                    elseif ok_disp_ct and ct.action and next(ct.action) then
                        local action = ct.action
                        tab_callbacks[ct.id] = function() Dispatcher_ct:execute(action) end
                    else
                        tab_callbacks[ct.id] = function() end
                    end
                end
            end
        end
        -- Remove tabs that were deleted from config
        for i = #tabs, 1, -1 do
            local t = tabs[i]
            if t.id:sub(1, 3) == "ct_" and not known_custom[t.id] then
                tabs_by_id[t.id] = nil
                tab_callbacks[t.id] = nil
                table.remove(tabs, i)
            end
        end

        PluginActions.drawn("navbar", plugin_ids, redrawPluginTabs)
        local visible_tabs = getVisibleTabs()
        if #visible_tabs == 0 then return nil end

        local screen_w = Screen:getWidth()
        local inner_w = screen_w - navbar_h_padding * 2
        local num_tabs = #visible_tabs
        local label_max_w = math.floor(inner_w / num_tabs) - Screen:scaleBySize(4)
        if ctx.config.active_tab_filled or ctx.config.active_tab_outlined then
            label_max_w = label_max_w - 2 * math.floor(ctx.navbar_icon_size / 5 + 0.5)
        end

        -- Compute one font size that fits all labels so every tab uses the same size
        local tab_labels = {}
        for _i, tab in ipairs(visible_tabs) do
            table.insert(tab_labels, tab.label)
        end
        local cache = navbar_layout_cache
        local font_key = table.concat(tab_labels, "\0") .. "\0" .. label_max_w .. "\0"
            .. table.concat(ctx.navbar_font_size_steps, ",") .. "\0" .. library_font.getFontName()
        local shared_font_size = cache.font_sizes[font_key]
        if not shared_font_size then
            if cache.font_count >= 16 then cache.font_sizes, cache.font_count = {}, 0 end
            shared_font_size = getSharedFontSize(tab_labels, label_max_w)
            cache.font_sizes[font_key] = shared_font_size
            cache.font_count = cache.font_count + 1
        end
        return {
            visible_tabs = visible_tabs,
            screen_w = screen_w,
            inner_w = inner_w,
            num_tabs = num_tabs,
            label_max_w = label_max_w,
            shared_font_size = shared_font_size,
        }
    end

    local function createNavBar(layout)
        layout = layout or prepareNavBar()
        if not layout then
            State.navbar_height = 0
            return nil
        end
        local visible_tabs, screen_w, inner_w = layout.visible_tabs, layout.screen_w, layout.inner_w
        local num_tabs, label_max_w = layout.num_tabs, layout.label_max_w
        local shared_font_size = layout.shared_font_size

        -- Build tab content widgets and measure their natural widths
        local tab_widgets = {}
        local total_content_w = 0
        for i, tab in ipairs(visible_tabs) do
            local widget = createTabWidget(tab, label_max_w, tab.id == ctx.active_tab or tab.active == true, shared_font_size, i == ctx.navbar_focused_idx)
            tab_widgets[i] = widget
            total_content_w = total_content_w + widget:getSize().w
        end

        -- Space-evenly: distribute remaining width as equal gaps around and between tabs
        local remaining = inner_w - total_content_w
        local gap_count = num_tabs + 1
        local base_gap = math.max(0, math.floor(remaining / gap_count))
        local extra_pixels = remaining - base_gap * gap_count

        -- Build row with even spacing and track tab center positions for tap detection
        local row = HorizontalGroup:new{}
        local tab_centers = {}
        local x_pos = 0
        for i, widget in ipairs(tab_widgets) do
            local gap = base_gap + (i <= extra_pixels and 1 or 0)
            table.insert(row, HorizontalSpan:new{ width = gap })
            x_pos = x_pos + gap
            local w = widget:getSize().w
            tab_centers[i] = x_pos + w / 2
            table.insert(row, widget)
            x_pos = x_pos + w
        end
        table.insert(row, HorizontalSpan:new{ width = base_gap })

        local row_with_padding = HorizontalGroup:new{
            HorizontalSpan:new{ width = navbar_h_padding },
            row,
            HorizontalSpan:new{ width = navbar_h_padding },
        }

        local visual_children = {}

        if ctx.config.show_top_border then
            table.insert(visual_children, LineWidget:new{
                dimen = Geom:new{ w = screen_w, h = Screen:scaleBySize(1) },
                background = Blitbuffer.COLOR_DARK_GRAY,
            })
        end

        table.insert(visual_children, row_with_padding)

        -- Lift navbar off the screen's bottom edge. Some panels (e.g. Kindle
        -- Colorsoft) have a wider bottom bezel/dead zone that occludes the
        -- bottommost row (the active-tab underline) when it sits flush.
        local safe_pad = Screen:scaleBySize(Screen:isColorScreen() and 5 or 0)
        if safe_pad > 0 then
            table.insert(visual_children, VerticalSpan:new{ width = safe_pad })
        end

        local visual = VerticalGroup:new(visual_children)

        -- Wrap in InputContainer to handle taps on the whole navbar
        local navbar = InputContainer:new{
            dimen = Geom:new{ w = screen_w, h = visual:getSize().h },
            ges_events = {
                TapNavBar = {
                    GestureRange:new{
                        ges = "tap",
                        range = Geom:new{ x = 0, y = 0, w = screen_w, h = Screen:getHeight() },
                    },
                },
                HoldNavBar = {
                    GestureRange:new{
                        ges = "hold",
                        range = Geom:new{ x = 0, y = 0, w = screen_w, h = Screen:getHeight() },
                    },
                },
            },
        }

        navbar.getTappedTabId = function(self, pos)
            if not self.dimen or not self.dimen:contains(pos) then return nil end
            if pos.x < corner_dead_zone or pos.x > screen_w - corner_dead_zone then
                return nil
            end
            -- Find nearest tab by comparing tap position to midpoints between tab centers
            local tap_x = pos.x - navbar_h_padding
            local idx = 1
            for i = 1, num_tabs - 1 do
                local boundary = (tab_centers[i] + tab_centers[i + 1]) / 2
                if tap_x >= boundary then
                    idx = i + 1
                else
                    break
                end
            end
            return visible_tabs[idx].id
        end

        navbar.onTapNavBar = function(self, _arg, ges)
            local tapped_id = self:getTappedTabId(ges.pos)
            if not tapped_id then return false end
            -- Track active tab for persistent views only, not launcher/action tabs.
            local track_tab = shouldTrackActiveTab(tapped_id)
            if track_tab and tapped_id ~= ctx.active_tab then
                setActiveTab(tapped_id)
            end
            runTabCallback(tapped_id)
            return true
        end

        navbar.onHoldNavBar = function(self, _arg, ges)
            if not self:getTappedTabId(ges.pos) then return false end
            local fm = FileManager.instance
            local fc = fm and fm.file_chooser
            if not (fc and fc.path) or paths.isInHomeDir(fc.path)
                    or type(fm.onShowPlusMenu) ~= "function" then
                return false
            end
            fm:onShowPlusMenu()
            return true
        end

        navbar[1] = visual
        if zen_plugin.config.accent_night_enabled == true then
            local night_mode = Screen.night_mode
            local paint = navbar.paintTo
            function navbar:paintTo(bb, x, y)
                if night_mode ~= Screen.night_mode then
                    local rebuilt = createNavBar()
                    self[1]:free()
                    self[1] = rebuilt[1]
                    night_mode = Screen.night_mode
                end
                return paint(self, bb, x, y)
            end
        end
        State.navbar_height = navbar:getSize().h
        return navbar
    end

    ctx.getVisibleTabs, ctx.navbar_layout_cache = getVisibleTabs, navbar_layout_cache
    ctx.prepareNavBar, ctx.createNavBar = prepareNavBar, createNavBar
end
