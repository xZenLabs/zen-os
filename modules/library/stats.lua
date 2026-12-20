-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Fullscreen reading stats dashboard with long-press block customization.

local ButtonDialog = require("ui/widget/buttondialog")
local Device = require("device")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local UIManager = require("ui/uimanager")
local VerticalSpan = require("ui/widget/verticalspan")
local apply_button_font = require("common/ui/library_button_font")
local StandalonePage = require("modules/library/pages/standalone_page")
local SharedState = require("common/core/shared_state")
local WidgetResources = require("common/ui/widget_resources")
local StatsSettings = require("modules/library/stats/settings")
local icons = require("common/ui/icons/inline_icon_map")
local State = require("common/core/state")
local Screen = Device.screen
local _ = require("gettext")
local Format = require("modules/library/stats/format")
local statsFrameBg, monthShift, monthLabel = Format.statsFrameBg, Format.monthShift, Format.monthLabel
local Queries = require("modules/library/stats/queries")
local queryDashboardData = Queries.queryDashboardData
local Calendar = require("modules/library/stats/calendar")
local showDaySummary = Calendar.showDaySummary
local Content = require("modules/library/stats/content")
local computeBlockHeights, buildContent = Content.computeBlockHeights, Content.buildContent

local StatsPage = {}
local active_stats_menus = {}

local function installTopMenuTap(menu, tb)
    menu.ges_events = menu.ges_events or {}
    local top_tap_zone_h = math.max(1, math.floor(Screen:getHeight() * 0.07))
    menu.ges_events.ZenStatsTopTap = {
        GestureRange:new{
            ges = "tap",
            range = Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = top_tap_zone_h },
        },
    }
    local function openTopMenuFromTap(ges)
        if not (ges and ges.pos and ges.pos.y < top_tap_zone_h) then return false end
        local ok_fm, FileManager = pcall(require, "apps/filemanager/filemanager")
        local fm_menu = ok_fm and FileManager.instance and FileManager.instance.menu
        if fm_menu and fm_menu.activation_menu ~= "swipe" then
            fm_menu:onShowMenu(fm_menu:_getTabIndexFromLocation(ges))
            return true
        end
        local ok_rui, RUI = pcall(require, "apps/reader/readerui")
        local reader_menu = ok_rui and RUI.instance and RUI.instance.menu
        if reader_menu and reader_menu.activation_menu ~= "swipe" then
            reader_menu:onShowMenu(reader_menu:_getTabIndexFromLocation(ges))
            return true
        end
        return false
    end
    function menu:onZenStatsTopTap(_arg, ges)
        return openTopMenuFromTap(ges)
    end
    if tb then
        tb.ges_events = tb.ges_events or {}
        tb.ges_events.ZenStatsTopTap = {
            GestureRange:new{
                ges = "tap",
                range = Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = top_tap_zone_h },
            },
        }
        function tb:onZenStatsTopTap(_arg, ges)
            return openTopMenuFromTap(ges)
        end
    end
    local orig_onGesture = menu.onGesture
    function menu:onGesture(ges)
        if ges and ges.ges == "tap" and openTopMenuFromTap(ges) then
            return true
        end
        if orig_onGesture then return orig_onGesture(self, ges) end
    end
end

