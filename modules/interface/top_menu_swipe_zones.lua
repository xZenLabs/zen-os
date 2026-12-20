-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

local Features = require("common/core/features")
local Gestures = require("common/core/gestures")

---@param zen_plugin ZenPlugin
local function apply_top_menu_swipe_zones(zen_plugin)

    -- Ask for the tab by id: onShowMenu wrappers add and remove tabs before TouchMenu:init resolves it.
    for _i, menu_class in ipairs({
        require("apps/reader/modules/readermenu"),
        require("apps/filemanager/filemanagermenu"),
    }) do
        local remembered = menu_class._getTabIndexFromLocation -- without a gesture: the last tab
        menu_class._getTabIndexFromLocation = function(self, ges)
            local tab = Gestures.topSwipeTab(ges)
            local index = remembered(self)
            return tab and { tab = tab, fallback = index } or index
        end
    end

    local function find_tab(menu, id)
        for i, tab in ipairs(menu.tab_item_table or {}) do
            if tab.id == id then return i end
        end
    end

    local function feature(key)
        return Features.enabled(zen_plugin, key)
    end

    local function default_tab(menu)
        local launcher = feature("app_launcher") and find_tab(menu, "app_launcher")
        if launcher and require("modules/interface/app_launcher/model").ensure().open_first == true then
            return launcher
        end
        return feature("quick_settings") and find_tab(menu, "quicksettings") or nil
    end

    -- Sole owner of the tab a top menu opens on.
    local TouchMenu = require("ui/widget/touchmenu")
    local orig_init = TouchMenu.init
    function TouchMenu:init(...)
        local request = self.last_index
        local tab = type(request) == "table" and find_tab(self, request.tab)
        if type(request) == "table" then request = request.fallback end
        self.last_index = tab or default_tab(self) or request
        return orig_init(self, ...)
    end
end

return { apply = apply_top_menu_swipe_zones }
