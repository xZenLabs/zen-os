-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Every place that opens Zen Settings at a given row, resolved against the real tree with all
-- features on. A settings move that strands one fails here: update the call site and its row
-- below. A file that starts linking into Settings fails the scan until it is listed. `stale` marks
-- a link that is already broken; it must stay broken until fixed, then lose the mark.
local function text(label) return { key = "text", value = label } end
local function root(id) return { key = "_zen_settings_root", value = id } end

-- page.show(plugin, { path = markers }) and page:openPath(markers).
local OPEN = {
    { file = "modules/reader/references/drawer.lua",
        path = { text("Reader"), text("Footnotes and pinned pages"), text("Pinned page options") } },
    { file = "modules/reader/page_browser/widget/lifecycle.lua",
        path = { text("Reader"), text("Navigation"), text("Page Browser") } },
    { file = "modules/reader/annotations/viewer.lua", path = { text("Reader"), text("Annotation viewer") } },
    { file = "modules/reader/highlights/menu.lua",
        path = { text("Reader"), text("Highlight") } },
    { file = "modules/interface/app_launcher.lua",
        path = { root("interface"), root("launcher"), { key = "_zen_launcher_buttons", value = true } } },
    { file = "modules/library/metadata_editor/providers.lua",
        path = { root("library"), text("Books"), { key = "_zen_metadata_settings", value = true } } },
    { file = "modules/library/empty_library.lua", path = { root("library"), text("Folders"), text("Home folder") } },
    { file = "spec/python/zen_ui_test_driver.koplugin/zen_bench.lua", path = { root("library") } },
}

-- rememberStandaloneArrangeRoute(path, opener): a page outside Settings hands back to the opener row.
local RESUME = {
    { file = "modules/settings/sections/stats_settings.lua", path = { "Extras", "Stats" }, opener = "Widgets" },
    { file = "modules/settings/sections/home_settings.lua", path = { "Home" }, opener = "Pages" },
    { file = "modules/settings/sections/home_settings/strip_tabs.lua",
        path = { "Home" }, opener = "Pages" },
    { file = "modules/settings/sections/home_settings/strip_tabs.lua",
        path = { "Reader", "End of book" }, opener = "Widgets" },
}

-- Paths spelled out to the user, as "Zen Settings > A > B".
local DESCRIBED = {
    { file = "modules/interface/bluetooth/adapters/kindle.lua", path = { "General", "Bluetooth" } },
    { file = "modules/library/metadata_editor/providers.lua", path = { "Library", "Books", "Metadata" } },
    { file = "modules/system/lockdown_mode/pin_lock.lua", path = { "General", "Screen lock PIN" } },
    { file = "modules/library/integrations/incompatible_plugins_check.lua", path = { "General", "Screen lock PIN" } },
}

local SCANNED = { "main.lua", "common", "config", "modules", "spec/python/zen_ui_test_driver.koplugin" }

local function read(relative)
    local file = assert(io.open(ZenSpec.root .. "/" .. relative, "r"))
    local source = file:read("*a")
    file:close()
    return source
end

local function links_settings(source)
    return source:find('key = "text"', 1, true) or source:find('key = "_zen_', 1, true)
        or source:find("rememberStandaloneArrangeRoute(", 1, true) or source:find(":openPath(", 1, true)
        or source:find('_%("[^"]*Zen Settings > ')
end

-- A page that walks the tree as the settings page does, without drawing.
local function page_on(items)
    local Page = require("modules/settings/page").Page
    return setmetatable({
        item_table = items, _root_items = items, item_table_stack = {}, _resume_path = {},
        updateItems = function() end,
        onMenuSelect = function(self, item) self.selected = item end,
    }, { __index = Page })
end

local function steps(labels)
    local list = {}
    for i, label in ipairs(labels) do list[i] = { text = label, occurrence = 1 } end
    return list
end

describe("Zen Settings deep links", function()
    it("lists every file that links into Settings", function()
        local listed = {}
        for _i, list in ipairs({ OPEN, RESUME, DESCRIBED }) do
            for _j, site in ipairs(list) do listed[site.file] = true end
        end
        local pipe = assert(io.popen('cd "' .. ZenSpec.root .. '" && find ' .. table.concat(SCANNED, " ")
            .. ' -name "*.lua" -type f'))
        local unlisted = {}
        for relative in pipe:lines() do
            relative = relative:gsub("^%./", "")
            if relative ~= "modules/settings/page.lua" and not listed[relative] and links_settings(read(relative)) then
                unlisted[#unlisted + 1] = relative
            end
        end
        pipe:close()
        table.sort(unlisted)
        assert.are.same({}, unlisted)
    end)

    it("lists only paths the call sites still use", function()
        for _i, site in ipairs(OPEN) do
            local source = read(site.file)
            for _j, marker in ipairs(site.path) do
                local literal = type(marker.value) == "string" and '"' .. marker.value .. '"' or marker.key
                assert.is_truthy(source:find(literal, 1, true), site.file .. " no longer uses " .. literal)
            end
        end
        for _i, site in ipairs(RESUME) do
            local source = read(site.file)
            for _j, label in ipairs({ site.opener, unpack(site.path) }) do
                assert.is_truthy(source:find('_("' .. label .. '")', 1, true), site.file .. " no longer uses " .. label)
            end
        end
        for _i, site in ipairs(DESCRIBED) do
            local spelled = "Zen Settings > " .. table.concat(site.path, " > ")
            assert.is_truthy(read(site.file):find(spelled, 1, true), site.file .. " no longer says " .. spelled)
        end
    end)

    it("opens every path", function()
        local tree = require("fixtures/settings_tree")({ rich = true })
        for _i, site in ipairs(OPEN) do
            local page = page_on(tree.root)
            assert.are.equal(not site.stale, page:openPath(site.path), site.file)
        end
    end)

    it("hands every standalone page back to its opener", function()
        local tree = require("fixtures/settings_tree")({ rich = true })
        for _i, site in ipairs(RESUME) do
            local page = page_on(tree.root)
            assert.is_true(page:_restoreResumePath(steps(site.path), true), site.file)
            assert.is_table(page:_findResumeItem({ text = site.opener, occurrence = 1 }), site.file)
        end
    end)

    it("names paths that exist", function()
        local tree = require("fixtures/settings_tree")({ rich = true })
        for _i, site in ipairs(DESCRIBED) do
            local page = page_on(tree.root)
            local parents = { unpack(site.path, 1, #site.path - 1) }
            local found = page:_restoreResumePath(steps(parents), true)
                and page:_findResumeItem({ text = site.path[#site.path] }) ~= nil
            assert.are.equal(not site.stale, found, site.file)
        end
    end)
end)