--- Registers a Stats page menu so create() reuses it and closeAll() finds it.
local function registerActive(menu)
    active_stats_menus[#active_stats_menus + 1] = menu
    local orig_onCloseWidget = menu.onCloseWidget
    function menu:onCloseWidget(...)
        for i = #active_stats_menus, 1, -1 do
            if rawequal(active_stats_menus[i], self) then
                table.remove(active_stats_menus, i)
                break
            end
        end
        if self._zen_block_dlg then
            UIManager:close(self._zen_block_dlg)
            self._zen_block_dlg = nil
        end
        if orig_onCloseWidget then
            return orig_onCloseWidget(self, ...)
        end
    end
end

local function isActive(menu)
    for _i, active in ipairs(active_stats_menus) do
        if rawequal(active, menu) then return true end
    end
    return false
end

--- Stats page with tabs (Overview, Books, Calendar); see stats/tabs/view.lua.
local function createTabs(createStatusRow, repaintTitleBar, stats_settings)
    local StatsTabsView = require("modules/library/stats/tabs/view")
    local Source = require("modules/library/stats/tabs/source")
    local TabsData = require("modules/library/stats/tabs/data")
    local menu = StandalonePage.create_menu{
        name = "stats",
        title = " ",
    }
    StandalonePage.prepare_shell(menu)
    StandalonePage.apply_status_row(menu, {
        createStatusRow = createStatusRow,
        repaintTitleBar = repaintTitleBar,
    })
    local tb = menu.title_bar
    local tb_h = tb and tb:getSize().h or 0
    local page_w = menu.inner_dimen and menu.inner_dimen.w or Screen:getWidth()
    local function bodyHeight()
        local navbar_h = tonumber(menu._zen_navbar_height)
            or tonumber(State.navbar_height) or 0
        local h = Screen:getHeight() - tb_h - navbar_h
        if h < 1 then h = Screen:getHeight() - tb_h end
        return h
    end
    local view, data
    local function build()
        if view then view:free() end
        view = StatsTabsView:new{
            width = page_w,
            height = bodyHeight(),
            loading = true,
            monday_first = stats_settings.week_start_day == 2,
            show_parent = menu,
            on_day_tap = function(y, m, d)
                showDaySummary(os.time{ year = y, month = m, day = d, hour = 0 },
                    TabsData.dayBooks(data, y, m, d), stats_settings.stat_style)
            end,
        }
        StandalonePage.mount_body(menu, view)
        -- Reading the sidecars (and EPUBs on the first omnibus scan) and every reading row
        -- takes a while: the skeleton paints first.
        local loading = view
        UIManager:tickAfterNext(function()
            if view ~= loading or not isActive(menu) then return end
            local err
            data, err = Source.load({ omnibus = stats_settings.count_omnibus })
            view:setData(data, err and _("Could not read the reading statistics.") or nil)
        end)
    end
    build()
    menu._zen_stats_rebuild = function()
        stats_settings = StatsSettings.load()
        if stats_settings.layout == "dashboard" then
            -- layout changed: the next open builds the dashboard
            UIManager:close(menu)
            return
        end
        build()
        UIManager:setDirty(menu, "ui")
    end
    installTopMenuTap(menu, tb)
    if menu.page_info then
        while #menu.page_info > 0 do table.remove(menu.page_info) end
        menu.page_info:resetLayout()
        menu.page_info.dimen = Geom:new{ w = 0, h = 0 }
        menu.page_info.getSize = function(self) return self.dimen end
    end
    menu.close_callback = function()
        UIManager:close(menu)
    end
    registerActive(menu)
    UIManager:scheduleIn(0, function()
        UIManager:setDirty(menu, "flashui")
    end)
    return menu, true
end

function StatsPage.create(createStatusRow, repaintTitleBar, zen_plugin)
    if #active_stats_menus > 0 then
        return active_stats_menus[#active_stats_menus], false
    end
    local stats_settings = StatsSettings.load()
    if stats_settings.layout ~= "dashboard" then
        return createTabs(createStatusRow, repaintTitleBar, stats_settings)
    end
    local blocks_config = StatsSettings.enabledBlocks(stats_settings)
    local stat_style = stats_settings.stat_style
    -- Opens on a skeleton: the queries run once it is on screen.
    local data = { stats = {}, series = {}, loading = true }
    local menu = StandalonePage.create_menu{
        name = "stats",
        title = " ",
    }
    StandalonePage.prepare_shell(menu)
    StandalonePage.apply_status_row(menu, {
        createStatusRow = createStatusRow,
        repaintTitleBar = repaintTitleBar,
    })

    local tb = menu.title_bar
    local tb_h = tb and tb:getSize().h or 0
    local function getBodyHeight()
        local menu_h = menu.height or (menu.inner_dimen and menu.inner_dimen.h or menu.dimen.h)
        local body_h = menu_h - tb_h
        local navbar_h = tonumber(menu._zen_navbar_height)
            or tonumber(State.navbar_height) or 0
        local hard_body_h = Screen:getHeight() - tb_h - navbar_h
        if hard_body_h < 1 then hard_body_h = Screen:getHeight() - tb_h end
        if body_h < 1 then body_h = hard_body_h end
        if body_h > hard_body_h then body_h = hard_body_h end
        return body_h
    end
    local page_w = menu.inner_dimen and menu.inner_dimen.w or Screen:getWidth()
    local h_padding = math.max(2, math.min(Screen:scaleBySize(8), math.floor(page_w * 0.025)))
    if h_padding * 2 >= page_w then
        h_padding = math.max(0, math.floor(page_w * 0.04))
    end
    local block_hits
    local calendar_widgets = {}
    local function buildFixed()
        local body_h = getBodyHeight()
        local top_pad = 0
        local bottom_pad = Screen:scaleBySize(8)
        local visible_blocks = {}
        local required_heights = {}
        for _i, block in ipairs(blocks_config) do
            visible_blocks[#visible_blocks + 1] = block
        end

        while #visible_blocks > 0 do
            calendar_widgets = {}
            local gap_h = Screen:scaleBySize(8) * math.max(0, #visible_blocks - 1)
            local block_heights = computeBlockHeights(visible_blocks,
                math.max(1, body_h - top_pad - bottom_pad - gap_h), required_heights)
            local content, hits, has_overflow, measured_heights = buildContent(visible_blocks, data, page_w, h_padding, top_pad,
                calendar_widgets, stat_style, stats_settings, block_heights)
            content:resetLayout()
            if not has_overflow and content:getSize().h <= body_h then
                local remaining = body_h - content:getSize().h
                if remaining > 0 then
                    content[#content + 1] = VerticalSpan:new{ width = remaining }
                    content:resetLayout()
                end
                blocks_config = visible_blocks
                menu.cropping_widget = nil
                return FrameContainer:new{
                    width = page_w,
                    height = body_h,
                    padding = 0,
                    bordersize = 0,
                    background = statsFrameBg(),
                    content,
                }, hits
            end
            WidgetResources.free(content)
            local updated = false
            for i, min_h in pairs(measured_heights) do
                if min_h > (required_heights[i] or 0) then
                    required_heights[i] = min_h
                    updated = true
                end
            end
            if not updated then
                required_heights[#visible_blocks] = nil
                visible_blocks[#visible_blocks] = nil
            end
        end

        calendar_widgets = {}
        menu.cropping_widget = nil
        return FrameContainer:new{
            width = page_w,
            height = body_h,
            padding = 0,
            bordersize = 0,
            background = statsFrameBg(),
            VerticalSpan:new{ width = math.max(1, body_h) },
        }, {}
    end

    local content
    content, block_hits = buildFixed()

    local function rebuildStats()
        stats_settings = StatsSettings.load()
        if stats_settings.layout ~= "dashboard" then
            -- layout changed: the next open builds the tabs
            UIManager:close(menu)
            return
        end
        blocks_config = StatsSettings.enabledBlocks(stats_settings)
        stat_style = stats_settings.stat_style
        -- Still on the skeleton (the navbar resizes the page as it opens): the pending load queries.
        if not data.loading then data = queryDashboardData(blocks_config) end
        local new_content
        new_content, block_hits = buildFixed()
        StandalonePage.mount_body(menu, new_content)
        UIManager:setDirty(menu, "ui")
    end
    menu._zen_stats_rebuild = rebuildStats

    local function closeConfigDialog()
        if menu._zen_block_dlg then
            UIManager:close(menu._zen_block_dlg)
            menu._zen_block_dlg = nil
        end
    end

    local function showBlockDialog(title, buttons)
        menu._zen_block_dlg = ButtonDialog:new{
            title = title,
            title_align = "center",
            buttons = apply_button_font(buttons),
        }
        UIManager:show(menu._zen_block_dlg)
    end

    local function showRangeMenu(block_idx)
        closeConfigDialog()
        local buttons = {}
        for _i, range in ipairs({ 7, 14, 30, 90 }) do
            local selected = blocks_config[block_idx].range_days == range
            buttons[#buttons + 1] = {{
                text = tostring(range) .. _(" days") .. (selected and "  " .. icons.check or ""),
                enabled = not selected,
                callback = function()
                    UIManager:close(menu._zen_block_dlg)
                    menu._zen_block_dlg = nil
                    blocks_config[block_idx].range_days = range
                    StatsSettings.saveBlockOptions(stats_settings, blocks_config[block_idx])
                    rebuildStats()
                end,
            }}
        end
        showBlockDialog(_("Graph range"), buttons)
    end

    local function showMetricMenu(block_idx)
        closeConfigDialog()
        local buttons = {}
        for _i, item in ipairs({
            { id = "pages", text = _("Pages") },
            { id = "time", text = _("Time") },
        }) do
            local current_metric = blocks_config[block_idx].metric
            if current_metric == "duration" then current_metric = "time" end
            local selected = current_metric == item.id
            buttons[#buttons + 1] = {{
                text = item.text .. (selected and "  " .. icons.check or ""),
                enabled = not selected,
                callback = function()
                    UIManager:close(menu._zen_block_dlg)
                    menu._zen_block_dlg = nil
                    blocks_config[block_idx].metric = item.id
                    StatsSettings.saveBlockOptions(stats_settings, blocks_config[block_idx])
                    rebuildStats()
                end,
            }}
        end
        showBlockDialog(_("Graph metric"), buttons)
    end

    local function showCalendarMonthMenu(block_idx)
        closeConfigDialog()
        local calendar = calendar_widgets[block_idx]
        if not calendar then return end

        local min_month = calendar.min_month or calendar.cur_month or os.date("%Y-%m", os.time())
        local max_month = calendar.max_month or calendar.cur_month or os.date("%Y-%m", os.time())
        local selected_month = calendar.cur_month or max_month
        if calendar.browse_future_months then
            max_month = monthShift(max_month, 12)
        end
        if selected_month > max_month then max_month = selected_month end
        if selected_month < min_month then min_month = selected_month end

        local buttons = {}
        local month = max_month
        local guard = 0
        while month >= min_month and guard < 240 do
            local item_month = month
            local selected = item_month == selected_month
            buttons[#buttons + 1] = {{
                text = monthLabel(item_month) .. (selected and "  " .. icons.check or ""),
                enabled = not selected,
                callback = function()
                    UIManager:close(menu._zen_block_dlg)
                    menu._zen_block_dlg = nil
                    if type(calendar.goToMonth) == "function" then
                        calendar:goToMonth(item_month)
                    else
                        calendar.cur_month = item_month
                        if type(calendar._populateItems) == "function" then
                            calendar:_populateItems()
                        end
                    end
                    UIManager:setDirty(menu, "ui")
                end,
            }}
            month = monthShift(month, -1)
            guard = guard + 1
        end

        showBlockDialog(_("Months"), buttons)
    end

    local function showBlockMenu(block_idx)
        closeConfigDialog()
        local current = blocks_config[block_idx]
        local buttons = {}
        if current.id == "trend_graph" then
            buttons[#buttons + 1] = {{
                text = _("Metric") .. ": " .. (current.metric == "time" and _("Time") or _("Pages")),
                callback = function() showMetricMenu(block_idx) end,
            }}
            buttons[#buttons + 1] = {{
                text = _("Range") .. ": " .. tostring(current.range_days or 14) .. _(" days"),
                callback = function() showRangeMenu(block_idx) end,
            }}
        end
        if current.id == "calendar" then
            local calendar = calendar_widgets[block_idx]
            buttons[#buttons + 1] = {{
                text = _("Date") .. ": "
                    .. (calendar and monthLabel(calendar.cur_month) or ""),
                callback = function() showCalendarMonthMenu(block_idx) end,
            }}
        end
        local has_context = #buttons > 0
        if not has_context and stats_settings.edit_mode == true then
            return require("modules/settings/sections/stats_settings")
                .openWidgetSettings(current.id, zen_plugin)
        end
        if stats_settings.edit_mode == true then
            buttons[#buttons + 1] = {{
                text = icons.settings .. "  " .. _("Widget settings"),
                callback = function()
                    closeConfigDialog()
                    UIManager:nextTick(function()
                        require("modules/settings/sections/stats_settings")
                            .openWidgetSettings(current.id, zen_plugin)
                    end)
                end,
            }}
        end
        if #buttons == 0 then return false end

        showBlockDialog(_("Customize widget"), buttons)
    end

    if not menu.ges_events then menu.ges_events = {} end
    menu.ges_events.ZenStatsHold = {
        GestureRange:new{
            ges = "hold",
            range = Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight() },
        },
    }
    installTopMenuTap(menu, tb)
    function menu:onZenStatsHold(_ges_event, ges)
        local offset_y = self.dimen and self.dimen.y or 0
        local content_y = ges.pos.y - offset_y - tb_h
        if content_y < 0 then return false end
        for _i, hit in ipairs(block_hits) do
            if content_y >= hit.y_start and content_y < hit.y_end then
                if blocks_config[hit.block_idx].id == "calendar" and stats_settings.edit_mode ~= true then
                    showCalendarMonthMenu(hit.block_idx)
                else
                    showBlockMenu(hit.block_idx)
                end
                return true
            end
        end
        return false
    end

    StandalonePage.mount_body(menu, content)

    if menu.page_info then
        while #menu.page_info > 0 do table.remove(menu.page_info) end
        menu.page_info:resetLayout()
        menu.page_info.dimen = Geom:new{ w = 0, h = 0 }
        menu.page_info.getSize = function(self) return self.dimen end
    end

    menu.close_callback = function()
        UIManager:close(menu)
    end

    registerActive(menu)

    UIManager:scheduleIn(0, function()
        UIManager:setDirty(menu, "ui")
    end)
    UIManager:tickAfterNext(function()
        if not isActive(menu) then return end
        data.loading = nil
        rebuildStats()
    end)

    return menu, true
end

function StatsPage.closeAll()
    for i = #active_stats_menus, 1, -1 do
        local menu = active_stats_menus[i]
        if menu then
            if menu._zen_block_dlg then
                UIManager:close(menu._zen_block_dlg)
                menu._zen_block_dlg = nil
            end
            UIManager:close(menu)
        end
        active_stats_menus[i] = nil
    end
end

function StatsPage.rebuildActive()
    for _i, menu in ipairs(active_stats_menus) do
        if menu and menu._zen_stats_rebuild then menu:_zen_stats_rebuild() end
    end
end

local function register_stats_api(zen_plugin)
    if not zen_plugin or type(zen_plugin.config) ~= "table" then return end
    SharedState.register(zen_plugin, { stats = StatsPage })
end

SharedState.registerLoader("stats", register_stats_api)

return StatsPage
