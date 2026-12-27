-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

local Background = require("common/ui/background")
local Blitbuffer = require("ffi/blitbuffer")
local Geom = require("ui/geometry")
local FrameContainer = require("ui/widget/container/framecontainer")
local CenterContainer = require("ui/widget/container/centercontainer")
local InputContainer = require("ui/widget/container/inputcontainer")
local GestureRange = require("ui/gesturerange")
local OverlapGroup = require("ui/widget/overlapgroup")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")
local cover_common = require("modules/library/cover_art/cover_common")
local FolderCover = require("modules/library/cover_art/folder_cover")
local Device = require("device")
local MemoryPolicy = require("common/data/memory_policy")
local utils = require("common/core/utils")
local WidgetResources = require("common/ui/widget_resources")
local BookOpenTap = require("common/ui/book_open_tap")
local ButtonModel = require("common/ui/nav_button_model")
local logger = require("common/core/zen_logger").new("home_strip")
local HYDRATE_DELAY_S = 0.05
local COVER_POLL_S = 0.4
local PRELOAD_DELAY_S = 0.35
local PRELOAD_TICK_S = 0.05
local PRELOAD_CHUNK = 4
local PRELOAD_BUDGET_S = 0.03

local M = {}
M.CONTROLS_HEIGHT = 30
M.SIZE = { units = 2.5 }
local PARTS = "modules/library/home/widgets/strip_common/"
local Layout = require(PARTS .. "layout")(M)
local Paint = require(PARTS .. "paint")
local strip_layout_metrics, get_zen_config = Layout.strip_layout_metrics, Layout.get_zen_config
local cover_height_for_width = Layout.cover_height_for_width
local set_opening_banner_cover = Layout.set_opening_banner_cover
local page_info_for, apply_strip_cover_decorations = Paint.page_info_for, Paint.apply_strip_cover_decorations
local paint_page_dots = Paint.paint_page_dots

