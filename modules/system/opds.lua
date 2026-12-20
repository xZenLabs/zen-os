-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- ZenOS OPDS browser enhancements, applied on the first OPDSBrowser:init so the
-- large patch body (opds/browser) stays off the boot path.

---@param plugin ZenPlugin
local function apply_opds(plugin)
    local ok_opds, OPDSBrowser = pcall(require, "opdsbrowser")
    if not ok_opds or type(OPDSBrowser) ~= "table" then return end
    if OPDSBrowser._zen_opds_patched or OPDSBrowser._zen_opds_deferred then return end
    OPDSBrowser._zen_opds_deferred = true

    local orig_init = OPDSBrowser.init
    OPDSBrowser.init = function(self, ...)
        -- Restore first so the body wraps the real init.
        OPDSBrowser.init = orig_init
        local ok, err = pcall(require("modules/system/opds/browser"), plugin)
        if not ok then
            require("common/core/zen_logger").new("opds").warn("global patch failed", "opds", err)
        end
        return OPDSBrowser.init(self, ...)
    end
end

return { apply = apply_opds }
