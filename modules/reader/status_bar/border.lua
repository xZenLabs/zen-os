-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- The header's bottom border: a plain line, or footer-style book progress with chapter ticks.
return function(ctx)
    local Blitbuffer = require("ffi/blitbuffer")
    local LineWidget = require("ui/widget/linewidget")
    local Size = require("ui/size")
    local Geom = require("ui/geometry")
    local Screen = require("device").screen
    local ReaderStatusBar = require("common/reader/status_bar")
    local zen_plugin, getPageInfo, getProgressRatio = ctx.plugin, ctx.getPageInfo, ctx.getProgressRatio

    local function getChapterTicks(doc_ctx)
        local ui = doc_ctx and doc_ctx.ui
        local document = ui and ui.document
        local toc = ui and ui.toc
        if not (document and toc and type(toc.getTocTicksFlattened) == "function") then
            return nil
        end

        local ticks = toc:getTocTicksFlattened()
        local last = type(document.getPageCount) == "function" and document:getPageCount() or nil
        if type(ticks) ~= "table" or not last or last <= 0 then return nil end

        if type(document.hasHiddenFlows) == "function" and document:hasHiddenFlows() then
            local current = select(3, getPageInfo(doc_ctx))
            if not current then return nil end
            local flow = document:getPageFlow(current)
            -- ReaderToc replaces its ticks table on rerender/reset, which also invalidates this.
            local cache = ui._zen_top_bar_flow_ticks
            if not (cache and cache.ticks == ticks and cache.flow == flow) then
                local flow_ticks = {}
                for _i, pageno in ipairs(ticks) do
                    if document:getPageFlow(pageno) == flow then
                        flow_ticks[#flow_ticks + 1] = document:getPageNumberInFlow(pageno)
                    end
                end
                cache = { ticks = ticks, flow = flow, flow_ticks = flow_ticks,
                    last = document:getTotalPagesInFlow(flow) }
                ui._zen_top_bar_flow_ticks = cache
            end
            return cache.flow_ticks, cache.last
        end
        return ticks, last
    end

    local function paintBottomBorder(bb, x, y, width, cfg, doc_ctx)
        local document = doc_ctx and doc_ctx.ui and doc_ctx.ui.document
        local left_margin, right_margin = ReaderStatusBar.getHorizontalMargins(document, Screen:scaleBySize(10), zen_plugin)
        local line_w = math.max(0, width - left_margin - right_margin)
        if line_w <= 0 then return end
        local line_h = Size.line.medium
        if type(cfg) == "table" and cfg.bottom_border_progress == true then
            bb:paintRect(x + left_margin, y, line_w, line_h, Blitbuffer.COLOR_LIGHT_GRAY)
            local percent = getProgressRatio(doc_ctx)
            if percent and percent > 0 then
                local progress_w = math.ceil(line_w * percent)
                if progress_w > line_w then progress_w = line_w end
                bb:paintRect(x + left_margin, y, progress_w, line_h, Blitbuffer.COLOR_GRAY_5)
            end
            if cfg.show_chapter_marks == true then
                local ticks, last = getChapterTicks(doc_ctx)
                if ticks and last and last > 0 then
                    local tick_w = Screen:scaleBySize(2)
                    for _i, tick in ipairs(ticks) do
                        local ratio = tonumber(tick) and tick / last or nil
                        if ratio and ratio >= 0 and ratio <= 1 then
                            local tick_x = math.floor(line_w * ratio)
                            if tick_x + tick_w > line_w then tick_x = line_w - tick_w end
                            bb:paintRect(x + left_margin + tick_x, y, tick_w, line_h,
                                Blitbuffer.COLOR_BLACK)
                        end
                    end
                end
            end
        else
            local border = LineWidget:new{
                dimen = Geom:new{ w = line_w, h = line_h },
            }
            border:paintTo(bb, x + left_margin, y)
        end
    end

    ctx.paintBottomBorder = paintBottomBorder
end