function M.build_strip(ctx, source_key)
    local outer_width = ctx.width
    local total_outer_height = ctx.height
    local Screen = Device.screen
    local module_cfg = type(ctx.module_cfg) == "table" and ctx.module_cfg or {}
    local metrics = strip_layout_metrics(outer_width, module_cfg)
    local controls_cfg = type(module_cfg.controls) == "table" and module_cfg.controls or {}
    local controls_enabled = metrics.controls_enabled
    local controls_height = metrics.controls_height
    local controls_gap = metrics.controls_gap
    local controls_top_gap = metrics.controls_top_gap
    local controls_and_gap = controls_height + controls_gap
    local outer_height = math.max(1, total_outer_height - controls_and_gap)
    local width = metrics.width
    -- The covers get the row minus the page dots band; the band stays below
    -- them whether or not this source has dots to show.
    local dots_h = metrics.dots_h
    local height = math.max(
        1, outer_height - metrics.vertical_padding * 2 - controls_top_gap - dots_h)
    local runtime = ctx.menu and ctx.menu._zen_home_strip_runtime
    local runtime_created = false
    local function default_source()
        if controls_enabled then
            local first_source = ButtonModel.firstVisibleSource(controls_cfg)
            if first_source then return utils.deepcopy(first_source) end
        end
        local configured = type(module_cfg.default_source) == "table"
            and module_cfg.default_source or { kind = "recent" }
        if configured.kind == "kindle" and not ButtonModel.isAvailable("kindle") then
            return { kind = "recent" }
        end
        return utils.deepcopy(configured)
    end
    if type(runtime) ~= "table" then
        runtime = { source = default_source() }
        if source_key then
            runtime.source = { kind = source_key == "recently_read" and "recent"
                or source_key == "custom_strip" and "custom" or source_key }
        end
        if ctx.menu then ctx.menu._zen_home_strip_runtime = runtime end
        runtime_created = true
    end
    local source = runtime.source or { kind = "recent" }
    if type(source) ~= "table" then source = { kind = "recent" } end
    local source_name = source.kind == "recent" and "recently_read"
        or source.kind == "custom" and "custom_strip" or source.kind
    local order = module_cfg.order or "default"
    local two_rows = metrics.two_rows
    -- Keep the painted cover borders inside the controls inset.
    local cover_row_width = math.max(1, width - cover_common.BORDER_SIZE * 2)
    local per_row = metrics.per_row
    local count = metrics.count
    local wants_strip_titles = module_cfg.show_strip_titles == true
    local show_badges = module_cfg.show_badges == true
    local strip_config = type(ctx.zen_config) == "table" and ctx.zen_config
        or get_zen_config() or {}
    local cover_badges = type(strip_config.browser_cover_badges) == "table"
        and strip_config.browser_cover_badges or {}
    local decorate_covers = show_badges or cover_badges.dim_finished_books == true
    local center_books = module_cfg.center_books == true
    local interactive = module_cfg.interactive ~= false
    local page_cache = {}
    local has_adjacent_pages = false
    local hydration_failed_paths = {}
    -- Read live by the frame part: refreshed as the strip pages and shifts.
    local shared = { visual_shift = 0 }
    local controls_visual_top = 0

    local function get_page_books(page_delta)
        if type(ctx.data.getStripItemsForPage) == "function" then
            local books, has_adjacent = ctx.data:getStripItemsForPage(
                source, count, order, ctx.component_id, page_delta)
            has_adjacent_pages = has_adjacent == true
            return books
        end
        if type(ctx.data.getBooksForStripPage) == "function" then
            local books, has_adjacent = ctx.data:getBooksForStripPage(
                source_name, count, order, ctx.component_id, page_delta)
            has_adjacent_pages = has_adjacent == true
            return books
        end
        if page_delta == 0 then
            return ctx.data:getBooksForStrip(source_name, count, order, ctx.component_id)
        end
        return nil
    end

    local function rebuild_home()
        if ctx.menu and type(ctx.menu._home_rebuild) == "function" then
            runtime._locked_visual_shift = tonumber(runtime._visual_shift) or 0
            ctx.menu:_home_rebuild()
            return true
        end
        return false
    end

    local function reset_strip_pages()
        if type(ctx.data.resetStripPages) == "function" then
            ctx.data:resetStripPages()
        end
    end

    local function descriptors_match(a, b)
        return type(a) == "table" and type(b) == "table"
            and a.kind == b.kind and a.value == b.value
    end

    local function parent_descriptor_matches(descriptor, current_source)
        return type(descriptor) == "table" and type(current_source) == "table"
            and descriptor.kind == "tags" and current_source.kind == "tag"
    end

    local function visible_source_entry(id)
        local entry = controls_cfg.show_buttons and controls_cfg.show_buttons[id]
            and ButtonModel.find(controls_cfg, id) or nil
        return entry and ButtonModel.isAvailable(entry) and entry or nil
    end

    local function find_source_control(parent_match)
        for _i, id in ipairs(controls_cfg.order or {}) do
            local entry = visible_source_entry(id)
            local descriptor = entry and ButtonModel.sourceDescriptor(entry)
            local matches = parent_match and parent_descriptor_matches(descriptor, source)
                or not parent_match and descriptors_match(descriptor, source)
            if matches then return id end
        end
    end

    local runtime_repaired = false
    if runtime.active_id ~= nil then
        local entry = visible_source_entry(runtime.active_id)
        local descriptor = entry and ButtonModel.sourceDescriptor(entry)
        if not descriptors_match(descriptor, source)
                and not parent_descriptor_matches(descriptor, source) then
            runtime.active_id = nil
            source = default_source()
            runtime.source = source
            source_name = source.kind == "recent" and "recently_read"
                or source.kind == "custom" and "custom_strip" or source.kind
            runtime_repaired = true
        end
    end
    if runtime.active_id == nil then
        runtime.active_id = find_source_control(false) or find_source_control(true)
    end
    if source.drill and type(ctx.data.isStripGroupMissing) == "function"
            and ctx.data:isStripGroupMissing(source) then
        source.drill = nil
        runtime_repaired = true
    end

    local function remember_strip_state()
        if type(ctx.rememberStripState) == "function" then
            ctx.rememberStripState(runtime)
        end
    end

    if runtime_created or runtime_repaired then
        remember_strip_state()
    end

    -- Page dots state for the source the strip settled on (after any repair
    -- above) and the page currently shown. Refreshed whenever the strip pages
    -- (refresh_strip runs after the offset moved), so it does not depend on
    -- when a cached page frame happens to be built.
    shared.dots_info = page_info_for(ctx, module_cfg, source, count)

    local active_group = source.drill and source.drill.label or nil
    if active_group == nil and source.kind == "tag" and runtime.active_id == "tags" then
        active_group = source.value
    end

    ctx.openStripGroup = function(book)
        if type(book) ~= "table" or book.is_group ~= true then return false end
        local nested_series = book.group_kind == "series"
            and (source.kind == "tag" or source.kind == "tags" and source.drill ~= nil)
        local parent = nested_series and source.drill
            and { label = source.drill.label } or nil
        source.drill = {
            label = book.group_label,
            series = nested_series or nil,
            parent = parent,
        }
        if book.is_folder == true then
            source.drill.path = book.folder_path
        else
            source.drill.files = utils.deepcopy(book.group_files or {})
        end
        runtime.source = source
        remember_strip_state()
        return rebuild_home()
    end

    local shift_strip_page
    local controls_widget
    local control_targets = {}
    if controls_enabled then
        local config = get_zen_config() or {}
        local features = type(config.features) == "table" and config.features or {}
        local StripControls = require(
            "modules/library/home/widgets/strip_controls")
        controls_widget, control_targets = StripControls.build{
            width = width,
            height = controls_height,
            controls = controls_cfg,
            rounded = features.browser_cover_rounded_corners == true,
            active_id = runtime.active_id,
            active_group = active_group,
            prepare_focus = ctx.prepareHomeFocusTarget,
            -- Only Home runs controls itself; End of book, which shares this strip, takes no plugin buttons.
            redraw = ctx.executeControl and function()
                require("modules/library/home/components/registry").refresh()
            end,
            on_source = function(entry)
                if runtime.active_id == entry.id then
                    if source.drill then
                        source.drill = source.drill.parent
                        runtime.source = source
                        remember_strip_state()
                        return rebuild_home()
                    end
                    return true
                end
                local descriptor = ButtonModel.sourceDescriptor(entry)
                if not descriptor then return false end
                reset_strip_pages()
                runtime.source = utils.deepcopy(descriptor)
                runtime.active_id = entry.id
                remember_strip_state()
                return rebuild_home()
            end,
            on_action = function(entry)
                if entry.id == "page_left" or entry.id == "page_right" then
                    local direction = entry.id == "page_left" and "previous" or "next"
                    return type(shift_strip_page) == "function"
                        and shift_strip_page(direction) or false
                end
                return (ctx.executeControl or ButtonModel.execute)(entry)
            end,
            on_hold = ctx.editMode == true and function()
                return type(ctx.openWidgetSettings) == "function"
                    and ctx.openWidgetSettings() == true
            end or nil,
        }
    end

    local function add_control_targets(targets)
        if #control_targets == 0 then return targets end
        local combined = {}
        for _i, target in ipairs(control_targets) do combined[#combined + 1] = target end
        for _i, target in ipairs(targets or {}) do combined[#combined + 1] = target end
        return combined
    end

    local function set_visual_bounds(page_delta, visual_top, visual_bottom)
        local base_shift = controls_enabled and controls_top_gap - visual_top or 0
        local adjusted_top = visual_top + base_shift
        if page_delta ~= 0 then return base_shift, adjusted_top end
        controls_visual_top = adjusted_top
        if type(ctx.setContentBounds) == "function" then
            -- Reserve hidden dots too, so tab changes keep the same shift range.
            local dots_ink_h = metrics.dot_gap_above + metrics.dot_diam
            local group_bottom = controls_and_gap + visual_bottom + base_shift + dots_ink_h
            local locked_shift = tonumber(runtime._locked_visual_shift)
            if locked_shift then
                local natural_max = total_outer_height - group_bottom
                    + (ctx.row_space_below or 0)
                locked_shift = math.min(natural_max, locked_shift)
            end
            ctx.setContentBounds{
                top = adjusted_top,
                bottom = group_bottom,
                min_shift = locked_shift or -adjusted_top,
                max_shift = locked_shift or total_outer_height - group_bottom,
                lock_shift = locked_shift ~= nil,
                bottom_anchor_offset = controls_enabled
                    and math.max(0, tonumber(ctx.row_gap_above) or 0) or 0,
                set_shift = function(shift)
                    shared.visual_shift = shift
                    runtime._visual_shift = shift
                    runtime._locked_visual_shift = nil
                end,
            }
        end
        return base_shift, adjusted_top
    end

    -- The frame part's view of this build: set once these locals are final.
    shared.add_control_targets = add_control_targets
    shared.apply_strip_cover_decorations, shared.center_books = apply_strip_cover_decorations, center_books
    shared.cover_height_for_width, shared.cover_row_width, shared.ctx = cover_height_for_width, cover_row_width, ctx
    shared.decorate_covers, shared.dots_h, shared.get_page_books = decorate_covers, dots_h, get_page_books
    shared.get_zen_config, shared.height = get_zen_config, height
    shared.hydration_failed_paths, shared.interactive, shared.logger = hydration_failed_paths, interactive, logger
    shared.metrics, shared.outer_height, shared.outer_width = metrics, outer_height, outer_width
    shared.page_cache, shared.paint_page_dots, shared.per_row = page_cache, paint_page_dots, per_row
    shared.set_opening_banner_cover, shared.set_visual_bounds = set_opening_banner_cover, set_visual_bounds
    shared.show_badges, shared.source, shared.source_name = show_badges, source, source_name
    shared.strip_config, shared.two_rows, shared.wants_strip_titles = strip_config, two_rows, wants_strip_titles
    shared.width = width
    local build_frame = require(PARTS .. "frame")(shared)

    local frame, initial_targets, initial_jobs, initial_books, initial_plans,
        initial_controls_top = build_frame(0)
    if type(ctx.activateStripFocusTargets) == "function" then
        ctx.activateStripFocusTargets(initial_targets)
    end

    local can_swipe = interactive and Device:isTouchDevice()
    local swipe = InputContainer:new{
        dimen = Geom:new{ w = outer_width, h = outer_height },
        ges_events = can_swipe and {
            SwipeStrip = {
                GestureRange:new{ ges = "swipe", range = Geom:new{
                    x = 0, y = 0,
                    w = Screen:getWidth(), h = Screen:getHeight(),
                } },
            },
        } or {},
    }
    local repaint_widget = swipe
    local UIManager = require("ui/uimanager")
    local closed = false
    local has_cover_listener = type(ctx.registerStripCoverListener) == "function"
    local visible_hydrate_fn
    local prewarm_fn
    local prewarm_direction = 1
    local has_paged = false -- prewarm only once the user has paged at least once
    local swap_sequence = 0

    local function repaint_strip()
        if not ctx.refreshStrip then
            UIManager:setDirty(ctx.menu, "ui")
            return
        end
        local dimen = repaint_widget.dimen
        local shift = tonumber(shared.visual_shift) or 0
        if dimen then
            local border = cover_common.BORDER_SIZE -- Cover frames extend past their layout slots.
            dimen = Geom:new{
                x = dimen.x - border,
                y = dimen.y + math.min(0, shift) - border,
                w = dimen.w + border * 2,
                h = dimen.h + math.abs(shift) + border * 2,
            }
        end
        ctx.refreshStrip(dimen)
    end

    local function new_entry(cached_frame, targets, jobs, books, plans, controls_top)
        return {
            frame = cached_frame,
            targets = targets or {},
            jobs = jobs or {},
            books = books or {},
            plans = plans or {},
            controls_top = controls_top,
            freed = false,
        }
    end

    page_cache[0] = new_entry(
        frame, initial_targets, initial_jobs, initial_books, initial_plans,
        initial_controls_top)

    local function free_entry(entry)
        if not entry or entry.freed then return end
        entry.freed = true
        WidgetResources.free(entry.frame)
        entry.frame = nil
        entry.targets = nil
        entry.jobs = nil
        entry.books = nil
        entry.plans = nil
        entry.controls_top = nil
    end

    local function build_entry(page_delta, books)
        local cached_frame, targets, jobs, loaded_books, plans, controls_top =
            build_frame(page_delta, books)
        return new_entry(cached_frame, targets, jobs, loaded_books, plans, controls_top)
    end

    local function activate_entry(entry)
        if type(entry.controls_top) == "number" then
            controls_visual_top = entry.controls_top
        end
        swipe[1] = entry.frame
        if swipe.resetLayout then swipe:resetLayout() end
        if type(ctx.activateStripFocusTargets) == "function" then
            ctx.activateStripFocusTargets(entry.targets)
        elseif ctx.clearStripFocusTargets then
            ctx.clearStripFocusTargets(ctx.component_id)
        end
    end

    local function replace_entry(page_delta, replacement, repaint)
        local previous = page_cache[page_delta]
        page_cache[page_delta] = replacement
        if page_delta == 0 then
            activate_entry(replacement)
            if repaint then repaint_strip() end
        end
        if previous and previous ~= replacement then free_entry(previous) end
    end

    local function cancel_visible_hydration(reason)
        if not visible_hydrate_fn then return end
        UIManager:unschedule(visible_hydrate_fn)
        visible_hydrate_fn = nil
        logger.perf("strip cover hydration cancelled", 0,
            "component=", ctx.component_id or source,
            "reason=", reason or "stale")
    end

    local function cancel_prewarm(reason)
        if not prewarm_fn then return end
        UIManager:unschedule(prewarm_fn)
        prewarm_fn = nil
        logger.perf("strip page prewarm cancelled", 0,
            "component=", ctx.component_id or source,
            "reason=", reason or "stale")
    end

    local function warm_job(job)
        if job.folder_entry then
            if type(ctx.data.warmStripCover) == "function" then
                local members_pending = false
                for _i, member in ipairs(job.members or {}) do
                    if ctx.data:warmStripCover(
                            member.book, member.width, member.height) == "pending" then
                        members_pending = true
                    end
                end
                if members_pending then return "pending" end
            end
            local result = FolderCover.build(
                ctx.menu or {}, job.folder_entry, job.title, job.width, job.height, {
                    cached_only = false,
                    cover_specs = job.cover_specs,
                    uniform = job.uniform,
                    decorate = false,
                })
            local previous_count = job.cover_count or 0
            job.cover_count = result.cover_count or 0
            local pending = result.needs_hydration == true
            WidgetResources.free(result.frame)
            if job.cover_count > previous_count or not pending then return "warmed" end
            return "pending"
        end
        if type(ctx.data.warmStripCover) ~= "function" then return "failed" end
        return ctx.data:warmStripCover(job.book, job.width, job.height)
    end

    local schedule_prewarm
    local schedule_visible_hydration
    schedule_visible_hydration = function(delay)
        if closed or visible_hydrate_fn then return end
        local entry = page_cache[0]
        if not entry or entry.freed or #(entry.jobs or {}) == 0 then return end
        local step
        step = function()
            if visible_hydrate_fn ~= step then return end
            visible_hydrate_fn = nil
            if closed or page_cache[0] ~= entry or entry.freed then return end
            if ctx.menu and ctx.menu._zen_home_suspended == true then
                ctx.menu._zen_home_needs_rebuild = true
                return
            end
            local started_at = os.clock()
            local pending = {}
            local cached, warmed, ready, failed = 0, 0, 0, 0
            for _i, job in ipairs(entry.jobs or {}) do
                local outcome = warm_job(job)
                if outcome == "cached" then
                    cached = cached + 1
                elseif outcome == "warmed" then
                    warmed = warmed + 1
                elseif outcome == "ready" then
                    ready = ready + 1
                elseif outcome == "pending" then
                    pending[#pending + 1] = job
                else
                    failed = failed + 1
                    hydration_failed_paths[job.path] = true
                end
            end
            entry.jobs = pending
            local completed = cached + warmed + ready
            if completed > 0 then
                local replacement = build_entry(0)
                replace_entry(0, replacement, true)
                entry = replacement
            end
            logger.perf("strip cover hydration completed", (os.clock() - started_at) * 1000,
                "component=", ctx.component_id or source,
                "cached=", cached,
                "warmed=", warmed,
                "ready=", ready,
                "pending=", #pending,
                "failed=", failed,
                "partial_repaint=", completed > 0 and 1 or 0)
            if #pending > 0 then
                if not has_cover_listener then
                    schedule_visible_hydration(COVER_POLL_S)
                end
            else
                schedule_prewarm(PRELOAD_DELAY_S)
            end
        end
        visible_hydrate_fn = step
        UIManager:scheduleIn(delay or HYDRATE_DELAY_S, step)
    end

    schedule_prewarm = function(delay)
        if closed or prewarm_fn or not has_paged or not has_adjacent_pages
                or (type(ctx.data.getStripItemsForPage) ~= "function"
                    and type(ctx.data.getBooksForStripPage) ~= "function") then
            return
        end
        local page_delta = prewarm_direction
        local started_at = os.clock()
        local work_ms = 0
        local cached, warmed, ready, failed = 0, 0, 0, 0
        local step
        step = function()
            if prewarm_fn ~= step then return end
            if closed or ctx.menu and ctx.menu._zen_home_suspended == true then
                prewarm_fn = nil
                return
            end
            if not MemoryPolicy.canPreload(MemoryPolicy.getProfile()) then
                prewarm_fn = nil
                logger.perf("strip page prewarm skipped", work_ms,
                    "component=", ctx.component_id or source,
                    "page_delta=", page_delta,
                    "reason=memory_pressure")
                return
            end
            if type(ctx.data.isStripCoverWorkBusy) == "function"
                    and ctx.data:isStripCoverWorkBusy() then
                prewarm_fn = nil
                logger.perf("strip page prewarm skipped", work_ms,
                    "component=", ctx.component_id or source,
                    "page_delta=", page_delta,
                    "reason=background_extraction")
                return
            end
            local current = page_cache[0]
            if visible_hydrate_fn or (current and #(current.jobs or {}) > 0) then
                prewarm_fn = nil
                logger.perf("strip page prewarm skipped", work_ms,
                    "component=", ctx.component_id or source,
                    "page_delta=", page_delta,
                    "reason=visible_hydration")
                return
            end
            local entry = page_cache[page_delta]
            if not entry then
                local books = get_page_books(page_delta) or {}
                local plans = current and current.plans or {}
                local jobs = {}
                for index, book in ipairs(books) do
                    local plan = plans[index] or plans[#plans]
                    if plan and book.is_cover_pending == true
                            and not hydration_failed_paths[book.path] then
                        jobs[#jobs + 1] = {
                            book = book,
                            path = book.path,
                            width = plan.width,
                            height = plan.height,
                        }
                    end
                end
                entry = new_entry(nil, {}, jobs, books, {})
                page_cache[page_delta] = entry
            end
            if #(entry.jobs or {}) == 0 then
                prewarm_fn = nil
                logger.perf("strip page prewarmed", work_ms,
                    "component=", ctx.component_id or source,
                    "page_delta=", page_delta,
                    "cached=", cached,
                    "warmed=", warmed,
                    "ready=", ready,
                    "failed=", failed,
                    "wall_ms=", math.floor((os.clock() - started_at) * 1000 + 0.5))
                return
            end

            local chunk_started_at = os.clock()
            local deadline = chunk_started_at + PRELOAD_BUDGET_S
            local pending = {}
            local processed = 0
            while #entry.jobs > 0 and processed < PRELOAD_CHUNK
                    and (processed == 0 or os.clock() < deadline) do
                local job = table.remove(entry.jobs, 1)
                processed = processed + 1
                local outcome = warm_job(job)
                if outcome == "cached" then
                    cached = cached + 1
                elseif outcome == "warmed" then
                    warmed = warmed + 1
                elseif outcome == "ready" then
                    ready = ready + 1
                elseif outcome == "pending" then
                    pending[#pending + 1] = job
                else
                    failed = failed + 1
                    hydration_failed_paths[job.path] = true
                end
            end
            for _i, job in ipairs(pending) do entry.jobs[#entry.jobs + 1] = job end
            work_ms = work_ms + (os.clock() - chunk_started_at) * 1000

            if #entry.jobs > 0 then
                if #pending == processed then
                    prewarm_fn = nil
                    logger.perf("strip page prewarm skipped", work_ms,
                        "component=", ctx.component_id or source,
                        "page_delta=", page_delta,
                        "reason=cover_pending",
                        "queued=", #entry.jobs)
                else
                    UIManager:scheduleIn(PRELOAD_TICK_S, step)
                end
                return
            end

            prewarm_fn = nil
            logger.perf("strip page prewarmed", work_ms,
                "component=", ctx.component_id or source,
                "page_delta=", page_delta,
                "cached=", cached,
                "warmed=", warmed,
                "ready=", ready,
                "failed=", failed,
                "wall_ms=", math.floor((os.clock() - started_at) * 1000 + 0.5))
        end
        prewarm_fn = step
        UIManager:scheduleIn(delay or PRELOAD_DELAY_S, step)
    end

    local function refresh_strip(swipe_self, direction, gesture_started_at)
        BookOpenTap.reset()
        cancel_visible_hydration("swipe")
        cancel_prewarm("swipe")
        local replacement_delta = direction == "next" and 1 or -1
        local replacement = page_cache[replacement_delta]
        local cache_hit = replacement ~= nil and replacement.frame ~= nil
        if replacement and not replacement.frame then
            local lazy_entry = replacement
            replacement = build_entry(replacement_delta, lazy_entry.books)
            free_entry(lazy_entry)
        elseif not replacement then
            replacement = build_entry(0)
        end

        local evicted
        if direction == "next" then
            evicted = page_cache[-1]
            page_cache[-1] = page_cache[0]
            page_cache[0] = replacement
            page_cache[1] = nil
        else
            evicted = page_cache[1]
            page_cache[1] = page_cache[0]
            page_cache[0] = replacement
            page_cache[-1] = nil
        end
        activate_entry(replacement)
        free_entry(evicted)
        shared.dots_info = page_info_for(ctx, module_cfg, source, count)

        swap_sequence = swap_sequence + 1
        local swapped_at = os.clock()
        swipe_self._zen_pending_strip_paint = {
            sequence = swap_sequence,
            gesture_started_at = gesture_started_at,
            swapped_at = swapped_at,
        }
        logger.perf("strip page swapped", (swapped_at - gesture_started_at) * 1000,
            "component=", ctx.component_id or source,
            "sequence=", swap_sequence,
            "direction=", direction,
            "cache_hit=", cache_hit and 1 or 0)
        repaint_strip()
        prewarm_direction = direction == "next" and 1 or -1
        has_paged = true
        schedule_visible_hydration(HYDRATE_DELAY_S)
        schedule_prewarm(PRELOAD_DELAY_S)
    end

    shift_strip_page = function(direction)
        if not ctx.shiftStrip then return false end
        local gesture_started_at = os.clock()
        return ctx.shiftStrip(
            source, count, order, direction, ctx.component_id, two_rows, function()
                refresh_strip(swipe, direction, gesture_started_at)
            end) == true
    end

    local unregister_page_handler
    if interactive and type(ctx.registerStripPageHandler) == "function" then
        unregister_page_handler = ctx.registerStripPageHandler(shift_strip_page)
    end

    if can_swipe then
        swipe.onSwipeStrip = function(swipe_self, _arg, ges)
            if not swipe_self.dimen or not ges or not ges.pos then return false end
            if not swipe_self.dimen:contains(ges.pos) then return false end
            if ges.direction == "west" then
                shift_strip_page("next")
                return true
            elseif ges.direction == "east" then
                shift_strip_page("previous")
                return true
            end
            return false
        end
    end
    swipe[1] = frame

    local function job_contains_path(job, path)
        if job.path == path then return true end
        for _i, member in ipairs(job.members or {}) do
            if member.path == path then return true end
        end
        return false
    end

    local unregister_cover_listener
    if has_cover_listener then
        unregister_cover_listener = ctx.registerStripCoverListener(function(path)
            hydration_failed_paths[path] = nil
            local current = page_cache[0]
            for _i, job in ipairs(current and current.jobs or {}) do
                if job_contains_path(job, path) then
                    cancel_visible_hydration("cover_ready")
                    schedule_visible_hydration(0)
                    return
                end
            end
            local future = page_cache[prewarm_direction]
            for _i, job in ipairs(future and future.jobs or {}) do
                if job_contains_path(job, path) then
                    cancel_prewarm("cover_ready")
                    schedule_prewarm(PRELOAD_TICK_S)
                    return
                end
            end
        end)
    end

    local orig_paintTo = swipe.paintTo
    local first_paint = true
    if type(orig_paintTo) == "function" then
        swipe.paintTo = function(self, bb, x, y)
            local started_at = os.clock()
            orig_paintTo(self, bb, x, y)
            local painted_at = os.clock()
            local pending = self._zen_pending_strip_paint
            if first_paint or pending then
                logger.perf("strip page painted", (painted_at - started_at) * 1000,
                    "component=", ctx.component_id or source,
                    "sequence=", pending and pending.sequence or 0,
                    "swap_to_paint_ms=", pending
                        and math.floor((painted_at - pending.swapped_at) * 1000 + 0.5) or 0,
                    "gesture_to_paint_ms=", pending
                        and math.floor((painted_at - pending.gesture_started_at) * 1000 + 0.5) or 0)
                self._zen_pending_strip_paint = nil
            end
            if first_paint then
                first_paint = false
                schedule_visible_hydration(HYDRATE_DELAY_S)
            end
        end
    end

    WidgetResources.wrapFree(swipe, function()
        closed = true
        BookOpenTap.reset()
        cancel_visible_hydration("widget_close")
        cancel_prewarm("widget_close")
        if unregister_page_handler then unregister_page_handler() end
        if unregister_cover_listener then unregister_cover_listener() end
        for page_delta, entry in pairs(page_cache) do
            if not rawequal(entry.frame, swipe[1]) then
                free_entry(entry)
            end
            page_cache[page_delta] = nil
        end
    end)
    if not controls_widget then return swipe end
    local controls_container = CenterContainer:new{
        dimen = Geom:new{ w = outer_width, h = controls_height },
        controls_widget,
    }
    local original_controls_paint = controls_container.paintTo
    controls_container.paintTo = function(self, bb, x, y)
        return original_controls_paint(
            self, bb, x, y + controls_visual_top + shared.visual_shift)
    end
    local strip_widget = FrameContainer:new{
        width = outer_width,
        height = total_outer_height,
        padding = 0,
        bordersize = 0,
        background = Background.tile_bg(Blitbuffer.COLOR_WHITE),
        OverlapGroup:new{
            dimen = Geom:new{ w = outer_width, h = total_outer_height },
            VerticalGroup:new{
                VerticalSpan:new{ width = controls_and_gap },
                swipe,
            },
            controls_container,
        },
    }
    repaint_widget = strip_widget
    return strip_widget
end


return M
