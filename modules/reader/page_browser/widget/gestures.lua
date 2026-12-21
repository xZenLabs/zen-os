-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Gestures: taps, pans, swipes and holds, and the held page's actions.
return function(ctx)
    local UIManager = require("ui/uimanager")
    local Event = require("ui/event")
    local Device = require("device")
    local References = require("modules/reader/references/api")
    local icon_utils = require("common/ui/icons/icon_utils")
    local logger = require("common/core/zen_logger").new("page_browser")
    local _ = require("gettext")
    local PageBrowserWidget = ctx.PageBrowserWidget
    local _icons_dir = ctx.icons_dir
    local is_content_tab, is_full_page, content_rtl = ctx.is_content_tab, ctx.is_full_page, ctx.content_rtl
    local progress_text_hit, show_goto_page = ctx.progress_text_hit, ctx.show_goto_page
    local visible_page_raw, editing_hidden_flows = ctx.visible_page_raw, ctx.editing_hidden_flows

    -- 5. Gesture handling: slider, view-toggle buttons, panel boundary.
    local function move_carousel_to_page(pbw, page)
        local focus_page = pbw.focus_page or pbw.cur_page
        if pbw._zen_layout_mode ~= "carousel" or not page
            or page == focus_page then
            return false
        end
        if pbw:updateFocusPage(page, false) then pbw:update() end
        return true
    end

    local function scroll_carousel(pbw, delta)
        if pbw._zen_layout_mode ~= "carousel" then return false end
        if pbw:updateFocusPage(delta, true) then pbw:update() end
        return true
    end

    local _orig_onScrollPageUp = PageBrowserWidget.onScrollPageUp
    PageBrowserWidget.onScrollPageUp = function(self)
        if scroll_carousel(self, -1) then return true end
        if _orig_onScrollPageUp then return _orig_onScrollPageUp(self) end
        return true
    end

    local _orig_onScrollPageDown = PageBrowserWidget.onScrollPageDown
    PageBrowserWidget.onScrollPageDown = function(self)
        if scroll_carousel(self, 1) then return true end
        if _orig_onScrollPageDown then return _orig_onScrollPageDown(self) end
        return true
    end

    local _orig_updateFocusPage = PageBrowserWidget.updateFocusPage
    PageBrowserWidget.updateFocusPage = function(self, ...)
        local changed = _orig_updateFocusPage(self, ...)
        if changed and self._zen_active_tab == "aa" and self.ui.rolling then
            self._zen_preview_xpointer = self.ui.document:getPageXPointer(self:_zenFocusedDocumentPage())
        end
        return changed
    end

    local function outside_preview(pbw, ges)
        return ges.pos and (ges.pos.y < pbw.title_bar_h
            or ges.pos.y >= pbw.dimen.y + pbw.dimen.h - (pbw._zen_panel_h or 0))
    end

    local function handle_carousel_side_tap(pbw, pos)
        if pbw._zen_layout_mode ~= "carousel" or not (pbw.grid and pos) then
            return false
        end
        for idx = 1, 3, 2 do
            local item = pbw.grid[idx]
            if item and item.dimen and pos:intersectWith(item.dimen) then
                move_carousel_to_page(pbw, item.page_idx)
                return true
            end
        end
        return false
    end

    local _orig_onTap = PageBrowserWidget.onTap
    PageBrowserWidget.onTap = function(self, arg, ges)
        logger.dbg("onTap at", ges.pos.x, ges.pos.y)
        if self._zen_status_row and self._zen_status_row.dimen and self._zen_status_row.dimen:contains(ges.pos) then
            require("modules/system/menu_top_swipe").handleTap(nil, ges)
            return true
        end
        for _i, button in ipairs(self._zen_page_actions and self._zen_page_actions.buttons or {}) do
            if button.dimen:contains(ges.pos) then button.callback(); return true end
        end
        for _i, cell in ipairs(self._zen_tab_bar and self._zen_tab_bar.cells or {}) do
            if cell.dimen and cell.dimen:contains(ges.pos) then cell.callback(); return true end
        end
        if is_content_tab(self._zen_active_tab) then return true end
        if self._zen_active_tab == "aa" and outside_preview(self, ges) then return true end
        if is_full_page(self) then self:_zenOpenFocusedPage(); return true end
        -- 1. Slider tap → navigate to that page.
        if self._zen_slider and self._zen_slider:handleTap(ges) then
            logger.dbg("onTap → slider")
            return true
        end
        -- 2. Chevron buttons: tap to move the page-browser viewport.
        if self._zen_btn_skip_left_zone
           and self._zen_btn_skip_left_zone:contains(ges.pos) then
            self:onScrollPageUp()
            return true
        end
        if self._zen_btn_skip_right_zone
           and self._zen_btn_skip_right_zone:contains(ges.pos) then
            self:onScrollPageDown()
            return true
        end
        if self._zen_layout_zone and self._zen_layout_zone:contains(ges.pos) then
            self._zen_layout_button.callback()
            return true
        end
        if self._zen_search_zone and self._zen_search_zone:contains(ges.pos) then
            self._zen_search_button.callback()
            return true
        end
        if progress_text_hit(self, ges.pos) then
            show_goto_page(self)
            return true
        end
        -- 4. Any tap inside the panel strip → swallow.  Without this a
        --    tap falls through to _orig_onTap which hits the thumbnail
        --    behind the panel, navigates the page, and the slider jumps.
        local panel_h = self._zen_panel_h or 0
        if panel_h > 0 and self.dimen
           and ges.pos.y >= (self.dimen.y + self.dimen.h - panel_h) then
            return true
        end
        -- Side previews recenter in carousel mode; the center page keeps
        -- the native tap behavior and opens in the reader.
        if handle_carousel_side_tap(self, ges.pos) then return true end
        -- Native page slots use linear-page indexes while this Zen view is
        -- active; translate a thumbnail tap back to its document page.
        if self._zen_visible_pages and self.grid then
            for idx = 1, self.nb_grid_items do
                if ges.pos:intersectWith(self.grid[idx].dimen) then
                    local page = self.grid[idx].page_idx
                    if page then
                        self:onClose(true)
                        self.ui.link:addCurrentLocationToStack()
                        self.ui:handleEvent(Event:new("GotoPage", visible_page_raw(self, page)))
                        return true
                    end
                    break
                end
            end
        end
        -- 5. Thumbnail grid area → native handler.
        return _orig_onTap(self, arg, ges)
    end

    PageBrowserWidget.onPan = function(self, arg, ges)
        if self._zen_slider and not self._zen_slider_locked then
            if self._zen_slider:handlePan(ges) then return true end
        end
        return true  -- swallow all other pans
    end

    PageBrowserWidget.onPanRelease = function(self, arg, ges)
        if self._zen_slider
           and self._zen_slider:handlePanRelease(ges, self, self.dimen) then
            -- handlePanRelease fires on_change only when the page changed, so a release on the last pan's page
            -- would leave _zen_scrubbing set until the deferred update: clean up here.
            if self._zen_scrubbing then
                UIManager:unschedule(self._zen_deferred_update)
                self._zen_scrubbing = false
                self._zen_placeholders_painted = false
                self._zen_post_scrub = true
                UIManager:unschedule(self._zen_post_scrub_clear)
                UIManager:scheduleIn(0.4, self._zen_post_scrub_clear)
                self:update()
            end
            return true
        end
        -- Swallow releases in the panel strip (e.g. near button group).
        local panel_h = self._zen_panel_h or 0
        if panel_h > 0 and self.dimen
           and ges.pos.y >= (self.dimen.y + self.dimen.h - panel_h) then
            return true
        end
        return true
    end

    -- 6. Gesture lockdown: only horizontal swipe (page prev/next).
    PageBrowserWidget.onSwipe = function(self, _arg, ges)
        -- Top-edge swipe down opens the reader menu from every tab.
        if ges.direction == "south" and ges.pos.y < Device.screen:getHeight() * 0.14 then
            local ok_rui, RUI = pcall(require, "apps/reader/readerui")
            if ok_rui and RUI and RUI.instance then
                local reader_menu = RUI.instance.menu
                if reader_menu and reader_menu.activation_menu ~= "tap" then
                    reader_menu:onShowMenu(reader_menu:_getTabIndexFromLocation(ges))
                    return true
                end
            end
        end
        if self._zen_active_tab and self._zen_active_tab ~= "browser"
            and (self._zen_active_tab ~= "aa" or outside_preview(self, ges)) then return true end
        -- A fast drag on the slider is classified as a swipe rather than
        -- pan + pan_release; ZenSlider.handleSwipe covers both cases.
        if self._zen_slider and not self._zen_slider_locked then
            -- Pre-set scrubbing BEFORE handleSwipe so that on_change's
            -- call to updateFocusPage (which triggers async tile loads)
            -- already has the suppress flag set when was_dragging=false.
            -- If handleSwipe doesn't claim the gesture we clear it below.
            self._zen_scrubbing = true
            UIManager:unschedule(self._zen_post_scrub_clear)
            if self._zen_slider:handleSwipe(ges, self, self.dimen) then
                -- was_dragging=false: on_change already fired and transitioned
                -- to _zen_post_scrub, so _zen_scrubbing is now false. Nothing to do.
                -- was_dragging=true: on_change never fires; clean up here.
                if self._zen_scrubbing then
                    UIManager:unschedule(self._zen_deferred_update)
                    self._zen_scrubbing = false
                    self._zen_placeholders_painted = false
                    self._zen_post_scrub = true
                    UIManager:scheduleIn(0.4, self._zen_post_scrub_clear)
                    self:update()
                end
                return true
            end
            -- handleSwipe didn't claim the gesture; undo the pre-set.
            self._zen_scrubbing = false
            self._zen_placeholders_painted = false
        end
        local direction = ges.direction
        -- A right-to-left book (Japanese vertical text, manga) progresses to the left, so the same
        -- finger movement means the opposite here.
        local rtl_pages = content_rtl(self)
        if direction == "west" then
            if rtl_pages then self:onScrollPageUp() else self:onScrollPageDown() end
            return true
        elseif direction == "east" then
            if rtl_pages then self:onScrollPageDown() else self:onScrollPageUp() end
            return true
        end
        return true  -- swallow remaining north/south and anything else
    end

    PageBrowserWidget.onThumbnailHold = function(self, page)
        local Labels = require("common/ui/button_labels")
        local config = self._zen_plugin.config
        local labels = config.highlight_lookup and config.highlight_lookup.show_labels == true
        local function icon(name)
            return icon_utils.resolveIcon(_icons_dir, name) or icon_utils.resolveLocalIcon(_icons_dir, name)
        end
        local pinned = References.isPinned(self.ui, page)
        local bookmarked = self.ui.bookmark:isPageBookmarked(
            self.ui.rolling and self.ui.document:getPageXPointer(page) or page)
        local page_dimen = self._zen_full_page_preview and self._zen_full_page_preview.dimen
        if not page_dimen then
            for idx = 1, self.nb_grid_items or 0 do
                local item = self.grid[idx]
                if item.page_idx and visible_page_raw(self, item.page_idx) == page then
                    page_dimen = item.dimen
                    break
                end
            end
        end
        local dialog
        local function refresh_browser()
            if self._zen_full_page_preview then self._zen_full_page_preview:invalidate() end
            self:updateEditableStuff(true)
            UIManager:setDirty(self, "ui")
        end
        local function close_and_refresh()
            UIManager:close(dialog)
            refresh_browser()
        end
        local buttons = {{
            { id = "bookmark", icon = icon(bookmarked and "bookmark_remove" or "bookmark"),
                text = labels and _("Toggle page bookmark") or nil,
                callback = function()
                    self.ui.bookmark:toggleBookmark(page)
                    close_and_refresh()
                end },
            { id = "pin", icon = icon(pinned and "pin_remove" or "pin"),
                text = labels and (pinned and _("Remove pin") or _("Pin")) or nil,
                callback = function()
                    References.setPin(self.ui, page, pinned)
                    close_and_refresh()
                end },
        }}
        if editing_hidden_flows(self) then
            local hidden = self.ui.handmade:isInHiddenFlow(page)
            table.insert(buttons[1], { id = "hidden_flow",
                icon = icon(hidden and "settings_eye_outline" or "settings_eye_off"),
                text = labels and (hidden and _("Restart regular flow here") or _("Start hidden flow here")) or nil,
                callback = function()
                    self.ui.handmade:toggleHiddenFlow(page)
                    close_and_refresh()
                end })
        end
        local handmade = self.ui.handmade
        if config.page_browser and config.page_browser.edit_custom_toc and handmade
            and handmade:isHandmadeTocEnabled() and handmade:isHandmadeTocEditEnabled() then
            local existing = handmade:hasPageTocItem(page)
            local function edit_chapter(no_dialog)
                UIManager:close(dialog)
                handmade:addOrEditPageTocItem(page, refresh_browser, nil, no_dialog)
            end
            table.insert(buttons[1], { id = "custom_toc",
                icon = icon(existing and "edit" or "toc"),
                text = labels and (existing and _("Edit or remove TOC chapter") or _("Start TOC chapter here")) or nil,
                callback = function() edit_chapter(false) end,
                hold_callback = function() edit_chapter(true) end,
            })
        end
        if labels then buttons = Labels.prepare(buttons) end
        require("modules/reader/selection/highlight_menu_items").compact(buttons)
        dialog = require("ui/widget/buttondialog"):new{
            name = "page_browser_page_actions", buttons = buttons,
            shrink_unneeded_width = not labels,
            anchor = page_dimen and function()
                local size = dialog:getContentSize()
                return {
                    x = page_dimen.x + math.floor((page_dimen.w - size.w) / 2),
                    y = page_dimen.y + math.floor((page_dimen.h - size.h) / 2),
                    w = size.w, h = 0,
                }, true
            end or nil,
        }
        if labels then Labels.apply(dialog.buttontable, buttons) end
        UIManager:show(dialog)
    end

    -- Holds on the navigation chevrons skip chapters. Other holds in the
    -- bottom panel stay suppressed to avoid the native book-map-row popup.
    local _orig_onHold = PageBrowserWidget.onHold
    PageBrowserWidget.onHold = function(self, arg, ges)
        if self._zen_active_tab and self._zen_active_tab ~= "browser"
            and (self._zen_active_tab ~= "aa" or outside_preview(self, ges)) then return true end
        if is_full_page(self) then
            self:onThumbnailHold(self:_zenFocusedDocumentPage(), ges)
            return true
        end
        if ges.pos and self._zen_btn_skip_left_zone
           and self._zen_btn_skip_left_zone:contains(ges.pos) then
            if self._zen_skip_prev then self._zen_skip_prev() end
            return true
        end
        if ges.pos and self._zen_btn_skip_right_zone
           and self._zen_btn_skip_right_zone:contains(ges.pos) then
            if self._zen_skip_next then self._zen_skip_next() end
            return true
        end
        local panel_h = self._zen_panel_h or 0
        if panel_h > 0 and self.dimen
           and ges.pos.y >= (self.dimen.y + self.dimen.h - panel_h) then
            return true  -- swallow
        end
        if self._zen_visible_pages and self.grid and ges.pos then
            for idx = 1, self.nb_grid_items do
                if ges.pos:intersectWith(self.grid[idx].dimen) then
                    local page = self.grid[idx].page_idx
                    if page then
                        self:onThumbnailHold(visible_page_raw(self, page), ges)
                        return true
                    end
                    break
                end
            end
        end
        if _orig_onHold then return _orig_onHold(self, arg, ges) end
    end

    PageBrowserWidget.onPinch  = function() return true end
    PageBrowserWidget.onSpread = function() return true end
    PageBrowserWidget.onMultiSwipe = function(self, arg, ges)
        if self._zen_slider then
            self._zen_slider:handleMultiSwipe(ges, self, self.dimen)
        end
        -- handleMultiSwipe can also terminate a drag without firing on_change.
        if self._zen_scrubbing then
            UIManager:unschedule(self._zen_deferred_update)
            self._zen_scrubbing = false
            self._zen_placeholders_painted = false
            self._zen_post_scrub = true
            UIManager:unschedule(self._zen_post_scrub_clear)
            UIManager:scheduleIn(0.4, self._zen_post_scrub_clear)
            self:update()
        end
        -- Swallow all multiswipes; never close the page browser.
        return true
    end

    ctx.move_carousel_to_page = move_carousel_to_page
end
