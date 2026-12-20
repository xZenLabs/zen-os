-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- The loader's contract with a manifest. The real manifest's order is pinned by feature_order_spec.
local State = require("common/core/state")
describe("feature loader", function()
    local LOGGER, TRIGGER = "common/core/zen_logger", "spec_loader/trigger"
    local Loader, plugin, log, warnings, modules, saved

    local function searcher(name)
        if modules[name] ~= nil then
            return function() return modules[name] end
        elseif name == TRIGGER then
            return function()
                log[#log + 1] = "load trigger"
                return {}
            end
        end
    end

    -- A feature module that logs its name when applied.
    local function feature(name, apply)
        modules["spec_loader/" .. name] = { apply = function(...)
            log[#log + 1] = name
            if apply then return apply(...) end
        end }
        return "spec_loader/" .. name
    end

    local function applied() return State.runtime_patches or {} end

    before_each(function()
        saved = {
            logger = package.loaded[LOGGER], loader = package.loaded["common/core/loader"],
            plugin = rawget(_G, "__ZEN_UI_PLUGIN"), applied = State.runtime_patches,
        }
        log, warnings, modules = {}, {}, {}
        plugin = { config = { features = { flagged_on = true, flagged_off = false } } }
        _G.__ZEN_UI_PLUGIN, State.runtime_patches = nil, nil
        table.insert(package.loaders, 2, searcher)
        ZenSpec.replace(LOGGER, { new = function()
            return { warn = function(...) warnings[#warnings + 1] = { ... } end }
        end })
        ZenSpec.unload("common/core/loader")
        Loader = require("common/core/loader")
    end)

    after_each(function()
        table.remove(package.loaders, 2)
        for name in pairs(modules) do package.loaded[name] = nil end
        package.loaded[TRIGGER], package.preload[TRIGGER] = nil, nil
        package.loaded[LOGGER], package.loaded["common/core/loader"] = saved.logger, saved.loader
        _G.__ZEN_UI_PLUGIN, State.runtime_patches = saved.plugin, saved.applied
    end)

    it("applies rows in order with the plugin, as their argument only (no global)", function()
        local seen = {}
        local function record(given) seen[#seen + 1] = { given, rawget(_G, "__ZEN_UI_PLUGIN") } end
        _G.__ZEN_UI_PLUGIN = "previous"
        Loader.boot({
            { id = "first", file = feature("first", record) },
            { id = "step", run = function(given)
                log[#log + 1] = "step"
                record(given)
            end },
            { id = "last", file = feature("last", record) },
        }, plugin)
        assert.same({ "first", "step", "last" }, log)
        assert.same({ { plugin, "previous" }, { plugin, "previous" }, { plugin, "previous" } }, seen)
        assert.equals("previous", rawget(_G, "__ZEN_UI_PLUGIN"))
    end)

    it("reads `when` before it loads the file", function()
        Loader.boot({
            { id = "always", file = feature("always") },
            { id = "flagged_on", file = feature("flagged_on"), when = "feature" },
            { id = "flagged_off", file = feature("flagged_off"), when = "feature" },
            { id = "flag_missing", file = feature("flag_missing"), when = "feature" },
            { id = "chosen", file = feature("chosen"), when = function(given) return given == plugin end },
            { id = "refused", file = feature("refused"), when = function() return false end },
            { id = "manual", file = feature("manual"), when = "on_demand" },
        }, plugin)
        assert.same({ "always", "flagged_on", "chosen" }, log)
        for _i, name in ipairs({ "flagged_off", "flag_missing", "refused", "manual" }) do
            assert.is_nil(package.loaded["spec_loader/" .. name], name)
        end
        assert.same({}, warnings)
    end)

    it("defers `after_require` rows to that module's first load, neighbours as one unit", function()
        local OnRequire = require("common/core/on_require")
        local when_loaded = OnRequire.whenLoaded
        finally(function() OnRequire.whenLoaded = when_loaded end)
        function OnRequire.whenLoaded(name, fn)
            log[#log + 1] = "defer"
            return when_loaded(name, fn)
        end
        Loader.boot({
            { id = "boot_a", file = feature("boot_a") },
            { id = "lazy_a", file = feature("lazy_a"), after_require = TRIGGER },
            { id = "boot_b", file = feature("boot_b") },
            { id = "lazy_b", file = feature("lazy_b"), after_require = TRIGGER },
            -- Read when the trigger loads: the flag is switched on after boot.
            { id = "late_flag", file = feature("late_flag"), after_require = TRIGGER, when = "feature" },
            { id = "boot_c", file = feature("boot_c") },
        }, plugin)
        assert.same({ "boot_a", "defer", "boot_b", "defer", "boot_c" }, log)

        plugin.config.features.late_flag = true
        log = {}
        require(TRIGGER)
        assert.same({ "load trigger", "lazy_a", "lazy_b", "late_flag" }, log)
    end)

    it("applies `after_require` rows on the spot when the module is already loaded", function()
        ZenSpec.replace(TRIGGER, {})
        Loader.boot({
            { id = "lazy", file = feature("lazy"), after_require = TRIGGER },
            { id = "boot", file = feature("boot") },
        }, plugin)
        assert.same({ "lazy", "boot" }, log)
    end)

    describe("with ReaderUI loaded before any book (Rakuyomi)", function()
        local READERUI = "apps/reader/readerui"
        local OnRequire, ReaderUI, manifest

        before_each(function()
            OnRequire = require("common/core/on_require")
            ReaderUI = { showReader = function() log[#log + 1] = "show" end }
            ZenSpec.replace(READERUI, ReaderUI)
            manifest = {
                -- Like the opening banner: wraps showReader from a ReaderUI callback.
                { id = "banner_row", file = feature("banner_row", function()
                    OnRequire.whenLoaded(READERUI, function()
                        local show = ReaderUI.showReader
                        ReaderUI.showReader = function(...)
                            log[#log + 1] = "banner"
                            return show(...)
                        end
                    end)
                end) },
                { id = "lazy", file = feature("lazy"), after_require = READERUI },
            }
        end)

        after_each(function() OnRequire.release(READERUI) end)

        it("holds its patches for the first showReader, which then goes through their wraps", function()
            Loader.boot(manifest, plugin)
            assert.same({ "banner_row" }, log)
            ReaderUI:showReader()
            assert.same({ "banner_row", "lazy", "banner", "show" }, log)
            ReaderUI:showReader()
            assert.same({ "banner_row", "lazy", "banner", "show", "banner", "show" }, log)
        end)

        it("releases them for a reader's instance when a book opens without showReader", function()
            Loader.boot(manifest, plugin)
            Loader.boot(manifest, { config = plugin.config, ui = { document = {} } })
            assert.same({ "banner_row", "lazy" }, log)
        end)

        it("applies them on the spot when the first instance is a reader's", function()
            plugin.ui = { document = {} }
            Loader.boot(manifest, plugin)
            assert.same({ "banner_row", "lazy" }, log)
        end)
    end)

    it("records tracked rows, and skips a `once` row that is already recorded", function()
        State.runtime_patches = { again = true, once = true }
        Loader.boot({
            { id = "untracked", file = feature("untracked") },
            { id = "tracked", file = feature("tracked"), track = true },
            { id = "again", file = feature("again"), track = true },
            { id = "once", file = feature("once"), track = "once" },
            { id = "once_new", file = feature("once_new"), track = "once" },
            { id = "refused", file = feature("refused"), track = true, when = function() return false end },
        }, plugin)
        assert.same({ "untracked", "tracked", "again", "once_new" }, log)
        assert.same({ again = true, once = true, once_new = true, tracked = true }, applied())
    end)

    it("warns about a row that fails, leaves it unrecorded and carries on", function()
        modules["spec_loader/shapeless"] = {}
        Loader.boot({
            { id = "missing", file = "spec_loader/missing", track = true },
            { id = "shapeless", file = "spec_loader/shapeless", track = true },
            { id = "broken", file = feature("broken", function() error("apply broke") end), track = true },
            { id = "condition", file = feature("condition"), when = function() error("when broke") end },
            { id = "step", run = function() error("step broke") end },
            { id = "fine", file = feature("fine"), track = true },
        }, plugin)
        assert.same({ "broken", "fine" }, log)
        assert.same({ fine = true }, applied())
        assert.equals(5, #warnings)
        assert.same({ "missing", "shapeless", "broken", "condition", "step" },
            { warnings[1][2], warnings[2][2], warnings[3][2], warnings[4][2], warnings[5][2] })
        assert.matches("apply broke", warnings[3][3], 1, true)
        assert.is_nil(rawget(_G, "__ZEN_UI_PLUGIN"))
    end)

    it("logs each failure once, with the traceback of where it broke", function()
        local function deep_failure() error("deep failure") end
        Loader.boot({
            { id = "broken", file = feature("broken", function() deep_failure() end) },
            { id = "step", run = function() deep_failure() end },
            { id = "missing", file = "spec_loader/missing" },
        }, plugin)
        assert.equals(3, #warnings)
        for index, id in ipairs({ "broken", "step", "missing" }) do
            assert.equals(id, warnings[index][2])
            assert.matches("stack traceback:", warnings[index][3], 1, true)
        end
        assert.matches("loader_spec.lua:%d+: deep failure", warnings[1][3])
        assert.matches("spec_loader/missing", warnings[3][3], 1, true)
    end)

    describe("takeFailures", function()
        local function broken(name) return feature(name, function() error(name .. " broke") end) end

        it("names the rows that failed, once, and is nil when none did", function()
            Loader.boot({
                { id = "first", file = broken("first") },
                { id = "fine", file = feature("fine") },
                { id = "condition", file = feature("condition"), when = function() error("when broke") end },
                { id = "step", run = function() error("step broke") end },
                { id = "refused", file = feature("refused"), when = function() return false end },
            }, plugin)
            assert.same({ "first", "condition", "step" }, Loader.takeFailures())
            assert.is_nil(Loader.takeFailures())
        end)

        it("is nil when every row applied", function()
            Loader.boot({ { id = "fine", file = feature("fine") } }, plugin)
            assert.is_nil(Loader.takeFailures())
        end)

        it("holds a deferred batch's failures until that batch runs", function()
            Loader.boot({
                { id = "boot_broken", file = broken("boot_broken") },
                { id = "lazy_broken", file = broken("lazy_broken"), after_require = TRIGGER },
                { id = "lazy_fine", file = feature("lazy_fine"), after_require = TRIGGER },
            }, plugin)
            assert.same({ "boot_broken" }, Loader.takeFailures())
            require(TRIGGER)
            assert.same({ "lazy_broken" }, Loader.takeFailures())
        end)

        it("counts deferred rows that run at boot with the boot rows", function()
            ZenSpec.replace(TRIGGER, {})
            Loader.boot({
                { id = "lazy_broken", file = broken("lazy_broken"), after_require = TRIGGER },
                { id = "boot_broken", file = broken("boot_broken") },
            }, plugin)
            assert.same({ "lazy_broken", "boot_broken" }, Loader.takeFailures())
        end)

        it("leaves out a switch that fails to apply: settings ask for a restart instead", function()
            local manifest = { { id = "broken", file = broken("broken"), toggle = true } }
            assert.is_false(Loader.ensure(manifest, plugin, "broken"))
            assert.is_nil(Loader.takeFailures())
        end)
    end)

    it("applies only the rows marked `safe` in safe mode, in their order", function()
        ZenSpec.replace(TRIGGER, {})
        Loader.boot({
            { id = "first", file = feature("first"), safe = true },
            { id = "risky", file = feature("risky") },
            { id = "lazy", file = feature("lazy"), after_require = TRIGGER },
            { id = "step", run = function() log[#log + 1] = "step" end, safe = true },
            { id = "flagged_off", file = feature("flagged_off"), when = "feature", safe = true },
        }, plugin, true)
        assert.same({ "first", "step" }, log)
    end)

    it("boots once per process", function()
        local manifest = { { id = "only", file = feature("only") } }
        Loader.boot(manifest, plugin)
        Loader.boot(manifest, { config = {} })
        assert.same({ "only" }, log)
    end)

    describe("ensure", function()
        local manifest

        before_each(function()
            manifest = {
                { id = "live", file = feature("live"), toggle = true },
                -- A switch applies it whatever `when` and `after_require` say.
                { id = "lazy", file = feature("lazy"), toggle = true, when = "feature", after_require = TRIGGER },
                { id = "fixed", file = feature("fixed"), track = true },
                { id = "broken", file = feature("broken", function() error("apply broke") end), toggle = true },
            }
        end)

        it("applies a `toggle` row once and records it", function()
            assert.is_true(Loader.ensure(manifest, plugin, "live"))
            assert.is_true(Loader.ensure(manifest, plugin, "lazy"))
            assert.is_true(Loader.ensure(manifest, plugin, "live"))
            assert.same({ "live", "lazy" }, log)
            assert.same({ lazy = true, live = true }, applied())
        end)

        it("leaves rows without `toggle`, and ids it does not know, alone", function()
            assert.is_true(Loader.ensure(manifest, plugin, "fixed"))
            assert.is_true(Loader.ensure(manifest, plugin, "unknown"))
            assert.same({}, log)
            assert.same({}, applied())
        end)

        it("is false when the feature fails, which leaves it unrecorded", function()
            assert.is_false(Loader.ensure(manifest, plugin, "broken"))
            assert.same({}, applied())
            assert.equals(1, #warnings)
        end)
    end)
end)
