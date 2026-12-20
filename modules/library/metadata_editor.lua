-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Builds the Book Info editor on first use; keeps the 1k-line editor off the boot path.
local function build_show_from_book_details(zen_plugin)
    -- Shared with the parts: each builder reads what it needs and adds what it defines.
    local ctx = { zen_plugin = zen_plugin, logger = require("common/core/zen_logger").new("metadata_editor") }
    for _i, part in ipairs({ "providers", "covers", "pickers", "search", "book_details" }) do
        require("modules/library/metadata_editor/" .. part)(ctx)
    end
    return ctx.showFromBookDetails
end

---@param zen_plugin ZenPlugin
local function apply_metadata_editor(zen_plugin)
    local BookInfo = require("apps/filemanager/filemanagerbookinfo")
    if BookInfo._zen_metadata_editor_patched then return end
    BookInfo._zen_metadata_editor_patched = true

    local impl
    function BookInfo:showFromBookDetails(...)
        impl = impl or build_show_from_book_details(zen_plugin)
        return impl(self, ...)
    end
end

return { apply = apply_metadata_editor }
