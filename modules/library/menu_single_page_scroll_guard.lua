-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

local State = require("common/core/state")
local function apply_menu_single_page_scroll_guard()
    -- On a single-page Menu, onNextPage/onPrevPage resolve to page 1 and repaint everything (a visible flash), so
    -- consume the event. Swipes, Menu:onSwipe, page-turn keys and the chevrons all go through these methods.
    local Menu = require("ui/widget/menu")
    if Menu._zen_single_page_guard_patched then return end
    Menu._zen_single_page_guard_patched = true

    local orig_next = Menu.onNextPage
    local orig_prev = Menu.onPrevPage

    Menu.onNextPage = function(self)
        if (self.page_num or 1) <= 1 then return true end
        return orig_next(self)
    end

    Menu.onPrevPage = function(self)
        if (self.page_num or 1) <= 1 then return true end
        return orig_prev(self)
    end

    -- Swallow FileChooser item taps for 1.5 s after the setup guide or a Zen screen closes.
    local ok_fc, FileChooser = pcall(require, "ui/widget/filechooser")
    if ok_fc and not FileChooser._zen_tap_cooldown_patched then
        FileChooser._zen_tap_cooldown_patched = true
        local orig_select = FileChooser.onMenuSelect
        FileChooser.onMenuSelect = function(fc_self, item)
            if State.quickstart_just_closed then return true end
            return orig_select and orig_select(fc_self, item)
        end
    end
end

return { apply = apply_menu_single_page_scroll_guard }
