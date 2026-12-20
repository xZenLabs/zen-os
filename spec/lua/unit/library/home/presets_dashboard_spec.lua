-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

local Sandbox = require("runtime_sandbox")

describe("Home dashboard preset", function()
    it("packs its boxed tiles into four rows with room to spare", function()
        local sandbox = Sandbox.enter()
        local ok, err = pcall(function()
            local Presets = require("modules/library/home/presets")
            local Registry = require("modules/library/home/components/registry")
            local Layout = require("modules/library/home/layout")
            local page
            for _i, preset in ipairs(Presets.getBuiltinPresets()) do
                if preset.name == Presets.DASHBOARD_PRESET_NAME then page = preset.home_page end
            end
            assert.is_table(page)
            assert.same({ color = "mixed", border = "darker" }, page.rows.box)
            local items = {}
            for _i, id in ipairs(page.rows.order) do
                local comp = page.rows.enabled[id] and Registry.get(id)
                if comp then
                    local mcfg = page.modules[id]
                    items[#items + 1] = setmetatable({ id = id, type = comp.id,
                        _home_units = Registry.sizeUnits(comp, mcfg),
                        _home_w = Registry.itemWidth(comp, mcfg) }, { __index = comp })
                end
            end
            assert.equals(12, #items)
            local rows, overflow = Layout.pack(items, Registry.CAPACITY_UNITS, 0)
            assert.same({}, overflow)
            local shape = {}
            for i, row in ipairs(rows) do shape[i] = #row.items end
            assert.same({ 2, 2, 2, 6 }, shape)
            assert.equals("library_authors", page.modules.stat_2.field)
            for _i, id in ipairs({ "reading", "up_next", "tbr" }) do assert.equals("center", page.modules[id].align) end
        end)
        sandbox.leave()
        assert(ok, err)
    end)
end)
