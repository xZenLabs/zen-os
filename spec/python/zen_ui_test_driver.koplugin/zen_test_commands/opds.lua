-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- OPDS browser commands.
local Event = require("ui/event")
local UIManager = require("ui/uimanager")

local function open_browser()
    for index = #UIManager._window_stack, 1, -1 do
        local widget = UIManager._window_stack[index].widget
        if type(widget) == "table" and widget.genItemTableFromRoot then return widget end
    end
end

return {
    open_opds = function()
        UIManager:broadcastEvent(Event:new("ShowOPDSCatalog"))
        return { ok = open_browser() ~= nil }
    end,
    -- params.select: the title of an item to open, as a tap would.
    opds_state = function(params)
        local browser = open_browser()
        if not browser then return { ok = true, open = false } end
        if type(params.select) == "string" then
            for _i, item in ipairs(browser.item_table or {}) do
                if item.text == params.select then
                    browser:onMenuSelect(item)
                    break
                end
            end
        end
        local items, header = {}, {}
        for index, item in ipairs(browser.item_table or {}) do items[index] = item.text end
        for index, button in ipairs(browser._zen_opds_header_buttons or {}) do header[index] = button._zen_opds_focus_id end
        local title_bar = browser.title_bar
        return {
            ok = true,
            open = true,
            patched = browser._zen_opds_patched == true,
            depth = #(browser.paths or {}),
            catalog = browser.catalog_title,
            items = items,
            header = header,
            status_bar = title_bar ~= nil and title_bar._zen_opds_status ~= nil,
            cover_size = browser._zen_cover_size,
        }
    end,
}
