local Archiver = require("ffi/archiver")
local lfs = require("libs/libkoreader-lfs")
local sha2 = require("ffi/sha2")

-- Drives "Update now" over a real plugins folder: only HTTPS, the UI and injected shell faults are fake.
describe("updater install", function()
    local modules = {
        "modules/settings/zen_updater", "common/core/plugin_root", "common/core/restart", "common/ui/zen_screen",
        "common/core/zen_logger", "config/manager", "ssl.https", "ui/network/manager", "ui/trapper", "ui/uimanager",
        "common/core/package_install", "common/core/files",
    }
    -- Bound by the updater before the swap: once the running tree is gone, a require by path fails.
    local BEFORE_SWAP = { "common/core/restart", "common/core/package_install", "common/core/files" }
    local PLUGIN = "zenos.koplugin"
    local original, real_rename
    local root, plugins, active, staged
    local config, warnings, scheduled, screen, restart_opts, activation

    local function write_file(path, content)
        local file = assert(io.open(path, "wb"))
        file:write(content)
        file:close()
    end

    local function active_version()
        local ok, meta = pcall(dofile, active .. "/_meta.lua")
        return ok and meta.version or nil
    end

    local function plugins_dir_entries()
        local names = {}
        for name in lfs.dir(plugins) do
            if name ~= "." and name ~= ".." then names[#names + 1] = name end
        end
        table.sort(names)
        return names
    end

    local function warned(text)
        for _i, warning in ipairs(warnings) do
            if warning:find(text, 1, true) then return true end
        end
        return false
    end

    --- Offers v999.0.0 as a zip of the plugin folder (the two required files, less `missing`,
    --- plus `stray` as one more entry), then runs "Update now" to the end.
    local function install(missing, stray)
        local source = root .. "/package"
        lfs.mkdir(source)
        for name, content in pairs({ ["_meta.lua"] = 'return { version = "999.0.0" }', ["main.lua"] = "return {}" }) do
            if name == missing then os.remove(source .. "/" .. name) else write_file(source .. "/" .. name, content) end
        end
        local zip_path = root .. "/package.zip"
        local writer = Archiver.Writer:new()
        assert(writer:open(zip_path, "zip"))
        writer:addPath(PLUGIN, source, true)
        assert.is_nil(writer.err)
        if stray then assert(writer:addFileFromMemory(stray, "")) end
        writer:close()
        local file = assert(io.open(zip_path, "rb"))
        local zip = file:read("*a")
        file:close()

        local release = ([[
            [{
                "tag_name":"v999.0.0",
                "prerelease":false,
                "published_at":"2026-07-12T00:00:00Z",
                "assets":[{
                    "name":"zenos.koplugin.zip",
                    "browser_download_url":"https://github.com/xZenLabs/zen-os/releases/download/v999.0.0/zenos.koplugin.zip",
                    "digest":"sha256:%s"
                }]
            }]
        ]]):format(sha2.sha256(zip))
        ZenSpec.replace("ssl.https", { request = function(request)
            if request.url:find("api.github.com", 1, true) then
                request.sink(release)
            elseif request.method ~= "HEAD" then
                request.sink(zip)
                request.sink(nil)
            end
            return 1, 200, {}, "HTTP/1.1 200 OK"
        end })

        scheduled, warnings, restart_opts = {}, {}, nil
        ZenSpec.unload("modules/settings/zen_updater")
        require("modules/settings/zen_updater").run_update({})
        scheduled[1]() -- live check, then the update screen
        assert.are.equal("Update now", screen.button)
        screen._on_button_action()
        scheduled[2]() -- fresh lookup, download, install
    end

    --- The update ended on `subtitle` with the old tree active and nothing left behind.
    local function assert_old_tree_kept(subtitle)
        assert.are.equal(subtitle, screen.subtitle)
        assert.are.equal("OK", screen.button)
        assert.is_true(screen.dismissable)
        assert.are.equal("1.0.0", active_version())
        assert.is_truthy(lfs.attributes(active .. "/common/restart.lua"))
        assert.are.same({ PLUGIN }, plugins_dir_entries())
        assert.is_nil(restart_opts)
        assert.is_nil(config.updater.just_updated_version)
    end

    before_each(function()
        original = {}
        for _i, name in ipairs(modules) do original[name] = package.loaded[name] end

        root = os.tmpname()
        os.remove(root)
        plugins = root .. "/plugins"
        active = plugins .. "/" .. PLUGIN
        staged = plugins .. "/.zenos_update_stage/" .. PLUGIN
        for _i, dir in ipairs({ root, plugins, active, active .. "/common" }) do assert(lfs.mkdir(dir)) end
        write_file(active .. "/_meta.lua", 'return { version = "1.0.0" }')
        write_file(active .. "/main.lua", "return {}")
        write_file(active .. "/common/restart.lua", "return {}")

        config = { updater = {} }
        activation = nil
        ZenSpec.replace("common/core/plugin_root", active)
        ZenSpec.replace("common/core/restart", { request = function(opts) restart_opts = opts end })
        ZenSpec.replace("config/manager", {
            get = function() return config end,
            load = function() return config end,
            save = function() end,
        })
        ZenSpec.replace("common/core/zen_logger", { new = function()
            local function discard() end
            return {
                dbg = discard,
                info = discard,
                err = discard,
                warn = function(...)
                    local parts = {}
                    for i = 1, select("#", ...) do parts[i] = tostring((select(i, ...))) end
                    warnings[#warnings + 1] = table.concat(parts, " ")
                end,
            }
        end })
        ZenSpec.replace("common/ui/zen_screen", { new = function(_self, values)
            function values:update(changes)
                for key, value in pairs(changes) do self[key] = value end
            end
            return values
        end })
        ZenSpec.replace("ui/network/manager", {
            isWifiOn = function() return true end,
            isConnected = function() return true end,
        })
        ZenSpec.replace("ui/trapper", {
            wrap = function(_self, task) task() end,
            dismissableRunInSubprocess = function(_self, task) return true, task() end,
        })
        ZenSpec.replace("ui/uimanager", {
            scheduleIn = function(_self, _delay, callback) scheduled[#scheduled + 1] = callback end,
            unschedule = function() end,
            show = function(_self, widget) screen = widget end,
            close = function() end,
            forceRePaint = function() end,
        })

        real_rename = os.rename
        os.rename = function(source, destination) -- luacheck: ignore
            if source == active then
                -- The running tree is gone from here on: a require by path would load the new package's file.
                for _i, name in ipairs(BEFORE_SWAP) do
                    package.loaded[name] = nil
                    package.preload[name] = function() error(name .. " required after the swap") end
                end
            elseif source == staged then
                if activation == "fail" then return nil, "injected rename failure" end
                local ok, err = real_rename(source, destination)
                if activation == "break" then os.remove(active .. "/main.lua") end
                return ok, err
            end
            return real_rename(source, destination)
        end
    end)

    after_each(function()
        os.rename = real_rename -- luacheck: ignore
        for _i, name in ipairs(BEFORE_SWAP) do package.preload[name] = nil end
        for _i, name in ipairs(modules) do package.loaded[name] = original[name] end
        os.execute(("rm -rf %q"):format(root))
    end)

    -- The frozen contract: an installed updater needs these two files from a package and nothing else.
    it("installs a package of only _meta.lua and main.lua and restarts with the helper loaded before the swap", function()
        install()

        assert.are.equal("Restarting...", screen.subtitle)
        assert.are.equal("999.0.0", active_version())
        assert.is_nil(lfs.attributes(active .. "/common/restart.lua"))
        assert.are.same({ PLUGIN }, plugins_dir_entries())
        for _i, name in ipairs(BEFORE_SWAP) do
            assert.is_function(package.preload[name]) -- the swap was seen, so a late require would have failed
        end
        assert.are.same({ show_notice = false }, restart_opts)
        assert.are.equal("999.0.0", config.updater.just_updated_version)
    end)

    it("rejects a package with an entry outside the plugin folder before touching the plugin", function()
        for _i, case in ipairs({
            { path = "main.lua", reason = "unexpected zip root" },
            { path = PLUGIN .. ".evil/main.lua", reason = "unexpected zip root" },
            { path = PLUGIN .. "/../evil.lua", reason = "unsafe zip entry path" },
            { path = PLUGIN .. "/common\\..\\..\\evil.lua", reason = "unsafe zip entry path" },
            { path = "/" .. PLUGIN .. "/evil.lua", reason = "unsafe zip entry path" },
        }) do
            install(nil, case.path)

            assert.is_true(warned("rejected update zip layout: " .. case.reason), case.path)
            assert_old_tree_kept("Update failed: invalid package layout.")
        end
    end)

    it("keeps the installed plugin when the unpacked package is incomplete", function()
        for _i, missing in ipairs({ "main.lua", "_meta.lua" }) do
            install(missing)

            assert.is_true(warned("staged validation failed: missing " .. missing))
            assert_old_tree_kept("Update failed: staged plugin validation failed.")
        end
    end)

    it("restores the backup when the new plugin cannot be moved into place", function()
        activation = "fail"
        install()

        assert_old_tree_kept("Update failed: could not activate new version.")
    end)

    it("restores the backup when the plugin is incomplete after the swap", function()
        activation = "break"
        install()

        assert.is_true(warned("post-swap validation failed: missing main.lua"))
        assert_old_tree_kept("Update failed: new version is invalid.")
    end)
end)
