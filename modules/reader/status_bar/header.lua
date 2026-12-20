-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Builds the three-slot header widgets, fitted to the screen and cached on the view.
return function(ctx)
    local ColorTextWidget = require("common/ui/color_text_widget")
    local ColorIconWidget = require("modules/reader/widgets/color_icon_widget")
    local CenterContainer = require("ui/widget/container/centercontainer")
    local LeftContainer   = require("ui/widget/container/leftcontainer")
    local RightContainer  = require("ui/widget/container/rightcontainer")
    local VerticalGroup = require("ui/widget/verticalgroup")
    local VerticalSpan  = require("ui/widget/verticalspan")
    local HorizontalGroup = require("ui/widget/horizontalgroup")
    local HorizontalSpan  = require("ui/widget/horizontalspan")
    local BatteryIcon = require("common/ui/battery_icon")
    local Size     = require("ui/size")
    local Geom     = require("ui/geometry")
    local Screen = require("device").screen
    local ReaderStatusBar = require("common/reader/status_bar")
    local zen_plugin, DBG, header_text_color = ctx.plugin, ctx.DBG, ctx.header_text_color
    local TRACKED_SET, collectItemTexts, getSlotOrders = ctx.TRACKED_SET, ctx.collectItemTexts, ctx.getSlotOrders
    local SLOTS, entryValue = ctx.SLOTS, ctx.entryValue

    -- Separator values (bar-specific spacing; labels live in common/core/constants.lua)

    local SEP_VALUES = {
        dot             = " \xC2\xB7 ", -- middle dot
        bar             = " | ",
        dash            = " - ",
        bullet          = " \xE2\x80\xA2 ", -- bullet
        space           = "  ",
        ["small-space"] = " ",
        none            = "",
    }

    local function freeWidgets(widgets)
        for _i, widget in ipairs(widgets or {}) do
            if widget.free then widget:free() end
        end
    end

    local header_bold = false -- cfg.bold of the header being built

    local function textWidget(text, face, fgcolor, max_width)
        return ColorTextWidget:new{
            text = text, face = face, bold = header_bold, fgcolor = fgcolor, invert_night_mode = false,
            padding = 0, max_width = max_width,
        }
    end

    local function iconWidget(file, size, fgcolor)
        return ColorIconWidget:new{ icon = file, width = size, height = size, alpha = true, fgcolor = fgcolor }
    end

    -- Builds a slot's widgets at natural size; returns (widgets, natural_width).
    local function buildSlotWidgets(texts, face, sep, fgcolor)
        local widgets, width = {}, 0
        for i = 1, #texts do
            if i > 1 and sep ~= "" then widgets[#widgets + 1] = textWidget(sep, face, fgcolor) end
            local entry = texts[i]
            if entry.file then
                widgets[#widgets + 1] = iconWidget(entry.file, entry.size, fgcolor)
            elseif entry.battery then
                widgets[#widgets + 1] = BatteryIcon:new{
                    face = face, fgcolor = fgcolor, fill_color = entry.color, label_after = entry.label ~= nil,
                }
                if entry.label then widgets[#widgets + 1] = textWidget(entry.label, face, fgcolor) end
            elseif entry.color and entry.icon ~= "" then
                widgets[#widgets + 1] = ColorTextWidget:new{
                    text = entry.icon, face = face, bold = header_bold, fgcolor = entry.color, padding = 0,
                }
                if entry.label and entry.label ~= "" then
                    widgets[#widgets + 1] = textWidget(entry.label, face, fgcolor)
                end
            else
                widgets[#widgets + 1] = textWidget(entry.text, face, fgcolor)
            end
        end
        for i = 1, #widgets do width = width + widgets[i]:getSize().w end
        return widgets, width
    end

    -- Fits slot widgets in max_width: truncates text while preserving SVG icons.
    -- Returns (group_or_nil, widgets).
    local function fitSlotWidgets(texts, widgets, natural_w, face, sep, fgcolor, max_width)
        if #widgets == 0 then return nil, widgets end
        if max_width and max_width <= 0 then
            freeWidgets(widgets)
            return nil, {}
        end
        if max_width and natural_w > max_width then
            local image_width, text_width = 0, 0
            for i, widget in ipairs(widgets) do
                if widget.setMaxWidth then
                    text_width = text_width + widget:getSize().w
                else
                    if widget.width > max_width then
                        widget:free()
                        widget = iconWidget(widget.icon, max_width, fgcolor)
                        widgets[i] = widget
                    end
                    image_width = image_width + widget:getSize().w
                end
            end
            if image_width > 0 then
                local ratio = math.max(0, max_width - image_width) / math.max(1, text_width)
                for _i, widget in ipairs(widgets) do
                    if widget.setMaxWidth then
                        local cap = math.floor(widget:getSize().w * ratio)
                        widget:setMaxWidth(math.max(1, cap))
                        if widget:getSize().w > cap then widget:setText("") end
                    end
                end
            else
                freeWidgets(widgets)
                -- Battery text is its state key, so only its label joins.
                local function plain(entry) return entry.battery and (entry.label or "") or entry.text end
                local joined = plain(texts[1])
                for i = 2, #texts do joined = joined .. sep .. plain(texts[i]) end
                widgets = { textWidget(joined, face, fgcolor, max_width) }
            end
        end
        local group = HorizontalGroup:new{}
        for i = 1, #widgets do group[i] = widgets[i] end
        return group, widgets
    end

    -- Comparable key for theme colors, which are fresh cdata on each lookup.
    local function colorKey(color)
        if type(color) ~= "cdata" then return tostring(color) end
        local rgb = color:getColorRGB32()
        return rgb.r * 65536 + rgb.g * 256 + rgb.b
    end

    local function freeHeaderCache(view)
        local cache = view and view._zen_header_cache
        if cache then
            freeWidgets(cache.widgets)
            view._zen_header_cache = nil
        end
    end

    -- Footer padding from the screen edges (or the reader margins), widened on the right to clear a visible
    -- dogear, including custom dogear sizing and right offsets from companion plugins.
    local function headerPads(doc_ctx, screen_width, h_pad)
        local document = doc_ctx and doc_ctx.ui and doc_ctx.ui.document
        local left_pad, right_pad = ReaderStatusBar.getHorizontalMargins(document, h_pad, zen_plugin)
        local dogear = doc_ctx and doc_ctx.dogear_visible and doc_ctx.dogear
        local dogear_icon = dogear and dogear.icon
        local dogear_dimen = dogear_icon and dogear_icon.dimen
        local dogear_x = dogear_dimen and tonumber(dogear_dimen.x)
        local dogear_width = dogear_icon and tonumber(dogear_icon.width)
            or dogear_dimen and tonumber(dogear_dimen.w)
            or dogear and tonumber(dogear.dogear_size)
        local dogear_is_right = dogear_x and dogear_width
            and dogear_x + dogear_width > screen_width / 2
        local right_inset = dogear_is_right and screen_width - dogear_x or dogear_width or 0
        right_inset = math.ceil(math.max(0, math.min(screen_width, right_inset)))
        return left_pad, math.max(right_pad, right_inset > 0 and right_inset + h_pad or 0)
    end

    -- Per-slot separator: only active when *_show_separator == true (default off).
    local function slotSeparators(cfg)
        local sep_key = (type(cfg) == "table" and cfg.separator_key) or "small-space"
        local sep_val = sep_key == "custom"
            and ((type(cfg) == "table" and cfg.custom_separator) or "  ")
            or (SEP_VALUES[sep_key] or " ")
        local function slot_sep(slot)
            if type(cfg) == "table" and cfg[slot .. "_show_separator"] == true then
                return sep_val
            end
            return SEP_VALUES["small-space"]
        end
        local seps = {}
        for _i, slot in ipairs(SLOTS) do seps[slot] = slot_sep(slot) end
        return seps
    end

    -- The cache signature (layout inputs, then each slot's painted entries) and the tracked configured items'
    -- values, false while hidden.
    local function headerSignature(sig, orders, texts)
        local values = {}
        for _i, slot in ipairs(SLOTS) do
            for _j, key in ipairs(orders[slot]) do
                if TRACKED_SET[key] then values[key] = false end
            end
        end
        for _i, slot in ipairs(SLOTS) do
            sig[#sig + 1] = "|"
            for _j, entry in ipairs(texts[slot]) do
                if TRACKED_SET[entry.key] then values[entry.key] = entryValue(entry) end
                sig[#sig + 1] = entry.file or entry.text
                sig[#sig + 1] = entry.file and entry.size or tostring(entry.color)
            end
        end
        return table.concat(sig, "\1"), values
    end

    -- Zone widths and content caps. A center slot is centered on the screen (or between the reader margins) and
    -- the sides share the rest; without one, the sides keep their natural widths when both fit, else halve the
    -- space, and a lone side takes all of it.
    local function slotWidths(screen_width, left_pad, right_pad, align_margins, texts, natural)
        local left_has = #texts.left > 0
        local center_has = #texts.center > 0
        local right_has = #texts.right > 0
        local left_nat, center_nat, right_nat = natural.left, natural.center, natural.right

        local left_cap = 0
        local center_cap = 0
        local right_cap = 0
        local left_w = 0
        local center_w = 0
        local right_w = 0
        local middle_w = 0

        if center_has then
            local max_center = math.max(0, screen_width - left_pad - right_pad)
            if not align_margins then
                max_center = math.max(0, screen_width - 2 * math.max(left_pad, right_pad))
            end
            center_cap = math.min(center_nat, max_center)
            center_w = center_cap

            local side_total = (align_margins and max_center or screen_width) - center_w
            left_w = (align_margins and left_pad or 0) + math.floor(side_total / 2)
            right_w = screen_width - center_w - left_w

            left_cap = left_has and math.max(0, left_w - left_pad) or 0
            right_cap = right_has and math.max(0, right_w - right_pad) or 0
        else
            local side_content_space = math.max(0, screen_width - left_pad - right_pad)
            if left_has and right_has then
                if left_nat + right_nat <= side_content_space then
                    left_cap = left_nat
                    right_cap = right_nat
                else
                    left_cap = math.floor(side_content_space / 2)
                    right_cap = side_content_space - left_cap
                end
                left_w = left_pad + left_cap
                right_w = right_pad + right_cap
                middle_w = math.max(0, screen_width - left_w - right_w)
            elseif left_has then
                left_cap = side_content_space
                left_w = screen_width
            elseif right_has then
                right_cap = side_content_space
                right_w = screen_width
            end
        end
        return {
            left_cap = left_cap, center_cap = center_cap, right_cap = right_cap,
            left_w = left_w, center_w = center_w, right_w = right_w, middle_w = middle_w,
        }
    end

    -- Lays the fitted groups out in their zones: left | center | right, or left | gap | right without a center.
    local function assembleHeader(groups, zones, left_pad, right_pad, top_pad, header_h)
        local function padded(grp)
            if not grp then return nil end
            local vg = VerticalGroup:new{}
            table.insert(vg, VerticalSpan:new{ width = top_pad })
            table.insert(vg, grp)
            return vg
        end

        local header = HorizontalGroup:new{}
        if groups.left then
            table.insert(header, LeftContainer:new{
                dimen = Geom:new{ w = zones.left_w, h = header_h },
                HorizontalGroup:new{
                    HorizontalSpan:new{ width = left_pad },
                    padded(groups.left),
                },
            })
        else
            table.insert(header, HorizontalSpan:new{ width = zones.left_w })
        end
        if groups.center then
            table.insert(header, CenterContainer:new{
                dimen = Geom:new{ w = zones.center_w, h = header_h },
                padded(groups.center),
            })
        elseif zones.middle_w > 0 then
            table.insert(header, HorizontalSpan:new{ width = zones.middle_w })
        end
        if groups.right then
            table.insert(header, RightContainer:new{
                dimen = Geom:new{ w = zones.right_w, h = header_h },
                HorizontalGroup:new{
                    padded(groups.right),
                    HorizontalSpan:new{ width = right_pad },
                },
            })
        else
            table.insert(header, HorizontalSpan:new{ width = zones.right_w })
        end
        return header
    end

    -- Header-relative bounds of each painted slot, for slot-scoped refreshes.
    local function slotRegions(groups, zones, screen_width, left_pad, right_pad, header_h)
        local slot_regions = {}
        if groups.left then
            local left_content_w = math.min(screen_width, left_pad + groups.left:getSize().w)
            slot_regions.left = Geom:new{ x = 0, y = 0, w = left_content_w, h = header_h }
        end
        if groups.center then
            slot_regions.center = Geom:new{
                x = zones.left_w, y = 0, w = zones.center_w, h = header_h,
            }
        end
        if groups.right then
            local right_content_w = math.min(screen_width, groups.right:getSize().w + right_pad)
            slot_regions.right = Geom:new{
                x = screen_width - right_content_w,
                y = 0,
                w = right_content_w,
                h = header_h,
            }
        end
        return slot_regions
    end

    -- Builds the header from config, reusing the view's cached widgets (which own them) while texts, colors
    -- and layout inputs are unchanged. Returns header, widgets, height, width, slot regions, item values; or nil.
    local function buildHeader(doc_ctx)
        local screen_width = Screen:getWidth()
        local cfg = zen_plugin and zen_plugin.config and zen_plugin.config.reader_top_status_bar
        local face = ReaderStatusBar.getHeaderFace(cfg)
        header_bold = type(cfg) == "table" and cfg.bold == true
        local fgcolor = header_text_color()

        local top_pad = Size.padding.small
        local h_pad   = Size.span.horizontal_default
        local align_margins = ReaderStatusBar.isMarginAlignmentEnabled(zen_plugin)
        local left_pad, right_pad = headerPads(doc_ctx, screen_width, h_pad)

        local orders = getSlotOrders(cfg)
        local seps = slotSeparators(cfg)
        local texts = {}
        for _i, slot in ipairs(SLOTS) do texts[slot] = collectItemTexts(orders[slot], doc_ctx) end
        local sig, values = headerSignature({ screen_width, left_pad, right_pad, top_pad, tostring(align_margins),
            tostring(face), tostring(header_bold), colorKey(fgcolor), tostring(Screen.night_mode),
            seps.left, seps.center, seps.right }, orders, texts)
        local cache = doc_ctx and doc_ctx._zen_header_cache
        if cache and cache.sig == sig then
            return cache.header, cache.widgets, cache.height, screen_width, cache.slots, values
        end
        freeHeaderCache(doc_ctx)

        local widgets, natural = {}, {}
        for _i, slot in ipairs(SLOTS) do
            widgets[slot], natural[slot] = buildSlotWidgets(texts[slot], face, seps[slot], fgcolor)
        end
        local zones = slotWidths(screen_width, left_pad, right_pad, align_margins, texts, natural)
        local groups, all_widgets = {}, {}
        for _i, slot in ipairs(SLOTS) do
            groups[slot], widgets[slot] = fitSlotWidgets(texts[slot], widgets[slot], natural[slot], face, seps[slot],
                fgcolor, zones[slot .. "_cap"])
        end
        for _i, slot in ipairs(SLOTS) do
            for _j, w in ipairs(widgets[slot]) do all_widgets[#all_widgets + 1] = w end
        end

        if not (groups.left or groups.center or groups.right) then
            DBG("buildHeader: all groups nil, doc_ctx=", doc_ctx and "present" or "nil",
                "left_order=", #orders.left, "center_order=", #(orders.center or {}), "right_order=", #orders.right)
            freeWidgets(all_widgets)
            return nil, {}, 0, screen_width
        end

        local row_h = 0
        for _i, slot in ipairs(SLOTS) do
            local size = groups[slot] and groups[slot]:getSize()
            if size and size.h > row_h then row_h = size.h end
        end
        local header_h = row_h + top_pad
        local header = assembleHeader(groups, zones, left_pad, right_pad, top_pad, header_h)
        local slot_regions = slotRegions(groups, zones, screen_width, left_pad, right_pad, header_h)

        if doc_ctx then
            doc_ctx._zen_header_cache = {
                sig = sig, header = header, widgets = all_widgets, height = header_h, slots = slot_regions,
            }
        end
        return header, all_widgets, header_h, screen_width, slot_regions, values
    end

    ctx.buildHeader, ctx.freeHeaderCache = buildHeader, freeHeaderCache
end
