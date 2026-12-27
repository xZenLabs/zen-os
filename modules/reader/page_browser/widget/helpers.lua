-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Helpers the other parts share: tab kinds, content direction, dividers and the forced grid size.
return function(ctx)
    local BD = require("ui/bidi")
    local Geom = require("ui/geometry")
    local FrameContainer = require("ui/widget/container/framecontainer")
    local Blitbuffer = require("ffi/blitbuffer")
    local LineWidget = require("ui/widget/linewidget")
    local PluginActions = require("common/core/plugin_actions")
    local Screen = require("device").screen
    local PageBrowserWidget = ctx.PageBrowserWidget
    local reset_thumbnail_cache = ctx.reset_thumbnail_cache

    local function set_settings_preview(thumbnail, enabled)
        if not thumbnail or thumbnail._zen_settings_preview == enabled then return end
        thumbnail._zen_settings_preview = enabled
        reset_thumbnail_cache(thumbnail)
    end

    -- Where the thumbnails start and which way a swipe advances depends on the *document*
    -- direction. Newer tategumi builds expose it as `PageBrowserWidget.content_mirrored` (the
    -- widget no longer mirrors the whole UI); stock KOReader and older builds only flip
    -- `Bidi.mirroredUILayout()`. Prefer the explicit field, fall back to Bidi.
    local function content_rtl(pbw)
        if pbw.content_mirrored ~= nil then return pbw.content_mirrored end
        return BD.mirroredUILayout()
    end

    local function is_content_tab(tab)
        return tab == "toc" or tab == "book_details" or tab == "book_switcher" or tab == "bookmarks"
            or tab == "highlights" or tab == "annotations" or tab == "pins" or PluginActions.isPanel(tab)
    end

    local function is_full_page(pbw)
        return pbw._zen_active_tab == "aa" and pbw._zen_font_full_page == true
    end
    PageBrowserWidget._zenIsFullPage = is_full_page

    local function divider(pbw, y)
        return FrameContainer:new{
            padding = 0, bordersize = 0, overlap_offset = { 0, y },
            LineWidget:new{ dimen = Geom:new{ w = pbw.dimen.w, h = Screen:scaleBySize(1) },
                background = Blitbuffer.COLOR_LIGHT_GRAY },
        }
    end

    local function preview_divider(pbw, y)
        pbw._zen_preview_divider = divider(pbw, y)
        return pbw._zen_preview_divider
    end

    -- Centered between the tab bar and the preview top. Nil during native init
    -- (tabs not built yet), so callers keep it last in their child list.
    local function header_divider(pbw, top_pad)
        local tabs = pbw._zen_tab_bar
        if not tabs then return end
        local title_top = pbw._zen_status_row and pbw._zen_header_offset
            or math.floor(pbw._zen_header_top_inset / 2)
        local tabs_bottom = title_top + tabs.overlap_offset[2] + tabs:getSize().h
        pbw._zen_header_divider = divider(pbw,
            math.floor((tabs_bottom + pbw.title_bar_h + top_pad - Screen:scaleBySize(1)) / 2))
        return pbw._zen_header_divider
    end

    -- Grid size each layout mode forces on the native layout.
    local function force_grid_size(pbw)
        if pbw._zen_layout_mode == "single" then
            pbw._zen_nb_cols_override = 1
            pbw._zen_nb_rows_override = 1
        elseif pbw._zen_layout_mode == "carousel" then
            pbw._zen_nb_cols_override = 3
            pbw._zen_nb_rows_override = 1
        else
            pbw._zen_nb_cols_override = 3
            pbw._zen_nb_rows_override = 3
        end
    end

    local function drop_page_num_widgets(pbw)
        for i = #pbw.grid, 1, -1 do
            if pbw.grid[i] and pbw.grid[i].is_page_num_widget then
                if pbw.grid[i].free then pbw.grid[i]:free() end
                table.remove(pbw.grid, i)
            end
        end
    end

    ctx.set_settings_preview, ctx.content_rtl, ctx.is_content_tab = set_settings_preview, content_rtl, is_content_tab
    ctx.is_full_page, ctx.preview_divider, ctx.header_divider = is_full_page, preview_divider, header_divider
    ctx.force_grid_size, ctx.drop_page_num_widgets = force_grid_size, drop_page_num_widgets
end
