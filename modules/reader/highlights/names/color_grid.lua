-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Highlight color pickers in a grid filled column by column (Reader > Highlight > Color picker layout),
-- paged when the colors outgrow it.
local M = {}

---@param cfg table? config.highlight_lookup
---@return number columns, number rows
function M.size(cfg)
    cfg = cfg or {}
    return tonumber(cfg.color_columns) or 1, tonumber(cfg.color_rows) or 12
end

---@param plugin ZenPlugin
function M.apply(plugin)
    local ok, ButtonSelector = pcall(require, "ui/widget/buttonselector") -- absent in v2026.03
    if not ok or ButtonSelector._zen_color_grid then return end
    ButtonSelector._zen_color_grid = true
    local ButtonDialog = require("ui/widget/buttondialog")
    local UIManager = require("ui/uimanager")
    local Screen = require("device").screen
    local orig_init = ButtonSelector.init
    ButtonSelector.init = function(self, ...)
        local values = self.values or {}
        local columns, rows = M.size(plugin.config and plugin.config.highlight_lookup)
        local colored = self.bg_colors or values[1] and values[1][3]
        if not colored or self.multi_choice or columns == 1 and #values <= rows then
            return orig_init(self, ...)
        end
        orig_init(self, ...)
        local per_page = columns * rows
        local pages = math.ceil(#values / per_page)
        if not self._zen_page then
            self._zen_page = 1
            for i, value in ipairs(values) do
                if value[2] == self.current_value then self._zen_page = math.ceil(i / per_page) end
            end
        end
        local page = math.min(self._zen_page, pages)
        local first = (page - 1) * per_page
        local count = math.min(per_page, #values - first)
        local used_cols = math.ceil(count / rows)
        local grid = {}
        for row = 1, math.min(rows, count) do
            grid[row] = {}
            for col = 1, used_cols do
                local index = (col - 1) * rows + row
                grid[row][col] = index <= count and self.buttons[first + index][1] or { text = "", enabled = false }
            end
        end
        for i = #values + 1, #self.buttons do grid[#grid + 1] = self.buttons[i] end
        if pages > 1 then
            local function turn(to)
                self._zen_page = to
                UIManager:close(self)
                self:init()
                UIManager:show(self)
            end
            grid[#grid + 1] = {
                { icon = "chevron.left", id = "zen_color_prev", enabled = page > 1, callback = function() turn(page - 1) end },
                { text = page .. " / " .. pages, enabled = false },
                { icon = "chevron.right", id = "zen_color_next", enabled = page < pages, callback = function() turn(page + 1) end },
            }
        end
        self.buttons = grid
        self.width = math.floor(math.min(Screen:getWidth(), Screen:getHeight()) * math.min(0.95, 0.15 + 0.25 * used_cols))
        return ButtonDialog.init(self)
    end
end

return M
