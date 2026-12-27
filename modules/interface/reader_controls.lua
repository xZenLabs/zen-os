-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

local Settings = require("common/reader/config_options")
local Buttons = require("modules/interface/reader_controls/buttons")
local Menus = require("modules/interface/reader_controls/menus")
local PluginActions = require("common/core/plugin_actions")
local PluginPanel = require("common/ui/plugin_panel")
local _ = require("gettext")

---@param plugin ZenPlugin
return { apply = function(plugin)
    if not plugin then return end
    local ReaderMenu = require("apps/reader/modules/readermenu")
    if ReaderMenu._zen_reader_controls then return end
    ReaderMenu._zen_reader_controls = true
    require("modules/interface/touch_menu/panel").install(plugin)
    require("modules/interface/reader_controls/profiles").install(plugin)
    -- Theme selection can enable themes while a book is open.
    require("modules/reader/themes").apply(plugin)

    local Device = require("device")
    local Screen = Device.screen
    local UIManager = require("ui/uimanager")
    local CenterContainer = require("ui/widget/container/centercontainer")
    local VerticalGroup = require("ui/widget/verticalgroup")
    local VerticalSpan = require("ui/widget/verticalspan")
    local Geom = require("ui/geometry")
    local Accent = require("common/ui/accent")
    local icon_utils = require("common/ui/icons/icon_utils")
    local icons_dir = icon_utils.pluginDir()
    local thin_icons = icons_dir and icons_dir .. "reader_controls/"
    local stock_icons = icon_utils.stockDir()

    local function reader()
        return require("apps/reader/readerui").instance
    end

    local function launch(tm, callback)
        tm:closeMenu()
        require("common/ui/settings_transition").close()
        UIManager:nextTick(callback)
    end

    local function direct_action(tm, id)
        local ui = reader()
        launch(tm, function()
            if id == "toc" then
                UIManager:show(require("modules/reader/toc/widget"):new{
                    ui = ui, show_back = false,
                    font_size = require("modules/reader/toc/tree").fontSize(plugin, ui),
                    show_page_counts = require("modules/reader/toc/tree").showsCounts(plugin),
                    on_goto = function(page)
                        if ui.link then ui.link:addCurrentLocationToStack() end
                        ui:handleEvent(require("ui/event"):new("GotoPage", page))
                    end,
                })
            elseif id == "search" then
                ui.search:onShowFulltextSearchInput()
            elseif id == "vocabulary" then
                ui:handleEvent(require("ui/event"):new("ShowVocabBuilder"))
            elseif id == "page_browser" then
                ui:handleEvent(require("ui/event"):new("ShowPageBrowser"))
            elseif id == "koreader_menu" then
                ui.config:onShowConfigMenu(true)
            elseif id == "bookmarks" then
                require("modules/reader/annotations/viewer").show(plugin, ui, "bookmarks")
            end
        end)
    end

    local GestureRange = require("ui/gesturerange")
    -- Shared with the parts: each builder reads what it needs and adds what it defines.
    local ctx = { plugin = plugin, launch = launch, direct_action = direct_action,
        icons_dir = icons_dir, thin_icons = thin_icons, stock_icons = stock_icons, Menus = Menus }
    -- The parts load with the first panel: the reader often loads long before the panel opens.
    local panel_controls, build_bottom_tabs, build_section_tabs, build_book_page, build_plugin_page, content
    local measure_rows, row_builders, row_widget, fill_panel, paginate
    local function load_parts()
        if content then return end
        for _i, part in ipairs({ "content", "widgets", "controls", "tabs", "rows", "pages" }) do
            require("modules/interface/reader_controls/" .. part)(ctx)
        end
        panel_controls, build_bottom_tabs = ctx.panel_controls, ctx.build_bottom_tabs
        build_section_tabs, build_book_page, content = ctx.build_section_tabs, ctx.build_book_page, ctx.content
        build_plugin_page = ctx.build_plugin_page
        measure_rows, row_builders, row_widget = ctx.measure_rows, ctx.row_builders, ctx.row_widget
        fill_panel, paginate = ctx.fill_panel, ctx.paginate
    end

    -- Without the plugin buttons that are hidden for now or whose plugin is away; also the ids of all of those.
    local function visible_entries(entries)
        local visible, plugin_ids = {}, {}
        for _i, entry in ipairs(entries) do
            local id = entry.quick_setting_id
            if PluginActions.isPlugin(id) then
                plugin_ids[#plugin_ids + 1] = id
                local def = PluginActions.def(id, "reader_controls")
                if def and def.visible_func() then visible[#visible + 1] = entry end
            else
                visible[#visible + 1] = entry
            end
        end
        return visible, plugin_ids
    end

    local build_panel
    function build_panel(tm)
        load_parts()
        local ui = tm.ui or reader()
        if not ui then return VerticalGroup:new{} end
        local state = tm._reader_controls_state
        if not state then
            state = { page = 1, button_page = 1, include_theme = true }
            tm._reader_controls_state = state
        end
        local embedded = tm._reader_controls_embedded
        local w, pad = tm.item_width, Screen:scaleBySize(embedded and 12 or 8)
        local refs = { buttons = {}, sliders = {}, headings = {}, layout_rows = {}, swipe_zones = {},
            footer_top_margin = VerticalSpan:new{ width = 0 } }
        tm._zen_panel_refs = refs
        local panel = VerticalGroup:new{ align = "left" }
        local p = { tm = tm, ui = ui, state = state, embedded = embedded, w = w, pad = pad, refs = refs, panel = panel }
        panel_controls(p)
        local entries = tm._reader_controls_embedded and {} or Buttons.visible(plugin.config, Settings.group(ui))
        local plugin_ids
        entries, plugin_ids = visible_entries(entries)
        local direct = { toc = true, bookmarks = true, search = true, vocabulary = true,
            page_browser = true, koreader_menu = true }
        local sections, first_section = {}
        for _i, entry in ipairs(entries) do
            local section = entry.type == "reader_control" and not direct[entry.control] and entry.control
                or PluginPanel.available(entry.quick_setting_id, "reader_controls") and entry.quick_setting_id
            if section then
                sections[section] = true
                first_section = first_section or section
            end
        end
        if not sections[state.section] and not tm._reader_controls_embedded then state.section = first_section end
        PluginActions.menuDrawn("reader_controls", tm, plugin_ids, state.section)
        local header_widgets = {}
        p.header_widgets = header_widgets
        if not tm._reader_controls_embedded then
            build_bottom_tabs(p, entries, direct)
        end
        local height = math.min(tm.height or Screen:getHeight(), Screen:getHeight())
        local footer_padding = tm._reader_controls_embedded and (tm.padding_bottom or 0) or 0
        local function size(widget) return widget and widget:getSize().h or 0 end
        local section_layout, section_gap, pager_height = {}, 0, Screen:scaleBySize(40)
        p.section_layout = section_layout
        if tm._reader_controls_embedded then
            section_gap, pager_height = build_section_tabs(p)
        end
        local settings_page = state.section ~= "themes" and state.section ~= "profiles"
            and state.section ~= "book_info" and state.section ~= "book_switcher"
            and not PluginActions.isPanel(state.section)
        local budget = math.max(Screen:scaleBySize(70), height - size(refs.bottom_tabs) - size(tm.footer)
            - (embedded and pager_height + size(refs.section_tabs) + section_gap or settings_page and pager_height or 0)
            - footer_padding - size(refs.footer_top_margin) - panel:getSize().h)
        p.height, p.footer_padding, p.size, p.section_gap = height, footer_padding, size, section_gap
        p.pager_height, p.settings_page, p.budget = pager_height, settings_page, budget
        if state.section == "book_info" or state.section == "book_switcher" then
            return build_book_page(p)
        end
        if PluginActions.isPanel(state.section) then
            -- After a failure it's no longer among the sections, so this opens another one.
            return build_plugin_page(p) or build_panel(tm)
        end
        local descriptors, widgets = content(tm, state, ui), {}
        measure_rows(p, descriptors)
        row_builders(p)
        for _i, row in ipairs(descriptors) do
            local layout = {}
            local widget = row_widget(p, row, layout)
            widgets[#widgets + 1] = { widget = widget, layout = layout, height = widget:getSize().h, heading = row.heading }
        end
        return fill_panel(p, paginate(p, widgets))
    end

    local FocusManager = require("ui/widget/focusmanager")
    local PanelGestures = require("modules/interface/touch_menu/panel")
    local EmbeddedPanel = FocusManager:extend{ _reader_controls_embedded = true }
    function EmbeddedPanel:init()
        self.item_width = self.width
        self.dimen = Geom:new{ w = self.width, h = self.height }
        self.ges_events = {}
        for name, gesture in pairs({ Tap = "tap", Hold = "hold", Swipe = "swipe", Pan = "pan",
                PanRelease = "pan_release", MultiSwipe = "multiswipe" }) do
            self.ges_events[name] = { GestureRange:new{ ges = gesture, range = self.dimen } }
        end
        self:updateItems()
    end
    function EmbeddedPanel:updateItems()
        local old_refs = self._zen_panel_refs
        for _i, ref in ipairs(self._zen_panel_refs and self._zen_panel_refs.sliders or {}) do ref.cancel() end
        local previous = self[1]
        if previous then previous:free() end
        self[1] = build_panel(self)
        self.layout = {}
        for _i, row in ipairs(self._zen_panel_refs.layout_rows) do
            if #row > 0 then self.layout[#self.layout + 1] = row end
        end
        self.dimen.h = self[1]:getSize().h
        if previous then
            -- Panel region only; a height change relayouts the parent via on_layout_changed.
            -- Swapped sections/pages need a clean refresh; "ui" ghosts old accent fills.
            local swap_type, dither
            if Accent.isEnabled(plugin.config) then swap_type, dither = PanelGestures.viewSwapRefresh(old_refs, self._zen_panel_refs) end
            UIManager:setDirty(self.show_parent or self, swap_type or "ui", self.dimen.x and self.dimen or nil, dither)
            if self.on_layout_changed then self.on_layout_changed() end
        end
    end
    function EmbeddedPanel:onReaderSettingChanged(name, value)
        if self.on_change then self.on_change(name, value) end
    end
    function EmbeddedPanel:onTap(_arg, gesture)
        return PanelGestures.handlePanelGesture(self, gesture, false)
    end
    function EmbeddedPanel:onHold(_arg, gesture)
        if not gesture then return FocusManager.onHold(self) end
        return PanelGestures.handlePanelGesture(self, gesture, true)
    end
    function EmbeddedPanel:onSwipe(_arg, gesture)
        if not self.dimen:contains(gesture.pos) then return end
        for _i, ref in ipairs(self._zen_panel_refs.sliders) do
            if ref.slider:handleSwipe(gesture, self.show_parent, self.dimen) then return true end
        end
        local delta = gesture.direction == "west" and 1 or gesture.direction == "east" and -1
        if delta then self._zen_panel_refs.goto_page(self._zen_panel_refs.page + delta) end
        return true
    end
    function EmbeddedPanel:onPan(_arg, gesture)
        for _i, ref in ipairs(self._zen_panel_refs.sliders) do
            if ref.slider:handlePan(gesture) then return true end
        end
    end
    function EmbeddedPanel:onPanRelease(_arg, gesture)
        for _i, ref in ipairs(self._zen_panel_refs.sliders) do
            if ref.slider:handlePanRelease(gesture, self.show_parent, self.dimen) then return true end
        end
    end
    function EmbeddedPanel:onMultiSwipe(_arg, gesture)
        for _i, ref in ipairs(self._zen_panel_refs.sliders) do
            if ref.slider:handleMultiSwipe(gesture, self.show_parent, self.dimen) then return true end
        end
        return true
    end
    function EmbeddedPanel:closeMenu()
        if self.close_callback then self.close_callback() end
    end
    function EmbeddedPanel:free()
        for _i, ref in ipairs(self._zen_panel_refs and self._zen_panel_refs.sliders or {}) do ref.cancel() end
        self._zen_panel_refs = nil
        FocusManager.free(self)
    end
    function ReaderMenu:createZenReaderControlsPanel(options)
        options._reader_controls_state = options.state
        return EmbeddedPanel:new(options)
    end

    local TouchMenu = require("ui/widget/touchmenu")
    local paint = TouchMenu.paintTo
    function TouchMenu:paintTo(bb, x, y)
        if self.item_table and self.item_table.id == "reader_controls" then
            y = y + Screen:getHeight() - self.dimen.h
        end
        return paint(self, bb, x, y)
    end
    local on_swipe = TouchMenu.onSwipe
    function TouchMenu:onSwipe(arg, gesture)
        if self.item_table and self.item_table.id == "reader_controls" then
            if gesture.direction == "south" then
                if not self._zen_panel_locked then self:closeMenu() end
                return true
            elseif gesture.direction == "north" then
                return true
            end
            local delta = gesture.direction == "west" and 1 or gesture.direction == "east" and -1
            if delta then
                for _i, zone in ipairs(self._zen_panel_refs and self._zen_panel_refs.swipe_zones or {}) do
                    if zone.widget.dimen and gesture.pos:intersectWith(zone.widget.dimen) then
                        if not self._zen_panel_locked then zone.move(delta) end
                        return true
                    end
                end
                for _i, ref in ipairs(self._zen_panel_refs and self._zen_panel_refs.sliders or {}) do
                    if ref.slider._dragging or ref.slider:hitTest(gesture.pos) then
                        return on_swipe(self, arg, gesture)
                    end
                end
                local refs = self._zen_panel_refs
                if not self._zen_panel_locked and refs and refs.goto_page then
                    refs.goto_page(refs.page + delta)
                end
                return true
            end
        end
        return on_swipe(self, arg, gesture)
    end
    function ReaderMenu:onShowReaderControls()
        if self.menu_container then self:onCloseReaderMenu() end
        if self.ui.keyselection then self.ui.keyselection:stopHighlightIndicator(true) end
        self.ui:handleEvent(require("ui/event"):new("CloseConfigMenu"))
        local container = CenterContainer:new{ show_parent = self.ui, ignore = "height", dimen = Screen:getSize() }
        local menu = TouchMenu:new{
            width = Screen:getWidth(), show_parent = container,
            tab_item_table = {{ id = "reader_controls", panel = build_panel, remember = false,
                icon = icon_utils.resolveLocalIcon(icons_dir, "font") }},
        }
        -- Closing the bottom menu must preserve the top menu's remembered tab.
        menu.last_index = self.last_tab_index
        menu.close_callback = function() self:onCloseReaderMenu() end
        container[1] = menu
        self.menu_container = container
        UIManager:show(container)
        return true
    end
    local set_dimensions = ReaderMenu.onSetDimensions
    function ReaderMenu:onSetDimensions(dimen)
        if self.menu_container and self.menu_container[1].item_table.id == "reader_controls" then
            self:onShowReaderControls()
            self:initGesListener()
            return
        end
        return set_dimensions(self, dimen)
    end
end }
