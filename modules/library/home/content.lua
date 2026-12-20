-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Home's rows: their heights, and the content widget built from them.
return function(ctx)
    local Scale = require("common/ui/scale")
    local OptionalProvider = require("common/core/optional_provider")
    local BookSources = require("common/books/book_sources")
    local Registry = require("modules/library/home/components/registry")
    local Layout = require("modules/library/home/layout")
    local Editor = require("modules/library/home/editor")
    local ZenCard = require("common/ui/zen_card")
    local SharedState = require("common/core/shared_state")
    local WidgetResources = require("common/ui/widget_resources")
    local State = require("common/core/state")
    local Background = require("common/ui/background")
    local M, RAKUYOMI_PROVIDER, find_home_focus_index = ctx.M, ctx.RAKUYOMI_PROVIDER, ctx.find_home_focus_index
    local home_frame_bg, invalidate_home_book_cache = ctx.home_frame_bg, ctx.invalidate_home_book_cache
    local invalidate_home_dataset_path, logger = ctx.invalidate_home_dataset_path, ctx.logger
    local register_home_focus_target = ctx.register_home_focus_target
    local request_home_repaint, save_home_strip_state = ctx.request_home_repaint, ctx.save_home_strip_state
    local set_home_focus, sort_home_focus_targets = ctx.set_home_focus, ctx.sort_home_focus_targets
    local wrap_home_focus_target = ctx.wrap_home_focus_target

    local function compute_row_heights(rows, body_h, row_gap, capacity, width, modules, config, data)
        local specs = {}
        local row_count = #rows
        local goal_periods = config and config.goals and config.goals.periods
        if type(goal_periods) == "table" and #goal_periods >= 3 then
            local layout_rows = {}
            for i, comp in ipairs(rows) do
                layout_rows[i] = (comp.type or comp.id) == "reading_goals"
                    and setmetatable({ size = { units = 1 + 0.1 * (#goal_periods - 1) } },
                        { __index = comp }) or comp
            end
            rows = layout_rows
        end
        local unit_counts = Registry.layoutUnits and Registry.layoutUnits(rows, capacity) or {}
        if #unit_counts == 0 then
            for _i, comp in ipairs(rows) do
                unit_counts[#unit_counts + 1] = tonumber(comp._home_units) or 2
            end
        end
        local max_heights = {}
        -- A widget with its own height keeps it: capped at its units, never uncapped to fill the page.
        local fixed = {}
        local pitch = (body_h + row_gap) / math.max(1, capacity)
        modules = type(modules) == "table" and modules or {}
        for i, comp in ipairs(rows) do
            local units = tonumber(comp._home_fixed)
            if units then
                fixed[i] = true
                max_heights[i] = math.max(1, math.floor(units * pitch - row_gap + 0.5))
            elseif type(comp.preferredHeight) == "function" then
                local ok, preferred = pcall(comp.preferredHeight, {
                    width = width,
                    module_cfg = modules[comp.id],
                    config = config,
                    data = data,
                    is_last_row = i == row_count,
                    row_count = row_count,
                })
                if ok and tonumber(preferred) then max_heights[i] = preferred end
            end
        end
        if row_count >= 3 then
            local has_flexible_middle = false
            for i = 2, row_count - 1 do
                if not max_heights[i] then has_flexible_middle = true; break end
            end
            local middle = math.floor((row_count + 1) / 2)
            if not has_flexible_middle and not fixed[middle] then
                -- Keep one middle row flexible so capped outer rows do not leave trailing space.
                max_heights[middle] = nil
            end
        end
        local has_flexible_row = false
        for i = 1, row_count do
            if not max_heights[i] then has_flexible_row = true; break end
        end
        if not has_flexible_row then
            for i, comp in ipairs(rows) do
                if (comp.type or comp.id) == "stats_triplet" and not fixed[i] then
                    max_heights[i] = nil
                    break
                end
            end
        end
        local heights = Registry.gridHeights(
            unit_counts, body_h, row_gap, capacity, max_heights)
        for i, height in ipairs(heights) do
            specs[i] = { units = unit_counts[i], h = height }
        end
        return specs
    end

    M.computeRowHeights = compute_row_heights

    -- Edit mode over the widgets. Tap: select; the selected one has an X (remove) and a gear (settings) at
    -- its top corners. Drag, held first or not, onto another widget: move it there; onto blank room: an
    -- outline shows where it would go. A quick swipe paints no outline, and one lifted short of another
    -- place moves the widget a step its way. Drag the corner handle: an outline snaps to each width it lays
    -- out at and, once the finger moves half a grid step up or down, to whole steps of height. Outlines
    -- repaint only when the drop target or snapped size changes; Home rebuilds on release.
    local function build_edit_layer(menu, body, o)
        local Blitbuffer = require("ffi/blitbuffer")
        local Geom = require("ui/geometry")
        local InputContainer = require("ui/widget/container/inputcontainer")
        local UIManager = require("ui/uimanager")
        local Screen = require("device").screen
        local frames, editing = o.item_frames, o.editing
        local border, radius, grip = Screen:scaleBySize(3), Screen:scaleBySize(8), Screen:scaleBySize(26)
        local layer = InputContainer:new{ dimen = Geom:new{ w = o.w, h = o.h }, body }
        -- { kind = "move", from, old?, quick?, outlined?, key, target?, spot?, rect? } or
        -- { kind = "resize", from, w, h }
        local drag
        local QUICK = 0.3 -- seconds a moving finger goes without an outline
        local min_swipe, menu_zone = Screen:scaleBySize(20), math.floor(Screen:getHeight() * 0.07)

        local function dimen_of(id) return id and frames[id] and frames[id].dimen end
        local function frame_at(pos)
            for id, frame in pairs(frames) do
                if frame.dimen and pos:intersectWith(frame.dimen) then return id end
            end
        end
        -- The corner handle, as on iOS: an arc round the outline's corner with a short tail along each edge,
        -- just outside the outline unless that would leave the page, then on it.
        local thick, gap, tail = Screen:scaleBySize(5), Screen:scaleBySize(1), Screen:scaleBySize(16)
        local function handle_arc(d)
            local cx, cy = d.x + d.w - radius, d.y + d.h - radius
            local r = radius + gap + math.ceil(thick / 2)
            local outer = r + math.ceil(thick / 2)
            local lim = layer.dimen
            if cx + outer >= lim.x + lim.w or cy + outer >= lim.y + lim.h then r = radius - math.floor(border / 2) end
            return cx, cy, r
        end
        local function grip_rect()
            local d = dimen_of(editing.id)
            if not d then return nil end
            local cx, cy, r = handle_arc(d)
            local mid = math.floor(r * 0.7071 + 0.5)
            return Geom:new{ x = cx + mid - math.floor(grip / 2), y = cy + mid - math.floor(grip / 2), w = grip, h = grip }
        end
        local handle -- the stroke, kept while the selected outline stays put
        local function paint_handle(bb, d)
            local cx, cy, r = handle_arc(d)
            local key = table.concat({ cx, cy, r }, ",")
            if not (handle and handle.key == key) then
                local Stroke = require("common/ui/zen_stroke")
                local pad = thick + 1
                local stroke = Stroke.new(cx - tail - pad, cy - tail - pad, r + tail + pad * 2, r + tail + pad * 2)
                local px, py = cx + r, cy
                for step = 1, 8 do
                    local a = step * math.pi / 16
                    local x, y = cx + r * math.cos(a), cy + r * math.sin(a)
                    stroke:line(px, py, x, y, thick)
                    px, py = x, y
                end
                stroke:line(cx + r, cy, cx + r, cy - tail, thick)
                stroke:line(cx, cy + r, cx - tail, cy + r, thick)
                handle = { key = key, stroke = stroke }
            end
            handle.stroke:paint(bb, Blitbuffer.COLOR_BLACK)
        end
        -- The selected widget's corner buttons by action, reaching a little past its outline.
        local badge, overhang = Screen:scaleBySize(32), Screen:scaleBySize(8)
        local badges = {}
        for action, icon in pairs({ remove = "close", settings = "settings_cog" }) do
            local CenterContainer = require("ui/widget/container/centercontainer")
            local IconWidget = require("ui/widget/iconwidget")
            local icon_utils = require("common/ui/icons/icon_utils")
            local size = Screen:scaleBySize(20)
            badges[action] = require("common/ui/zen_solid_circle"):new{
                zen_id = "home_widget_" .. action,
                width = badge, background = Blitbuffer.COLOR_BLACK,
                CenterContainer:new{
                    dimen = Geom:new{ w = badge, h = badge },
                    IconWidget:new{ file = icon_utils.resolveIcon(icon_utils.pluginDir(), icon), width = size, height = size,
                        invert = true }, -- white on the black disc
                },
            }
            layer[#layer + 1] = badges[action] -- painted over the outline, freed with the layer
        end
        local function badge_pos(action, d)
            local lim = layer.dimen
            local x = action == "remove" and d.x - overhang or d.x + d.w + overhang - badge
            return math.max(lim.x, math.min(x, lim.x + lim.w - badge)), math.max(lim.y, d.y - overhang)
        end
        local function badge_at(pos)
            local d = dimen_of(editing.id)
            if not d then return end
            local slack = Screen:scaleBySize(6) -- easier to hit than it looks
            local size = badge + slack * 2
            for action in pairs(badges) do
                local x, y = badge_pos(action, d)
                if pos:intersectWith(Geom:new{ x = x - slack, y = y - slack, w = size, h = size }) then return action end
            end
        end
        local function px_width(w) return select(2, Layout.columns(o.content_w, o.gap, 0, w)) end
        local function px_height(units) return math.max(1, math.floor(units * o.pitch - o.gap + 0.5)) end
        -- Where the widget would sit at w columns (and h steps tall), kept within the content.
        local function silhouette(w, h)
            local d = dimen_of(editing.id)
            local left = layer.dimen.x + o.content_x
            local px = px_width(w)
            return Geom:new{ x = math.max(left, math.min(d.x, left + o.content_w - px)), y = d.y, w = px,
                h = h and px_height(h) or d.h }
        end
        -- The spot and outline for the selected widget dropped on blank room at `pos`, keyed by the row and
        -- half column under the finger. Nil when the finger's column has a widget at that height.
        local function blank_spot(pos)
            local left, top = layer.dimen.x + o.content_x, layer.dimen.y
            local rx, ry = pos.x - left, pos.y - top
            if rx < 0 or rx >= o.content_w or ry < 0 or ry >= o.h then return end
            if o.mirrored then rx = o.content_w - 1 - rx end
            local center = rx * Layout.COLUMNS / o.content_w
            local cx, cw = Layout.columns(o.content_w, o.gap, math.floor(center), 1)
            if o.mirrored then cx = o.content_w - cx - cw end
            for _id, frame in pairs(frames) do
                local d = frame.dimen
                if d and pos.y >= d.y and pos.y < d.y + d.h and d.x < left + cx + cw and left + cx < d.x + d.w then
                    return
                end
            end
            local row = #o.rows + 1
            for r, span in ipairs(o.rows) do
                if ry < span.y + span.h + o.gap then
                    row = r
                    break
                end
            end
            local span, level, pitch = o.rows[row], math.huge, o.pitch
            if span and ry < span.y + span.h then
                pitch = math.min(pitch, (span.h + o.gap) / math.max(1, span.units))
                level = (ry - span.y + o.gap + 0.5) / pitch
            end
            local key = row .. ":" .. math.floor(center * 2) .. ":" .. math.floor(level)
            if key == drag.key then return key end
            local spot = menu:_zen_home_edit_spot(row, center, level)
            if not spot then return key end
            local x, w = Layout.columns(o.content_w, o.gap, spot.col, spot.w)
            if o.mirrored then x = o.content_w - x - w end
            local last = o.rows[#o.rows]
            if spot.below then last, span = span, nil end
            local y = span and span.y + math.floor(spot.y * pitch + 0.5) or last and last.y + last.h + o.gap or 0
            local h = spot.units and px_height(spot.units) or span and span.y + span.h - y or dimen_of(editing.id).h
            h = math.max(1, math.min(h, o.h - y))
            return key, spot, Geom:new{ x = left + x, y = top + y, w = w, h = h }
        end
        local function resizable(id)
            return id and (#Editor.widths(id) > 1 or #Editor.heights(id) > 1)
        end
        local function snap_height(px)
            local best, best_d
            for _i, units in ipairs(Editor.heights(editing.id)) do
                local dist = math.abs(px_height(units) - px)
                if not best_d or dist < best_d then best, best_d = units, dist end
            end
            return best
        end
        local function snap(px)
            local best, best_d
            for _i, w in ipairs(Editor.widths(editing.id)) do
                local dist = math.abs(px_width(w) - px)
                if not best_d or dist < best_d then best, best_d = w, dist end
            end
            return best
        end
        local function redraw(...)
            local region
            for i = 1, select("#", ...) do
                local d = select(i, ...)
                if d then region = region and region:combine(d) or d:copy() end
            end
            if not region then return end
            local pad = math.max(border * 2, gap + thick + 1, overhang) -- the handle and buttons reach past the outline
            region = Geom:new{ x = region.x - pad, y = region.y - pad, w = region.w + pad * 2, h = region.h + pad * 2 }
            UIManager:setDirty(menu, function() return "ui", region end) -- "fast" would drop the gray fill
        end
        local function select_id(id)
            if id == editing.id then return end
            local old = dimen_of(editing.id)
            editing.id = id
            redraw(old, dimen_of(id))
        end
        local function drop_dimen() return drag.rect or drag.target ~= editing.id and dimen_of(drag.target) or nil end
        local function settle()
            if not (drag and drag.quick) then return end
            drag.quick, drag.outlined = false, drop_dimen() ~= nil
            if drag.old or drag.outlined then redraw(dimen_of(editing.id), dimen_of(drag.old), drop_dimen()) end
            drag.old = nil
        end
        local function cancel()
            UIManager:unschedule(settle)
            local old, rect = drag.old, drag.kind == "move" and drop_dimen() or silhouette(drag.w, drag.h)
            drag = nil
            redraw(dimen_of(editing.id), dimen_of(old), rect)
        end
        local function follow(pos)
            if drag.kind == "move" then
                if drag.quick == nil then
                    drag.quick = true
                    UIManager:scheduleIn(QUICK, settle)
                end
                local target = frame_at(pos)
                local key, spot, rect = target, nil, nil
                if not target then key, spot, rect = blank_spot(pos) end
                if key == drag.key then return end
                local old = drag.rect or dimen_of(drag.target)
                drag.key, drag.target, drag.spot, drag.rect = key, target, spot, rect
                if drag.quick then return end
                drag.outlined = drag.outlined or drop_dimen() ~= nil
                redraw(old, rect or dimen_of(target))
            else
                local d = dimen_of(editing.id)
                local w = snap(pos.x - d.x)
                local h = drag.h
                if h or math.abs(pos.y - (d.y + d.h)) > o.pitch / 2 then h = snap_height(pos.y - d.y) end
                if w == drag.w and h == drag.h then return end
                local old = silhouette(drag.w, drag.h)
                drag.w, drag.h = w, h
                redraw(old, silhouette(w, h))
            end
        end
        local function finish_move(done, pos, swiped)
            local refresh = done.outlined and "full" or nil
            local dx, dy = pos.x - done.from.x, pos.y - done.from.y
            local far = math.max(math.abs(dx), math.abs(dy))
            local changed
            if done.spot then
                changed = menu:_zen_home_edit("move_spot", done.spot, refresh)
            elseif done.target and done.target ~= editing.id then
                changed = menu:_zen_home_edit("move_to", done.target, refresh)
            elseif not done.outlined and (done.quick or swiped) and far >= min_swipe then
                local sideways = math.abs(dx) > math.abs(dy)
                if o.mirrored then dx = -dx end
                changed = menu:_zen_home_edit("step",
                    sideways and { dx > 0 and 1 or -1, 0 } or { 0, dy > 0 and 1 or -1 })
            elseif refresh then
                UIManager:setDirty(menu, refresh)
            end
            if not (changed or refresh) and done.old then redraw(dimen_of(done.old), dimen_of(editing.id)) end
        end
        -- A drop flashes the page when there is an outline to clear.
        local function finish(pos, swiped)
            local done = drag
            drag = nil
            UIManager:unschedule(settle)
            if done.kind == "move" then return finish_move(done, pos, swiped) end
            if done.w ~= done.from or done.h then
                return menu:_zen_home_edit("size", { w = done.w, h = done.h }, "full")
            end
            UIManager:setDirty(menu, "full")
        end

        function layer:handleEvent(event)
            local ges = event.handler == "onGesture" and event.args and event.args[1]
            if not ges or not ges.ges then return InputContainer.handleEvent(self, event) end
            local kind = ges.ges
            local swiped = kind == "swipe" or kind == "multiswipe"
            if drag and kind == "touch" then cancel() end -- a second finger, or the lift went elsewhere
            if drag then -- a drag takes every gesture until the finger lifts
                if kind == "pan" or kind == "hold_pan" then
                    follow(ges.pos)
                elseif kind == "hold_release" and drag.kind == "move" and drag.quick == nil then
                    drag = nil -- held without moving
                elseif kind == "pan_release" or kind == "hold_release" or swiped then
                    local pos = ges.end_pos or ges.pos -- a swipe's pos is where it started
                    follow(pos)
                    finish(pos, swiped)
                end
                return true
            end
            local pos = kind == "pan" and ges.start_pos or ges.pos
            if not (pos and self.dimen and pos:intersectWith(self.dimen)) then
                return InputContainer.handleEvent(self, event)
            end
            local on_grip = grip_rect() and pos:intersectWith(grip_rect())
            if on_grip and (kind == "hold" or kind == "pan") and resizable(editing.id) then
                local w = o.width(editing.id)
                drag = { kind = "resize", from = w, w = w }
                redraw(silhouette(w))
                if kind == "pan" then follow(ges.pos) end
                return true
            end
            local id = frame_at(pos)
            if kind == "hold" then
                if id then
                    select_id(id)
                    drag = { kind = "move", from = pos }
                end
                return true
            elseif kind == "tap" then
                local action = badge_at(pos)
                if action then
                    require("common/ui/button_feedback").flash(badges[action].dimen, badge / 2)
                    menu:_zen_home_edit(action)
                elseif id then
                    select_id(id)
                end
                return true
            elseif kind == "pan" or swiped then
                local to = swiped and ges.end_pos or ges.pos
                if pos.y < menu_zone and to.y - pos.y > math.abs(to.x - pos.x) then -- down from the top: the menu's
                    return kind == "pan" or InputContainer.handleEvent(self, event)
                end
                if id and not ges.mousewheel_direction then
                    drag = { kind = "move", from = pos, old = id ~= editing.id and editing.id or nil }
                    editing.id = id -- shown once the finger slows or lifts
                    follow(to)
                    if swiped then finish(to, true) end
                end
                return true
            elseif kind == "hold_pan" or kind == "hold_release" or kind == "pan_release" then
                return true
            end
            return InputContainer.handleEvent(self, event)
        end

        function layer:paintTo(bb, x, y)
            InputContainer.paintTo(self, bb, x, y)
            local d = dimen_of(editing.id)
            if not d then return end
            local target = drag and drag.kind == "move" and drop_dimen()
            local black = Blitbuffer.COLOR_BLACK
            -- Solid fill hides the widget under it: the accent when set, light gray otherwise.
            local function fill(r)
                local Accent = require("common/ui/accent")
                if Accent.isEnabled() then
                    bb:paintRoundedRectRGB32(r.x, r.y, r.w, r.h, Accent.color(), radius)
                else
                    bb:paintRoundedRect(r.x, r.y, r.w, r.h, Blitbuffer.COLOR_LIGHT_GRAY, radius)
                end
                bb:paintBorder(r.x, r.y, r.w, r.h, border, black, radius)
            end
            bb:paintBorder(d.x, d.y, d.w, d.h, border, target and Blitbuffer.COLOR_GRAY or black, radius)
            if target then
                fill(target)
            elseif drag and drag.kind == "resize" then
                fill(silhouette(drag.w, drag.h))
            else
                if resizable(editing.id) then paint_handle(bb, d) end
                for action, button in pairs(badges) do button:paintTo(bb, badge_pos(action, d)) end
            end
        end
        return layer
    end

    -- A page's margin, gap and box padding in px: its own once set (rows.spacing, in dp), else Home's.
    local function page_spacing(page_rows, body_w)
        local Screen = require("device").screen
        local spacing = type(page_rows) == "table" and type(page_rows.spacing) == "table" and page_rows.spacing or {}
        local function px(key, default)
            local dp = tonumber(spacing[key])
            return dp and Screen:scaleBySize(math.max(0, dp)) or default
        end
        local margin, own_gap = px("margin"), px("gap")
        local side = margin and math.min(margin, math.floor(body_w / 4))
            or math.max(2, math.min(Screen:scaleBySize(8), math.floor(body_w * 0.025)))
        if side * 2 >= body_w then side = math.max(0, math.floor(body_w * 0.04)) end
        return {
            margin = margin, -- also replaces the doubled gap at the top and bottom of an evenly spaced page
            side = side,
            edge = margin or math.max(3, Screen:scaleBySize(4)),
            own_gap = own_gap, -- then also the visible gap on an evenly spaced page
            gap = own_gap or math.max(4, Screen:scaleBySize(8)),
            padding = px("padding", math.max(2, Screen:scaleBySize(8))),
        }
    end

    local function build_home_content(menu, zen_config, dcfg, rows, data_provider)
        local Device = require("device")
        local Screen = Device.screen
        local Geom = require("ui/geometry")
        local HorizontalGroup = require("ui/widget/horizontalgroup")
        local HorizontalSpan = require("ui/widget/horizontalspan")
        local VerticalGroup = require("ui/widget/verticalgroup")
        local VerticalSpan = require("ui/widget/verticalspan")
        local FrameContainer = require("ui/widget/container/framecontainer")
        local CenterContainer = require("ui/widget/container/centercontainer")
        local InputContainer = require("ui/widget/container/inputcontainer")
        local Font = require("ui/font")
        local GestureRange = require("ui/gesturerange")
        local WidgetContainer = require("ui/widget/container/widgetcontainer")
        local prev_focus_key = menu._zen_home_focus_key
        menu._zen_home_focus_targets = {}
        menu._zen_home_focus_seq = 0
        menu._zen_home_focus_index = nil
        menu._zen_home_focus_id = nil
        local strip_cover_listeners = {}
        menu._zen_home_strip_cover_listeners = strip_cover_listeners
        function menu:_zen_home_notify_strip_cover(path)
            local listeners = self._zen_home_strip_cover_listeners or {}
            for _i, listener in ipairs(listeners) do
                if type(listener) == "function" then pcall(listener, path) end
            end
        end

        local function register_strip_cover_listener(listener)
            if type(listener) ~= "function" then return function() end end
            strip_cover_listeners[#strip_cover_listeners + 1] = listener
            local registered = true
            return function()
                if not registered then return end
                registered = false
                for i = #strip_cover_listeners, 1, -1 do
                    if strip_cover_listeners[i] == listener then
                        table.remove(strip_cover_listeners, i)
                        break
                    end
                end
            end
        end

        local function register_strip_page_handler(handler)
            if type(handler) ~= "function" then return function() end end
            menu._zen_home_strip_page_handler = handler
            return function()
                if rawequal(menu._zen_home_strip_page_handler, handler) then
                    menu._zen_home_strip_page_handler = nil
                end
            end
        end

        local show_status_bar = dcfg.show_status_bar ~= false
        local tb = menu.title_bar
        local tb_h = show_status_bar and tb and tb:getSize().h or 0
        local menu_h = menu.height or (menu.inner_dimen and menu.inner_dimen.h or menu.dimen.h)
        local body_h = menu_h - tb_h
        local navbar_h = tonumber(State.navbar_height) or 0
        local hard_body_h = Screen:getHeight() - tb_h - navbar_h
        if hard_body_h < 1 then hard_body_h = Screen:getHeight() - tb_h end
        if body_h < 1 then body_h = hard_body_h end
        if body_h > hard_body_h then body_h = hard_body_h end
        local body_w = menu.inner_dimen and menu.inner_dimen.w or Screen:getWidth()
        -- The box goes around each widget.
        local page_rows = require("modules/library/home/pages").rows(dcfg, ctx.home_page)
        local spacing = page_spacing(page_rows, body_w)
        local side_pad = spacing.side
        local content_w = math.max(1, body_w - side_pad * 2)
        local right_pad = math.max(0, body_w - content_w - side_pad)
        -- Edit mode: taps and holds on widgets edit instead of acting. Add widget and Done take the navbar's
        -- place, or get a bar of their own under the widgets when the navbar is off.
        local editing, edit_bar = menu._zen_home_editing, nil
        if editing and not menu._zen_home_has_navbar then
            edit_bar = menu:_zen_home_edit_buttons(body_w)
            body_h = math.max(1, body_h - edit_bar:getSize().h)
        end
        local standard_gap = spacing.gap
        local capacity = type(Registry.pageCapacity) == "function"
            and Registry.pageCapacity(Screen:getWidth(), Screen:getHeight())
            or tonumber(Registry.CAPACITY_UNITS) or 10
        local max_page_pad = math.max(0, math.floor((body_h - capacity) / 2))
        local page_pad = math.min(spacing.edge, max_page_pad)
        local layout_h = math.max(1, body_h - page_pad * 2)
        local max_grid_gap = capacity > 1
            and math.max(0, math.floor((layout_h - capacity) / (capacity - 1))) or 0
        local row_gap = math.min(standard_gap, max_grid_gap)
        local packed, overflow = Layout.pack(rows, capacity, row_gap)
        local card_pad = spacing.padding
        local face_label = Font:getFace("smallinfofont", Scale.font(16))
        local overflow_notice
        -- Landscape leaves out what doesn't fit without a word: turning the device shouldn't nag.
        if #overflow > 0 and not Registry.isLandscape() then
            local TextWidget = require("ui/widget/textwidget")
            local T = require("ffi/util").template
            local _ = require("gettext")
            local labels = {}
            for _i, comp in ipairs(overflow) do labels[#labels + 1] = comp.label or comp.id end
            overflow_notice = TextWidget:new{
                text = T(_("No room on Home for: %1"), table.concat(labels, ", ")),
                face = face_label,
                max_width = content_w,
            }
            layout_h = math.max(1, layout_h - overflow_notice:getSize().h - row_gap)
        end
        local row_components = {}
        for r, packed_row in ipairs(packed) do row_components[r] = packed_row.component end
        local row_heights = compute_row_heights(
            row_components, layout_h, row_gap, capacity, content_w, dcfg.modules, dcfg, data_provider)
        local pitch = (layout_h + row_gap) / math.max(1, capacity)
        menu._zen_home_page_padding = page_pad
        menu._zen_home_row_gap = row_gap
        menu._zen_home_capacity_units = capacity

        local face_title = Font:getFace("smallinfofont", Scale.font(24))
        local face_value = Font:getFace("smallinfofont", Scale.font(20))
        local FileManager = require("apps/filemanager/filemanager")
        local filemanagerutil = require("apps/filemanager/filemanagerutil")

        -- Deleted outside KOReader (USB, a sync tool): drop it from Home instead of failing.
        local function drop_if_missing(path)
            if require("libs/libkoreader-lfs").attributes(path, "mode") == "file"
                    or BookSources.owns(path) then
                return false
            end
            M.sourcesChanged({ path })
            return true
        end

        local function open_book(path)
            if not path then return end
            State.library_source_tab = "home"
            if OptionalProvider.call(RAKUYOMI_PROVIDER, "resumeRecentSeries", path) then return end
            local fm = FileManager.instance
            if BookSources.open(path, fm) then return end
            if drop_if_missing(path) then return end
            if filemanagerutil.openFile then
                filemanagerutil.openFile(fm, path)
            elseif fm and type(fm.openFile) == "function" then
                fm:openFile(path)
            end
        end

        -- Home edit mode with a widget selected; without a touch screen (no edit mode) its settings instead.
        local function widget_settings(id)
            return require("modules/settings/sections/home_settings").openWidgetSettings(id, ctx.zen_plugin, ctx.home_page)
        end
        local function edit_layout(id)
            if not Device:isTouchDevice() then return nil end
            return function() return menu:_zen_home_start_edit(id) end
        end

        local function show_book_context_menu(path, source, component_id)
            if type(path) ~= "string" or path == "" then return false end
            local is_history = source == "recently_read"
            local editable = dcfg.edit_mode == true
            local start_edit = editable and edit_layout(component_id) or nil
            local open_settings = editable and not start_edit and function() return widget_settings(component_id) end
                or nil
            if BookSources.showContextMenu(nil, {
                file = path, path = path,
                _zen_is_history = is_history,
                _zen_history_path = is_history and path or nil,
                _zen_widget_settings = open_settings,
                _zen_edit_layout = start_edit,
            }, M.rebuildActive) then
                return true
            end
            local fm = FileManager.instance
            local fc = fm and fm.file_chooser
            if not (fc and type(fc.showFileDialog) == "function") then return false end
            local is_rakuyomi = OptionalProvider.call(RAKUYOMI_PROVIDER, "loadRecentDetails", path) == true
            if not is_rakuyomi and drop_if_missing(path) then return true end
            local explicit_collection
            local index = require("common/books/tbr_index")
            if source == "to_be_read" and index.isExplicit(path) then
                explicit_collection = index.collectionName()
            end
            fc:showFileDialog({
                path = path,
                is_file = true,
                _zen_home_context = true,
                _zen_disable_select = true,
                _zen_rakuyomi_book = is_rakuyomi,
                _zen_hide_edit = is_rakuyomi,
                _zen_is_history = is_history and not is_rakuyomi,
                _zen_collection_name = explicit_collection,
                _zen_widget_settings = open_settings,
                _zen_edit_layout = start_edit,
                _zen_after_status_change = function(changed_path)
                    invalidate_home_book_cache(changed_path)
                    invalidate_home_dataset_path(changed_path, false)
                    M.rebuildActive()
                end,
            })
            return true
        end

        -- Hold on a widget: straight into Edit layout; a held book has its own menu.
        local function open_widget_settings(id)
            if dcfg.edit_mode ~= true then return false end
            local start_edit = edit_layout(id)
            if not start_edit then return widget_settings(id) end
            require("ui/uimanager"):nextTick(start_edit)
            return true
        end

        local function add_widget_settings_hold(widget, id, width, height)
            if dcfg.edit_mode ~= true then return widget end
            local tap = InputContainer:new{
                dimen = Geom:new{ w = width, h = height },
                ges_events = {
                    HoldWidgetSettings = {
                        GestureRange:new{ ges = "hold", range = Geom:new{
                            x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight(),
                        } },
                    },
                },
            }
            tap.onHoldWidgetSettings = function(tap_self, _arg, ges)
                if not (tap_self.dimen and ges and ges.pos and tap_self.dimen:contains(ges.pos)) then
                    return false
                end
                return open_widget_settings(id)
            end
            tap[1] = widget
            return tap
        end

        local function shift_strip(source_key, count, order_key, direction, component_id, _two_rows, refresh)
            if type(source_key) == "table" and data_provider
                    and type(data_provider.shiftStripItems) == "function" then
                return data_provider:shiftStripItems(
                    source_key, count, order_key, direction, component_id, refresh)
            end
            if not (data_provider and type(data_provider.shiftStrip) == "function") then return false end
            return data_provider:shiftStrip(source_key, count, order_key, direction, component_id, refresh)
        end

        local function clear_strip_focus_targets(component_id)
            local targets = menu._zen_home_focus_targets
            if type(targets) ~= "table" then return end
            for i = #targets, 1, -1 do
                if targets[i].component_id == component_id then
                    table.remove(targets, i)
                end
            end
        end

        local function prepare_home_focus_target(target, widget, component_id, row_focus_base)
            if not target then return widget end
            target.component_id = component_id
            target.row_order = tonumber(target.row_order)
                or row_focus_base + (tonumber(target.subrow) or 1)
            target.col = tonumber(target.col) or 1
            target.key = target.key
                or (component_id .. ":" .. tostring(target.row_order) .. ":" .. tostring(target.col))
            return wrap_home_focus_target(menu, target, widget, true)
        end

        local function activate_strip_focus_targets(component_id, targets)
            clear_strip_focus_targets(component_id)
            for _i, target in ipairs(targets or {}) do
                register_home_focus_target(menu, target)
            end
        end

        local function refresh_strip(dimen)
            sort_home_focus_targets(menu)
            local restore_i = find_home_focus_index(menu, menu._zen_home_focus_key)
            if restore_i then
                set_home_focus(menu, restore_i)
            else
                menu._zen_home_focus_index = nil
                menu._zen_home_focus_id = nil
            end
            request_home_repaint(menu, function()
                return "ui", dimen, menu.dithered
            end)
        end

        local top_tap_zone_h = math.max(1, math.floor(Screen:getHeight() * 0.07))
        local function open_top_menu(ges)
            if not (ges and ges.pos and ges.pos.y < top_tap_zone_h) then return false end
            local fm = FileManager.instance
            local fm_menu = fm and fm.menu
            if fm_menu and fm_menu.activation_menu ~= "swipe" then
                fm_menu:onShowMenu(fm_menu:_getTabIndexFromLocation(ges))
                return true
            end
            return false
        end

        local children = { align = "left" }
        local used_h = 0
        local top_pad = page_pad
        -- One state per item lets _zen_home_rebuild_rows swap single items in place.
        local item_states = {}
        local item_frames, item_widths, row_spans = {}, {}, {}
        local row_count = #packed
        menu._zen_home_clock_refreshers = {}
        if top_pad > 0 then
            table.insert(children, VerticalSpan:new{ width = top_pad })
            used_h = used_h + top_pad
        end

        local function build_item(state)
            local comp, r = state.comp, state.row
            local row_y, w, h = state.row_y, state.w, state.h
            local content_bounds
            local module_cfg = type(dcfg.modules) == "table" and dcfg.modules[comp.id] or nil
            local row_focus_base = r * 100 + (comp._home_y or 0) * 10 -- stacked widgets order top to bottom
            local row_focus_actions = {}
            local row_ctx = {
                width = w,
                height = math.max(1, h),
                menu = menu,
                config = dcfg,
                zen_config = zen_config,
                data = data_provider,
                openBook = open_book,
                showBookMenu = function(path, source)
                    return show_book_context_menu(path, source, comp.id)
                end,
                showStripGroupMenu = function(book)
                    if type(book) ~= "table" then return false end
                    local group_view = ctx.zen_shared and ctx.zen_shared.group_view
                        or SharedState.get(ctx.zen_plugin, "group_view")
                    if not (group_view and type(group_view.showGroupContextMenu) == "function") then
                        return false
                    end
                    return group_view.showGroupContextMenu(
                        book.group_label or "", book.group_files or {}, book.group_kind,
                        nil, { hide_actions = true })
                end,
                rememberStripState = function(strip_state)
                    return save_home_strip_state(dcfg, strip_state)
                end,
                -- Folder and tag buttons need the plugin, which external items should not get.
                executeControl = function(entry)
                    return require("common/ui/nav_button_model").execute(entry, ctx.zen_plugin)
                end,
                editMode = dcfg.edit_mode == true,
                openWidgetSettings = function()
                    return open_widget_settings(comp.id)
                end,
                shiftStrip = shift_strip,
                openTopMenu = open_top_menu,
                buildStatusRow = ctx.zen_shared and ctx.zen_shared.buildStatusRow,
                statusRowRefreshRegions = ctx.zen_shared and ctx.zen_shared.statusRowRefreshRegions,
                registerClockRefresh = function(refresh, widget, keys)
                    if type(refresh) == "function" then
                        table.insert(menu._zen_home_clock_refreshers, {
                            refresh = refresh,
                            widget = widget,
                            keys = keys,
                            component_id = comp.id,
                            item = state, -- its card repaints the box under a partial refresh
                        })
                    end
                end,
                setWidgetActions = function(actions)
                    row_focus_actions = type(actions) == "table" and actions or {}
                end,
                -- Spacing shifts are for full-width rows: side by side, or set taller than its content needs, a
                -- widget keeps its content in the middle and gets no setter.
                setContentBounds = state.shifts and function(bounds)
                    if type(bounds) == "table"
                            and type(bounds.set_shift) == "function" then
                        content_bounds = bounds
                    end
                end or nil,
                registerHomeFocusTarget = function(target, widget)
                    if not target then return widget end
                    target.component_id = comp.id
                    target.row_order = tonumber(target.row_order) or row_focus_base + (tonumber(target.subrow) or 1)
                    target.col = tonumber(target.col) or 1
                    target.key = target.key or (comp.id .. ":" .. tostring(target.row_order) .. ":" .. tostring(target.col))
                    return wrap_home_focus_target(menu, target, widget)
                end,
                prepareHomeFocusTarget = function(target, widget)
                    return prepare_home_focus_target(target, widget, comp.id, row_focus_base)
                end,
                activateStripFocusTargets = function(targets)
                    activate_strip_focus_targets(comp.id, targets)
                end,
                clearStripFocusTargets = clear_strip_focus_targets,
                registerStripPageHandler = register_strip_page_handler,
                refreshStrip = refresh_strip,
                -- Repaints only this row (or dimen) after a component swapped its own content.
                refreshRow = function(dimen)
                    refresh_strip(dimen or (state.frame and state.frame.dimen))
                end,
                -- Rebuilds and repaints only this item, for widgets whose data arrives later.
                rebuildItem = function()
                    if menu._zen_home_closing then return end
                    if menu._zen_home_rebuild_rows({ [comp.id] = true }) then
                        refresh_strip(state.frame and state.frame.dimen)
                    elseif menu._home_rebuild then
                        menu:_home_rebuild()
                    end
                end,
                registerStripCoverListener = register_strip_cover_listener,
                face_title = face_title,
                face_value = face_value,
                face_label = face_label,
                component_id = comp.id,
                module_cfg = module_cfg,
                row_gap_above = r > 1 and row_gap or 0,
                row_space_below = math.max(0, body_h - row_y - h),
                is_first_row = r == 1,
                is_last_row = r == row_count,
            }
            local component_started_at = os.clock()
            local ok_widget, widget = pcall(comp.build, row_ctx)
            menu._zen_home_component_ms = menu._zen_home_component_ms or {}
            menu._zen_home_component_ms[comp.id] =
                math.floor((os.clock() - component_started_at) * 10000 + 0.5) / 10
            if not (ok_widget and widget) then
                logger.warn("failed to build component:", comp.id, widget)
                return nil
            end
            -- Holds the widget itself leaves (blank space, an empty widget) open its settings.
            local final_widget = add_widget_settings_hold(widget, comp.id, w, h)
            final_widget = wrap_home_focus_target(menu, {
                key = "widget:" .. tostring(comp.id),
                component_id = comp.id,
                row_order = row_focus_base,
                col = comp._home_col or 0,
                width = w,
                height = h,
                content_bounds = content_bounds,
                activate = row_focus_actions.activate,
                context = row_focus_actions.context,
            }, final_widget)
            if content_bounds then
                content_bounds.row_index = r
                content_bounds.row_y = row_y
                if content_bounds.lock_shift ~= true then
                    content_bounds.min_shift = (content_bounds.min_shift or 0) - row_y
                    content_bounds.max_shift = (content_bounds.max_shift or 0)
                        + math.max(0, body_h - row_y - h)
                else
                    content_bounds.min_shift = tonumber(content_bounds.min_shift) or 0
                    content_bounds.max_shift = content_bounds.min_shift
                end
            end
            return final_widget, content_bounds
        end

        local page_box = ZenCard.active(type(page_rows) == "table" and page_rows.box)
        local OverlapGroup = require("ui/widget/overlapgroup")
        local mirrored = require("ui/bidi").mirroredUILayout()
        for r, packed_row in ipairs(packed) do
            local row_h = row_heights[r] and row_heights[r].h or 120
            local full = #packed_row.items == 1 and packed_row.items[1]._home_w == Layout.COLUMNS
            row_spans[r] = { y = used_h, h = row_h, units = packed_row.units }
            -- Placed by offset, so widgets can stack; mirrored here as HorizontalGroup would.
            local row = { allow_mirroring = false, dimen = Geom:new{ w = content_w, h = row_h } }
            for _k, comp in ipairs(packed_row.items) do
                local x, w = Layout.columns(content_w, row_gap, comp._home_col, comp._home_w)
                local y, h = Layout.span(comp, packed_row, row_h, pitch, row_gap)
                local no_box = comp.no_box
                if type(no_box) == "function" then no_box = no_box(type(dcfg.modules) == "table" and dcfg.modules[comp.id]) end
                local card = page_box and not no_box and ZenCard.itemStyle(page_box, #item_states + 1)
                local inset = card and math.floor(math.min(card_pad, math.min(w, h) / 8) * (comp.card_inset or 1)) or 0
                -- Boxed items build inside the box and keep their content where it is.
                local state = {
                    comp = comp, row = r, row_y = used_h + y + inset,
                    w = math.max(1, w - inset * 2), h = math.max(1, h - inset * 2),
                    shifts = full and not card
                        and (tonumber(comp._home_fixed) or 0) <= Registry.baseSizeUnits(comp),
                }
                item_states[#item_states + 1] = state
                local widget, bounds = build_item(state)
                local child = widget or VerticalSpan:new{ width = state.h }
                if card then
                    child = ZenCard:new{ width = w, height = h, padding = inset, style = card, child }
                end
                state.frame = FrameContainer:new{
                    width = w,
                    height = h,
                    padding = 0,
                    bordersize = 0,
                    background = home_frame_bg(),
                    child,
                }
                item_frames[comp.id], item_widths[comp.id] = state.frame, comp._home_w
                state.card = card and child or nil
                state.holder = state.card or state.frame
                state.bounds = bounds
                state.frame.overlap_offset = { mirrored and content_w - x - w or x, y }
                row[#row + 1] = state.frame
            end
            table.insert(children, full and row[1] or OverlapGroup:new(row))
            used_h = used_h + row_h
            if row_gap > 0 and r < row_count then
                table.insert(children, VerticalSpan:new{ width = row_gap })
                used_h = used_h + row_gap
            end
        end

        local function layout_visual_runs()
            menu._zen_home_visual_gaps = {}
            menu._zen_home_bottom_visual_inset = nil
            local top_visual_inset = page_pad
            local first = item_states[1] and item_states[1].bounds
            if first then
                top_visual_inset = math.max(0, (first.row_y or 0) + (first.top or 0))
            end
            menu._zen_home_top_visual_inset = top_visual_inset
            local run = {}
            local function apply_visual_run(anchor_bottom)
                if #run > 1 then
                    local full_page = anchor_bottom
                        and run[1].row_index == 1
                        and run[#run].row_index == row_count
                    local spacing_options
                    if spacing.own_gap then -- the page's own gap is the one seen, from its top margin down
                        -- Not under Home's gap: some widgets' bounds (quotes) are a slot, not their text.
                        spacing_options = { gap = math.max(row_gap, Screen:scaleBySize(8)),
                            top = run[1].row_index == 1 and page_pad or nil }
                    elseif full_page then
                        local edge_pad = spacing.margin and page_pad or math.max(page_pad, row_gap * 2)
                        spacing_options = {
                            top = edge_pad,
                            bottom = body_h - edge_pad,
                        }
                    elseif anchor_bottom then
                        local bottom_anchor_offset = math.max(
                            0, tonumber(run[#run].bottom_anchor_offset) or 0)
                        spacing_options = {
                            bottom = body_h - top_visual_inset - bottom_anchor_offset,
                        }
                    end
                    local shifts = Registry.equalSpacingShifts(run, spacing_options)
                    for i, shift in ipairs(shifts) do
                        run[i].shift = shift
                        run[i].set_shift(shift)
                    end
                    if #shifts == #run then
                        for i = 1, #run - 1 do
                            menu._zen_home_visual_gaps[#menu._zen_home_visual_gaps + 1] =
                                run[i + 1].row_y + run[i + 1].top + shifts[i + 1]
                                - run[i].row_y - run[i].bottom - shifts[i]
                        end
                        if full_page then
                            menu._zen_home_top_visual_inset = run[1].row_y + run[1].top
                                + shifts[1]
                        end
                        if anchor_bottom then
                            local last = run[#run]
                            menu._zen_home_bottom_visual_inset = body_h
                                - last.row_y - last.bottom - shifts[#shifts]
                        end
                    end
                end
                run = {}
            end
            for _i, state in ipairs(item_states) do
                local bounds = state.bounds
                if bounds then
                    run[#run + 1] = bounds
                else
                    apply_visual_run(false)
                end
            end
            apply_visual_run(true)
        end
        layout_visual_runs()

        -- Rebuild only items whose id or widget type is in `ids`; shell, navbar and the rest stay.
        function menu._zen_home_rebuild_rows(ids)
            for _i, state in ipairs(item_states) do
                local id = state.comp.id
                if ids[id] or ids[state.comp.type] then
                    for _j, list in ipairs({ menu._zen_home_focus_targets, menu._zen_home_clock_refreshers }) do
                        for k = #list, 1, -1 do
                            if list[k].component_id == id then table.remove(list, k) end
                        end
                    end
                    local widget, bounds = build_item(state)
                    if not widget or (bounds == nil) ~= (state.bounds == nil) then
                        if widget then WidgetResources.free(widget) end
                        return false
                    end
                    WidgetResources.free(state.holder[1])
                    state.holder[1] = widget
                    state.bounds = bounds
                end
            end
            layout_visual_runs()
            sort_home_focus_targets(menu)
            local restore_i = find_home_focus_index(menu, menu._zen_home_focus_key)
            if restore_i then
                set_home_focus(menu, restore_i)
            else
                menu._zen_home_focus_index = nil
                menu._zen_home_focus_id = nil
            end
            return true
        end

        if overflow_notice then
            local notice_h = overflow_notice:getSize().h
            if used_h + notice_h < body_h then
                table.insert(children, VerticalSpan:new{ width = body_h - used_h - notice_h })
            end
            table.insert(children, CenterContainer:new{
                dimen = Geom:new{ w = content_w, h = notice_h },
                overflow_notice,
            })
        elseif used_h < body_h then
            table.insert(children, VerticalSpan:new{ width = body_h - used_h })
        end

        sort_home_focus_targets(menu)
        local restore_i = find_home_focus_index(menu, prev_focus_key)
        if restore_i then
            set_home_focus(menu, restore_i)
        end

        -- Row backgrounds would erase neighboring content shifted across row boundaries.
        Background.clearWhiteBackgrounds(children)
        local body = HorizontalGroup:new{
            HorizontalSpan:new{ width = side_pad },
            FrameContainer:new{
                width = content_w,
                height = body_h,
                padding = 0,
                bordersize = 0,
                background = home_frame_bg(),
                VerticalGroup:new(children),
            },
            HorizontalSpan:new{ width = right_pad },
        }
        if editing then
            if not item_frames[editing.id] then
                local first = packed[1] and packed[1].items[1]
                editing.id = first and first.id or nil
            end
            local layer = build_edit_layer(menu, body, {
                w = body_w, h = body_h, item_frames = item_frames, editing = editing,
                content_x = side_pad, content_w = content_w, gap = row_gap,
                pitch = pitch, rows = row_spans, mirrored = mirrored,
                width = function(id) return item_widths[id] end,
            })
            body = edit_bar and VerticalGroup:new{ layer, edit_bar } or layer
        end
        -- Holding blank room, inside the widgets' area but on none of them, starts edit mode; the menu asks
        -- first, as its own handlers would take the hold before the widgets.
        menu._zen_home_blank_hold = nil
        if not editing and dcfg.edit_mode == true and Device:isTouchDevice() then
            local area = WidgetContainer:new{ dimen = Geom:new{ w = body_w, h = body_h }, body }
            body = area
            menu._zen_home_blank_hold = function(pos)
                if not (pos and area.dimen:contains(pos)) then return false end
                for _id, frame in pairs(item_frames) do
                    if frame.dimen and frame.dimen:contains(pos) then return false end
                end
                return menu:_zen_home_start_edit()
            end
        end
        -- Page dots over the bottom margin while Home's tab can't show them (no tab, or editing).
        local page, pages = 1, 1
        if menu._zen_home_pages then page, pages = menu:_zen_home_pages() end
        if pages > 1 and (editing or not (State.navbar_shows_tab and State.navbar_shows_tab("home"))) then
            local paint = body.paintTo
            local dot = Screen:scaleBySize(5)
            local band = math.max(dot, page_pad)
            function body:paintTo(bb, x, y)
                paint(self, bb, x, y)
                require("common/ui/zen_pager").paint(bb, x + side_pad, y + body_h - band, content_w, band,
                    page, pages, "dots", nil, dot)
            end
        end
        return body
    end

    ctx.build_home_content = build_home_content
end
