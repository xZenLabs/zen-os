-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- List rows and mosaic cells, with their covers, rounded corners and download badges.
return function(ctx)
    local BD              = require("ui/bidi")
    local Blitbuffer      = require("ffi/blitbuffer")
    local CenterContainer = require("ui/widget/container/centercontainer")
    local Font            = require("ui/font")
    local FrameContainer  = require("ui/widget/container/framecontainer")
    local Geom            = require("ui/geometry")
    local GestureRange    = require("ui/gesturerange")
    local HGroup          = require("ui/widget/horizontalgroup")
    local HSpan           = require("ui/widget/horizontalspan")
    local ImageWidget     = require("ui/widget/imagewidget")
    local InputContainer  = require("ui/widget/container/inputcontainer")
    local LineWidget      = require("ui/widget/linewidget")
    local Size            = require("ui/size")
    local TextBoxWidget   = require("ui/widget/textboxwidget")
    local TextWidget      = require("ui/widget/textwidget")
    local TopContainer    = require("ui/widget/container/topcontainer")
    local UIManager       = require("ui/uimanager")
    local VGroup          = require("ui/widget/verticalgroup")
    local VSpan           = require("ui/widget/verticalspan")
    local CoverUtils      = require("common/books/cover_utils")
    local library_font    = require("common/ui/fonts/library_font")
    local Badges = require("common/ui/badges")
    local Device = require("device")
    local Screen = Device.screen
    local PAD, PAD_V, _corner_radius, _cover_cache = ctx.PAD, ctx.PAD_V, ctx.corner_radius, ctx.cover_cache
    local _plugin, set_focus_visual = ctx.plugin, ctx.set_focus_visual

    -- Mosaic title strip: read at apply time; mirrors the library's strip (library/zen_renderer.lua).
    local STRIP_TITLE_FONT  = library_font.scaleValue(16)
    local STRIP_AUTHOR_FONT = library_font.scaleValue(13)
    local _strip_show_title, _strip_show_author, _strip_h
    do
        _strip_h = 0
        local p = _plugin
        local sc = p and type(p.config) == "table"
            and type(p.config.mosaic_title_strip) == "table"
            and p.config.mosaic_title_strip or nil
        _strip_show_title  = sc and sc.show_title  == true or false
        _strip_show_author = sc and sc.show_author == true or false
        if _strip_show_title or _strip_show_author then
            local _PAD        = Screen:scaleBySize(3)
            local _GAP        = Screen:scaleBySize(2)
            local function measure_h(fsz, bold)
                local tw = TextWidget:new{ text = "Ag", face = Font:getFace("cfont", fsz),
                    bold = bold, padding = 0 }
                local h = tw:getSize().h; tw:free(); return h
            end
            _strip_h = _PAD
            if _strip_show_title  then _strip_h = _strip_h + measure_h(STRIP_TITLE_FONT, true) end
            if _strip_show_title and _strip_show_author then _strip_h = _strip_h + _GAP end
            if _strip_show_author then _strip_h = _strip_h + measure_h(STRIP_AUTHOR_FONT, false) end
            _strip_h = _strip_h + _PAD
        end
    end

    local function rounded_corners_enabled()
        local plug = _plugin
        return plug
            and type(plug.config) == "table"
            and type(plug.config.features) == "table"
            and plug.config.features.browser_cover_rounded_corners == true
    end

    local function paintCornerMasks(bb, tx, ty, tw, th, r)
        local color = Blitbuffer.COLOR_WHITE
        for j = 0, r - 1 do
            local inner = math.sqrt(r * r - (r - j) * (r - j))
            local cut   = math.ceil(r - inner)
            if cut > 0 then
                bb:paintRect(tx,            ty + j,          cut, 1, color)
                bb:paintRect(tx + tw - cut, ty + j,          cut, 1, color)
                bb:paintRect(tx,            ty + th - 1 - j, cut, 1, color)
                bb:paintRect(tx + tw - cut, ty + th - 1 - j, cut, 1, color)
            end
        end
    end

    local function paintCornerBorderArcs(bb, tx, ty, tw, th, r, bsz, color)
        local r_inner = r - bsz
        for j = 0, r - 1 do
            for c = 0, r - 1 do
                local dx   = r - c - 0.5
                local dy   = r - j - 0.5
                local dist = math.sqrt(dx * dx + dy * dy)
                if dist >= r_inner and dist <= r then
                    bb:paintRect(tx + c,          ty + j,           1, 1, color)
                    bb:paintRect(tx + tw - 1 - c, ty + j,           1, 1, color)
                    bb:paintRect(tx + c,          ty + th - 1 - j,  1, 1, color)
                    bb:paintRect(tx + tw - 1 - c, ty + th - 1 - j,  1, 1, color)
                end
            end
        end
        -- straight edges connecting the corner arcs
        for i = 0, bsz - 1 do
            bb:paintRect(tx + r, ty + i, tw - 2 * r, 1, color)
            bb:paintRect(tx + r, ty + th - 1 - i, tw - 2 * r, 1, color)
            bb:paintRect(tx + i, ty + r, 1, th - 2 * r, color)
            bb:paintRect(tx + tw - 1 - i, ty + r, 1, th - 2 * r, color)
        end
    end

    -- Proportional font size matching library/browser/list_item_layout.lua's _fontSize formula.
    local function opds_fontSize(nominal, max_size, dimen_h)
        local sf = Screen:scaleBySize(1000000) * (1/1000000)
        local scale = library_font.getScale(18)
        local fs = math.floor(nominal * dimen_h * (1/64) / sf * scale)
        if max_size then
            local max_scaled = math.max(1, math.floor(max_size * scale + 0.5))
            if fs >= max_scaled then return max_scaled end
        end
        return fs
    end

    local COVER_BORDER = CoverUtils.BORDER_SIZE

    local function cover_border_color(entry)
        if entry._zen_opds_downloaded then
            return Blitbuffer.COLOR_GRAY_6 or Blitbuffer.COLOR_GRAY
        end
        return Blitbuffer.COLOR_BLACK
    end

    local function dim_downloaded_cover(bb, entry, x, y, width, height)
        if not entry._zen_opds_downloaded then return end
        local inner_w = width - 2 * COVER_BORDER
        local inner_h = height - 2 * COVER_BORDER
        if inner_w > 0 and inner_h > 0 then
            bb:lightenRect(x + COVER_BORDER, y + COVER_BORDER,
                inner_w, inner_h, 0.4)
        end
    end

    local function paint_download_badge(bb, entry, x, y, width)
        local downloading = entry._zen_opds_downloading
        if not (downloading or entry._zen_opds_downloaded) then return end
        local plug = _plugin
        local config = plug and plug.config
        local size = math.floor(math.max(Screen:scaleBySize(20), math.floor(width * 0.14))
            * Badges.getBadgeScale(config))
        local radius = math.floor(size / 2)
        local inset = Badges.getBadgeInset(radius)
        local cx, cy = x + width - radius - inset, y + radius + inset
        local foreground = Badges.getBadgeTextColor(config)
        Badges.paintBadgeCircle(bb, cx, cy, radius + 2, foreground)
        Badges.paintBadgeCircle(bb, cx, cy, radius, Badges.getBadgeColor(config))
        local square = math.floor(radius * 1.2)
        local paint_glyph = downloading and Badges.paintBadgeDownload or Badges.paintBadgeCheck
        paint_glyph(bb, cx - math.floor(square / 2), cy - math.floor(square / 2),
            square, square, foreground)
    end

    local function build_cover_widget(entry, cover_w, cover_h)
        if entry._zen_opds_folder then
            local inner_w = math.max(1, cover_w - 2 * COVER_BORDER)
            local inner_h = math.max(1, cover_h - 2 * COVER_BORDER)
            return CoverUtils.drawNoImage(
                entry.title or entry.text or "", inner_w, inner_h, COVER_BORDER)
        elseif entry.cover_bb then
            local inner_w = math.max(1, cover_w - 2 * COVER_BORDER)
            local inner_h = math.max(1, cover_h - 2 * COVER_BORDER)
            return FrameContainer:new{
                width = cover_w,
                height = cover_h,
                padding = 0,
                bordersize = COVER_BORDER,
                color = cover_border_color(entry),
                background = Blitbuffer.COLOR_LIGHT_GRAY,
                CenterContainer:new{
                    dimen = Geom:new{ w = inner_w, h = inner_h },
                    ImageWidget:new{
                        image = entry.cover_bb,
                        image_disposable = false,
                        width = inner_w,
                        height = inner_h,
                    },
                },
            }
        end

        local inner_w = math.max(1, cover_w - 2 * COVER_BORDER)
        local inner_h = math.max(1, cover_h - 2 * COVER_BORDER)
        local cached = entry.cover_url and _cover_cache[entry.cover_url]
        if not entry.cover_url or (cached and cached.failed) then
            -- No cover in the feed, or it failed to load: show a generated title/author cover.
            local title = entry.title or entry.text or ""
            local author = entry.author or ""
            local placeholder = CoverUtils.genCover(
                "zen-opds-placeholder:" .. title .. "\31" .. author,
                inner_w, inner_h, true, { title = title, authors = author })
            if placeholder then
                return FrameContainer:new{
                    width = cover_w,
                    height = cover_h,
                    padding = 0,
                    bordersize = COVER_BORDER,
                    color = cover_border_color(entry),
                    background = Blitbuffer.COLOR_WHITE,
                    CenterContainer:new{
                        dimen = Geom:new{ w = inner_w, h = inner_h },
                        ImageWidget:new{
                            image = placeholder,
                            image_disposable = true,
                            width = inner_w,
                            height = inner_h,
                            original_in_nightmode = true,
                        },
                    },
                }
            end
        end
        return FrameContainer:new{
            width = cover_w,
            height = cover_h,
            padding = 0,
            bordersize = COVER_BORDER,
            color = cover_border_color(entry),
            background = Blitbuffer.COLOR_LIGHT_GRAY,
            CenterContainer:new{
                dimen = Geom:new{ w = inner_w, h = inner_h },
                LineWidget:new{
                    dimen = Geom:new{ w = inner_w, h = inner_h },
                    background = Blitbuffer.COLOR_LIGHT_GRAY,
                },
            },
        }
    end

    local OPDSItem = InputContainer:extend{
        entry = nil, cover_w = nil, cover_h = nil,
        item_w = nil, item_h = nil,
        show_parent = nil, menu = nil,
    }

    function OPDSItem:init()
        self.dimen = Geom:new{ w = self.item_w, h = self.item_h }
        self.ges_events = {
            TapSelect  = { GestureRange:new{ ges = "tap",  range = self.dimen } },
            HoldSelect = { GestureRange:new{ ges = "hold", range = self.dimen } },
        }
        local entry  = self.entry
        local text_w = self.item_w - self.cover_w - PAD * 3
        local text_h = self.item_h - PAD_V * 2
        local cover_inner = build_cover_widget(entry, self.cover_w, self.cover_h)
        self._zen_cover_widget = cover_inner
        local text_group = VGroup:new{ align = "left" }
        local title = entry.title or entry.text or ""
        local fs_title = opds_fontSize(18, 21, self.item_h)
        local fs_meta  = opds_fontSize(14, 18, self.item_h)
        local wtitle = TextBoxWidget:new{
            text = title, face = Font:getFace("cfont", fs_title),
            width = text_w, bold = true, alignment = "left",
            height = text_h, height_adjust = true, height_overflow_show_ellipsis = true,
        }
        table.insert(text_group, wtitle)
        -- Large library fonts: the title wins, metadata that no longer fits is dropped.
        local free_h = text_h - wtitle:getSize().h
        local function add_meta(widget)
            local h = Size.padding.tiny + widget:getSize().h
            if h > free_h then widget:free(); return end
            free_h = free_h - h
            table.insert(text_group, VSpan:new{ width = Size.padding.tiny })
            table.insert(text_group, widget)
        end
        if entry.author and entry.author ~= "" then
            add_meta(TextBoxWidget:new{
                text = entry.author, face = Font:getFace("cfont", fs_meta),
                width = text_w, alignment = "left",
            })
        end
        if entry.mandatory and tostring(entry.mandatory) ~= "" then
            add_meta(TextWidget:new{
                text = tostring(entry.mandatory), face = Font:getFace("cfont", library_font.scaleValue(12)),
                max_width = text_w, fgcolor = Blitbuffer.COLOR_DARK_GRAY,
            })
        end
        self[1] = FrameContainer:new{
            width = self.item_w, height = self.item_h,
            bordersize = 0, padding = 0,
            background = Blitbuffer.COLOR_WHITE,
            focusable = false,
            VGroup:new{
                align = "left",
                VSpan:new{ width = PAD_V },
                HGroup:new{
                    align = "top",
                    HSpan:new{ width = PAD },
                    CenterContainer:new{
                        dimen = Geom:new{ w = self.cover_w, h = self.cover_h },
                        cover_inner,
                    },
                    HSpan:new{ width = PAD },
                    TopContainer:new{
                        dimen = Geom:new{ w = text_w, h = text_h },
                        text_group,
                    },
                    HSpan:new{ width = PAD },
                },
                VSpan:new{ width = PAD_V },
            },
        }
    end

    -- InputContainer.paintTo (inherited from WidgetContainer) never stores x,y back;
    -- record them here so update() can use the real screen position.
    function OPDSItem:paintTo(bb, x, y)
        self._screen_x = x
        self._screen_y = y
        self._zen_cover_widget.color = cover_border_color(self.entry)
        InputContainer.paintTo(self, bb, x, y)
        local cover_dimen = self._zen_cover_widget.dimen
        local cover_x = cover_dimen and cover_dimen.x or x + PAD
        local cover_y = cover_dimen and cover_dimen.y or y + PAD_V
        dim_downloaded_cover(bb, self.entry, cover_x, cover_y,
            self.cover_w, self.cover_h)
        if rounded_corners_enabled() then
            paintCornerMasks(bb, cover_x, cover_y, self.cover_w, self.cover_h, _corner_radius)
            paintCornerBorderArcs(bb, cover_x, cover_y, self.cover_w, self.cover_h,
                _corner_radius, COVER_BORDER, cover_border_color(self.entry))
        end
        paint_download_badge(bb, self.entry, cover_x, cover_y, self.cover_w)
    end

    function OPDSItem:update()
        local x = self._screen_x or 0
        local y = self._screen_y or 0
        self:init()
        local dimen = Geom:new{ x = x, y = y, w = self.item_w, h = self.item_h }
        UIManager:setDirty(self.show_parent, function() return "ui", dimen end)
    end

    function OPDSItem:onFocus()
        set_focus_visual(self, true)
        return true
    end

    function OPDSItem:onUnfocus()
        set_focus_visual(self, false)
        return true
    end

    function OPDSItem:onTapSelect()
        if not self[1].dimen then return end
        self.menu:onMenuSelect(self.entry); return true
    end

    function OPDSItem:onHoldSelect()
        if not self[1].dimen then return end
        if self.is_root then
            self.menu:onMenuHold(self.entry)
        else
            self.menu:onMenuSelect(self.entry)
        end
        return true
    end

    -- Mosaic grid cell: portrait cover centered, optional title/author strip below.
    local OPDSMosaicItem = InputContainer:extend{
        entry = nil, cover_w = nil, cover_h = nil,
        cell_w = nil, cell_h = nil,
        show_parent = nil, menu = nil,
        strip_h = 0, show_title = false, show_author = false,
    }

    function OPDSMosaicItem:init()
        self.dimen = Geom:new{ w = self.cell_w, h = self.cell_h }
        self.ges_events = {
            TapSelect  = { GestureRange:new{ ges = "tap",  range = self.dimen } },
            HoldSelect = { GestureRange:new{ ges = "hold", range = self.dimen } },
        }
        local entry = self.entry
        local cover_area_h = self.cell_h - self.strip_h
        local cover_inner = build_cover_widget(entry, self.cover_w, self.cover_h)
        self._zen_cover_widget = cover_inner
        local inner
        if self.strip_h > 0 then
            local PAD_H       = Screen:scaleBySize(6)
            local text_w      = self.cell_w - 2 * PAD_H
            local strip_group = VGroup:new{ align = "center" }
            if self.show_title then
                table.insert(strip_group, TextWidget:new{
                    text = BD.auto(entry.title or entry.text or ""),
                    face = Font:getFace("cfont", STRIP_TITLE_FONT),
                    bold = true, padding = 0,
                    max_width = text_w, truncate_with_ellipsis = true,
                })
            end
            if self.show_author and entry.author and entry.author ~= "" then
                table.insert(strip_group, TextWidget:new{
                    text = BD.auto(entry.author),
                    face = Font:getFace("cfont", STRIP_AUTHOR_FONT),
                    bold = false, padding = 0,
                    max_width = text_w, truncate_with_ellipsis = true,
                })
            end
            inner = VGroup:new{ align = "center" }
            table.insert(inner, CenterContainer:new{
                dimen = Geom:new{ w = self.cell_w, h = cover_area_h },
                cover_inner,
            })
            table.insert(inner, CenterContainer:new{
                dimen = Geom:new{ w = self.cell_w, h = self.strip_h },
                strip_group,
            })
        else
            inner = CenterContainer:new{
                dimen = Geom:new{ w = self.cell_w, h = self.cell_h },
                cover_inner,
            }
        end
        self[1] = FrameContainer:new{
            width = self.cell_w, height = self.cell_h,
            bordersize = 0, padding = 0,
            background = Blitbuffer.COLOR_WHITE,
            focusable = false,
            inner,
        }
    end

    function OPDSMosaicItem:onFocus()
        set_focus_visual(self, true)
        return true
    end

    function OPDSMosaicItem:onUnfocus()
        set_focus_visual(self, false)
        return true
    end

    function OPDSMosaicItem:paintTo(bb, x, y)
        self._screen_x = x
        self._screen_y = y
        self._zen_cover_widget.color = cover_border_color(self.entry)
        InputContainer.paintTo(self, bb, x, y)
        local cover_area_h = self.cell_h - self.strip_h
        local cx = x + math.floor((self.cell_w - self.cover_w) / 2)
        local cy = y + math.floor((cover_area_h - self.cover_h) / 2)
        dim_downloaded_cover(bb, self.entry, cx, cy, self.cover_w, self.cover_h)
        if rounded_corners_enabled() then
            -- cover is centered in the cover area (above the strip)
            paintCornerMasks(bb, cx, cy, self.cover_w, self.cover_h, _corner_radius)
            paintCornerBorderArcs(bb, cx, cy, self.cover_w, self.cover_h,
                _corner_radius, COVER_BORDER, cover_border_color(self.entry))
        end
        paint_download_badge(bb, self.entry, cx, cy, self.cover_w)
    end

    function OPDSMosaicItem:update()
        local x = self._screen_x or 0
        local y = self._screen_y or 0
        self:init()
        local dimen = Geom:new{ x = x, y = y, w = self.cell_w, h = self.cell_h }
        UIManager:setDirty(self.show_parent, function() return "ui", dimen end)
    end

    function OPDSMosaicItem:onTapSelect()
        if not self[1].dimen then return end
        self.menu:onMenuSelect(self.entry); return true
    end

    function OPDSMosaicItem:onHoldSelect()
        if not self[1].dimen then return end
        self.menu:onMenuSelect(self.entry); return true
    end


    ctx.strip_h = _strip_h
    ctx.strip_show_title = _strip_show_title
    ctx.strip_show_author = _strip_show_author
    ctx.COVER_BORDER = COVER_BORDER
    ctx.rounded_corners_enabled = rounded_corners_enabled
    ctx.paintCornerMasks = paintCornerMasks
    ctx.paintCornerBorderArcs = paintCornerBorderArcs
    ctx.build_cover_widget = build_cover_widget
    ctx.OPDSItem = OPDSItem
    ctx.OPDSMosaicItem = OPDSMosaicItem
end
