-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Home strip: group covers, subfolders and returning to a source.
describe("home strip widget", function()
    local fx = require("fixtures/home_strip")()

    it("keeps a group cover at book size, drills into it, and returns to its source", function()
        rawset(_G, "ZEN_SPEC_PLUGIN", {
            config = {
                browser_folder_cover = {
                    name_centered = true,
                    name_opaque = true,
                    show_folder_name = true,
                    show_item_count = true,
                    show_spine_lines = true,
                },
                features = {
                    browser_cover_mosaic_uniform = true,
                    browser_cover_rounded_corners = true,
                },
            },
        })
        local menu = {}
        local rebuilt = 0
        local resets = 0
        local targets
        local held_group
        local remembered = {}
        menu._home_rebuild = function() rebuilt = rebuilt + 1; return true end
        local Strip = require("modules/library/home/widgets/strip")
        Strip.build({
            width = 600,
            height = 300,
            menu = menu,
            component_id = "strip",
            module_cfg = {
                count = 4,
                show_strip_titles = false,
                default_source = { kind = "tags" },
                controls = {
                    enabled = true,
                    order = { "tags" },
                    show_buttons = { tags = true },
                    labels = { tags = "Tags" }, custom_buttons = {},
                },
            },
            data = {
                getStripItemsForPage = function()
                    return {{
                        is_group = true,
                        group_label = "Fantasy",
                        group_count = 2,
                        group_files = { "/books/a.epub", "/books/b.epub" },
                    }}
                end,
                resetStripPages = function() resets = resets + 1 end,
            },
            registerHomeFocusTarget = function(_target, widget) return widget end,
            prepareHomeFocusTarget = function(_target, widget) return widget end,
            activateStripFocusTargets = function(value) targets = value end,
            showStripGroupMenu = function(book)
                held_group = book
                return true
            end,
            rememberStripState = function(runtime)
                remembered[#remembered + 1] = {
                    active_id = runtime.active_id,
                    label = runtime.source.drill and runtime.source.drill.label,
                }
            end,
        })

        local group_stack_found = false
        for _i, widget in ipairs(fx.created) do
            if widget.kind == "ui/widget/overlapgroup"
                    and not (widget.dimen.w == 600 and widget.dimen.h == 300) then
                group_stack_found = true
                break
            end
        end
        assert.is_false(group_stack_found)
        assert.is_false(fx.has_text("Fantasy (2)"))
        assert.are.equal(0, #fx.cover_books)
        assert.are.same({ "/books/a.epub", "/books/b.epub" },
            fx.folder_calls.build.entry._zen_files)
        assert.are.equal("Fantasy", fx.folder_calls.build.title)
        assert.are.equal(80, fx.folder_calls.build.width)
        assert.is_true(fx.folder_calls.build.options.uniform)
        assert.are.equal(80, fx.folder_calls.overlay.options.width)
        assert.are.equal(fx.folder_calls.build.height,
            fx.folder_calls.overlay.options.height)
        assert.are.equal(0, fx.folder_calls.overlay.options.strip_height)
        assert.is_true(fx.folder_calls.overlay.options.config.browser_folder_cover.name_centered)
        assert.is_true(fx.folder_calls.overlay.options.config.browser_folder_cover.name_opaque)
        assert.is_true(fx.folder_calls.overlay.options.config.features.browser_cover_rounded_corners)
        assert.are.equal(2, fx.folder_calls.decorate.count)
        assert.are.equal(fx.folder_calls.overlay.options.config, fx.folder_calls.decorate.config)

        local by_key = {}
        for _i, target in ipairs(targets) do by_key[target.key] = target end
        assert.are.equal(80, by_key["group:Fantasy"].width)
        assert.is_true(by_key["group:Fantasy"].context())
        assert.are.equal("Fantasy", held_group.group_label)
        assert.is_true(by_key["group:Fantasy"].activate())
        assert.are.equal("Fantasy", menu._zen_home_strip_runtime.source.drill.label)
        assert.are.same({ "/books/a.epub", "/books/b.epub" },
            menu._zen_home_strip_runtime.source.drill.files)
        assert.is_true(by_key["strip-control:tags"].activate())
        assert.is_nil(menu._zen_home_strip_runtime.source.drill)
        assert.are.same({
            { active_id = "tags" },
            { active_id = "tags", label = "Fantasy" },
            { active_id = "tags" },
        }, remembered)
        assert.are.equal(2, rebuilt)
        assert.are.equal(0, resets)
    end)

    it("restores the parent strip page when tapping a group name to go back", function()
        local Strip = require("modules/library/home/widgets/strip")
        for _i, case in ipairs({
            { id = "tags", source = { kind = "tags" },
                group = { group_label = "Science" } },
            { id = "folder", source = { kind = "folder", value = "/library" },
                group = { group_label = "Subfolder", is_folder = true,
                    folder_path = "/library/Subfolder" } },
            { id = "tags", source = { kind = "tags", drill = { label = "Science" } },
                group = { group_label = "Saga", group_kind = "series" } },
            { id = "tag", source = { kind = "tag", value = "Science" },
                group = { group_label = "Saga", group_kind = "series" } },
        }) do
            local function page_key(source)
                return source.drill and (source.drill.path or source.drill.label)
                    or source.value or source.kind
            end
            local parent_key = page_key(case.source)
            local pages = { [parent_key] = 3 }
            local targets
            local menu = {
                _zen_home_strip_runtime = { source = case.source, active_id = case.id },
            }
            local ctx = {
                width = 600,
                height = 300,
                menu = menu,
                component_id = "strip",
                module_cfg = {
                    controls = {
                        enabled = true,
                        order = { case.id, "page_right" },
                        show_buttons = { [case.id] = true, page_right = true },
                        labels = {},
                        custom_buttons = {
                            { id = "folder", type = "folder", folder = "/library" },
                            { id = "tag", type = "tag", tag = "Science" },
                        },
                    },
                },
                data = {
                    getStripItemsForPage = function(_self, source)
                        local key = page_key(source)
                        return {{ path = key .. "-page-" .. (pages[key] or 1) .. ".epub" }}
                    end,
                    resetStripPages = function() pages = {} end,
                },
                shiftStrip = function(source, _count, _order, _direction,
                        _component_id, _two_rows, refresh)
                    local key = page_key(source)
                    pages[key] = (pages[key] or 1) + 1
                    refresh()
                    return true
                end,
                prepareHomeFocusTarget = function(_target, widget) return widget end,
                activateStripFocusTargets = function(value)
                    targets = {}
                    for _j, target in ipairs(value) do targets[target.key] = target end
                end,
            }
            menu._home_rebuild = function() Strip.build(ctx); return true end
            Strip.build(ctx)
            assert.are.equal(parent_key .. "-page-3.epub", fx.cover_books[#fx.cover_books].path)

            case.group.is_group = true
            assert.is_true(ctx.openStripGroup(case.group))
            local child_key = page_key(menu._zen_home_strip_runtime.source)
            assert.are.equal(child_key .. "-page-1.epub", fx.cover_books[#fx.cover_books].path)
            assert.is_true(targets["strip-control:page_right"].activate())
            assert.are.equal(child_key .. "-page-2.epub", fx.cover_books[#fx.cover_books].path)
            assert.is_true(fx.has_text(case.group.group_label))

            assert.is_true(targets["strip-control:" .. case.id].activate())
            assert.are.equal(parent_key .. "-page-3.epub", fx.cover_books[#fx.cover_books].path)
        end
    end)

    it("returns from a Home tag series to its tag", function()
        local menu = {
            _zen_home_strip_runtime = {
                source = { kind = "tags", drill = { label = "Science" } },
                active_id = "tags",
            },
            _home_rebuild = function() return true end,
        }
        local targets
        local ctx = {
            width = 600,
            height = 300,
            menu = menu,
            component_id = "strip",
            module_cfg = {
                default_source = { kind = "tags" },
                controls = {
                    enabled = true,
                    order = { "tags" },
                    show_buttons = { tags = true },
                    labels = { tags = "Tags" }, custom_buttons = {},
                },
            },
            data = { getStripItemsForPage = function() return {} end },
            prepareHomeFocusTarget = function(_target, widget) return widget end,
            activateStripFocusTargets = function(value) targets = value end,
        }
        require("modules/library/home/widgets/strip").build(ctx)

        assert.is_true(ctx.openStripGroup({
            is_group = true,
            group_kind = "series",
            group_label = "Saga",
            group_files = { "/books/first.epub", "/books/second.epub" },
        }))
        assert.are.equal("Saga", menu._zen_home_strip_runtime.source.drill.label)
        assert.are.equal("Science", menu._zen_home_strip_runtime.source.drill.parent.label)
        local tag_control
        for _i, target in ipairs(targets) do
            if target.key == "strip-control:tags" then tag_control = target end
        end
        assert(tag_control).activate()
        assert.are.equal("Science", menu._zen_home_strip_runtime.source.drill.label)
    end)

    it("uses Home's active config for group-label corner styling", function()
        rawset(_G, "ZEN_SPEC_PLUGIN", {
            config = {
                features = { browser_cover_rounded_corners = true },
            },
        })
        local active_config = {
            browser_folder_cover = { show_folder_name = true },
            features = {
                browser_cover_mosaic_uniform = false,
                browser_cover_rounded_corners = false,
            },
        }
        local Strip = require("modules/library/home/widgets/strip")
        Strip.build({
            width = 600,
            height = 300,
            zen_config = active_config,
            component_id = "strip",
            module_cfg = {
                count = 1,
                show_strip_titles = false,
                default_source = { kind = "tags" },
                controls = { enabled = false },
            },
            data = {
                getStripItemsForPage = function()
                    return {{
                        is_group = true,
                        group_label = "Fantasy",
                        group_count = 1,
                        group_files = { "/books/a.epub" },
                    }}
                end,
            },
        })

        assert.are.same(active_config, fx.folder_calls.overlay.options.config)
        assert.is_false(fx.folder_calls.overlay.options.config.features
            .browser_cover_rounded_corners)
        assert.is_false(fx.folder_calls.build.options.uniform)
    end)

    it("renders and opens physical subfolders", function()
        local menu = { _home_rebuild = function() return true end }
        local targets
        local remembered_path
        local Strip = require("modules/library/home/widgets/strip")
        Strip.build({
            width = 600,
            height = 240,
            menu = menu,
            component_id = "strip",
            module_cfg = {
                count = 4,
                show_strip_titles = true,
                default_source = { kind = "folder", value = "/library" },
                controls = { enabled = false },
            },
            data = {
                getStripItemsForPage = function()
                    return {{
                        is_group = true,
                        is_folder = true,
                        group_kind = "folder",
                        group_label = "Subfolder",
                        folder_path = "/library/Subfolder",
                    }}
                end,
                resetStripPages = function() end,
            },
            registerHomeFocusTarget = function(_target, widget) return widget end,
            prepareHomeFocusTarget = function(_target, widget) return widget end,
            activateStripFocusTargets = function(value) targets = value end,
            rememberStripState = function(runtime)
                remembered_path = runtime.source.drill and runtime.source.drill.path
            end,
        })

        assert.are.equal("/library/Subfolder", fx.folder_calls.build.entry.path)
        assert.is_true(fx.folder_calls.build.entry.is_directory)
        assert.is_true(fx.has_text("Subfolder"))

        assert.is_true(targets[1].activate())
        assert.are.equal("/library/Subfolder", remembered_path)
        assert.are.equal("/library/Subfolder",
            menu._zen_home_strip_runtime.source.drill.path)
        assert.is_nil(menu._zen_home_strip_runtime.source.drill.files)
    end)

    it("returns to the groups when the remembered group no longer exists", function()
        local requested, remembered
        local menu = { _zen_home_strip_runtime = {
            source = { kind = "authors", drill = { label = "Robert Jordan\nBrandon Sanderson" } },
            active_id = "authors",
        } }
        require("modules/library/home/widgets/strip").build({
            width = 600,
            height = 300,
            menu = menu,
            component_id = "strip",
            module_cfg = { controls = {
                enabled = true,
                order = { "authors" },
                show_buttons = { authors = true },
                labels = {},
            } },
            data = {
                isStripGroupMissing = function(_self, source) return source.drill ~= nil end,
                getStripItemsForPage = function(_self, source)
                    requested = { kind = source.kind, drill = source.drill }
                    return {{ path = "/library/a.epub", is_group = true,
                        group_kind = "authors", group_label = "Robert Jordan", group_count = 1 }}
                end,
            },
            registerHomeFocusTarget = function(_target, widget) return widget end,
            prepareHomeFocusTarget = function(_target, widget) return widget end,
            activateStripFocusTargets = function() end,
            rememberStripState = function(runtime)
                remembered = { kind = runtime.source.kind, drill = runtime.source.drill }
            end,
        })

        assert.are.same({ kind = "authors" }, requested)
        assert.are.same({ kind = "authors" }, remembered)
        assert.is_false(fx.has_text("Robert Jordan\nBrandon Sanderson"))
    end)
end)
