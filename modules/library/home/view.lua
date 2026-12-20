-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- M.showHomeView: building, retaining and resuming the Home page.
return function(ctx)
    local book_status = require("common/books/book_status")
    local constants = require("common/core/constants")
    local MemoryPolicy = require("common/data/memory_policy")
    local Pages = require("modules/library/home/pages")
    local Editor = require("modules/library/home/editor")
    local Registry = require("modules/library/home/components/registry")
    local _ = require("gettext")
    local StandalonePage = require("modules/library/pages/standalone_page")
    local WidgetResources = require("common/ui/widget_resources")
    local UIManager = require("ui/uimanager")
    local now = require("common/core/zen_logger").now
    local State = require("common/core/state")
    local HOME_WAKE_STATUS_KEYS = { "battery" }
    local HOME_CLOCK_MINUTE_FORMAT, M = ctx.HOME_CLOCK_MINUTE_FORMAT, ctx.M
    local build_data_provider, build_home_content = ctx.build_data_provider, ctx.build_home_content
    local collect_stats_fields, copy_home_strip_state = ctx.collect_stats_fields, ctx.copy_home_strip_state
    local ensure_home_cfg, home_dataset_signature = ctx.ensure_home_cfg, ctx.home_dataset_signature
    local home_is_on_top, home_stats_stale = ctx.home_is_on_top, ctx.home_stats_stale
    local install_home_key_handlers = ctx.install_home_key_handlers
    local invalidate_home_book_cache = ctx.invalidate_home_book_cache
    local invalidate_home_dataset_path, load_zen_config = ctx.invalidate_home_dataset_path, ctx.load_zen_config
    local logger, new_home_dataset = ctx.logger, ctx.new_home_dataset
    local refresh_home_clock_widgets = ctx.refresh_home_clock_widgets
    local refresh_shared_state, request_home_repaint = ctx.refresh_shared_state, ctx.request_home_repaint
    local resolve_rows, stats_fields_key = ctx.resolve_rows, ctx.stats_fields_key

    local function rows_have_clock_refreshers(rows, dcfg)
        local modules = type(dcfg) == "table" and type(dcfg.modules) == "table" and dcfg.modules or {}
        for _i, comp in ipairs(rows or {}) do
            local clock = comp.clock
            if clock == true or type(clock) == "function" and clock(modules[comp.id]) then
                return true
            end
        end
        return false
    end

    -- Any page's: the minute tick and its hooks are bound once, whichever page shows.
    local function pages_have_clock_refreshers(dcfg)
        for i = 1, Pages.count(dcfg) do
            if rows_have_clock_refreshers(resolve_rows(dcfg, i), Pages.view(dcfg, i)) then return true end
        end
        return false
    end

    -- Stats, goals and the daily quote go stale after a wakeup that crossed midnight.
    local function rows_have_date_dependent(rows)
        for _i, comp in ipairs(rows or {}) do
            if comp.date_dependent then return true end
        end
        return false
    end

    local function rows_have_component(rows, component_type)
        for _i, comp in ipairs(rows or {}) do
            if (comp.type or comp.id) == component_type then return true end
        end
        return false
    end

    local function home_shell_is_compatible(menu, dcfg)
        if not (menu and type(dcfg) == "table") then return false end
        local show_status_bar = dcfg.show_status_bar ~= false
        if menu._zen_home_show_status_bar ~= show_status_bar then return false end
        if not show_status_bar then
            local has_clock_refreshers = pages_have_clock_refreshers(dcfg)
            if menu._zen_home_has_clock_refreshers ~= has_clock_refreshers then return false end
        end
        return true
    end

    local function consume_last_read_file()
        local last_read_file = State.last_read_file
        if not last_read_file then return false end
        State.last_read_file = nil
        -- Reader close already primed status + TBR from the flushed in-memory settings.
        local primed = type(book_status.takePrimed) == "function"
            and book_status.takePrimed(last_read_file)
        invalidate_home_book_cache(last_read_file, primed)
        invalidate_home_dataset_path(last_read_file, true)
        -- The targeted invalidation covers the closed book; don't let its status bump drop the dataset.
        if ctx.home_dataset_cache then ctx.home_dataset_cache.signature = home_dataset_signature() end
        if not primed then
            pcall(function()
                require("common/books/tbr_index").refreshPath(last_read_file)
            end)
        end
        return true
    end

    function M.showHomeView(injectNavbar, initial_refresh_type)
        M.setCoverCacheBudget(MemoryPolicy.homeByteBudget())
        if ctx.home_menu and not ctx.home_menu._zen_home_closing then
            if not ctx.home_menu._zen_home_parked then return ctx.home_menu, false end
            local parked = ctx.home_menu
            parked._zen_home_parked = nil
            if parked._zen_home_clock_tick then
                require("common/core/clock_timer").bind(parked, parked._zen_home_clock_tick)
            end
            UIManager:show(parked)
            if M.resumeActive(initial_refresh_type) then return ctx.home_menu, false end
            M.closeAll()
        end
        refresh_shared_state()
        ctx.home_inject_navbar = injectNavbar
        consume_last_read_file()
        local cfg = load_zen_config()
        if type(cfg) ~= "table" then return end
        local dcfg = ensure_home_cfg()
        local show_status_bar = dcfg.show_status_bar ~= false
        local Screen = require("device").screen

        local menu = StandalonePage.create_menu{
            name = "home",
            title = " ",
            no_title = not show_status_bar,
            block_filemanager_horizontal_swipe = true,
        }
        StandalonePage.prepare_shell(menu)
        local handle_event = menu.handleEvent
        function menu:handleEvent(event)
            local ges = event.handler == "onGesture" and event.args and event.args[1]
            if ges and ges.ges == "hold" and self._zen_home_blank_hold and self._zen_home_blank_hold(ges.pos) then
                return true
            end
            return handle_event(self, event)
        end
        menu._zen_home_editing, ctx.home_edit_carry = ctx.home_edit_carry, nil
        -- Add widget and Done as filled buttons under a divider: in the navbar's place (`width` x `height`),
        -- or sized to their text as a bar of their own. Add widget is grayed out once nothing more fits.
        function menu:_zen_home_edit_buttons(width, height)
            local Font = require("ui/font")
            local Geom = require("ui/geometry")
            local HorizontalGroup = require("ui/widget/horizontalgroup")
            local HorizontalSpan = require("ui/widget/horizontalspan")
            local TextWidget = require("ui/widget/textwidget")
            local ZenActionButton = require("common/ui/zen_action_button")
            local pad, vpad = Screen:scaleBySize(10), Screen:scaleBySize(5)
            local font_size = 18
            local icons = require("common/ui/icons/inline_icon_map")
            local labels = { add = _("Add widget"), done = _("Done") }
            local glyphs = { add = icons.add, done = icons.done }
            local function text_size(text)
                local tw = TextWidget:new{ text = text, face = Font:getFace("cfont", font_size), bold = true }
                local size = tw:getSize()
                tw:free()
                return size
            end
            local line_h = Screen:scaleBySize(1)
            local button_h = height and math.max(1, height - line_h - vpad * 2) or text_size(labels.done).h + vpad * 4
            local function button(action, button_w)
                local b
                b = ZenActionButton:new{ width = button_w, height = button_h, text = labels[action],
                    icon = glyphs[action], zen_id = "home_" .. action,
                    enabled = action ~= "add" or Editor.canAdd(dcfg, Pages.clamp(dcfg, ctx.home_page)),
                    font_size = font_size, radius = Screen:scaleBySize(10),
                    corner_bg = false, -- the wallpaper shows in its corners
                    callback = function()
                        require("common/ui/button_feedback").flash(b.dimen, b.radius)
                        self:_zen_home_edit(action)
                    end }
                return b
            end
            local Blitbuffer = require("ffi/blitbuffer")
            local LineWidget = require("ui/widget/linewidget")
            local VerticalGroup = require("ui/widget/verticalgroup")
            local VerticalSpan = require("ui/widget/verticalspan")
            local half = math.floor((width - pad * 3) / 2)
            return VerticalGroup:new{
                LineWidget:new{ dimen = Geom:new{ w = width, h = line_h }, background = Blitbuffer.COLOR_DARK_GRAY },
                VerticalSpan:new{ width = vpad },
                HorizontalGroup:new{
                    HorizontalSpan:new{ width = pad }, button("add", half),
                    HorizontalSpan:new{ width = pad }, button("done", width - pad * 3 - half),
                },
                not height and VerticalSpan:new{ width = vpad } or nil,
            }
        end
        -- Add widget grays out with the page: the navbar holding it is rebuilt (a bar of its own is, with Home).
        function menu:_zen_home_edit_bar_changed()
            if self._zen_home_editing and self._zen_rebuild_navbar_in_place then self._zen_rebuild_navbar_in_place() end
        end
        -- While editing the navbar shows Add widget and Done at its own size, so widgets keep theirs.
        menu._zen_navbar_override = function(nb)
            menu._zen_home_has_navbar = true
            if not menu._zen_home_editing then
                local hold = nb.onHoldNavBar
                nb.onHoldNavBar = function(self_nb, arg, ges)
                    if self_nb:getTappedTabId(ges.pos) == "home" and menu:_zen_home_list_pages() then return true end
                    return hold and hold(self_nb, arg, ges)
                end
                return
            end
            local size = nb[1]:getSize()
            nb[1]:free()
            nb[1] = menu:_zen_home_edit_buttons(size.w, size.h)
            nb.onTapNavBar = function() return true end
            nb.onHoldNavBar = function() return true end
        end
        menu._zen_home_strip_runtime = copy_home_strip_state(Pages.view(dcfg, ctx.home_page).strip_memory)

        local createStatusRow = ctx.zen_shared and ctx.zen_shared.createStatusRow
        local createStatusRowCustomBack = ctx.zen_shared and ctx.zen_shared.createStatusRowCustomBack
        local repaintTitleBar = ctx.zen_shared and ctx.zen_shared.repaintTitleBar
        if show_status_bar then
            StandalonePage.apply_status_row(menu, {
                createStatusRow = createStatusRow,
                createStatusRowCustomBack = createStatusRowCustomBack,
                repaintTitleBar = repaintTitleBar,
            })
        end
        menu._zen_home_show_status_bar = show_status_bar
        menu._zen_home_screen_width = Screen:getWidth()
        menu._zen_home_screen_height = Screen:getHeight()

        local rows = resolve_rows(dcfg)
        -- The shown page's view of the settings, for its widgets and data.
        local function page_cfg() return Pages.view(dcfg, ctx.home_page) end
        menu._zen_home_has_strip = rows_have_component(rows, "strip")
        -- The shown page and how many there are, for the navbar's dots.
        function menu:_zen_home_pages()
            return Pages.clamp(dcfg, ctx.home_page), Pages.count(dcfg)
        end
        -- Pages switch from the Home button pressed again, its hold list, the page keys and sideways swipes
        -- no widget takes.
        function menu:_zen_home_show_page(i)
            local n = Pages.count(dcfg)
            i = (i - 1) % n + 1
            if i == Pages.clamp(dcfg, ctx.home_page) then return false end
            ctx.home_page = i
            self:_zen_home_page_changed()
            self:_zen_home_edit_bar_changed()
            -- As a navbar tab switch refreshes, so a page of covers doesn't ghost.
            return self:_home_rebuild(false, false, G_reader_settings:isTrue("avoid_flashing_ui") and "ui" or "partial")
        end
        local orig_swipe = menu.onSwipe
        function menu:onSwipe(arg, ges)
            local dir = ges and ges.direction
            local page, count = self:_zen_home_pages()
            if self._zen_home_editing and (dir == "west" or dir == "east") then return true end
            if count > 1 and (dir == "west" or dir == "east") then
                self:_zen_home_show_page(page + (dir == "west" and 1 or -1))
                return true
            end
            return orig_swipe and orig_swipe(self, arg, ges)
        end
        -- Holding Home's tab: the pages by name, the shown one ticked.
        function menu:_zen_home_list_pages()
            local shown, count = self:_zen_home_pages()
            if count < 2 then return false end
            local buttons, dialog = {}, nil
            for i = 1, count do
                buttons[i] = { {
                    id = "home_page_" .. i, text = (i == shown and "\u{2713} " or "") .. Pages.title(dcfg, i),
                    callback = function()
                        UIManager:close(dialog)
                        self:_zen_home_show_page(i)
                    end,
                } }
            end
            dialog = require("ui/widget/buttondialog"):new{ buttons = buttons }
            UIManager:show(dialog)
            return true
        end
        -- Edit mode: the bar's actions change dcfg in place, save it and rebuild.
        local function edit_page() return Pages.clamp(dcfg, ctx.home_page) end
        local function tell(text)
            UIManager:show(require("ui/widget/infomessage"):new{ text = text, timeout = 3 })
        end
        local function save_edit(refresh_type)
            require("modules/settings/sections/home_settings").saveEdited(ctx.zen_plugin, dcfg, edit_page())
            menu:_zen_home_edit_bar_changed()
            if home_shell_is_compatible(menu, dcfg) then return menu:_home_rebuild(false, false, refresh_type or "ui") end
            M.rebuildActive() -- a clock added or removed with the status bar off needs a new view
        end
        local function show_add(page)
            local ButtonDialog = require("ui/widget/buttondialog")
            local buttons, dialog = {}, nil
            local entries = Editor.addable(dcfg, page, true)
            -- Two to a row once one each would outgrow the screen.
            local per_row = #entries > 10 and 2 or 1
            for i, entry in ipairs(entries) do
                if (i - 1) % per_row == 0 then buttons[#buttons + 1] = {} end
                table.insert(buttons[#buttons], {
                    id = "home_add_" .. entry.id, text = entry.label,
                    callback = function()
                        UIManager:close(dialog)
                        Editor.place(dcfg, page, entry.id)
                        if menu._zen_home_editing then menu._zen_home_editing.id = entry.id end
                        save_edit()
                    end,
                })
            end
            if #buttons == 0 then return tell(_("No room on this page.")) end
            dialog = ButtonDialog:new{ title = _("Add widget"), buttons = buttons }
            UIManager:show(dialog)
        end
        -- Tapping a widget: Widget settings and Remove, side by side; without a touch screen (no corner
        -- handle) its width and height above them.
        local function show_widget_menu(page, id)
            local ButtonDialog = require("ui/widget/buttondialog")
            local T = require("ffi/util").template
            local icons = require("common/ui/icons/inline_icon_map")
            local dialog
            local function run(action, arg)
                return function()
                    UIManager:close(dialog)
                    menu:_zen_home_edit(action, arg)
                end
            end
            local by_menu = not require("device"):isTouchDevice()
            local buttons, widths = {}, by_menu and Editor.widths(id) or {}
            if #widths > 1 then
                local row, current = {}, Editor.width(dcfg, page, id)
                for i = #widths, 1, -1 do
                    local w = widths[i]
                    row[#row + 1] = { id = "width_" .. w, text = (w == current and "\u{2713} " or "") .. Editor.widthLabel(w),
                        callback = run("width", w) }
                end
                buttons[#buttons + 1] = row
            end
            -- Height: a step down or up from what it shows at, or back to automatic.
            local heights = by_menu and Editor.heights(id) or {}
            if #heights > 0 then
                local fixed = Editor.height(dcfg, page, id)
                local shown = fixed or math.floor(((menu._zen_home_item_units or {})[id] or heights[1]) + 0.5)
                local lower, higher = math.max(heights[1], shown - 1), math.min(heights[#heights], shown + 1)
                buttons[#buttons + 1] = {
                    { text = "\u{2212}", enabled = lower < shown or not fixed, callback = run("height", lower) },
                    { id = "reset_height", text = fixed and T(_("Height: %1"), fixed) or _("Height: Automatic"),
                        enabled = fixed ~= nil, callback = run("height", false) },
                    { text = "+", enabled = higher > shown or not fixed, callback = run("height", higher) },
                }
            end
            buttons[#buttons + 1] = {
                { id = "widget_settings", text = icons.settings .. "  " .. _("Widget settings"), callback = run("settings") },
                { id = "remove_widget", text = icons.delete .. "  " .. _("Remove"), callback = run("remove") },
            }
            dialog = ButtonDialog:new{
                title = Registry.label(id, Pages.view(dcfg, page).modules[id]) or id,
                title_align = "center",
                buttons = buttons,
            }
            UIManager:show(dialog)
        end
        -- Add widget and Done take the navbar's place while editing, so it is rebuilt on entering and leaving.
        local function set_editing(editing)
            menu._zen_home_editing = editing
            if menu._zen_rebuild_navbar_in_place then menu._zen_rebuild_navbar_in_place() end
            return menu:_home_rebuild(false, false, "ui")
        end
        function menu:_zen_home_start_edit(id)
            return set_editing({ id = id or Editor.ids(dcfg, edit_page())[1] })
        end
        function menu:_zen_home_edit_select(id)
            local editing = self._zen_home_editing
            if not editing or editing.id == id then return end
            editing.id = id
            request_home_repaint(self, "ui")
        end
        -- Where the selected widget would go dropped on blank room (Editor.spot), for the drag's outline.
        function menu:_zen_home_edit_spot(row, center, level)
            local editing = self._zen_home_editing
            return editing and editing.id and Editor.spot(dcfg, edit_page(), editing.id, row, center, level)
        end
        -- action: done, add, menu, settings, move_to (arg: the widget dropped on), move_spot (arg: a spot
        -- from _zen_home_edit_spot), step (arg: { dx, dy }, see Editor.step), width (arg: columns),
        -- height (arg: steps, false for automatic), size (arg: { w, h? }), remove. refresh_type: "full" after a drag, to clear its outlines. Returns whether
        -- the page changed.
        function menu:_zen_home_edit(action, arg, refresh_type)
            local editing = self._zen_home_editing
            if not editing then return end
            local page, id = edit_page(), editing.id
            if action == "done" then
                return set_editing(nil)
            elseif action == "add" then
                return show_add(page)
            elseif not id then
                return
            elseif action == "menu" then
                return show_widget_menu(page, id)
            elseif action == "settings" then
                return require("modules/settings/sections/home_settings").openWidgetSettings(id, ctx.zen_plugin, page)
            end
            local changed
            if action == "move_to" then
                local fits
                changed, fits = Editor.moveTo(dcfg, page, id, arg)
                if not fits then tell(_("No room on this page.")) end
            elseif action == "move_spot" then
                changed = Editor.moveToSpot(dcfg, page, id, arg)
            elseif action == "step" then
                local fits
                changed, fits = Editor.step(dcfg, page, id, arg[1], arg[2])
                if not fits then tell(_("No room on this page.")) end
            elseif action == "width" or action == "height" or action == "size" then
                local w, h = arg, nil
                if action == "height" then w, h = nil, arg elseif action == "size" then w, h = arg.w, arg.h end
                local fits
                changed, fits = Editor.setSize(dcfg, page, id, w, h)
                if not fits then tell(_("No room on this page at that size.")) end
            elseif action == "remove" then
                if Pages.count(dcfg) == 1 and #Editor.ids(dcfg, page) <= 1 then
                    return tell(_("Home keeps at least one widget."))
                end
                editing.id, changed = Editor.remove(dcfg, page, id), true
            end
            if changed then
                save_edit(refresh_type)
            elseif refresh_type then
                UIManager:setDirty(self, refresh_type) -- a drag that changed nothing: clear its outline
            end
            return changed
        end
        local data_provider = build_data_provider(cfg, page_cfg(), ctx.home_strip_page_state)
        local function remember_strip_pages()
            if data_provider and type(data_provider.getStripPageState) == "function" then
                ctx.home_strip_page_state = data_provider:getStripPageState()
            end
        end
        local function new_data_provider()
            remember_strip_pages()
            if data_provider and type(data_provider.cancelTBRIndexAudit) == "function" then
                data_provider:cancelTBRIndexAudit()
            end
            data_provider = build_data_provider(cfg, page_cfg(), ctx.home_strip_page_state)
        end
        -- Each page's widgets read its own settings, its strip its own tab.
        function menu:_zen_home_page_changed()
            self._zen_home_strip_runtime = copy_home_strip_state(page_cfg().strip_memory)
            new_data_provider()
        end
        local has_clock_refreshers = pages_have_clock_refreshers(dcfg)
        local has_date_dependent = rows_have_date_dependent(rows)
        menu._zen_home_has_clock_refreshers = has_clock_refreshers

        local function rebuild(refresh_stats, refresh_type)
            local started_at = os.clock()
            local stats_started_at = started_at
            if data_provider and type(data_provider.resetPerformanceStats) == "function" then
                data_provider:resetPerformanceStats()
            end
            if data_provider then
                if type(data_provider.prepareStats) == "function" then
                    data_provider:prepareStats(rows, refresh_stats == true)
                elseif refresh_stats and type(data_provider.refreshStats) == "function" then
                    data_provider:refreshStats(rows)
                end
            end
            local stats_ms = (os.clock() - stats_started_at) * 1000
            menu._zen_home_component_ms = {}
            local build_started_at = os.clock()
            local content = build_home_content(menu, cfg, page_cfg(), rows, data_provider)
            local build_ms = (os.clock() - build_started_at) * 1000
            local mount_started_at = os.clock()
            StandalonePage.mount_body(menu, content)
            local mount_ms = (os.clock() - mount_started_at) * 1000
            menu._zen_home_built_day = os.date("%Y-%j")
            menu._zen_home_clock_minute = os.date(HOME_CLOCK_MINUTE_FORMAT)
            menu._zen_home_needs_rebuild = nil
            menu._zen_home_cover_rows_stale = nil
            menu._zen_home_refresh_stats = nil
            menu._zen_home_reload_config = nil
            request_home_repaint(menu, refresh_type or "ui")
            local perf = data_provider and data_provider.getPerformanceStats
                and data_provider:getPerformanceStats() or {}
            local component_times = {}
            for _i, comp in ipairs(rows) do
                component_times[#component_times + 1] = tostring(comp.id) .. ":"
                    .. tostring(menu._zen_home_component_ms[comp.id] or 0)
            end
            local book_cache = string.format("%d/%d",
                perf.book_cache_hits or 0, perf.book_cache_misses or 0)
            local quote_ms = string.format("select:%.1f,annotation:%.1f,layout:%.1f",
                perf.quote_select_ms or 0,
                perf.quote_annotation_ms or 0,
                perf.quote_layout_ms or 0)
            local quote_cache = string.format(
                "annotation:%d/%d,sidecar:%d/%d,layout:%d/%d",
                perf.quote_annotation_cache_hits or 0,
                perf.quote_annotation_cache_misses or 0,
                perf.quote_sidecar_cache_hits or 0,
                perf.quote_sidecar_cache_misses or 0,
                perf.quote_layout_cache_hits or 0,
                perf.quote_layout_cache_misses or 0)
            local quote_work = string.format("books:%d,writes:%d,probes:%d",
                perf.quote_annotation_books or 0,
                perf.quote_state_writes or 0,
                perf.quote_layout_probes or 0)
            local home_ms = string.format("stats:%.1f,build:%.1f,mount:%.1f",
                stats_ms, build_ms, mount_ms)
            logger.perf("Home content rebuild completed", (os.clock() - started_at) * 1000,
                "rows=", #rows,
                "book_cache_hm=", book_cache,
                "book_lookup_ms=", perf.book_lookup_ms or 0,
                "quote_ms=", quote_ms,
                "quote_cache_hm=", quote_cache,
                "quote_work=", quote_work,
                "home_ms=", home_ms,
                "component_ms=", table.concat(component_times, ","),
                "dataset_generation=", perf.dataset_generation or 0)
        end

        function menu:_zen_home_refresh_clock_widgets(suppress_repaint, item_keys)
            refresh_home_clock_widgets(self, suppress_repaint, item_keys)
        end

        local function refresh_home_clock_widgets_if_top()
            if menu._zen_home_closing or not rawequal(ctx.home_menu, menu) then return end
            if not home_is_on_top(menu) then return end
            if menu._zen_home_refresh_clock_widgets then
                menu:_zen_home_refresh_clock_widgets()
            end
        end

        if show_status_bar then
            local status_refresh = menu._zen_status_refresh
            menu._zen_status_refresh = function(self, ...)
                local target = type(self) == "table" and self or menu
                if status_refresh then
                    status_refresh(target, ...)
                end
                if target and target._zen_home_refresh_clock_widgets then
                    target:_zen_home_refresh_clock_widgets(...)
                end
            end
        else
            menu._zen_status_refresh = nil
        end
        if not show_status_bar and has_clock_refreshers then
            -- Featured embedded status bar drives its own minute heartbeat via this
            -- bind. Flag it so the FileManager dispatcher skips clock-tick refreshes
            -- (avoids a double refresh) while still serving event-driven refreshes
            -- like Wi-Fi toggle / TouchMenu close.
            menu._zen_status_clock_bound = true
            menu._zen_home_clock_tick = function(target)
                if target and target._zen_home_refresh_clock_widgets then
                    target:_zen_home_refresh_clock_widgets(
                        false, constants.FILEMANAGER_MINUTE_STATUS_ITEMS)
                end
            end
            pcall(function()
                require("common/core/clock_timer").bind(menu, menu._zen_home_clock_tick)
            end)
        end

        local resume_refreshes_clock = not show_status_bar and has_clock_refreshers
        -- After wake: rebuild only on day rollover (stats, daily quote), else repaint the
        -- clock only if its minute moved. The second pass catches a late RTC sync.
        local function refresh_home_after_wake()
            if menu._zen_home_closing or not rawequal(ctx.home_menu, menu) then return end
            if not home_is_on_top(menu) then return end
            if has_date_dependent and menu._zen_home_built_day ~= os.date("%Y-%j") then
                if menu._home_rebuild then menu:_home_rebuild(true) end
            elseif resume_refreshes_clock and menu._zen_home_refresh_clock_widgets then
                local minute_unchanged =
                    menu._zen_home_clock_minute == os.date(HOME_CLOCK_MINUTE_FORMAT)
                menu:_zen_home_refresh_clock_widgets(false,
                    minute_unchanged and HOME_WAKE_STATUS_KEYS or nil)
            end
        end
        local orig_onResume = menu.onResume
        function menu:onResume(...)
            local result
            if orig_onResume then
                result = orig_onResume(self, ...)
            end
            if resume_refreshes_clock or has_date_dependent then
                UIManager:scheduleIn(0.5, refresh_home_after_wake)
                UIManager:scheduleIn(1.5, refresh_home_after_wake)
            end
            return result
        end

        if not show_status_bar and has_clock_refreshers then
            -- Charging events arrive in pairs during USB negotiation (NotCharging ->
            -- Charging) within a few seconds. Debounce into one refresh 1.5 s after
            -- the last event so an embedded featured status bar shows the charging
            -- indicator without waiting for the next minute clock tick.
            local charging_refresh_timer = nil
            local function scheduleChargingRefresh()
                if charging_refresh_timer then
                    UIManager:unschedule(charging_refresh_timer)
                end
                charging_refresh_timer = function()
                    charging_refresh_timer = nil
                    refresh_home_clock_widgets_if_top()
                end
                UIManager:scheduleIn(1.5, charging_refresh_timer)
            end

            local function hookCharging(event_name)
                local orig = menu[event_name]
                menu[event_name] = function(self, ...)
                    local result
                    if orig then result = orig(self, ...) end
                    scheduleChargingRefresh()
                    return result
                end
            end
            hookCharging("onCharging")
            hookCharging("onNotCharging")

            -- Wifi state changes: refresh so an embedded featured status bar updates
            -- its wifi indicator without waiting for the next minute clock tick.
            local function hookNetwork(event_name)
                local orig = menu[event_name]
                menu[event_name] = function(self, ...)
                    local result
                    if orig then result = orig(self, ...) end
                    refresh_home_clock_widgets_if_top()
                    return result
                end
            end
            hookNetwork("onNetworkConnected")
            hookNetwork("onNetworkDisconnected")

            local orig_onSuspend = menu.onSuspend
            function menu:onSuspend(...)
                if charging_refresh_timer then
                    UIManager:unschedule(charging_refresh_timer)
                    charging_refresh_timer = nil
                end
                if orig_onSuspend then return orig_onSuspend(self, ...) end
            end
        end

        function menu:_home_rebuild(refresh_stats, reload_config, refresh_type)
            if self._zen_home_closing then return false end
            if self._zen_home_suspended == true or not home_is_on_top(self) then
                self._zen_home_needs_rebuild = true
                if refresh_stats == true then self._zen_home_refresh_stats = true end
                if reload_config == true then self._zen_home_reload_config = true end
                return false
            end
            refresh_shared_state()
            if reload_config == true then
                remember_strip_pages()
                local next_cfg = load_zen_config()
                if type(next_cfg) == "table" then
                    cfg = next_cfg
                    dcfg = ensure_home_cfg()
                    self._zen_home_strip_runtime = copy_home_strip_state(page_cfg().strip_memory)
                    ctx.home_dataset_cache = new_home_dataset()
                    data_provider = build_data_provider(cfg, page_cfg(), ctx.home_strip_page_state)
                end
            end
            rows = resolve_rows(dcfg)
            self._zen_home_has_strip = rows_have_component(rows, "strip")
            has_clock_refreshers = pages_have_clock_refreshers(dcfg)
            has_date_dependent = rows_have_date_dependent(rows)
            self._zen_home_has_clock_refreshers = has_clock_refreshers
            rebuild(refresh_stats == true, refresh_type)
            return true
        end

        function menu:_zen_home_resume(refresh_type)
            if self._zen_home_closing then return false, "closing" end
            if not home_is_on_top(self) then return false, "not_top" end
            if self._zen_home_screen_width ~= Screen:getWidth()
                    or self._zen_home_screen_height ~= Screen:getHeight() then
                return false, "geometry_changed"
            end

            local reload_config = self._zen_home_reload_config == true
            if reload_config then
                local next_cfg = load_zen_config()
                if type(next_cfg) ~= "table" then return false, "config_unavailable" end
                local next_dcfg = ensure_home_cfg()
                if not home_shell_is_compatible(self, next_dcfg) then
                    return false, "layout_changed"
                end
            end

            local started_at = now()
            local hidden_started_at = self._zen_home_suspended_at
            local was_suspended = self._zen_home_suspended == true
            local reasons = {}
            local day_changed = has_date_dependent
                and self._zen_home_built_day ~= os.date("%Y-%j")
            local last_read_changed = consume_last_read_file()
            local dataset_expired = data_provider ~= nil
                and type(data_provider.isDatasetStale) == "function"
                and data_provider:isDatasetStale()
            local stats_expired = stats_fields_key(collect_stats_fields(rows, page_cfg())) ~= ""
                and (home_stats_stale(ctx.home_stats_cache) or home_stats_stale(ctx.home_goal_stats_cache))
            local quotes = page_cfg().quotes
            local quote_refresh = was_suspended
                and rows_have_component(rows, "quotes")
                and type(quotes) == "table"
                and quotes.rotation == "refresh"

            local covers_stale = self._zen_home_cover_rows_stale == true
            if reload_config then reasons[#reasons + 1] = "config" end
            if covers_stale then reasons[#reasons + 1] = "covers" end
            if self._zen_home_needs_rebuild == true then reasons[#reasons + 1] = "stale" end
            if last_read_changed then reasons[#reasons + 1] = "last_read" end
            if dataset_expired then reasons[#reasons + 1] = "dataset" end
            if stats_expired then reasons[#reasons + 1] = "stats" end
            if day_changed then reasons[#reasons + 1] = "day" end
            if quote_refresh then reasons[#reasons + 1] = "quote" end

            if dataset_expired and not reload_config then
                remember_strip_pages()
                ctx.home_dataset_cache = new_home_dataset()
                data_provider = build_data_provider(cfg, page_cfg(), ctx.home_strip_page_state)
            end
            if (day_changed or quote_refresh) and data_provider
                    and type(data_provider.clearQuote) == "function" then
                data_provider:clearQuote()
            end

            local needs_rebuild = reload_config
                or self._zen_home_needs_rebuild == true
                or last_read_changed or covers_stale or dataset_expired or stats_expired
                or day_changed or quote_refresh
            local refresh_stats = reload_config
                or self._zen_home_refresh_stats == true
                or stats_expired or day_changed
            self._zen_home_suspended = nil
            self._zen_home_suspended_at = nil

            local rebuilt = false
            local full_rebuild = reload_config or self._zen_home_needs_rebuild == true
                or dataset_expired or day_changed or quote_refresh
            if needs_rebuild and not full_rebuild and type(self._zen_home_rebuild_rows) == "function" then
                -- Only the closed book (and maybe stats) changed: keep the built page.
                local ids = { featured = true, strip = true }
                for _i, comp in ipairs(rows) do
                    if comp.book_dependent or stats_expired and comp.stats_fields then
                        ids[comp.type or comp.id] = true
                    end
                end
                if stats_expired then
                    ids.stats_triplet, ids.reading_goals = true, true
                    if data_provider and type(data_provider.prepareStats) == "function" then
                        data_provider:prepareStats(rows, true)
                    end
                end
                if self._zen_home_rebuild_rows(ids) then
                    reasons[#reasons + 1] = "rows"
                    self._zen_home_cover_rows_stale = nil
                    self._zen_home_refresh_stats = nil
                    request_home_repaint(self, refresh_type or "ui")
                    needs_rebuild = false
                    rebuilt = true
                end
            end
            if needs_rebuild then
                rebuilt = self:_home_rebuild(refresh_stats, reload_config, refresh_type) == true
            end
            if self._zen_status_refresh then
                self:_zen_status_refresh(true)
            elseif has_clock_refreshers and self._zen_home_refresh_clock_widgets then
                self:_zen_home_refresh_clock_widgets(true)
            end
            if not rebuilt then request_home_repaint(self, refresh_type or "ui") end

            logger.measure("Home retained view resumed", (now() - started_at) * 1000,
                "rebuilt=", tostring(rebuilt),
                "reason=", #reasons > 0 and table.concat(reasons, ",") or "reused",
                "hidden_ms=", hidden_started_at
                    and math.floor((now() - hidden_started_at) * 1000 + 0.5) or 0)
            return true, rebuilt and "rebuilt" or "reused"
        end

        function menu:_zen_home_reset_strip_pages()
            if self._zen_home_closing or not data_provider
                    or type(data_provider.resetStripPages) ~= "function" then
                return false
            end
            if not data_provider:resetStripPages() then return false end
            remember_strip_pages()
            self:_home_rebuild()
            return true
        end

        menu.close_callback = function()
            if menu._zen_home_closing then return end
            menu._zen_home_closing = true
            if rawequal(ctx.home_menu, menu) then
                ctx.home_menu = nil
            end
            UIManager:close(menu)
        end
        menu._zen_library_bg_reopen = function()
            return M.showHomeView(ctx.home_inject_navbar) ~= nil
        end

        local orig_onCloseWidget = menu.onCloseWidget
        function menu:onCloseWidget(...)
            remember_strip_pages()
            self._zen_home_closing = true
            self._zen_home_strip_cover_listeners = {}
            if rawequal(ctx.home_menu, self) then
                ctx.home_menu = nil
            end
            if data_provider and type(data_provider.cancelTBRIndexAudit) == "function" then
                data_provider:cancelTBRIndexAudit()
            end
            pcall(function()
                require("common/core/clock_timer").unbind(self)
            end)
            if self.item_group and type(self.item_group.free) == "function" then
                WidgetResources.free(self.item_group)
                while #self.item_group > 0 do table.remove(self.item_group) end
            end
            if orig_onCloseWidget then
                return orig_onCloseWidget(self, ...)
            end
        end

        ctx.home_menu = menu

        if injectNavbar then
            injectNavbar(menu, "home")
        end
        install_home_key_handlers(menu)

        UIManager:show(menu)
        UIManager:nextTick(function()
            if menu._zen_home_closing then return end -- replaced/closed before first build
            rebuild(true, initial_refresh_type)
            if menu._zen_status_refresh then
                menu:_zen_status_refresh()
            end
        end)
        return menu, true
    end

    ctx.rows_have_date_dependent, ctx.home_shell_is_compatible = rows_have_date_dependent, home_shell_is_compatible
end
