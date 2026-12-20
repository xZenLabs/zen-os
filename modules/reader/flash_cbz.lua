-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

---@param plugin ZenPlugin
local function apply_reader_flash_cbz(plugin)
    local ReaderView = require("apps/reader/modules/readerview")
    local ReaderPaging = require("apps/reader/modules/readerpaging")
    local UIManager = require("ui/uimanager")

    -- Cached per view; recomputed only when the document path changes.
    local function is_cbz(view)
        local file = view.document.file
        if view._zen_cbz_file ~= file then
            view._zen_cbz_file = file
            view._zen_is_cbz = file:sub(-4):lower() == ".cbz"
        end
        return view._zen_is_cbz
    end

    local function flash_cbz(view)
        local features = plugin and plugin.config and plugin.config.features
        if features and features.reader_flash_cbz == true and is_cbz(view) then
            UIManager:setDirty(view.dialog, "full")
        end
    end

    local orig_onPageUpdate = ReaderView.onPageUpdate
    ReaderView.onPageUpdate = function(self, new_page_no, ...)
        local page_changed = self.state.page ~= new_page_no
        local result = orig_onPageUpdate(self, new_page_no, ...)
        if page_changed then flash_cbz(self) end
        return result
    end

    local orig_onGotoViewRel = ReaderPaging.onGotoViewRel
    ReaderPaging.onGotoViewRel = function(self, ...)
        local page = self.current_page
        local result = orig_onGotoViewRel(self, ...)
        -- Same-page advances do not emit PageUpdate.
        if result and self.current_page == page then flash_cbz(self.view) end
        return result
    end
end

return { apply = apply_reader_flash_cbz }
