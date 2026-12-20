-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Physical Home in KOReader's Cloud storage browser, which registers no Home key handler: close it at any
-- depth and return to the default navbar tab, as the library views do.

local State = require("common/core/state")
local function patch_cloud_storage()
    local CloudStorage = require("apps/cloudstorage/cloudstorage")
    if CloudStorage._zen_home_patched then return end
    CloudStorage._zen_home_patched = true

    local Device = require("device")
    local UIManager = require("ui/uimanager")

    local orig_init = CloudStorage.init
    function CloudStorage:init()
        orig_init(self)
        if Device:hasKeys() then
            self.key_events = self.key_events or {}
            self.key_events.Home = { { "Home" } }
        end
    end

    function CloudStorage:onHome()
        UIManager:close(self)
        local open_default = State.navbar_open_default_tab
        if type(open_default) == "function" then
            open_default()
        end
        return true
    end
end

-- Patch when KOReader first opens Cloud storage.
local function apply_cloud_storage_home()
    require("common/core/on_require").whenLoaded("apps/cloudstorage/cloudstorage", patch_cloud_storage)
end

return { apply = apply_cloud_storage_home }
