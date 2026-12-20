-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Cover utils part: generated placeholder covers and their caches.
---@param M ZenCoverUtils
return function(M)
    ---@class ZenCoverUtils
    local CoverUtils = M
    local Blitbuffer = require("ffi/blitbuffer")
    local library_font = require("common/ui/fonts/library_font")
    local TextBoxWidget = require("ui/widget/textboxwidget")
    local RenderText = require("ui/rendertext")
    local _ = require("gettext")
    local RenderCache = require("common/data/cover_render_cache")
    local plugin_root = require("common/core/plugin_root")
    local ORNATE_FRAME_PATH = plugin_root and plugin_root .. "/images/ornate-cover-frame.svg" or nil
    local ORNATE_FRAME_CACHE_KEY = (ORNATE_FRAME_PATH or "ornate-cover-frame") .. "\30background-v7"

    -- Placeholder cover from the file path.
    local function ornate_background(width, height, paper)
        local cache_key = ORNATE_FRAME_CACHE_KEY
        local cached = RenderCache:get(cache_key, width, height)
        if cached then return cached end

        local background = Blitbuffer.new(width, height, Blitbuffer.TYPE_BBRGB32)
        background:paintRect(0, 0, width, height, paper)

        if ORNATE_FRAME_PATH and width >= 24 and height >= 36 then
            local ok_module, RenderImage = pcall(require, "ui/renderimage")
            local source_height = math.max(1, math.floor(width * 1.5 + 0.5))
            local ok_render, ornament, straight_alpha
            if ok_module then
                ok_render, ornament, straight_alpha = pcall(
                    RenderImage.renderSVGImageFile, RenderImage,
                    ORNATE_FRAME_PATH, width, source_height
                )
            end
            if ok_render and ornament then
                if source_height ~= height then
                    local scaled = ornament:scale(width, height)
                    ornament:free()
                    ornament = scaled
                end
                if straight_alpha then
                    background:alphablitFrom(ornament, 0, 0)
                else
                    background:pmulalphablitFrom(ornament, 0, 0)
                end
                ornament:free()
            end
        end

        RenderCache:put(cache_key, width, height, background)
        return background
    end

    local function blank_background(width, height)
        local background = Blitbuffer.new(width, height, Blitbuffer.TYPE_BBRGB32)
        background:paintRect(0, 0, width, height, Blitbuffer.COLOR_WHITE)
        return background
    end

    -- board, tooled line; grey, then RGB for color screens.
    local LEATHER_TONES = {
        leather_dark = {
            gray = { "COLOR_GRAY_3", "COLOR_LIGHT_GRAY" },
            rgb = { { 0x4A, 0x2E, 0x1F }, { 0xD9, 0xB8, 0x7A } },
        },
        leather_light = {
            gray = { "COLOR_LIGHT_GRAY", "COLOR_GRAY_5" },
            rgb = { { 0xC9, 0xA6, 0x7A }, { 0x6B, 0x46, 0x30 } },
        },
    }

    -- Flat leather board with a tooled border. Returns the text width and a rule painter.
    local function leather_background(width, height, style, color)
        local tones = LEATHER_TONES[style]
        local background = Blitbuffer.new(width, height, Blitbuffer.TYPE_BBRGB32)
        local paint = color and background.paintRectRGB32 or background.paintRect
        local function tone(index)
            if not color then return Blitbuffer[tones.gray[index]] end
            local rgb = tones.rgb[index]
            return Blitbuffer.ColorRGB32(rgb[1], rgb[2], rgb[3], 0xFF)
        end
        paint(background, 0, 0, width, height, tone(1))
        if width < 24 or height < 36 then return background end

        local line = math.max(1, math.floor(width / 150))
        local inset = math.max(3, math.floor(width * 0.06))
        local frame_w, frame_h = width - inset * 2, height - inset * 2
        local tooled = tone(2)
        paint(background, inset, inset, frame_w, line, tooled)
        paint(background, inset, inset + frame_h - line, frame_w, line, tooled)
        paint(background, inset, inset, line, frame_h, tooled)
        paint(background, inset + frame_w - line, inset, line, frame_h, tooled)

        local text_w = frame_w - (line + math.max(3, math.floor(width * 0.04))) * 2
        local rule_w = math.floor(text_w * 0.3)
        return background, text_w, function(y)
            paint(background, math.floor((width - rule_w) / 2), y, rule_w, line, tooled)
        end
    end

    local STYLE_INK = {
        ornate = "COLOR_BLACK", blank = "COLOR_BLACK",
        leather_dark = "COLOR_WHITE", leather_light = "COLOR_BLACK",
    }

    -- Style id, and for leather whether to draw it in color.
    ---@param filepath string
    ---@param metadata? table placeholder_style overrides the configured style
    ---@return string style
    ---@return boolean color
    local function placeholder_style(filepath, metadata)
        local cfg = require("config/manager").get()
        local style = type(metadata) == "table" and metadata.placeholder_style
            or type(cfg) == "table" and cfg.placeholder_cover_style or "ornate"
        if not STYLE_INK[style] then style = "ornate" end
        if not LEATHER_TONES[style] then return style, false end
        -- A pending cover is replaced within moments: no dark slab to flash and swap.
        if filepath == "zen-cover-pending" then return "blank", false end
        local Screen = require("device").screen
        return style, Screen.isColorEnabled ~= nil and Screen:isColorEnabled() == true
    end

    local function placeholder_cache_key(filepath, width, height, title, authors, style, color)
        local font_name = type(library_font.getFontName) == "function" and library_font.getFontName() or "cfont"
        local font_size = type(library_font.getBaseSize) == "function" and library_font.getBaseSize() or 18
        return table.concat({
            tostring(filepath), tostring(width), tostring(height), title, authors,
            tostring(font_name), tostring(font_size), style .. (color and "-color" or ""),
        }, "\30") .. "\30placeholder-v21"
    end

    local function generated_cover_spec(filepath, target_w, target_h, no_fallback, metadata)
        local width, height
        if target_w and target_h then
            width, height = CoverUtils.calcDims(target_w, target_h)
        elseif target_w then
            width, height = CoverUtils.calcDims(target_w, 9999)
        else
            width, height = CoverUtils.calcDims(9999, target_h or 300)
        end

        local title = ""
        local authors = ""
        local bookinfo_found = false
        local bookinfo = metadata
        if metadata == nil then
            local ok, BookInfoManager = pcall(require, "bookinfomanager")
            if ok then bookinfo = BookInfoManager:getBookInfo(filepath, false) end
        end
        if type(bookinfo) == "table" and not bookinfo.ignore_meta then
            bookinfo_found = true
            title = bookinfo.title or ""
            authors = bookinfo.authors or ""
            if authors:find("\n") then authors = authors:match("^([^\n]+)") end
        end

        if title == "" and not no_fallback then
            local fname = filepath:match("([^/]+)$") or ""
            title = fname:gsub("/$", ""):gsub("%.[^%.]+$", "")
        end

        if type(metadata) == "table" and metadata.title_only == true then
            authors = ""
        elseif not no_fallback then
            if title == "" then title = _("Unknown") end
            if authors == "" then authors = _("Unknown Author") end
        elseif bookinfo_found and authors == "" then
            authors = _("Unknown Author")
        end

        local style, color = placeholder_style(filepath, metadata)
        return placeholder_cache_key(filepath, width, height, title, authors, style, color),
            width, height, title, authors, style, color
    end

    local function paint_text_without_background(widget, bb, x, y, ink)
        local size = widget:getSize()
        local mask = widget._bb
        if mask and type(mask.invert) == "function" and type(bb.colorblitFrom) == "function" then
            mask:invert()
            bb:colorblitFrom(mask, x, y, 0, 0, size.w, size.h, ink)
        else
            widget:paintTo(bb, x, y)
        end
    end

    local function finish_generated(cache_key, final_bb, width, height, shared)
        if shared then
            local cached, cache_owned = RenderCache:putShared(
                cache_key, width, height, final_bb)
            return cached, width, height, cache_owned, cache_key
        end
        RenderCache:put(cache_key, width, height, final_bb)
        return final_bb, width, height
    end

    local function gen_cover(filepath, target_w, target_h, no_fallback, metadata, shared, cached_only)
        local cache_key, width, height, title, authors, style, color = generated_cover_spec(
            filepath, target_w, target_h, no_fallback, metadata)
        local cached
        if shared then
            cached = RenderCache:getShared(cache_key, width, height)
        else
            cached = RenderCache:get(cache_key, width, height)
        end
        if cached then return cached, width, height, shared == true, cache_key end
        if cached_only then return nil, width, height, false, cache_key end

        local ink = Blitbuffer[STYLE_INK[style]]
        local final_bb, max_text_width, paint_rule
        if style == "ornate" then
            final_bb = ornate_background(width, height, Blitbuffer.COLOR_WHITE)
        elseif style == "blank" then
            final_bb = blank_background(width, height)
        else
            final_bb, max_text_width, paint_rule = leather_background(width, height, style, color)
        end

        local divider_y = math.floor(height * 0.61)
        local title_top = math.floor(height * 0.22)
        local title_area_h = math.max(1, divider_y - title_top - math.floor(height * 0.08))
        local author_top = divider_y + math.floor(height * 0.08)
        local author_area_h = math.max(1, math.floor(height * 0.16))
        max_text_width = max_text_width or width - math.max(16, math.floor(width * 0.20))

        if max_text_width < 1 or title_area_h < 1 or author_area_h < 1 then
            return finish_generated(cache_key, final_bb, width, height, shared)
        end

        -- Title widget (skip when no text available)
        local title_font_size = library_font.scaleValue(20)
        local min_title_font = library_font.scaleValue(10)
        local title_widget = nil

        while title ~= "" and title_font_size >= min_title_font do
            if title_widget then title_widget:free() end
            local face = library_font.getFace(title_font_size)
            title_widget = TextBoxWidget:new{
                text = title,
                face = face,
                width = max_text_width,
                alignment = "center",
                bold = true,
                fgcolor = Blitbuffer.COLOR_BLACK,
                bgcolor = Blitbuffer.COLOR_WHITE,
            }
            if title_widget:getSize().h <= title_area_h then break end
            title_font_size = title_font_size - 1
        end

        if title_widget and title_widget:getSize().h > title_area_h then
            local face = library_font.getFace(min_title_font)
            -- Ellipsis fallback re-runs makeLine with (width - ellipsis_width);
            -- skip it when too narrow or makeLine gets non-positive width.
            if max_text_width > RenderText:getEllipsisWidth(face) then
                title_widget:free()
                title_widget = TextBoxWidget:new{
                    text = title,
                    face = face,
                    width = max_text_width,
                    alignment = "center",
                    bold = true,
                    fgcolor = Blitbuffer.COLOR_BLACK,
                    bgcolor = Blitbuffer.COLOR_WHITE,
                    height = title_area_h,
                    height_adjust = true,
                    height_overflow_show_ellipsis = true,
                }
            end
        end
        if title_widget then title_widget.handleEvent = function() return false end end

        -- Author widget (skip when no text available)
        local authors_font_size = library_font.scaleValue(16)
        local min_authors_font = library_font.scaleValue(6)
        local authors_widget = nil

        while authors ~= "" and authors_font_size >= min_authors_font do
            if authors_widget then authors_widget:free() end
            local face = library_font.getFace(authors_font_size)
            authors_widget = TextBoxWidget:new{
                text = authors,
                face = face,
                width = max_text_width,
                alignment = "center",
                fgcolor = Blitbuffer.COLOR_BLACK,
                bgcolor = Blitbuffer.COLOR_WHITE,
            }
            if authors_widget:getSize().h <= author_area_h then break end
            authors_font_size = authors_font_size - 1
        end

        if authors_widget and authors_widget:getSize().h > author_area_h then
            local face = library_font.getFace(min_authors_font)
            if max_text_width > RenderText:getEllipsisWidth(face) then
                authors_widget:free()
                authors_widget = TextBoxWidget:new{
                    text = authors,
                    face = face,
                    width = max_text_width,
                    alignment = "center",
                    fgcolor = Blitbuffer.COLOR_BLACK,
                    bgcolor = Blitbuffer.COLOR_WHITE,
                    height = author_area_h,
                    height_adjust = true,
                    height_overflow_show_ellipsis = true,
                }
            end
        end
        if authors_widget then
            authors_widget.handleEvent = function() return false end
        end

        local title_h = title_widget and title_widget:getSize().h or 0
        local authors_h = authors_widget and authors_widget:getSize().h or 0
        local title_y = title_top + math.floor((title_area_h - title_h) / 2)
        local authors_y = author_top + math.floor((author_area_h - authors_h) / 2)
        if paint_rule then -- leather: title, rule and author as one centered stack
            local gap = title_h > 0 and authors_h > 0 and math.floor(height * 0.05) or 0
            title_y = math.floor((height - title_h - authors_h - gap * 2) / 2)
            authors_y = title_y + title_h + gap * 2
            if gap > 0 then paint_rule(title_y + title_h + gap) end
        end

        if title_widget then
            paint_text_without_background(
                title_widget, final_bb,
                math.max(0, (width - title_widget:getSize().w) / 2), title_y, ink
            )
            title_widget:free()
        end

        if authors_widget then
            paint_text_without_background(
                authors_widget, final_bb,
                math.max(0, (width - authors_widget:getSize().w) / 2), authors_y, ink
            )
            authors_widget:free()
        end

        return finish_generated(cache_key, final_bb, width, height, shared)
    end

    ---@param filepath string
    ---@param target_w? number
    ---@param target_h? number
    ---@param no_fallback? boolean
    ---@param metadata? table
    ---@return ZenBlitbuffer
    ---@return number
    ---@return number
    ---@return boolean? shared
    ---@return string? cache_key
    function CoverUtils.genCover(filepath, target_w, target_h, no_fallback, metadata)
        return gen_cover(filepath, target_w, target_h, no_fallback, metadata, false)
    end

    ---@param filepath string
    ---@param target_w? number
    ---@param target_h? number
    ---@param no_fallback? boolean
    ---@param metadata? table
    ---@return ZenBlitbuffer?
    ---@return number
    ---@return number
    ---@return boolean? shared
    ---@return string? cache_key
    function CoverUtils.getCachedGeneratedCover(filepath, target_w, target_h, no_fallback, metadata)
        return gen_cover(filepath, target_w, target_h, no_fallback, metadata, false, true)
    end

    ---@param filepath string
    ---@param target_w? number
    ---@param target_h? number
    ---@param no_fallback? boolean
    ---@param metadata? table
    ---@return boolean
    function CoverUtils.hasCachedGeneratedCover(filepath, target_w, target_h, no_fallback, metadata)
        local cache_key, width, height = generated_cover_spec(
            filepath, target_w, target_h, no_fallback, metadata)
        if type(RenderCache.touchExact) == "function" then
            return RenderCache:touchExact(cache_key, width, height)
        end
        return RenderCache:hasExact(cache_key, width, height)
    end

    -- A sample cover in the given style, whatever style is configured.
    ---@param style ZenPlaceholderCoverStyle
    ---@param target_w? number
    ---@param target_h? number
    ---@return ZenBlitbuffer?
    ---@return number
    ---@return number
    function CoverUtils.genStylePreview(style, target_w, target_h)
        return gen_cover("zen-style-preview", target_w, target_h, true,
            { title = _("Title"), authors = _("Author"), placeholder_style = style }, false)
    end

    -- Returns an immutable leased bitmap and its cache key when the budget allows.
    ---@param filepath string
    ---@param target_w? number
    ---@param target_h? number
    ---@param no_fallback? boolean
    ---@param metadata? table
    ---@return ZenBlitbuffer
    ---@return number
    ---@return number
    ---@return boolean? shared
    ---@return string? cache_key
    function CoverUtils.genCoverShared(filepath, target_w, target_h, no_fallback, metadata)
        return gen_cover(filepath, target_w, target_h, no_fallback, metadata, true)
    end

    -- A real cover, with the same scale-and-crop policy as library and Home.
    ---@param cover_bb? ZenBlitbuffer
    ---@param _src_w? number
    ---@param _src_h? number
    ---@param target_w number
    ---@param target_h number
    ---@param cache_key? string
    ---@return ZenBlitbuffer?
    function CoverUtils.scaleCover(cover_bb, _src_w, _src_h, target_w, target_h, cache_key)
        if not cover_bb then return nil end
        return RenderCache:render(cache_key or tostring(cover_bb), cover_bb, target_w, target_h)
    end
end
