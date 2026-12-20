-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Header: top padding, the optional status row and its refreshes.
return function(ctx)
    local UIManager = require("ui/uimanager")
    local VerticalGroup = require("ui/widget/verticalgroup")
    local VerticalSpan = require("ui/widget/verticalspan")
    local Screen = require("device").screen
    local PageBrowserWidget = ctx.PageBrowserWidget
    local _plugin_ref = ctx.plugin

    local function pad_header(pbw)
        if pbw._zen_header_top_padding then return end
        pbw._zen_header_top_padding = Screen:scaleBySize(16)
        local config = _plugin_ref and _plugin_ref.config
        if config and config.features.status_bar == true
                and require("common/ui/status_bar_registry").hasItems(config.status_bar)
                and (not config.page_browser or config.page_browser.show_status_bar ~= false) then
            local shared = require("common/core/shared_state")
            local build = shared.get(_plugin_ref, "buildStatusRow")
            if build then
                pbw._zen_build_status_row = function()
                    return build(pbw.dimen.w, {
                        row_height = 18,
                        show_bottom_border = config.status_bar and config.status_bar.show_bottom_border == true,
                    })
                end
                pbw._zen_status_row = pbw._zen_build_status_row()
                pbw._zen_status_regions = shared.get(_plugin_ref, "statusRowRefreshRegions")
            end
        end
        pbw._zen_header_top_inset = pbw._zen_status_row
            and Screen:scaleBySize(6) or pbw._zen_header_top_padding
        pbw._zen_header_offset = pbw._zen_header_top_inset
            + (pbw._zen_status_row and pbw._zen_status_row:getSize().h + Screen:scaleBySize(4) or 0)
        pbw.title_bar_h = pbw.title_bar_h + pbw._zen_header_offset
    end

    local function header(pbw)
        local inset = pbw._zen_header_top_inset
        -- Without a status row, split the inset so the tabs sit centered in the header.
        local top = pbw._zen_status_row and inset or math.floor(inset / 2)
        local group = VerticalGroup:new{ align = "center", VerticalSpan:new{ width = top } }
        if pbw._zen_status_row then
            group[#group + 1] = pbw._zen_status_row
            group[#group + 1] = VerticalSpan:new{ width = Screen:scaleBySize(4) }
        end
        group[#group + 1] = pbw.title_bar
        if not pbw._zen_status_row then group[#group + 1] = VerticalSpan:new{ width = inset - top } end
        pbw._zen_header = group
        return group
    end

    function PageBrowserWidget:_zen_status_refresh()
        if self._zen_closed or not self._zen_status_row then return end
        local stack = UIManager._window_stack
        local top = stack and stack[#stack]
        if not top or top.widget ~= self then return end
        local previous = self._zen_status_row
        local current = self._zen_build_status_row()
        if #self._zen_status_regions(previous, current) == 0 then current:free(); return end
        local bounds = previous.dimen:copy()
        current.dimen = bounds
        self._zen_header[2] = current
        self._zen_status_row = current
        previous:free()
        UIManager:setDirty(self, "ui", bounds)
    end

    for _i, name in ipairs({ "onResume", "onNetworkConnected", "onNetworkDisconnected",
            "onNetworkStateChanged", "onCharging", "onNotCharging" }) do
        local original = PageBrowserWidget[name]
        PageBrowserWidget[name] = function(self, ...)
            local result = original and original(self, ...)
            self:_zen_status_refresh()
            return result
        end
    end

    ctx.pad_header, ctx.header = pad_header, header
end
