-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Home strip part: one page's frame of cover rows, titles, page dots and focus targets.
return function(shared)
    local Background = require("common/ui/background")
    local Scale = require("common/ui/scale")
    local Blitbuffer = require("ffi/blitbuffer")
    local Geom = require("ui/geometry")
    local HorizontalGroup = require("ui/widget/horizontalgroup")
    local HorizontalSpan = require("ui/widget/horizontalspan")
    local FrameContainer = require("ui/widget/container/framecontainer")
    local CenterContainer = require("ui/widget/container/centercontainer")
    local LeftContainer = require("ui/widget/container/leftcontainer")
    local TopContainer = require("ui/widget/container/topcontainer")
    local TextBoxWidget = require("ui/widget/textboxwidget")
    local InputContainer = require("ui/widget/container/inputcontainer")
    local GestureRange = require("ui/gesturerange")
    local VerticalGroup = require("ui/widget/verticalgroup")
    local VerticalSpan = require("ui/widget/verticalspan")
    local cover_common = require("modules/library/cover_art/cover_common")
    local CoverUtils = require("common/books/cover_utils")
    local FolderCover = require("modules/library/cover_art/folder_cover")
    local Font = require("ui/font")
    local Device = require("device")
    local BookOpenTap = require("common/ui/book_open_tap")
    local Screen = Device.screen
    local wants_strip_titles, get_page_books, width = shared.wants_strip_titles, shared.get_page_books, shared.width
    local height, ctx, source_name, outer_height = shared.height, shared.ctx, shared.source_name, shared.outer_height
    local outer_width, set_visual_bounds, logger = shared.outer_width, shared.set_visual_bounds, shared.logger
    local source, add_control_targets, metrics = shared.source, shared.add_control_targets, shared.metrics
    local per_row, two_rows, get_zen_config = shared.per_row, shared.two_rows, shared.get_zen_config
    local center_books, cover_row_width = shared.center_books, shared.cover_row_width
    local cover_height_for_width, decorate_covers = shared.cover_height_for_width, shared.decorate_covers
    local apply_strip_cover_decorations, strip_config = shared.apply_strip_cover_decorations, shared.strip_config
    local show_badges, hydration_failed_paths = shared.show_badges, shared.hydration_failed_paths
    local interactive, page_cache = shared.interactive, shared.page_cache
    local set_opening_banner_cover, dots_h = shared.set_opening_banner_cover, shared.dots_h
    local paint_page_dots = shared.paint_page_dots

    return function(page_delta, supplied_books)
        local started_at = os.clock()
        local show_strip_titles = wants_strip_titles
        local books = supplied_books or get_page_books(page_delta or 0) or {}
        local cover_plans = {}
        local covers_by_path = {}
        if #books == 0 then
        local empty_cover, cover_w, cover_h = cover_common.make_empty_placeholder_cover(
            width, height,
            { border = cover_common.BORDER_SIZE, background = Blitbuffer.COLOR_LIGHT_GRAY }
        )
        local gap = math.max(4, Screen:scaleBySize(8))
        local message_w = math.max(1, width - cover_w - gap)
        local empty_message = TextBoxWidget:new{
            text = ctx.empty_message or cover_common.get_empty_message(source_name),
            face = Font:getFace("smallinfofont", Scale.font(10)),
            width = message_w,
            alignment = "left",
            alignment_strict = true,
            height_adjust = true,
        }
        local empty_row = HorizontalGroup:new{
            empty_cover,
            HorizontalSpan:new{ width = gap },
            CenterContainer:new{
                dimen = Geom:new{ w = message_w, h = cover_h },
                empty_message,
            },
        }
        local empty_top = math.floor(math.max(0, outer_height - cover_h) / 2)
        local empty_container = CenterContainer:new{
            dimen = Geom:new{ w = outer_width, h = outer_height },
            empty_row,
        }
        local empty_base_shift, empty_controls_top = set_visual_bounds(
            page_delta, empty_top, empty_top + cover_h)
        local original_empty_paint = empty_container.paintTo
        empty_container.paintTo = function(self, bb, x, y)
            return original_empty_paint(
                self, bb, x, y + empty_base_shift + shared.visual_shift)
        end
        local empty_frame = FrameContainer:new{
            width = outer_width,
            height = outer_height,
            padding = 0,
            bordersize = 0,
            background = Background.tile_bg(Blitbuffer.COLOR_WHITE),
            empty_container,
        }
        logger.perf("strip frame built", (os.clock() - started_at) * 1000,
            "component=", ctx.component_id or source,
            "page_delta=", page_delta or 0,
            "books=", 0)
            return empty_frame, add_control_targets({}), {}, books, cover_plans,
                empty_controls_top
        end

    local num_rows = metrics.rows
    local row_gap = metrics.row_gap
    local row_top_pad = metrics.row_top_pad
    local row_bottom_pad = metrics.row_bottom_pad
    local row_inner_bottom_pad = metrics.row_inner_bottom_pad
    local strip_title_face = metrics.strip_title_face
    -- Measure the real rendered single-line height: TextBoxWidget renders at
    -- round((1+line_height)*face.size) and bumps a too-small height up to that,
    -- so a guessed title_h underreserves and the title overflows into the navbar.
    local title_h = show_strip_titles and metrics.title_h or 0
    local title_gap = show_strip_titles and metrics.title_gap or 0
    -- cover_common floors cover height at 28px, so a row never shrinks below it.
    local MIN_COVER_H = 28

    local row_books = {}
    for r = 1, num_rows do
        row_books[r] = {}
    end
    for i, book in ipairs(books) do
        local r = math.ceil(i / per_row)
        if r <= num_rows then
            table.insert(row_books[r], book)
        end
    end
    local visible_rows = 0
    for r = 1, num_rows do
        if #row_books[r] > 0 then
            visible_rows = visible_rows + 1
        end
    end
    if visible_rows < 1 then visible_rows = 1 end
    local layout_rows = two_rows and num_rows or visible_rows
    local fixed_h = row_top_pad
        + row_bottom_pad
        + math.max(0, layout_rows - 1) * row_gap
        + math.max(0, layout_rows - 1) * row_inner_bottom_pad
    local avail_h = height - fixed_h
    -- Covers can't shrink below MIN_COVER_H; if titles won't also fit within `height`,
    -- drop them so the strip never overflows downward into the navbar (2-row / rotation).
    if show_strip_titles
            and avail_h < layout_rows * (MIN_COVER_H + title_gap + title_h) then
        show_strip_titles = false
        title_h = 0
        title_gap = 0
    end
    local per_row_budget = math.floor(
        (avail_h - layout_rows * (title_h + title_gap)) / layout_rows)
    local max_cover_h_per_row = math.max(1, math.min(MIN_COVER_H, per_row_budget))
    if per_row_budget > MIN_COVER_H then max_cover_h_per_row = per_row_budget end
    local page_focus_targets = {}
    local hydration_jobs = {}

    local function build_group_cover(book, max_cover_w, cover_h)
        local config = type(ctx.zen_config) == "table" and ctx.zen_config
            or get_zen_config() or {}
        local features = type(config.features) == "table" and config.features or {}
        local uniform = features.browser_cover_mosaic_uniform == true
        -- Match book-cover bounds; spine lines paint outside this box.
        local target_w, target_h = CoverUtils.calcDims(max_cover_w, cover_h)
        local entry = book.is_folder == true and {
            path = book.folder_path,
            text = book.group_label,
            is_directory = true,
            attr = { mode = "directory" },
        } or {
            _zen_files = book.group_files or {},
            is_series_group = book.group_kind == "series",
            text = book.group_label,
            mandatory = book.group_count,
        }
        local specs = {
            max_cover_w = target_w,
            max_cover_h = target_h,
            uniform = uniform,
        }
        local result = FolderCover.build(
            ctx.menu or {}, entry, book.group_label, target_w, target_h, {
                cached_only = true,
                cover_specs = specs,
                uniform = uniform,
            })
        local frame = result.frame
        local frame_size = type(frame.getSize) == "function" and frame:getSize()
            or frame.dimen or { w = target_w, h = target_h }
        local cover = CenterContainer:new{
            dimen = Geom:new{ w = target_w, h = target_h },
            frame,
        }
        cover = FolderCover.overlayName(cover, {
            width = target_w,
            height = target_h,
            title = result.title,
            strip_height = show_strip_titles and title_h or 0,
            cover_dimen = frame_size,
            config = config,
        })
        cover = FolderCover.decorateWidget(cover, frame, result.count, config)
        local job
        if result.needs_hydration then
            local members = {}
            local entries = type(result.entries) == "table" and result.entries or {}
            for index, member in ipairs(entries) do
                local path = member.path or member.file
                if type(path) == "string" and path ~= "" then
                    local member_w, member_h = CoverUtils.getFolderPreviewBounds(
                        result.mode, target_w, target_h, #entries, index)
                    members[#members + 1] = {
                        book = { path = path },
                        path = path,
                        width = member_w or target_w,
                        height = member_h or target_h,
                    }
                end
            end
            job = {
                folder_entry = entry,
                title = result.title,
                path = book.folder_path or table.concat({
                    "group", tostring(book.group_kind), tostring(book.group_label),
                }, "\30"),
                width = target_w,
                height = target_h,
                cover_specs = specs,
                uniform = uniform,
                cover_count = result.cover_count or 0,
                members = members,
            }
        end
        return cover, target_w, target_h, job
    end

    local function build_row_widget(row_list, row_num)
        local n = #row_list
        local row_capacity = per_row
        local center_short_row = center_books and n <= 3
        local left_align_partial = not center_short_row and n < per_row
        local min_gap = math.max(6, math.min(Screen:scaleBySize(14), math.floor(width * 0.018)))
        local max_cover_w = math.max(24, math.floor(
            (cover_row_width - min_gap * (row_capacity - 1)) / row_capacity))
        local cover_h = math.min(
            max_cover_h_per_row, cover_height_for_width(max_cover_w))
        if cover_h < 1 then cover_h = max_cover_h_per_row end

        local items = {}
        local covers_w = 0
        local row_h = 0
        for _i, book in ipairs(row_list) do
            local cover, cover_w, rendered_cover_h, hydration_job
            if book.is_group == true then
                cover, cover_w, rendered_cover_h, hydration_job =
                    build_group_cover(book, max_cover_w, cover_h)
            else
                local needs_hydration
                cover, cover_w, rendered_cover_h, needs_hydration =
                    cover_common.make_cover_widget(
                        book,
                        max_cover_w,
                        cover_h,
                        {
                            border = cover_common.BORDER_SIZE,
                            background = Blitbuffer.COLOR_LIGHT_GRAY,
                            decorate = decorate_covers and function(frame)
                                apply_strip_cover_decorations(
                                    frame, book, strip_config, show_badges)
                            end or nil,
                        }
                    )
                if needs_hydration and not hydration_failed_paths[book.path] then
                    hydration_job = {
                        book = book,
                        path = book.path,
                        width = cover_w or max_cover_w,
                        height = rendered_cover_h or cover_h,
                    }
                end
            end
            cover_w = cover_w or max_cover_w
            local cover_size = cover.getSize and cover:getSize() or nil
            local actual_cover_h = rendered_cover_h or (cover_size and cover_size.h) or cover_h
            cover_plans[#cover_plans + 1] = {
                width = cover_w,
                height = actual_cover_h,
            }
            if hydration_job and not hydration_failed_paths[hydration_job.path] then
                hydration_jobs[#hydration_jobs + 1] = hydration_job
            end
            local item_h = show_strip_titles and (actual_cover_h + title_gap + title_h) or actual_cover_h
            if item_h > row_h then row_h = item_h end
            covers_w = covers_w + cover_w
            items[#items + 1] = {
                book = book,
                cover = cover,
                w = cover_w,
                cover_h = actual_cover_h,
                h = item_h,
            }
        end

        local gap = 0
        local extra_gap_px = 0
        if #items > 1 then
            local gap_slots = left_align_partial and math.max(1, row_capacity - 1) or (#items - 1)
            local avg_cover_w = math.floor(covers_w / #items)
            local cover_slots_w = left_align_partial and (avg_cover_w * row_capacity) or covers_w
            local available_gap = center_short_row
                and (min_gap * gap_slots)
                or math.max(
                    min_gap * gap_slots,
                    cover_row_width - cover_slots_w)
            gap = math.floor(available_gap / gap_slots)
            local fill_available_width = true
            if metrics.phone_shaped then
                local phone_gap = math.max(min_gap, math.min(
                    Screen:scaleBySize(24), math.floor(width * 0.045)))
                if gap > phone_gap then fill_available_width = false end
                gap = math.min(gap, phone_gap)
            end
            if fill_available_width and not center_short_row then
                extra_gap_px = math.max(0, available_gap - gap * gap_slots)
            end
        end

        local row = HorizontalGroup:new{ align = "center" }
        for idx, item in ipairs(items) do
            local book = item.book
            local item_w = item.w
            local path = book.path
            if path then covers_by_path[path] = item.cover end

            local content
            if show_strip_titles and title_h > 0 then
                content = VerticalGroup:new{
                    align = "center",
                    CenterContainer:new{
                        dimen = Geom:new{ w = item_w, h = item.cover_h },
                        item.cover,
                    },
                    VerticalSpan:new{ width = title_gap },
                    TextBoxWidget:new{
                        text = book.is_group == true
                            and (book.is_folder == true and (book.group_label or "")
                                or (book.group_label or "") .. " ("
                                    .. tostring(book.group_count or 0) .. ")")
                            or book.title or "",
                        width = item_w,
                        height = title_h,
                        face = strip_title_face,
                        bold = true,
                        alignment = "center",
                        fgcolor = Blitbuffer.COLOR_BLACK,
                        height_overflow_show_ellipsis = true,
                    },
                }
            else
                content = CenterContainer:new{ dimen = Geom:new{ w = item_w, h = item.cover_h }, item.cover }
            end

            local item_widget = content
            if interactive and Device:isTouchDevice() then
                local tap = InputContainer:new{
                    dimen = Geom:new{ w = item_w, h = item.h },
                    ges_events = {
                        TapCover = {
                            GestureRange:new{ ges = "tap", range = Geom:new{
                                x = 0, y = 0,
                                w = Screen:getWidth(), h = Screen:getHeight(),
                            } },
                        },
                        HoldCover = {
                            GestureRange:new{ ges = "hold", range = Geom:new{
                                x = 0, y = 0,
                                w = Screen:getWidth(), h = Screen:getHeight(),
                            } },
                        },
                    },
                }
                tap.onTapCover = function(tap_self, _arg, ges)
                    if not tap_self.dimen or not ges or not ges.pos then return false end
                    if ctx.openTopMenu and ctx.openTopMenu(ges) then return true end
                    if not tap_self.dimen:contains(ges.pos) then return false end
                    if book.is_group == true then
                        BookOpenTap.reset()
                        if type(ctx.openStripGroup) == "function" then ctx.openStripGroup(book) end
                        return true
                    end
                    if ctx.openCover then return ctx.openCover(path) end
                    if ges.time ~= nil and not BookOpenTap.shouldOpen(path, ges.time, function()
                        tap.onHoldCover(tap_self, nil, ges)
                    end, function()
                        -- Hydration may have freed the tapped frame during the delay.
                        -- Resolve by path so the pending open keeps its original book.
                        local entry = page_cache[0]
                        local covers = entry and not entry.freed and entry.frame
                            and entry.frame._zen_covers_by_path
                        if not ctx.skipOpeningBanner then
                            set_opening_banner_cover(covers and covers[path])
                        end
                        ctx.openBook(path)
                    end) then return true end
                    if not ctx.skipOpeningBanner then set_opening_banner_cover(item.cover) end
                    ctx.openBook(path)
                    return true
                end
                tap.onHoldCover = function(tap_self, _arg, ges)
                    if not tap_self.dimen or not ges or not ges.pos then return false end
                    if not tap_self.dimen:contains(ges.pos) then return false end
                    BookOpenTap.reset()
                    if book.is_group == true then
                        if type(ctx.showStripGroupMenu) == "function" then
                            return ctx.showStripGroupMenu(book)
                        end
                        return false
                    end
                    if ctx.showBookMenu then return ctx.showBookMenu(path, source_name) end
                    return false
                end
                tap[1] = content
                item_widget = tap
            end
            if interactive and type(ctx.registerHomeFocusTarget) == "function" then
                local target = {
                    key = (book.is_group == true and "group:" or "book:")
                        .. tostring(book.group_label or path),
                    subrow = row_num or 1,
                    col = idx,
                    width = item_w,
                    height = item.h,
                    activate = function()
                        if book.is_group == true then
                            if type(ctx.openStripGroup) == "function" then
                                return ctx.openStripGroup(book)
                            end
                            return false
                        end
                        if ctx.openCover then return ctx.openCover(path) end
                        if not ctx.skipOpeningBanner then set_opening_banner_cover(item.cover) end
                        ctx.openBook(path)
                        return true
                    end,
                    context = function()
                        if book.is_group == true then
                            if type(ctx.showStripGroupMenu) == "function" then
                                return ctx.showStripGroupMenu(book)
                            end
                            return false
                        end
                        if ctx.showBookMenu then return ctx.showBookMenu(path, source_name) end
                        return false
                    end,
                }
                if type(ctx.prepareHomeFocusTarget) == "function" then
                    item_widget = ctx.prepareHomeFocusTarget(target, item_widget)
                    page_focus_targets[#page_focus_targets + 1] = target
                else
                    item_widget = ctx.registerHomeFocusTarget(target, item_widget)
                end
            end

            table.insert(row, item_widget)
            if idx < #items then
                local gap_w = gap
                if extra_gap_px > 0 then
                    gap_w = gap_w + 1
                    extra_gap_px = extra_gap_px - 1
                end
                table.insert(row, HorizontalSpan:new{ width = gap_w })
            end
        end

        return row, row_h
    end

    local vgroup = VerticalGroup:new{}
    table.insert(vgroup, VerticalSpan:new{ width = row_top_pad })
    local total_row_h = 0
    for r = 1, num_rows do
        if #row_books[r] > 0 then
            local row_widget, row_h = build_row_widget(row_books[r], r)
            total_row_h = total_row_h + row_h
            local container = not (center_books and #row_books[r] <= 3)
                and LeftContainer or CenterContainer
            table.insert(vgroup, container:new{
                dimen = Geom:new{ w = cover_row_width, h = row_h },
                row_widget,
            })
            if r < num_rows and #row_books[r + 1] > 0 then
                if row_inner_bottom_pad > 0 then
                    table.insert(vgroup, VerticalSpan:new{ width = row_inner_bottom_pad })
                end
                table.insert(vgroup, VerticalSpan:new{ width = row_gap })
            end
        end
    end
    table.insert(vgroup, VerticalSpan:new{ width = row_bottom_pad })

    local visual_size = vgroup:getSize()
    local inner_slack = math.max(0, height - (visual_size.h or height))
    local sparse_two_rows = two_rows and visible_rows < num_rows
    local inner_top = sparse_two_rows and 0 or math.floor(inner_slack / 2)
    local ContentContainer = sparse_two_rows and TopContainer or CenterContainer
    local content_container = ContentContainer:new{
        dimen = Geom:new{ w = width, h = height },
        vgroup,
    }
    local content_base_shift = 0
    local original_content_paint = content_container.paintTo
    content_container.paintTo = function(self, bb, x, y)
        return original_content_paint(
            self, bb, x, y + content_base_shift + shared.visual_shift)
    end
    -- The covers are centred in the row above the page dots band; the band
    -- (metrics.dots_h, zero when the indicator is off) is the frame's own
    -- bottom, so the dots never leave the row.
    local cover_area_h = math.max(1, outer_height - dots_h)
    local outer_top = math.floor(math.max(0, cover_area_h - height) / 2)
    local visible_bottom = row_top_pad + total_row_h
        + math.max(0, visible_rows - 1) * (row_gap + row_inner_bottom_pad)
    local visual_top = outer_top + inner_top + row_top_pad
    local visual_bottom = outer_top + inner_top + visible_bottom
    if sparse_two_rows then
        visual_bottom = visual_top + height
    end
    local controls_top
    content_base_shift, controls_top = set_visual_bounds(
        page_delta, visual_top, visual_bottom)

    local frame = FrameContainer:new{
        _zen_covers_by_path = covers_by_path,
        width = outer_width,
        height = outer_height,
        padding = 0,
        bordersize = 0,
        background = Background.tile_bg(Blitbuffer.COLOR_WHITE),
        CenterContainer:new{
            dimen = Geom:new{ w = outer_width, h = cover_area_h },
            content_container,
        },
    }
    if dots_h > 0 then
        local original_frame_paint = frame.paintTo
        frame.paintTo = function(self, bb, x, y)
            original_frame_paint(self, bb, x, y)
            if shared.dots_info then
                paint_page_dots(bb, x,
                    y + visual_bottom + content_base_shift + shared.visual_shift + metrics.dot_gap_above,
                    outer_width, metrics.dot_diam, metrics.dot_gap, shared.dots_info)
            end
        end
    end

    logger.perf("strip frame built", (os.clock() - started_at) * 1000,
        "component=", ctx.component_id or source,
        "page_delta=", page_delta or 0,
        "books=", #books)
        return frame, add_control_targets(page_focus_targets), hydration_jobs,
            books, cover_plans, controls_top
    end
end
