-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Home strip: source tabs, page controls and holds.
describe("home strip widget", function()
    local fx = require("fixtures/home_strip")()

    it("centres the page chevrons on their ink and leaves the search icon to its cell", function()
        local painted = {}
        package.loaded["common/ui/badges"].paintBadgeText = function(bb, widget, cx, cy)
            painted[#painted + 1] = { bb, widget.text, cx, cy }
        end
        require("modules/library/home/widgets/strip_controls").build{
            width = 600, height = 30,
            controls = {
                order = { "page_left", "recent", "search", "page_right" },
                show_buttons = { page_left = true, recent = true, search = true, page_right = true },
                labels = {}, custom_buttons = {},
            },
        }
        local icons = require("common/ui/icons/inline_icon_map")
        local cells = {}
        for _i, widget in ipairs(fx.created) do
            local child = widget.kind == "ui/widget/container/centercontainer" and widget[1]
            if child and (child.kind == "ui/widget/iconwidget" or child.text == icons.arrow_left
                    or child.text == icons.arrow_right) then
                cells[#cells + 1] = widget
                widget:paintTo("bb", 100, 40)
            end
        end

        assert.equals(3, #cells)
        local left, right = cells[1].dimen, cells[3].dimen
        assert.same({
            { "bb", icons.arrow_left, 100 + left.w / 2, 40 + left.h / 2 },
            { "bb", icons.arrow_right, 100 + right.w / 2, 40 + right.h / 2 },
        }, painted)
    end)

    it("sizes dynamic tabs evenly between compact page controls", function()
        rawset(_G, "ZEN_SPEC_PLUGIN", {
            config = { features = { browser_cover_rounded_corners = true } },
        })
        local controls = {
            enabled = true,
            order = { "page_left", "recent", "search", "to_be_read", "page_right" },
            show_buttons = {
                page_left = true, recent = true, search = true,
                to_be_read = true, page_right = true,
            },
            labels = {},
            custom_buttons = {},
        }
        local Strip = require("modules/library/home/widgets/strip")
        Strip.build({
            width = 600,
            height = 300,
            component_id = "strip",
            module_cfg = {
                count = 4,
                controls = controls,
            },
            data = { getStripItemsForPage = function() return {} end },
        })

        local outer_frames = {}
        local tab_frames = {}
        local dividers = {}
        local icon_cells = {}
        local icon_map = require("common/ui/icons/inline_icon_map")
        for _i, widget in ipairs(fx.created) do
            if widget.kind == "ui/widget/container/framecontainer"
                    and widget.height == 30 and widget.bordersize == 2 then
                outer_frames[#outer_frames + 1] = widget
            elseif widget.kind == "ui/widget/container/framecontainer"
                    and widget.height == 26 then
                tab_frames[#tab_frames + 1] = widget
            elseif widget.kind == "ui/widget/linewidget"
                    and widget.dimen.h == 26 then
                dividers[#dividers + 1] = widget
            elseif widget.kind == "ui/widget/container/centercontainer"
                    and widget[1] and (widget[1].text == icon_map.arrow_left
                        or widget[1].text == icon_map.arrow_right) then
                icon_cells[widget[1].text] = widget
            elseif widget.kind == "ui/widget/container/centercontainer"
                    and widget[1] and widget[1].kind == "ui/widget/iconwidget" then
                icon_cells.search = widget
            end
        end
        assert.are.equal(1, #outer_frames)
        assert.are.equal(584, outer_frames[1].width)
        assert.are.equal(4, outer_frames[1].radius)
        assert.are.equal(2, #tab_frames)
        assert.are.same({ 159, 158 }, {
            tab_frames[1].width,
            tab_frames[2].width,
        })
        assert.are.same({ 0, 0 }, {
            tab_frames[1].bordersize,
            tab_frames[2].bordersize,
        })
        assert.are.equal("\u{E840}", icon_map.arrow_left)
        assert.are.equal("\u{E841}", icon_map.arrow_right)
        assert.are.equal(50, icon_cells[icon_map.arrow_left].dimen.w)
        assert.are.equal(159, icon_cells.search.dimen.w)
        assert.are.equal(26, icon_cells.search.dimen.h)
        assert.are.equal(50, icon_cells[icon_map.arrow_right].dimen.w)
        assert.is_true(math.abs(tab_frames[1].width - tab_frames[2].width) <= 1)
        for _i, icon in ipairs({ icon_map.arrow_left, icon_map.arrow_right }) do
            assert.are.equal(26, icon_cells[icon].dimen.h)
            assert.are.equal(0, icon_cells[icon][1].padding)
        end
        assert.are.equal(4, #dividers)
        for _i, divider in ipairs(dividers) do
            assert.are.equal(1, divider.dimen.w)
            assert.are.equal("black", divider.background)
        end
        assert.is_true(fx.has_text("Recent"))
        assert.is_true(fx.has_text("To Be Read"))
        assert.is_true(fx.has_text(icon_map.arrow_left))
        assert.is_false(fx.has_text(icon_map.search))
        assert.is_true(fx.has_text(icon_map.arrow_right))

        local first_wide_widget = #fx.created + 1
        require("modules/library/home/widgets/strip_controls").build({
            width = 785,
            height = 30,
            controls = controls,
            on_source = function() return true end,
            on_action = function() return true end,
        })
        local wide_search_width
        local wide_label_widths = {}
        for i = first_wide_widget, #fx.created do
            local widget = fx.created[i]
            if widget.kind == "ui/widget/container/centercontainer"
                    and widget[1] and widget[1].kind == "ui/widget/iconwidget" then
                wide_search_width = widget.dimen.w
            elseif widget.kind == "ui/widget/container/framecontainer"
                    and widget.height == 26 then
                wide_label_widths[#wide_label_widths + 1] = widget.width
            end
        end
        assert.are.equal(226, wide_search_width)
        assert.are.same({ 226, 225 }, wide_label_widths)
    end)

    it("preserves the strip accent and contrast across dark mode round trips", function()
        require("ffi/loadlib")
        ZenSpec.unload("ffi/blitbuffer")
        local Blitbuffer = require("ffi/blitbuffer")
        local screen = require("device").screen
        screen.isColorScreen = function() return true end
        rawset(_G, "ZEN_SPEC_PLUGIN", { config = { accent_color = "#204080" } })
        local FrameContainer = fx.widget_class("ui/widget/container/framecontainer")
        ZenSpec.replace("ui/widget/container/framecontainer", { new = function(_self, values)
            values.paintTo = function(self, bb, x, y)
                bb:paintRectRGB32(x, y, self.width, self.height, self.background)
            end
            return FrameContainer:new(values)
        end })
        local StripControls = require("modules/library/home/widgets/strip_controls")
        local accent = Blitbuffer.ColorRGB32(32, 64, 128, 255)
        for _i, initially_dark in ipairs({ false, true }) do
            screen.night_mode = initially_dark
            local frame, targets = StripControls.build{
                width = 600, height = 30, active_id = "recent",
                controls = {
                    order = { "recent", "to_be_read" },
                    show_buttons = { recent = true, to_be_read = true },
                    labels = {}, custom_buttons = {},
                },
                prepare_focus = function(_target, widget) return widget end,
            }
            local cell = frame[1][1]
            local bb = Blitbuffer.new(cell.width, cell.height, Blitbuffer.TYPE_BBRGB32)
            for _j, night_mode in ipairs({ initially_dark, not initially_dark, initially_dark }) do
                screen.night_mode = night_mode
                cell:paintTo(bb, 0, 0)
                local color = bb:getPixel(0, 0):getColorRGB32()
                if night_mode then color = color:invert() end
                assert.are.equal(tostring(accent), tostring(color))
                local foreground = night_mode and Blitbuffer.COLOR_BLACK or Blitbuffer.COLOR_WHITE
                assert.are.equal(foreground, cell[1][1].fgcolor)
                assert.are.equal(foreground, targets[1].focus_color)
            end
            bb:free()
        end
    end)

    it("outlines a lone source tab, including when page arrows are visible", function()
        local StripControls = require("modules/library/home/widgets/strip_controls")
        for _i, arrows in ipairs({ false, true }) do
            local frame, targets = StripControls.build{
                width = 600, height = 30, active_id = "other_series", active_group = "A Series",
                controls = {
                    order = { "page_left", "next_series", "other_series", "page_right" },
                    show_buttons = { page_left = arrows, page_right = arrows,
                        next_series = false, other_series = true },
                    labels = {}, custom_buttons = {
                        { id = "next_series", type = "custom_source", label = "Next in series", paths = {} },
                        { id = "other_series", type = "custom_source", label = "Other series", paths = { "book" } },
                    },
                },
                prepare_focus = function(_target, widget) return widget end,
                on_source = function(entry)
                    assert.are.equal("other_series", entry.id)
                    return true
                end,
            }
            local cell = frame[1][arrows and 3 or 1]
            assert.are.equal(2, frame.bordersize)
            assert.are.equal("black", frame.color)
            assert.are.equal("white", cell.background)
            assert.are.equal("black", cell[1][1].fgcolor)
            assert.are.equal("A Series", cell[1][1].text)
            local target = targets[arrows and 2 or 1]
            assert.are.equal("black", target.focus_color)
            assert.is_true(target.activate())
        end
    end)

    it("squares strip controls when rounded library covers are disabled", function()
        rawset(_G, "ZEN_SPEC_PLUGIN", {
            config = { features = { browser_cover_rounded_corners = false } },
        })
        local Strip = require("modules/library/home/widgets/strip")
        Strip.build({
            width = 600,
            height = 300,
            component_id = "strip",
            module_cfg = {
                count = 4,
                controls = {
                    enabled = true,
                    order = { "recent" },
                    show_buttons = { recent = true },
                    labels = {},
                    custom_buttons = {},
                },
            },
            data = { getStripItemsForPage = function() return {} end },
        })

        for _i, widget in ipairs(fx.created) do
            if widget.kind == "ui/widget/container/framecontainer"
                    and widget.height == 30 and widget.bordersize == 2 then
                assert.are.equal(0, widget.radius)
                return
            end
        end
        error("strip controls frame not found")
    end)

    it("keeps normal tab text stable while fitting a long active group label", function()
        local StripControls = require(
            "modules/library/home/widgets/strip_controls")
        StripControls.build({
            width = 600,
            height = 20,
            active_id = "tags",
            active_group = "A very long tag name that needs truncation",
            controls = {
                order = { "recent", "to_be_read", "tags", "search" },
                show_buttons = {
                    recent = true, to_be_read = true, tags = true, search = true,
                },
                labels = { tags = "Tags" },
                custom_buttons = {},
            },
            on_source = function() return true end,
            on_action = function() return true end,
        })

        local text_widgets = {}
        local search_icon
        for _i, widget in ipairs(fx.created) do
            if widget.kind == "ui/widget/textwidget" and widget.text then
                text_widgets[widget.text] = widget
            elseif widget.kind == "ui/widget/iconwidget" then
                search_icon = widget
            end
        end
        assert.are.equal(10, text_widgets.Recent.face.size)
        assert.are.equal(10, text_widgets["To Be Read"].face.size)
        assert.are.equal(9,
            text_widgets["A very long tag name that needs truncation"].face.size)
        assert.is_true(
            text_widgets["A very long tag name that needs truncation"].truncate_with_ellipsis)
        assert.is_nil(text_widgets[require("common/ui/icons/inline_icon_map").search])
        assert.are.equal(14, search_icon.width)
    end)

    it("applies the configured control font style", function()
        local StripControls = require(
            "modules/library/home/widgets/strip_controls")
        StripControls.build({
            width = 600,
            height = 30,
            controls = {
                order = { "recent", "search" },
                show_buttons = { recent = true, search = true },
                labels = {},
                custom_buttons = {},
                text_style = {
                    font_face = "ControlFont",
                    font_size = 13,
                    bold = true,
                },
            },
            on_source = function() return true end,
            on_action = function() return true end,
        })

        local recent
        for _i, widget in ipairs(fx.created) do
            if widget.kind == "ui/widget/textwidget" and widget.text == "Recent" then
                recent = widget
                break
            end
        end
        assert.are.equal("ControlFont", recent.face.name)
        assert.are.equal(13, recent.face.size)
        assert.is_true(recent.bold)
    end)

    it("prepares every visible control for non-touch focus and activation", function()
        local prepared = {}
        local activated = {}
        local StripControls = require(
            "modules/library/home/widgets/strip_controls")
        local targets = select(2, StripControls.build({
            width = 600,
            height = 20,
            active_id = "recent",
            controls = {
                order = { "recent", "to_be_read", "books", "search" },
                show_buttons = {
                    recent = true, to_be_read = true, books = true, search = true,
                },
                labels = {}, custom_buttons = {},
            },
            prepare_focus = function(target, widget)
                prepared[#prepared + 1] = target
                return widget
            end,
            on_source = function(entry)
                activated[#activated + 1] = entry.id
                return true
            end,
            on_action = function(entry)
                activated[#activated + 1] = entry.id
                return true
            end,
        }))

        assert.are.equal(4, #prepared)
        assert.are.same({
            "strip-control:recent",
            "strip-control:to_be_read",
            "strip-control:books",
            "strip-control:search",
        }, {
            targets[1].key, targets[2].key, targets[3].key, targets[4].key,
        })
        assert.are.equal("white", targets[1].focus_color)
        assert.are.equal("black", targets[2].focus_color)
        for _i, target in ipairs(targets) do
            assert.is_true(target.activate())
        end
        assert.are.same({ "recent", "to_be_read", "books", "search" }, activated)
    end)

    it("renders a restored group as the active strip tab", function()
        local requested_source
        local menu = {
            _zen_home_strip_runtime = {
                active_id = "tags",
                source = {
                    kind = "tags",
                    drill = {
                        label = "Adventure",
                    },
                },
            },
        }
        local Strip = require("modules/library/home/widgets/strip")
        Strip.build({
            width = 600,
            height = 300,
            menu = menu,
            component_id = "strip",
            module_cfg = {
                controls = {
                    enabled = true,
                    order = { "recent", "tags" },
                    show_buttons = { recent = true, tags = true },
                    labels = { tags = "Tags" }, custom_buttons = {},
                },
            },
            data = {
                getStripItemsForPage = function(_self, source)
                    requested_source = source
                    return {}
                end,
            },
        })

        local active_frames = 0
        for _i, widget in ipairs(fx.created) do
            if widget.kind == "ui/widget/container/framecontainer"
                    and widget.height == 26 and widget.background == "black" then
                active_frames = active_frames + 1
            end
        end
        assert.are.equal("Adventure", requested_source.drill.label)
        assert.is_true(fx.has_text("Adventure"))
        assert.are.equal(1, active_frames)
    end)

    it("maps a restored tag source to the active Tags tab", function()
        local menu = {
            _zen_home_strip_runtime = {
                source = { kind = "tag", value = "Adventure" },
            },
        }
        local Strip = require("modules/library/home/widgets/strip")
        Strip.build({
            width = 600,
            height = 300,
            menu = menu,
            component_id = "strip",
            module_cfg = {
                controls = {
                    enabled = true,
                    order = { "recent", "tags" },
                    show_buttons = { recent = true, tags = true },
                    labels = { tags = "Tags" }, custom_buttons = {},
                },
            },
            data = { getStripItemsForPage = function() return {} end },
        })

        local active_frames = 0
        for _i, widget in ipairs(fx.created) do
            if widget.kind == "ui/widget/container/framecontainer"
                    and widget.height == 26 and widget.background == "black" then
                active_frames = active_frames + 1
            end
        end
        assert.are.equal("tags", menu._zen_home_strip_runtime.active_id)
        assert.is_true(fx.has_text("Adventure"))
        assert.are.equal(1, active_frames)
    end)

    it("repairs a restored source whose control was removed", function()
        local remembered
        local menu = {
            _zen_home_strip_runtime = {
                source = { kind = "authors" },
                active_id = "authors",
            },
        }
        local Strip = require("modules/library/home/widgets/strip")
        Strip.build({
            width = 600,
            height = 300,
            menu = menu,
            component_id = "strip",
            module_cfg = {
                default_source = { kind = "recent" },
                controls = {
                    enabled = true,
                    order = { "recent", "favorites" },
                    show_buttons = { recent = true, favorites = true },
                    labels = {}, custom_buttons = {},
                },
            },
            data = { getStripItemsForPage = function() return {} end },
            rememberStripState = function(runtime)
                remembered = {
                    source = runtime.source.kind,
                    active_id = runtime.active_id,
                }
            end,
        })

        assert.are.same({ kind = "recent" }, menu._zen_home_strip_runtime.source)
        assert.are.equal("recent", menu._zen_home_strip_runtime.active_id)
        assert.are.same({ source = "recent", active_id = "recent" }, remembered)
    end)

    it("starts on the first visible source tab when controls are enabled", function()
        local requested_source
        local menu = {}
        local Strip = require("modules/library/home/widgets/strip")
        Strip.build({
            width = 600,
            height = 300,
            menu = menu,
            component_id = "strip",
            module_cfg = {
                default_source = { kind = "recent" },
                controls = {
                    enabled = true,
                    order = { "page_left", "to_be_read", "favorites", "recent" },
                    show_buttons = {
                        page_left = true, to_be_read = false,
                        favorites = true, recent = true,
                    },
                    labels = {}, custom_buttons = {},
                },
            },
            data = {
                getStripItemsForPage = function(_self, source)
                    requested_source = source
                    return {}
                end,
            },
        })

        assert.are.same({ kind = "favorites" }, requested_source)
        assert.are.equal("favorites", menu._zen_home_strip_runtime.active_id)
    end)

    it("switches source tabs in place and delegates normal actions and Search", function()
        local menu = {}
        local rebuilt = 0
        local resets = 0
        local opened = {}
        local remembered = {}
        local targets
        menu._home_rebuild = function() rebuilt = rebuilt + 1; return true end
        fx.State.navbar_open_tab = function(id)
            opened[#opened + 1] = id
            return true
        end
        local Strip = require("modules/library/home/widgets/strip")
        Strip.build({
            width = 600,
            height = 300,
            menu = menu,
            component_id = "strip",
            module_cfg = {
                count = 4,
                default_source = { kind = "recent" },
                controls = {
                    enabled = true,
                    order = { "recent", "to_be_read", "tags", "books", "search" },
                    show_buttons = {
                        recent = true, to_be_read = true, tags = true,
                        books = true, search = true,
                    },
                    labels = {}, custom_buttons = {},
                },
            },
            data = {
                getStripItemsForPage = function() return {} end,
                resetStripPages = function() resets = resets + 1 end,
            },
            registerHomeFocusTarget = function(_target, widget) return widget end,
            prepareHomeFocusTarget = function(_target, widget) return widget end,
            activateStripFocusTargets = function(value) targets = value end,
            rememberStripState = function(runtime)
                remembered[#remembered + 1] = {
                    active_id = runtime.active_id,
                    kind = runtime.source.kind,
                }
            end,
        })

        local by_key = {}
        for _i, target in ipairs(targets) do by_key[target.key] = target end
        assert.are.same({ kind = "recent" }, menu._zen_home_strip_runtime.source)
        assert.is_true(by_key["strip-control:to_be_read"].activate())
        assert.are.same({ kind = "to_be_read" }, menu._zen_home_strip_runtime.source)
        assert.are.equal("to_be_read", menu._zen_home_strip_runtime.active_id)
        assert.are.equal(1, rebuilt)
        assert.are.equal(1, resets)

        assert.is_true(by_key["strip-control:books"].activate())
        assert.is_true(by_key["strip-control:tags"].activate())
        assert.are.same({ kind = "tags" }, menu._zen_home_strip_runtime.source)
        assert.are.equal("tags", menu._zen_home_strip_runtime.active_id)
        assert.is_true(by_key["strip-control:search"].activate())
        assert.are.same({ "books", "search" }, opened)
        assert.are.equal(2, rebuilt)
        assert.are.equal(2, resets)
        assert.are.same({
            { active_id = "recent", kind = "recent" },
            { active_id = "to_be_read", kind = "to_be_read" },
            { active_id = "tags", kind = "tags" },
        }, remembered)
    end)

    it("keeps a borrowed Home offset when switching between books and paged tags", function()
        local Strip = require("modules/library/home/widgets/strip")
        local menu, bounds, targets = {}, nil, nil
        local books, groups = {}, {}
        for i = 1, 4 do
            books[i] = { path = "/library/" .. i .. ".epub" }
            groups[i] = {
                is_group = true, group_kind = "tags", group_label = "Tag " .. i,
                group_files = { books[i].path }, group_count = 1,
            }
        end
        local ctx = {
            width = 600,
            height = 300,
            menu = menu,
            component_id = "strip",
            row_space_below = 64,
            module_cfg = {
                count = 4,
                controls = {
                    enabled = true, order = { "recent", "tags" },
                    show_buttons = { recent = true, tags = true },
                    labels = {}, custom_buttons = {},
                },
            },
            data = {
                getStripItemsForPage = function(_self, source)
                    return source.kind == "tags" and groups or books
                end,
                getStripPageInfo = function(_self, source)
                    return { total_pages = source.kind == "tags" and 2 or 1 }
                end,
            },
            prepareHomeFocusTarget = function(_target, child) return child end,
            activateStripFocusTargets = function(value) targets = value end,
            setContentBounds = function(value) bounds = value end,
        }
        menu._home_rebuild = function()
            Strip.build(ctx)
            bounds.set_shift(bounds.max_shift)
        end
        Strip.build(ctx)
        local original = {
            top = bounds.top, bottom = bounds.bottom,
            shift = bounds.max_shift + ctx.row_space_below,
        }
        bounds.set_shift(original.shift)
        for _i, key in ipairs({ "strip-control:tags", "strip-control:recent" }) do
            local control
            for _j, target in ipairs(targets) do
                if target.key == key then control = target end
            end
            assert.is_true(control.activate())
            assert.are.equal(original.top, bounds.top)
            assert.are.equal(original.bottom, bounds.bottom)
            assert.are.equal(original.shift, menu._zen_home_strip_runtime._visual_shift)
        end
        assert.are.equal(4, #fx.folder_calls.builds)
    end)

    it("uses the previous and next controls to page the strip", function()
        local current_page = 0
        local shifted = {}
        local refreshed = 0
        local targets
        local opened = {}
        fx.State.navbar_open_tab = function(id)
            opened[#opened + 1] = id
            return true
        end
        local Strip = require("modules/library/home/widgets/strip")
        Strip.build({
            width = 600,
            height = 300,
            component_id = "strip",
            module_cfg = {
                count = 4,
                controls = {
                    enabled = true,
                    order = { "page_left", "to_be_read", "search", "tags", "page_right" },
                    show_buttons = {
                        page_left = true, to_be_read = true, search = true,
                        tags = true, page_right = true,
                    },
                    labels = {}, custom_buttons = {},
                },
            },
            data = {
                getStripItemsForPage = function(_self, _source, _count, _order,
                        _component_id, delta)
                    return {{
                        path = "/library/page-" .. tostring(current_page + delta) .. ".epub",
                    }}, true
                end,
            },
            shiftStrip = function(_source, _count, _order, direction,
                    _component_id, _two_rows, refresh)
                shifted[#shifted + 1] = direction
                current_page = current_page + (direction == "next" and 1 or -1)
                refresh()
                return true
            end,
            refreshStrip = function() refreshed = refreshed + 1 end,
            prepareHomeFocusTarget = function(_target, widget) return widget end,
            activateStripFocusTargets = function(value) targets = value end,
        })

        local by_key = {}
        for _i, target in ipairs(targets) do by_key[target.key] = target end
        assert.is_true(by_key["strip-control:page_right"].activate())
        assert.are.equal(1, current_page)
        assert.is_true(by_key["strip-control:page_left"].activate())
        assert.are.equal(0, current_page)
        assert.are.same({ "next", "previous" }, shifted)
        assert.are.equal(2, refreshed)
        assert.are.same({}, opened)
    end)

    it("registers the strip page handler for physical page turns", function()
        local current_page = 0
        local shifted = {}
        local handler
        local unregistered = 0
        local Strip = require("modules/library/home/widgets/strip")
        local widget = Strip.build({
            width = 600,
            height = 160,
            component_id = "strip",
            module_cfg = { count = 1, interactive = true },
            data = {
                getStripItemsForPage = function(_self, _source, _count, _order,
                        _component_id, delta)
                    return {{
                        path = "/library/page-" .. tostring(current_page + delta) .. ".epub",
                    }}, true
                end,
            },
            shiftStrip = function(_source, _count, _order, direction,
                    _component_id, _two_rows, refresh)
                shifted[#shifted + 1] = direction
                current_page = current_page + (direction == "next" and 1 or -1)
                refresh()
                return true
            end,
            registerStripPageHandler = function(value)
                handler = value
                return function() unregistered = unregistered + 1 end
            end,
            refreshStrip = function() end,
        })

        assert.is_function(handler)
        assert.is_true(handler("next"))
        assert.is_true(handler("previous"))
        assert.are.same({ "next", "previous" }, shifted)
        widget:free()
        assert.are.equal(1, unregistered)
    end)

    it("does nothing on control hold outside edit mode", function()
        fx.touch_device = true
        local targets
        local Strip = require("modules/library/home/widgets/strip")
        Strip.build({
            width = 600,
            height = 300,
            component_id = "strip",
            module_cfg = {
                default_source = { kind = "recent" },
                controls = {
                    enabled = true,
                    order = { "recent", "to_be_read", "books" },
                    show_buttons = { recent = true, to_be_read = true, books = true },
                    labels = {}, custom_buttons = {},
                },
            },
            data = { getStripItemsForPage = function() return {} end },
            prepareHomeFocusTarget = function(_target, widget) return widget end,
            activateStripFocusTargets = function(value) targets = value end,
        })

        for _i, widget in ipairs(fx.created) do
            assert.is_nil(widget.onHoldStripControl)
        end

        local by_key = {}
        for _i, target in ipairs(targets) do by_key[target.key] = target end
        assert.is_nil(by_key["strip-control:recent"].context)
        assert.is_nil(by_key["strip-control:to_be_read"].context)
        assert.is_nil(by_key["strip-control:books"].context)
    end)

    it("opens Strip settings from every control hold in edit mode", function()
        fx.touch_device = true
        local settings_opened = 0
        local targets
        local Strip = require("modules/library/home/widgets/strip")
        Strip.build({
            width = 600,
            height = 300,
            component_id = "strip",
            editMode = true,
            module_cfg = {
                default_source = { kind = "recent" },
                controls = {
                    enabled = true,
                    order = { "recent", "search" },
                    show_buttons = { recent = true, search = true },
                    labels = {}, custom_buttons = {},
                },
            },
            data = { getStripItemsForPage = function() return {} end },
            prepareHomeFocusTarget = function(_target, widget) return widget end,
            activateStripFocusTargets = function(value) targets = value end,
            openWidgetSettings = function()
                settings_opened = settings_opened + 1
                return true
            end,
        })

        local control_inputs = {}
        for _i, widget in ipairs(fx.created) do
            if type(widget.onHoldStripControl) == "function" then
                control_inputs[#control_inputs + 1] = widget
            end
        end
        assert.are.equal(2, #control_inputs)
        assert.is_true(control_inputs[1]:onHoldStripControl(
            nil, { pos = { x = 1, y = 1 } }))

        local by_key = {}
        for _i, target in ipairs(targets) do by_key[target.key] = target end
        assert.is_true(by_key["strip-control:recent"].context())
        assert.is_true(by_key["strip-control:search"].context())
        assert.are.equal(3, settings_opened)
    end)
end)
