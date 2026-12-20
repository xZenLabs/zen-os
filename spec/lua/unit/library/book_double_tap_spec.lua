-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

describe("Double-tap book item patch", function()
    local StandardItem
    local ListItem
    local MosaicItem
    local opened
    local accepted
    local resets
    local saved_modules
    local menu_callback
    local open_callback
    local menus

    before_each(function()
        opened = 0
        accepted = false
        resets = 0
        menus = 0
        menu_callback = nil
        saved_modules = {}
        for _i, name in ipairs({
            "apps/filemanager/filemanager",
            "common/ui/book_open_tap",
            "common/books/cover_utils",
            "listmenu",
            "mosaicmenu",
            "ui/widget/menu",
        }) do
            saved_modules[name] = package.loaded[name]
        end

        local function item_class()
            return {
                onTapSelect = function()
                    opened = opened + 1
                    return true
                end,
                onHoldSelect = function()
                    menus = menus + 1
                    return true
                end,
            }
        end
        StandardItem = item_class()
        ListItem = item_class()
        MosaicItem = item_class()

        ZenSpec.replace("common/ui/book_open_tap", {
            reset = function() resets = resets + 1 end,
            shouldOpen = function(_path, _time, on_menu, on_open)
                menu_callback, open_callback = on_menu, on_open
                local result = accepted
                accepted = true
                return result
            end,
        })
        ZenSpec.replace("common/books/cover_utils", {
            getUpvalue = function(fn) return fn() end,
        })
        ZenSpec.replace("ui/widget/menu", {
            updateItems = function() return StandardItem end,
        })
        ZenSpec.replace("listmenu", {
            _updateItemsBuildUI = function() return ListItem end,
        })
        ZenSpec.replace("mosaicmenu", {
            _zen_mosaic_item_class = MosaicItem,
        })
        ZenSpec.replace("apps/filemanager/filemanager", { instance = nil })
        ZenSpec.unload("modules/library/book_double_tap")
        ZenSpec.applyFeature("modules/library/book_double_tap")
    end)

    after_each(function()
        ZenSpec.unload("modules/library/book_double_tap")
        for name, module in pairs(saved_modules) do
            package.loaded[name] = module
        end
    end)

    it("consumes the first real tap and opens on the second", function()
        local item = {
            entry = { is_file = true, path = "/books/one.epub" },
            menu = {},
        }

        assert.is_true(StandardItem.onTapSelect(item, nil, { time = 1 }))
        assert.are.equal(0, opened)
        assert.is_true(StandardItem.onTapSelect(item, nil, { time = 1.2 }))
        assert.are.equal(1, opened)
    end)

    it("leaves synthetic keyboard taps and selection mode unchanged", function()
        local item = {
            entry = { is_file = true, path = "/books/one.epub" },
            menu = {},
        }
        StandardItem.onTapSelect(item, nil, {})
        assert.are.equal(1, opened)
        assert.are.equal(1, resets)

        item.menu.ui = { selected_files = {} }
        StandardItem.onTapSelect(item, nil, { time = 1 })
        assert.are.equal(2, opened)
        assert.are.equal(2, resets)
    end)

    it("patches classic, list, and mosaic item classes", function()
        assert.is_true(StandardItem._zen_book_double_tap_patched)
        assert.is_true(ListItem._zen_book_double_tap_patched)
        assert.is_true(MosaicItem._zen_book_double_tap_patched)
    end)

    it("uses the existing context menu in every display mode", function()
        for _i, ItemClass in ipairs({ StandardItem, ListItem, MosaicItem }) do
            local item = setmetatable({
                entry = { is_file = true, path = "/books/one.epub" },
                menu = {},
            }, { __index = ItemClass })
            accepted = false
            ItemClass.onTapSelect(item, nil, { time = 1 })
            menu_callback()
        end
        assert.are.equal(3, menus)
        assert.are.equal(0, opened)
    end)

    it("cancels a pending tap when holding or freeing the item", function()
        local item = { entry = { is_file = true, path = "/books/one.epub" }, menu = {} }
        StandardItem.onHoldSelect(item, nil, { time = 1 })
        StandardItem.free(item)
        assert.are.equal(2, resets)
        assert.are.equal(1, menus)
    end)

    it("does not run a pending action after entering selection mode", function()
        local item = setmetatable({ entry = { is_file = true, path = "/books/one.epub" }, menu = {} },
            { __index = StandardItem })
        StandardItem.onTapSelect(item, nil, { time = 1 })
        item.menu.ui = { selected_files = {} }
        menu_callback()
        open_callback()
        assert.are.same({ 0, 0 }, { menus, opened })
    end)

    it("replays a deferred open through the item tap handler", function()
        local item = setmetatable({ entry = { is_file = true, path = "/books/one.epub" }, menu = {} },
            { __index = StandardItem })
        StandardItem.onTapSelect(item, nil, { time = 1 })
        assert.are.equal(0, opened)
        open_callback()
        assert.are.equal(1, opened)
    end)
end)
