-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Stats page part: stat cards, card rows, day book cards and block panels.
local Blitbuffer = require("ffi/blitbuffer")
local Scale = require("common/ui/scale")
local CenterContainer = require("ui/widget/container/centercontainer")
local Device = require("device")
local Font = require("ui/font")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local LeftContainer = require("ui/widget/container/leftcontainer")
local LineWidget = require("ui/widget/linewidget")
local TextWidget = require("ui/widget/textwidget")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")
local Screen = Device.screen
local _ = require("gettext")
local Format = require("modules/library/stats/format")
local normalizeStatStyle, statsFrameBg = Format.normalizeStatStyle, Format.statsFrameBg
local minuteCount = Format.minuteCount

local function createCard(opts)
    local card_w = opts.width
    local card_h = opts.height
    local stat_style = normalizeStatStyle(opts.stat_style)
    local value_font = Font:getFace("infofont", opts.value_size or 28)
    local label_font = Font:getFace("smallinfofont", opts.label_size or 16)
    local hdr_font = Font:getFace("smallinfofont", opts.header_size or 16)
    local padding = Screen:scaleBySize(stat_style == "outline" and 7 or 3)
    local border = stat_style == "outline" and Screen:scaleBySize(1) or 0
    local inner_w = math.max(1, card_w - (padding + border) * 2)
    local content_items = { align = "center" }

    if (opts.header or "") ~= "" then
        content_items[#content_items + 1] = TextWidget:new{
            text = opts.header,
            face = hdr_font,
            fgcolor = Blitbuffer.COLOR_BLACK,
            max_width = inner_w,
        }
        content_items[#content_items + 1] = VerticalSpan:new{ width = Screen:scaleBySize(2) }
    end
    content_items[#content_items + 1] = opts.value_widget or TextWidget:new{
        text = opts.value or "",
        face = value_font,
        max_width = inner_w,
    }
    content_items[#content_items + 1] = VerticalSpan:new{ width = Screen:scaleBySize(3) }
    content_items[#content_items + 1] = TextWidget:new{
        text = opts.label or "",
        face = label_font,
        fgcolor = Blitbuffer.COLOR_BLACK,
        max_width = inner_w,
    }

    local content = VerticalGroup:new(content_items)
    local chrome_h = (padding + border) * 2
    local actual_h = math.max(card_h, content:getSize().h + chrome_h)
    return FrameContainer:new{
        width = card_w,
        height = actual_h,
        padding = padding,
        bordersize = border,
        radius = stat_style == "outline" and Screen:scaleBySize(6) or 0,
        color = Blitbuffer.COLOR_BLACK,
        background = statsFrameBg(),
        CenterContainer:new{
            dimen = Geom:new{ w = inner_w, h = actual_h - chrome_h },
            content,
        },
    }
end

local function createCardRow(page_w, cards, stat_style, gap_w)
    stat_style = normalizeStatStyle(stat_style)
    gap_w = gap_w or Screen:scaleBySize(stat_style == "divider" and 8 or 6)
    local row_h = 0
    for _i, card in ipairs(cards) do
        local h = card:getSize().h
        if h > row_h then row_h = h end
    end
    local row = HorizontalGroup:new{ align = "center" }
    for i, card in ipairs(cards) do
        row[#row + 1] = card
        if i < #cards then
            if stat_style == "divider" then
                row[#row + 1] = CenterContainer:new{
                    dimen = Geom:new{ w = gap_w, h = row_h },
                    LineWidget:new{
                        dimen = Geom:new{
                            w = Screen:scaleBySize(1),
                            h = math.max(1, row_h - Screen:scaleBySize(12)),
                        },
                        background = Blitbuffer.COLOR_BLACK,
                    },
                }
            else
                row[#row + 1] = HorizontalSpan:new{ width = gap_w }
            end
        end
    end
    return CenterContainer:new{
        dimen = Geom:new{ w = page_w, h = row_h },
        row,
    }
end

local function createDayBookCard(width, title_text, minutes, pages, stat_style)
    width = math.max(Screen:scaleBySize(120), tonumber(width) or 0)
    local padding = Screen:scaleBySize(8)
    local inner_w = math.max(1, width - padding * 2)
    stat_style = normalizeStatStyle(stat_style)
    local title = TextWidget:new{
        text = tostring(title_text or ""),
        face = Font:getFace("smallinfofontbold", Scale.font(10)),
        max_width = inner_w,
    }
    local gap = Screen:scaleBySize(stat_style == "divider" and 8 or stat_style == "outline" and 9 or 6)
    local pill_w = math.max(Screen:scaleBySize(48), math.floor((inner_w - gap) / 2))
    local card_h = Screen:scaleBySize(74)
    local stats = HorizontalGroup:new{
        align = "center",
        createCardRow(inner_w, {
            createCard{
                width = pill_w, height = card_h, stat_style = stat_style,
                value = minuteCount(minutes), label = _("minutes"),
            },
            createCard{
                width = pill_w, height = card_h, stat_style = stat_style,
                value = tostring(math.floor((tonumber(pages) or 0) + 0.5)), label = _("pages"),
            },
        }, stat_style, gap),
    }
    local content = VerticalGroup:new{
        align = "center",
        LeftContainer:new{
            dimen = Geom:new{ w = inner_w, h = title:getSize().h },
            title,
        },
        VerticalSpan:new{ width = Screen:scaleBySize(5) },
        stats,
    }
    local height = content:getSize().h + padding * 2
    return FrameContainer:new{
        width = width,
        height = height,
        padding = padding,
        bordersize = 0,
        radius = 0,
        color = Blitbuffer.COLOR_BLACK,
        background = statsFrameBg(),
        content,
    }
end

local function makeBlockPanel(page_w, content_w, title, body, height)
    local padding = Screen:scaleBySize(8)
    local title_h = title ~= "" and Screen:scaleBySize(15) or 0
    local title_gap = title ~= "" and Screen:scaleBySize(5) or 0
    local body_h = body:getSize().h
    local min_h = title_h + title_gap + body_h + padding * 2
    local panel_h = height or (title_h + title_gap + body_h + padding * 2)
    local inner_w = content_w - padding * 2
    local panel_items = {}
    if title_h > 0 then
        panel_items[#panel_items + 1] = LeftContainer:new{
            dimen = Geom:new{ w = inner_w, h = title_h },
            TextWidget:new{
                text = title,
                face = Font:getFace("smallinfofontbold", Scale.font(10)),
                max_width = inner_w,
            },
        }
        panel_items[#panel_items + 1] = VerticalSpan:new{ width = title_gap }
    end
    panel_items[#panel_items + 1] = body
    local panel = FrameContainer:new{
        width = content_w,
        height = panel_h,
        padding = padding,
        bordersize = 0,
        radius = 0,
        color = Blitbuffer.COLOR_BLACK,
        background = statsFrameBg(),
        VerticalGroup:new(panel_items),
    }
    return CenterContainer:new{
        dimen = Geom:new{ w = page_w, h = panel_h },
        panel,
    }, min_h
end

local function createFallbackCalendarWidget(width, height)
    local text = TextWidget:new{
        text = _("Statistics calendar is unavailable"),
        face = Font:getFace("smallinfofont", Scale.font(14)),
        fgcolor = Blitbuffer.COLOR_DARK_GRAY,
        max_width = width - Screen:scaleBySize(16),
    }
    return CenterContainer:new{
        dimen = Geom:new{ w = width, h = height },
        text,
    }
end

return {
    createCard = createCard,
    createCardRow = createCardRow,
    createDayBookCard = createDayBookCard,
    makeBlockPanel = makeBlockPanel,
    createFallbackCalendarWidget = createFallbackCalendarWidget,
}
