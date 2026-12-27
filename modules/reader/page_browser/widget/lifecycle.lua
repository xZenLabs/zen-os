-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Lifecycle: init (header buttons, tabs, resume), tab switches, preview refresh and close.
return function(ctx)
    local UIManager = require("ui/uimanager")
    local BD = require("ui/bidi")
    local Geom = require("ui/geometry")
    local Blitbuffer = require("ffi/blitbuffer")
    local GestureRange = require("ui/gesturerange")
    local GlyphIcons = require("common/ui/glyph_icons")
    local PageBrowserTabs = require("modules/reader/page_browser/tabs")
    local PluginActions = require("common/core/plugin_actions")
    local ZenIconButton = require("common/ui/zen_icon_button")
    local icon_utils = require("common/ui/icons/icon_utils")
    local Screen = require("device").screen
    local _ = require("gettext")
    local RESUME_TTL_SECONDS = 6
    local PageBrowserWidget = ctx.PageBrowserWidget
    local _plugin_ref, _icons_dir, _stock_icons_dir = ctx.plugin, ctx.icons_dir, ctx.stock_icons_dir
    local reset_thumbnail_cache, supports_page_browser_focus = ctx.reset_thumbnail_cache, ctx.supports_page_browser_focus
    local get_page_browser_layout = ctx.get_page_browser_layout
    local set_settings_preview, force_grid_size = ctx.set_settings_preview, ctx.force_grid_size
    local resolve_stock_icon, update_visible_pages = ctx.resolve_stock_icon, ctx.update_visible_pages
    local visible_page_index, pad_header = ctx.visible_page_index, ctx.pad_header
    local hook_touchmenu, mirror_attach, mirror_detach = ctx.hook_touchmenu, ctx.mirror_attach, ctx.mirror_detach

    -- 1. Patch init: blank title, actions on the left and close on the right.
    local _orig_init = PageBrowserWidget.init
    PageBrowserWidget.init = function(self)
        local resume = self.ui and self.ui._zen_page_browser_resume
        local resume_tab
        if resume then
            self.ui._zen_page_browser_resume = nil
            local age = os.time() - resume.closed_at
            if age >= 0 and age <= RESUME_TTL_SECONDS then
                self._zen_controls_state = resume.controls_state
                resume_tab = resume.active_tab
            end
        end
        self._zen_plugin = _plugin_ref
        self._zen_active_tab = "browser"
        -- Reflowable Aa and paged Contrast tabs remember full page separately.
        self._zen_full_page_key = self.ui and self.ui.rolling and "font_full_page" or "contrast_full_page"
        self._zen_font_full_page = _plugin_ref and _plugin_ref.config.page_browser
            and _plugin_ref.config.page_browser[self._zen_full_page_key] == true or false
        self._zen_layout_mode = get_page_browser_layout()
        force_grid_size(self)
        local mirrored_before = BD.mirroredUILayout()
        _orig_init(self)
        mirror_attach(self)
        -- Own the flag when the native init changed it at all: an RTL UI with a LTR document
        -- inverts the other way round. A BookMap-owned inversion is a no-op here, so the flags
        -- stay equal and are left alone.
        self._zen_ui_mirror_owned = BD.mirroredUILayout() ~= mirrored_before
        hook_touchmenu()
        pad_header(self)
        if self._zen_status_row then
            self._zen_status_clock_bound = true
            require("common/core/clock_timer").bind(self, function(target) target:_zen_status_refresh() end)
        end
        local stock_focus_layout = self.build_focus_layout
        self._zen_focus_enabled = supports_page_browser_focus()
        if self._zen_focus_enabled then self.build_focus_layout = true end
        update_visible_pages(self)
        -- Register pan_release so onPanRelease fires when the user lifts
        -- their finger after dragging the slider.  PageBrowserWidget does
        -- not include pan_release in its native ges_events.
        self.ges_events.PanRelease = {
            GestureRange:new{
                ges   = "pan_release",
                range = Geom:new{ x = 0, y = 0,
                                  w = Screen:getWidth(), h = Screen:getHeight() },
            }
        }
        -- Grid mode is fixed at 3 columns × 3 rows on every device.
        self._zen_orig_nb_cols = 3
        self._zen_orig_nb_rows = 3
        -- Block slider input until the opening swipe gesture completes so
        -- the northward swipe that opens us doesn't immediately move the
        -- slider (which appears right where the finger lifted).
        self._zen_slider_locked = true
        UIManager:scheduleIn(0.35, function()
            self._zen_slider_locked = false
        end)

        -- Blank the title text (no "Page browser" label)
        self.title_bar:setTitle("")

        local btn_sz  = Screen:scaleBySize(32)
        local btn_pad = self.title_bar.button_padding or Screen:scaleBySize(11)
        local focus_pad = Screen:scaleBySize(4)

        -- Remove the hamburger (left_button)
        if self.title_bar.left_button then
            for i = #self.title_bar, 1, -1 do
                if self.title_bar[i] == self.title_bar.left_button then
                    table.remove(self.title_bar, i)
                    break
                end
            end
            self.title_bar.left_button   = nil
            self.title_bar.has_left_icon = false
        end

        local function make_header_btn(file_path, x_pos, cb, hold_cb, align, icon_size)
            icon_size = icon_size or btn_sz
            local inset_start = math.floor((btn_sz - icon_size) / 2)
            local inset_end = btn_sz - icon_size - inset_start
            local button = {
                file           = file_path,
                width          = icon_size,
                height         = icon_size,
                padding        = btn_pad + inset_start,
                padding_right  = btn_pad + inset_end,
                padding_bottom = btn_pad + inset_end,
                overlap_align  = align or "left",
                allow_flash    = true,
                show_parent    = self,
                callback       = cb or function() end,
                hold_callback  = hold_cb,
            }
            if x_pos then button.overlap_offset = { x_pos, 0 } end
            button = ZenIconButton:new(button)
            local orig_paint_to = button.paintTo
            button.onFocus = function(btn)
                btn._zen_keyboard_focused = true
                if btn.image then btn.image.invert = true end
                return true
            end
            button.onUnfocus = function(btn)
                btn._zen_keyboard_focused = nil
                if btn.image then btn.image.invert = false end
                return true
            end
            if orig_paint_to then
                button.paintTo = function(btn, bb, x, y)
                    local focused = btn._zen_keyboard_focused == true
                    if btn.image then btn.image.invert = focused end
                    if focused then
                        local left_pad = btn.padding_left or btn.padding or 0
                        local right_pad = btn.padding_right or btn.padding or 0
                        local icon_x = x + (BD.mirroredUILayout() and right_pad or left_pad)
                        local icon_y = y + (btn.padding_top or btn.padding or 0)
                        bb:paintRect(
                            icon_x - focus_pad,
                            icon_y - focus_pad,
                            (btn.width or btn_sz) + 2 * focus_pad,
                            (btn.height or btn_sz) + 2 * focus_pad,
                            Blitbuffer.COLOR_BLACK
                        )
                    end
                    return orig_paint_to(btn, bb, x, y)
                end
            end
            return button
        end

        local old_right_button = self.title_bar.right_button
        if old_right_button then
            for i = #self.title_bar, 1, -1 do
                if self.title_bar[i] == old_right_button then
                    table.remove(self.title_bar, i)
                    break
                end
            end
            self.title_bar.right_button = make_header_btn(
                icon_utils.resolveIcon(_stock_icons_dir, "close"), nil,
                old_right_button.callback, old_right_button.hold_callback,
                "right", require("common/ui/zen_title_style").ICON_SIZE)
            table.insert(self.title_bar, self.title_bar.right_button)
        end

        local more_button
        more_button = make_header_btn(icon_utils.resolveIcon(_icons_dir, "more_vertical"),
            0, function()
                local state = self._zen_row_panel and self._zen_row_panel._reader_controls_state
                local font_section = self._zen_active_tab == "aa" and state
                    and (state.section == "font" or state.section == "contrast")
                local dialog
                local function launch(callback)
                    UIManager:close(dialog)
                    self:onClose()
                    UIManager:nextTick(callback)
                end
                local buttons = {
                    {{ text = _("Reader controls"), icon = icon_utils.resolveIcon(_icons_dir, "quicksettings")
                            or icon_utils.resolveLocalIcon(_icons_dir, "quicksettings"),
                        callback = function() launch(function()
                            if not self.ui.menu.onShowReaderControls then
                                require("modules/interface/reader_controls").apply(_plugin_ref)
                            end
                            self.ui.menu:onShowReaderControls()
                        end) end }},
                }
                if font_section then
                    table.insert(buttons, 1, {{
                        text = _("Show full page") .. (self._zen_font_full_page and " ✓" or ""),
                        callback = function()
                            UIManager:close(dialog)
                            self._zen_font_full_page = not self._zen_font_full_page
                            local config = _plugin_ref.config
                            config.page_browser = config.page_browser or {}
                            config.page_browser[self._zen_full_page_key] = self._zen_font_full_page
                            _plugin_ref:saveConfig()
                            self:updateLayout()
                            UIManager:setDirty(self, "ui")
                        end,
                    }})
                else
                    buttons[#buttons + 1] = {{ text = _("Settings"), icon = GlyphIcons.iconPath(GlyphIcons.SVG.settings),
                        callback = function() launch(function()
                            require("modules/settings/page").show(_plugin_ref, {
                                path = {{ key = "text", value = _("Reader") }, { key = "text", value = _("Navigation") },
                                    { key = "text", value = _("Page Browser") }},
                            })
                        end) end }}
                end
                dialog = require("common/ui/zen_anchored_menu").new{
                    anchor = more_button.dimen, buttons = buttons,
                }
                UIManager:show(dialog)
            end)
        self._zen_more_button = more_button
        table.insert(self.title_bar, more_button)
        self._zenBuildHeaderTabs = function(pbw)
            if pbw._zen_tab_bar then
                for i = #pbw.title_bar, 1, -1 do
                    if pbw.title_bar[i] == pbw._zen_tab_bar then table.remove(pbw.title_bar, i) end
                end
                pbw._zen_tab_bar:free()
            end
            local items, selected = {}, 1
            local entries = PageBrowserTabs.list(pbw._zen_plugin.config, pbw.ui, false, pbw._zen_initial_tab)
            for i, entry in ipairs(entries) do
                local tab, action = entry.id, entry.action
                items[i] = { icon = icon_utils.resolveIcon(_icons_dir, entry.icon) or resolve_stock_icon(entry.icon), text = entry.text,
                    callback = function()
                        if entry.panel then require("common/ui/plugin_panel").retry(tab) end
                        pbw:_zenSelectTab(tab)
                    end }
                if action then
                    -- Runs over the open tab instead of replacing it.
                    items[i].dim = action.disabled_func()
                    items[i].active = not items[i].dim and action.active_func()
                    items[i].callback = function()
                        if action.disabled_func() then return end
                        action.callback{ item_width = pbw.dimen.w, closeMenu = function() pbw:onClose() end }
                    end
                end
                if pbw._zen_active_tab == tab then selected = i end
            end
            local tabs = require("common/ui/zen_tab_bar"):new{
                items = items, selected = selected, icon_size = Screen:scaleBySize(24),
                width = math.min(math.floor(pbw.dimen.w * 2 / 3), pbw.dimen.w - (btn_sz + btn_pad * 2) * 4),
                cell_height = Screen:scaleBySize(40), focusable = pbw._zen_focus_enabled,
            }
            local size = tabs:getSize()
            tabs.overlap_offset = { math.floor((pbw.dimen.w - size.w) / 2),
                math.floor((pbw.title_bar_h - pbw._zen_header_offset - size.h) / 2) }
            pbw._zen_tab_bar = tabs
            local open = setmetatable({ pbw = pbw }, { __mode = "v" })
            PluginActions.drawn("page_browser", PageBrowserTabs.pluginIds(pbw._zen_plugin.config), function(force)
                local browser = open.pbw
                if not browser or browser._zen_closed then return end
                browser:_zenBuildHeaderTabs()
                local open_tab = browser._zen_active_tab
                if PluginActions.isPanel(open_tab) and (force
                        or not require("common/ui/plugin_panel").available(open_tab, "page_browser")) then
                    browser:updateLayout()
                elseif browser._zenRebuildFocusLayout then
                    browser:_zenRebuildFocusLayout()
                end
                UIManager:setDirty(browser, "ui")
            end, pbw._zen_active_tab)
            table.insert(pbw.title_bar, tabs)
            pbw._zen_header_buttons = { more_button }
            for i, cell in ipairs(tabs.cells) do
                cell.file = items[i].icon
                table.insert(pbw._zen_header_buttons, cell)
            end
            if pbw.title_bar.right_button then
                table.insert(pbw._zen_header_buttons, pbw.title_bar.right_button)
            end
        end
        self:_zenBuildHeaderTabs()

        -- Rebuild only the panel: the initial layout already used the
        -- selected fixed grid dimensions.
        local tabs = PageBrowserTabs.list(self._zen_plugin.config, self.ui)
        local initial_tab
        resume_tab = self._zen_initial_tab or resume_tab or self._zen_plugin.config.page_browser.last_tab
        for _i, tab in ipairs(tabs) do
            if not tab.action and (not initial_tab or tab.id == resume_tab) then initial_tab = tab.id end
        end
        initial_tab = self._zen_initial_tab or initial_tab
        if initial_tab ~= "browser" then
            self:_zenSelectTab(initial_tab)
        else
            self._zen_panel_only_rebuild = not self._zen_focus_enabled or stock_focus_layout
            self:updateLayout()
            self._zen_panel_only_rebuild = nil
        end
    end

    PageBrowserWidget._zenSelectTab = function(self, tab)
        if self._zen_active_tab == tab then return end
        -- Highlight swatches ghost under "ui" waveform; flash when leaving them.
        local prev = self._zen_active_tab
        local refresh_mode = (prev == "highlights" or prev == "annotations")
            and require("common/ui/refresh")() or "ui"
        self._zen_active_tab = tab
        set_settings_preview(self.ui.thumbnail, self.ui.paging and tab == "aa" or nil)
        local layout = get_page_browser_layout()
        self._zen_layout_mode = tab == "aa" and layout == "grid" and "single" or layout
        self._zen_slider = nil
        self._zen_scrubbing = false
        self._zen_post_scrub = nil
        self._zen_placeholders_painted = false
        self._zen_last_scrub_dirty = nil
        if tab == "aa" and self.ui.rolling then
            self._zen_preview_xpointer = self.ui.document:getPageXPointer(self:_zenFocusedDocumentPage())
        end
        for _i, name in ipairs({ "_zen_deferred_update", "_zen_scrub_dirty_func", "_zen_post_scrub_clear" }) do
            if self[name] then UIManager:unschedule(self[name]) end
        end
        self:_zenBuildHeaderTabs()
        self:updateLayout()
        UIManager:setDirty(self, refresh_mode)
    end

    PageBrowserWidget._zenRefreshPreview = function(self)
        if self._zen_closed then return end
        if self._zen_full_page_preview then self._zen_full_page_preview:invalidate() end
        reset_thumbnail_cache(self.ui.thumbnail)
        self._zen_tile_size = nil
        self:updateEditableStuff()
        update_visible_pages(self)
        self.cur_page = visible_page_index(self, self.ui:getCurrentPage())
        if self._zen_preview_xpointer then
            self.focus_page = visible_page_index(self,
                self.ui.document:getPageFromXPointer(self._zen_preview_xpointer))
        end
        if self._zen_active_tab == "aa" or self._zen_active_tab == "browser" then self:update() end
        UIManager:setDirty(self, "ui")
    end

    local _orig_onClose = PageBrowserWidget.onClose
    PageBrowserWidget.onClose = function(self, ...)
        mirror_detach(self)
        if not self._zen_closed and self.ui then
            local state = self._zen_controls_state and {}
            for key, value in pairs(self._zen_controls_state or {}) do
                -- Drop callbacks that retain the closed panel.
                if type(value) ~= "function" then state[key] = value end
            end
            self.ui._zen_page_browser_resume = {
                closed_at = os.time(), active_tab = self._zen_active_tab, controls_state = state,
            }
            local cfg = self._zen_plugin and self._zen_plugin.config.page_browser
            if cfg and cfg.last_tab ~= self._zen_active_tab then
                cfg.last_tab = self._zen_active_tab
                self._zen_plugin:saveConfig()
            end
        end
        self._zen_closed = true
        local search = self.ui and self.ui.search
        if search and search._zen_page_browser == self then search._zen_page_browser = nil end
        if self._zen_annotations then self._zen_annotations:close(); self._zen_annotations = nil end
        set_settings_preview(self.ui and self.ui.thumbnail, nil)
        if self._zen_status_clock_bound then
            require("common/core/clock_timer").unbind(self)
            self._zen_status_clock_bound = nil
        end
        if self._zen_full_page_preview then self._zen_full_page_preview:free() end
        for _i, ref in ipairs(self._zen_row_panel and self._zen_row_panel._zen_panel_refs
                and self._zen_row_panel._zen_panel_refs.sliders or {}) do
            ref.cancel()
        end
        for _i, name in ipairs({ "_zen_deferred_update", "_zen_scrub_dirty_func", "_zen_post_scrub_clear" }) do
            if self[name] then UIManager:unschedule(self[name]) end
        end
        local result = _orig_onClose(self, ...)
        -- The native widget only restores Bidi in one of its close paths; do it here too so the
        -- launcher and the settings never inherit the page browser's mirror. Only when this
        -- browser owns the inversion: opened from BookMap, the inversion belongs to BookMap.
        if self._zen_ui_mirror_owned then BD.resetInvert() end
        return result
    end
end
