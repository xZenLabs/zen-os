-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Page turns refresh the whole screen with "partial", which REAGL/Kaleido panels run as a full
-- update that re-drives unchanged bar pixels. Bars get "ui" (changed pixels only); flashes stay whole.
local function apply_reader_bar_refresh()
    local ReaderView = require("apps/reader/modules/readerview")
    local UIManager = require("ui/uimanager")
    local Geom = require("ui/geometry")
    local Screen = require("device").screen

    local function band(y, h) return Geom:new{ x = 0, y = y, w = Screen:getWidth(), h = h } end

    -- Runs after every widget painted, so bar geometry is this cycle's.
    local function split(view, stale_header)
        local stack = UIManager._refresh_stack
        local w, h = Screen:getWidth(), Screen:getHeight()
        local header = view._zen_header_dimen -- top bar sets a new dimen on each paint
        local top = header and not rawequal(header, stale_header) and header.y == 0 and header.h or 0
        local footer = view.footer_visible and view.footer and view.footer.footer_content
        local bottom = footer and footer.dimen and footer.dimen.y or h
        if not stack or (top == 0 and bottom >= h) or bottom <= top then return end
        for i, refresh in ipairs(stack) do
            local r = refresh.region
            -- Dithered (colour) content needs the Kaleido waveform, which "ui" skips.
            if refresh.mode == "partial" and not refresh.dither
                    and r.x == 0 and r.y == 0 and r.w == w and r.h == h then
                -- New Geom: the queued region may be a caller's dimen. Body first: REAGL waits on the last marker.
                refresh.region = band(top, bottom - top)
                if bottom < h then table.insert(stack, i + 1, { mode = "ui", region = band(bottom, h - bottom), dither = refresh.dither }) end
                if top > 0 then table.insert(stack, i + 1, { mode = "ui", region = band(0, top), dither = refresh.dither }) end
                return
            end
        end
    end

    local paintTo = ReaderView.paintTo
    ReaderView.paintTo = function(self, bb, x, y)
        local header = self._zen_header_dimen
        paintTo(self, bb, x, y)
        if bb == Screen.bb then
            UIManager:setDirty(nil, function() split(self, header) end)
        end
    end
end

return { apply = apply_reader_bar_refresh }
