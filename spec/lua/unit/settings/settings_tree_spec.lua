-- Rules for the whole Zen Settings tree, checked on the real build with no features, with all of
-- them and on Android. KOReader's own section is not ours and is skipped. An offence is keyed by
-- the menu it happens in, cut at four levels; KNOWN lists today's offenders and must match exactly,
-- so a fixed one fails until it is removed here and a new one fails until it is fixed.
local KNOWN = {
    -- Rows search does not find, though the menu shows them.
    unsearchable = {},
    -- Menus that show one label twice.
    duplicate = {
        -- Every theme shows three "Theme preview" rows.
        ["Reader > Appearance > Reader themes > Custom themes"] = true,
    },
    -- Menus four levels down whose rows open a fifth.
    deeper = {
        ["Interface > Navbar > Styling > Active tab"] = true, -- Underline, Filled and Outlined open their colours
        ["Library > Appearance > Covers > Badges"] = true, -- Badge size choices
        ["Library > Appearance > Scroll bar > Page buttons"] = true, -- Hold to skip choices
        ["Library > Appearance > Scroll bar > Page number"] = true, -- format and Hold to skip choices
        ["Library > Books > Metadata > Sources"] = true, -- each source's API key rows
        -- KOReader's own status bar menus, under ours.
        ["Reader > Appearance > Bottom status bar > Configure items"] = true,
        ["Reader > Appearance > Bottom status bar > Progress bar"] = true,
        ["Reader > Appearance > Bottom status bar > Status bar items"] = true,
        ["Reader > Appearance > Reader themes > Custom themes"] = true, -- each theme's rows
        -- Each item's options (Battery, Wi-Fi, Custom text, Current / total pages, which goes six deep).
        ["Reader > Appearance > Top status bar > Center items"] = true,
        ["Reader > Appearance > Top status bar > Left items"] = true,
        ["Reader > Appearance > Top status bar > Right items"] = true,
        ["Reader > Highlight / Lookup > Highlight > Colors"] = true, -- each colour's rows
    },
}

-- Lists of the user's own things, where two can share a name.
local CONTENT = {
    ["Interface > Appearance > Font > Font"] = true, -- installed font families
}

-- Rows a variant exists for, which the default build does not show.
local OWN = {
    rich = { "General > Bluetooth", "Interface > Appearance > Vivid colors", "Interface > Controls > Sliders > Warmth",
        "Interface > Controls > Sliders > Both", "Interface > Controls > Sliders > Unified" },
    android = { "General > Map buttons" },
}

local MAX_DEPTH = 4

local function menu_key(crumbs)
    return table.concat(crumbs, " > ", 1, math.min(#crumbs, MAX_DEPTH))
end

local function sorted_keys(set)
    local keys = {}
    for key in pairs(set) do keys[#keys + 1] = key end
    table.sort(keys)
    return keys
end

-- Walks one build like the settings page: visible rows, sections built on entry, every submenu
-- function given a touch menu. Search does not index what a submenu function builds, except
-- for the sections, so `indexed` stops there.
local function survey(variant)
    local tree = require("fixtures/settings_tree")(variant)
    local strip = require("common/ui/arrange_state").stripSubmenuCaret
    local menu = setmetatable({ item_table = {}, item_table_stack = {} }, {
        __index = function() return function() end end,
    })
    local found = { broken = {}, unlabeled = {}, duplicate = {}, deeper = {}, indexed = {}, menu_of = {}, menus = {} }

    local function label(item)
        local text = item._zen_search_text or item.text
        if text == nil and type(item.text_func) == "function" then text = item.text_func() end
        return type(text) == "string" and strip(text) or ""
    end

    local function walk(items, crumbs, indexed)
        local seen, shown = {}, {}
        found.menus[table.concat(crumbs, " > ")] = shown
        for index, item in ipairs(items) do
            if type(item.show_func) ~= "function" or item.show_func() then
                local text = label(item)
                local path = table.concat(crumbs, " > ")
                shown[#shown + 1] = text
                if text == "" then found.unlabeled[path .. " > #" .. index] = true end
                if seen[text] and not CONTENT[path] then found.duplicate[menu_key(crumbs)] = true end
                seen[text] = true
                if #crumbs > MAX_DEPTH then found.deeper[menu_key(crumbs)] = true end
                if indexed then
                    local key = table.concat(crumbs, " › ") .. " | " .. text
                    found.indexed[key] = (found.indexed[key] or 0) + 1
                    found.menu_of[key] = menu_key(crumbs)
                end
                local sub, sub_indexed = item.sub_item_table, indexed
                if type(item.sub_item_table_func) == "function" then
                    local ok, built = pcall(item.sub_item_table_func, menu)
                    if not ok or type(built) ~= "table" then found.broken[path .. " > " .. text] = tostring(built) end
                    sub = ok and built or nil
                    sub_indexed = indexed and item._zen_settings_section == true
                end
                if type(sub) == "table" then
                    local child = { unpack(crumbs) }
                    child[#child + 1] = item.sub_title or text
                    walk(sub, child, sub_indexed)
                end
            end
        end
    end

    local root = {}
    for _i, item in ipairs(tree.root) do
        if item._zen_settings_root ~= "koreader" then root[#root + 1] = item end
    end
    walk(root, {}, true)

    local Page = require("modules/settings/page").Page
    found.index = {}
    for _i, entry in ipairs(Page._buildSearchIndex(setmetatable({ _root_items = root }, { __index = Page }))) do
        if not entry.open_callback then -- virtual rows a section adds for search only
            local key = entry.breadcrumb .. " | " .. entry.label
            found.index[key] = (found.index[key] or 0) + 1
        end
    end
    return found
end

local VARIANTS = { {}, { rich = true }, { android = true } }

local function shows(found, row)
    local menu, text = row:match("^(.*) > (.-)$")
    for _i, label in ipairs(found.menus[menu] or {}) do
        if label == text then return true end
    end
    return false
end

local function offenders(rule)
    local all = {}
    for _i, variant in ipairs(VARIANTS) do
        local found = survey(variant)
        if rule == "unsearchable" then
            for key, count in pairs(found.indexed) do
                if found.index[key] ~= count then all[found.menu_of[key]] = true end
            end
        else
            for key in pairs(found[rule]) do all[key] = true end
        end
    end
    return sorted_keys(all)
end

describe("Zen Settings tree", function()
    it("builds every menu and labels every row", function()
        for _i, variant in ipairs(VARIANTS) do
            local found = survey(variant)
            assert.are.same({}, found.broken)
            assert.are.same({}, sorted_keys(found.unlabeled))
        end
    end)

    it("shows the rows each variant exists for", function()
        local built = { default = survey({}) }
        for name, rows in pairs(OWN) do
            built[name] = survey({ [name] = true })
            for _i, row in ipairs(rows) do
                assert.is_true(shows(built[name], row), name .. ": " .. row)
                assert.is_false(shows(built.default, row), "default: " .. row)
            end
        end
        assert.are.same({ "Off", "Brightness", "Warmth", "Both", "Unified" },
            built.rich.menus["Interface > Controls > Sliders"])
    end)

    it("finds every row in search", function()
        assert.are.same(sorted_keys(KNOWN.unsearchable), offenders("unsearchable"))
    end)

    it("shows no label twice in one menu", function()
        assert.are.same(sorted_keys(KNOWN.duplicate), offenders("duplicate"))
    end)

    it("nests no row deeper than four menus", function()
        assert.are.same(sorted_keys(KNOWN.deeper), offenders("deeper"))
    end)
end)
