-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

local Geom = require("ui/geometry")

describe("reader bar refresh", function()
    local W, H = 1200, 1600
    local screen_bb = {}
    local UIManager, view, saved
    local replaced = { "apps/reader/modules/readerview", "ui/uimanager", "device" }

    local function full() return Geom:new{ x = 0, y = 0, w = W, h = H } end

    -- Queue a refresh, paint the reader like UIManager:_repaint, then drain refresh funcs.
    local function paint(mode, region, opts)
        opts = opts or {}
        UIManager._refresh_stack = { { mode = mode, region = region or full(), dither = opts.dither } }
        view:paintTo(opts.bb or screen_bb, 0, 0)
        for _i, fn in ipairs(UIManager._refresh_func_stack) do fn() end
        UIManager._refresh_func_stack = {}
        local out = {}
        for _i, r in ipairs(UIManager._refresh_stack) do
            out[#out + 1] = { r.mode, r.region.y, r.region.h, r.dither }
        end
        return out
    end

    before_each(function()
        saved = {}
        for _i, name in ipairs(replaced) do saved[name] = package.loaded[name] end
        UIManager = {
            _refresh_func_stack = {},
            setDirty = function(self, widget, fn)
                assert.is_nil(widget)
                table.insert(self._refresh_func_stack, fn)
            end,
        }
        local ReaderView = {
            paintTo = function(self, bb)
                if self.top_bar and bb == screen_bb then
                    self._zen_header_dimen = Geom:new{ x = 0, y = 0, w = W, h = 43 }
                end
            end,
        }
        ZenSpec.replace("apps/reader/modules/readerview", ReaderView)
        ZenSpec.replace("ui/uimanager", UIManager)
        ZenSpec.fake("device", { screen = {
            bb = screen_bb,
            getWidth = function() return W end,
            getHeight = function() return H end,
        } })
        ZenSpec.unload("modules/reader/bar_refresh")
        ZenSpec.applyFeature("modules/reader/bar_refresh")
        view = setmetatable({
            top_bar = true,
            footer_visible = true,
            footer = { footer_content = { dimen = Geom:new{ x = 0, y = 1570, w = W, h = 30 } } },
        }, { __index = ReaderView })
    end)

    after_each(function()
        for _i, name in ipairs(replaced) do package.loaded[name] = saved[name] end
        ZenSpec.unload("modules/reader/bar_refresh")
    end)

    it("refreshes the bars without the page-turn waveform", function()
        local queued = full() -- a caller's own dimen must survive the split
        assert.same({
            { "partial", 43, 1527 },
            { "ui", 0, 43 },
            { "ui", 1570, 30 },
        }, paint("partial", queued))
        assert.same(full(), queued)
    end)

    it("splits only around the bars painted in this cycle", function()
        view.top_bar = false
        view._zen_header_dimen = Geom:new{ x = 0, y = 0, w = W, h = 43 } -- stale, from an earlier paint
        assert.same({ { "partial", 0, 1570 }, { "ui", 1570, 30 } }, paint("partial"))
        view.footer_visible = false
        assert.same({ { "partial", 0, H } }, paint("partial"))
        view.top_bar = true
        assert.same({ { "partial", 43, 1557 }, { "ui", 0, 43 } }, paint("partial"))
    end)

    it("leaves flashes, regional, offscreen and colour refreshes alone", function()
        assert.same({ { "full", 0, H } }, paint("full"))
        assert.same({ { "fast", 0, H } }, paint("fast"))
        assert.same({ { "partial", 100, 200 } }, paint("partial", Geom:new{ x = 0, y = 100, w = W, h = 200 }))
        assert.same({ { "partial", 0, H } }, paint("partial", nil, { bb = {} }))
        assert.same({ { "partial", 0, H, true } }, paint("partial", nil, { dither = true }))
    end)
end)
