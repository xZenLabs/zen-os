-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

local Features = require("common/core/features")
local State = require("common/core/state")
---@param plugin_ref ZenPlugin
local function apply_app_launcher(plugin_ref)
    local CenterContainer = require("ui/widget/container/centercontainer")
    local Device = require("device")
    local Font = require("ui/font")
    local Geom = require("ui/geometry")
    local HorizontalGroup = require("ui/widget/horizontalgroup")
    local HorizontalSpan = require("ui/widget/horizontalspan")
    local TextWidget = require("ui/widget/textwidget")
    local UIManager = require("ui/uimanager")
    local VerticalGroup = require("ui/widget/verticalgroup")
    local VerticalSpan = require("ui/widget/verticalspan")
    local _ = require("gettext")

    local Dispatcher = require("dispatcher")
    local ActionFilter = require("modules/interface/app_launcher/action_filter")
    local Model = require("modules/interface/app_launcher/model")
    local NativeMenu = require("modules/interface/app_launcher/native_menu")
    local PluginScan = require("modules/interface/app_launcher/plugin_scan")
    local PagePlan = require("modules/interface/app_launcher/page_plan")
    local PluginActions = require("common/core/plugin_actions")
    local ButtonLabelWidth = require("modules/interface/touch_menu/button_label_width")
    local ZenActionButton = require("common/ui/zen_action_button")
    local SettingsTransition = require("common/ui/settings_transition")
    local SharedState = require("common/core/shared_state")
    local utils = require("common/core/utils")
    local library_font = require("common/ui/fonts/library_font")

    local zen_plugin = plugin_ref
    if not zen_plugin or type(zen_plugin.config) ~= "table" then
        return
    end
    local Panel = require("modules/interface/touch_menu/panel")
    Panel.install(zen_plugin)

    local Screen = Device.screen
    local function is_tab_enabled()
        return Features.enabled(zen_plugin, "app_launcher")
            and not utils.controlReplacesMenuTab(zen_plugin.config, "launcher")
    end

    -- Controls whose hold action also runs from their Launcher tile.
    local TILE_HOLDS = { zenfm = true, rotate = true }
    local DEFAULT_ENTRY_ICON = "lightning"
    local DEFAULT_FOLDER_ICON = "folder_open"

    local make_cell = require("modules/interface/app_launcher/launcher_cell")

    local function current_entries(touch_menu)
        local cfg = Model.ensure(zen_plugin.config)
        local folder_id = touch_menu._app_launcher_folder_id
        if folder_id then
            local folder = select(3, Model.find_by_id(cfg.entries, folder_id))
            if folder and folder.type == "folder" then
                return folder.children or {}, folder
            end
            touch_menu._app_launcher_folder_id = nil
        end
        return cfg.entries, nil
    end

    local function open_app_launcher_settings(touch_menu, open_buttons)
        if touch_menu and type(touch_menu.closeMenu) == "function" then
            touch_menu:closeMenu()
        end
        UIManager:nextTick(function()
            local path = {
                { key = "_zen_settings_root", value = "interface" },
                { key = "_zen_settings_root", value = "launcher" },
            }
            if open_buttons then
                path[#path + 1] = { key = "_zen_launcher_buttons", value = true }
            end
            require("modules/settings/page").show(zen_plugin, { path = path })
        end)
    end

    local function is_library_launcher(touch_menu)
        return touch_menu
            and type(touch_menu.item_table) == "table"
            and touch_menu.item_table._zen_app_launcher_library == true
    end

    local function entry_hidden_in_context(entry, touch_menu)
        return type(entry) == "table"
            and is_library_launcher(touch_menu)
            and ActionFilter.is_reader_entry(Dispatcher, entry)
    end

    local function activate_entry(touch_menu, entry)
        if not entry then return end
        if entry.enabled == false then return end
        if entry_hidden_in_context(entry, touch_menu) then return end
        if entry._app_back then
            touch_menu._app_launcher_folder_id = nil
            touch_menu._app_launcher_page = 1
            touch_menu:updateItems(1)
            return
        end
        if entry.type == "folder" then
            touch_menu._app_launcher_folder_id = entry.id
            touch_menu._app_launcher_page = 1
            touch_menu:updateItems(1)
            return
        end
        return require("modules/interface/app_launcher/entry_action")(entry, touch_menu, zen_plugin)
    end

    local function open_book_from_switcher(touch_menu, path, release_cover)
        if type(release_cover) == "function" then release_cover() end
        touch_menu:closeMenu()
        SettingsTransition.close()
        UIManager:nextTick(function()
            local ReaderUI = require("apps/reader/readerui")
            local FileManager = require("apps/filemanager/filemanager")
            local filemanagerutil = require("apps/filemanager/filemanagerutil")
            local ui = ReaderUI.instance or FileManager.instance
            if ui and type(filemanagerutil.openFile) == "function" then
                filemanagerutil.openFile(ui, path)
            else
                ReaderUI:showReader(path)
            end
        end)
    end

    local function current_reader(touch_menu)
        if is_library_launcher(touch_menu) then return nil end
        local ok_reader, ReaderUI = pcall(require, "apps/reader/readerui")
        return ok_reader and ReaderUI.instance or nil
    end

    local function current_reader_path(touch_menu)
        local reader = current_reader(touch_menu)
        return reader and reader.document and reader.document.file or nil
    end

    local function entry_available(entry, touch_menu)
        if entry_hidden_in_context(entry, touch_menu) then return false end
        if entry.type == "action" then
            return ActionFilter.has_registered_action(Dispatcher, entry.action)
        end
        if entry.type == "quick_setting" then
            local controls = State.quick_settings
            return controls and controls.has and controls.has(entry.quick_setting_id, "launcher")
        end
        if entry.type == "koreader_menu" then
            local menu = entry.koreader_menu
            return type(menu) == "table" and NativeMenu.exists(menu.id, "active")
        end
        if entry.type ~= "plugin" then return true end
        local plugin = entry.plugin
        return type(plugin) == "table" and PluginScan.exists(plugin.key, plugin.method)
    end

    local function entry_active(entry)
        if entry.type == "quick_setting" then
            local controls = State.quick_settings
            return controls and controls.isActive and controls.isActive(entry.quick_setting_id, "launcher")
        end
        if entry.type == "action" then
            return require("common/core/dispatch").isActionActive(entry.action, zen_plugin)
        end
        return false
    end

    local function entry_disabled(entry)
        if entry.type ~= "quick_setting" then return false end
        local controls = State.quick_settings
        return controls and controls.isDisabled and controls.isDisabled(entry.quick_setting_id, "launcher")
    end

    -- Launcher columns for the inset width: the 96dp target, or the user's count where a cell still fits.
    local function grid_columns(cfg, inner_w)
        local min_cell_w = Screen:scaleBySize(96)
        -- Round the column count up against the 96dp target: the floor dropped a fifth icon onto its own row
        -- while Controls fitted five across.
        local cols = math.max(2, math.ceil(inner_w / min_cell_w))
        -- Do not pack so hard that a cell ends up barely wider than the 64dp
        -- icon; on a narrow screen rounding up can otherwise overshoot.
        if cols > 2 and inner_w / cols < min_cell_w * 0.8 then
            cols = cols - 1
        end
        -- User override, capped so a 64dp circle plus gutter still fits a cell.
        if (cfg.columns or 0) >= 2 then
            cols = math.min(cfg.columns, math.max(2, math.floor(inner_w / Screen:scaleBySize(72))))
        end
        return cols
    end

    local function headed(row)
        return row._break_title or row._divider
    end

    -- Visible entries in rows of `cols`; a break starts a new row and may head it, but is never a cell.
    -- A headed break shows even with no buttons after it (first, last, or before another break).
    local function group_rows(visible, cols)
        local all_rows = {}
        local current_row
        for _i, entry in ipairs(visible) do
            if entry.type == "break" then
                if not (current_row and #current_row == 0 and not headed(current_row)) then
                    current_row = {}
                    all_rows[#all_rows + 1] = current_row
                end
                current_row._break_title = type(entry.label) == "string" and entry.label:match("%S")
                    and entry.label or nil
                current_row._divider = entry.divider == true or nil
            else
                if not current_row or #current_row >= cols then
                    current_row = {}
                    all_rows[#all_rows + 1] = current_row
                end
                current_row[#current_row + 1] = entry
            end
        end
        if current_row and #current_row == 0 and not headed(current_row) then
            all_rows[#all_rows] = nil
        end
        return all_rows
    end

    -- Height left for the launcher grid under the tab bar, above the footer and status row.
    local function launcher_panel_height(touch_menu, status_height)
        local screen_h = (touch_menu.screen_size and touch_menu.screen_size.h) or Screen:getHeight()
        local menu_height = touch_menu.height
            and math.min(touch_menu.height, screen_h)
            or screen_h
        local bar_h = touch_menu.bar and Panel.showsTabBar(touch_menu) and touch_menu.bar:getSize().h or 0
        local footer_h = (touch_menu.footer and touch_menu.footer:getSize().h) or 0
        local footer_margin_h = (touch_menu.footer_top_margin and touch_menu.footer_top_margin:getSize().h) or 0
        return math.max(1, menu_height - bar_h - footer_h - footer_margin_h - status_height)
    end

    local function create_content_panel(touch_menu, status_height)
        local entries, folder = current_entries(touch_menu)
        local cfg = Model.ensure(zen_plugin.config)
        local show_labels = cfg.show_labels ~= false
        local panel_width = touch_menu.item_width
        local pad = Screen:scaleBySize(8)   -- vertical gutter between rows
        -- Horizontal inset equal to the Controls panel's button row, so both tabs line up.
        local hpad = Screen:scaleBySize(10)
        local inner_w = panel_width - hpad * 2
        local cols = grid_columns(cfg, inner_w)
        local cell_h = Screen:scaleBySize(92)
        local row_gap = Screen:scaleBySize(8)
        local circle_size = Screen:scaleBySize(64)
        local icon_size = math.floor(circle_size * 0.5)
        local circle_border = Screen:scaleBySize(2)
        local label_size = Font.sizemap and Font.sizemap["xx_smallinfofont"] or 18
        local label_face = library_font.getFace(label_size)
        local title_gap = Screen:scaleBySize(4)
        local title_probe = TextWidget:new{
            text = "Ag", face = label_face, bold = true, padding = 0,
        }
        local title_h = title_probe:getSize().h
        title_probe:free()
        local label_side_padding = Screen:scaleBySize(ButtonLabelWidth.SIDE_PADDING)
        local rows = {}
        local row_counts = {}
        local row_widths = {}
        local row_heads = {}
        local layout_rows = {}
        local refs = { buttons = {}, layout_rows = layout_rows }
        local visible = {}

        if folder then
            visible[#visible + 1] = {
                id = "__back",
                label = _("Back"),
                icon = "chevron.left",
                _app_back = true,
            }
        end
        local plugin_ids = {}
        for _i, entry in ipairs(Model.enabled_entries(entries)) do
            if not entry_hidden_in_context(entry, touch_menu) then
                -- A plugin's button hides itself; the rest dim while they can't run.
                local id = PluginActions.isAction(entry.quick_setting_id) and entry.quick_setting_id
                if id then plugin_ids[#plugin_ids + 1] = id end
                if not id or entry_available(entry, touch_menu) then visible[#visible + 1] = entry end
            end
        end
        PluginActions.menuDrawn("launcher", touch_menu, plugin_ids)

        local all_rows = group_rows(visible, cols)

        -- Size every cell off the longest row (all pages), so short or forced-break rows share one pitch.
        local max_row_len = 0
        for _i, row in ipairs(all_rows) do
            if #row > max_row_len then max_row_len = #row end
        end
        local uniform_cell_w = ButtonLabelWidth.equalCellWidth(inner_w, max_row_len)

        -- Paginate so the grid never exceeds a normal menu's height and the footer up arrow stays on screen.
        local cell_total_h = cell_h + row_gap
        local panel_height = launcher_panel_height(touch_menu, status_height)
        local items_height = math.max(1, panel_height - pad * 2)
        local rows_per_page = math.max(1, math.floor(items_height / cell_total_h) - 1)
        local button_pages = {}
        local page_height = 0
        local function row_content_h(row)
            local header_h = headed(row) and title_h + (#row > 0 and title_gap or 0) or 0
            return header_h + (#row > 0 and cell_h or 0)
        end
        for _i, row in ipairs(all_rows) do
            local row_height = row_content_h(row) + (page_height > 0 and row_gap or 0)
            local page_rows = button_pages[#button_pages]
            if not page_rows or #page_rows >= rows_per_page
                    or page_height > 0 and page_height + row_height > items_height then
                page_rows = {}
                button_pages[#button_pages + 1] = page_rows
                page_height = 0
                row_height = row_content_h(row)
            end
            page_rows[#page_rows + 1] = row
            page_height = page_height + row_height
        end
        local button_page_num = #button_pages
        local page_plan = folder and PagePlan.build(math.max(1, button_page_num), {}, true)
            or PagePlan.build(button_page_num, cfg, is_library_launcher(touch_menu))
        local page_num = #page_plan
        local page = touch_menu._app_launcher_page or 1
        if page > page_num then page = page_num end
        if page < 1 then page = 1 end
        touch_menu._app_launcher_page = page
        refs.page = page
        refs.page_num = page_num
        refs.reset = function()
            if page == 1 and not touch_menu._app_launcher_folder_id then return false end
            touch_menu._app_launcher_page, touch_menu._app_launcher_folder_id = 1, nil
            return true
        end

        local function set_page_refs()
            refs.goto_page = function(nb)
                if page_num <= 1 then return false end
                if nb > page_num then nb = 1 elseif nb < 1 then nb = page_num end
                if nb == page then return false end
                touch_menu._app_launcher_page = nb
                touch_menu:updateItems(1)
                return true
            end
            touch_menu._zen_panel_refs = refs
        end

        local page_spec = page_plan[page] or { kind = "buttons", index = 1 }
        local is_switcher_page = page_spec.kind == "book_switcher"
        local button_page = page_spec.index or 1

        local page_rows = page_spec.kind == "buttons" and button_pages[button_page] or {}

        if is_switcher_page then
            local panel, switcher_refs = require("modules/interface/app_launcher/book_switcher_page").build{
                width = panel_width,
                height = panel_height,
                config = zen_plugin.config,
                launcher_config = cfg,
                exclude_path = current_reader_path(touch_menu),
                open_book = function(path, _cover, release_cover)
                    open_book_from_switcher(touch_menu, path, release_cover)
                end,
                remove_book = function(path)
                    cfg.book_switcher_hidden[path] = true
                    Model.save(cfg)
                    touch_menu:updateItems(1)
                end,
            }
            refs.buttons = switcher_refs.buttons
            refs.layout_rows = switcher_refs.layout_rows
            set_page_refs()
            return panel
        end

        if #visible == 0 then
            local button_w = math.min(inner_w, Screen:scaleBySize(190))
            local button_h = Screen:scaleBySize(46)
            local add_button = ZenActionButton:new{
                width = button_w,
                height = button_h,
                dimen = Geom:new{ w = button_w, h = button_h },
                text = _("Add buttons"),
                font_size = Font.sizemap and Font.sizemap["smallinfofont"] or 22,
                radius = Screen:scaleBySize(10),
                callback = function()
                    open_app_launcher_settings(touch_menu, true)
                end,
            }
            layout_rows[#layout_rows + 1] = { add_button }
            refs.buttons[#refs.buttons + 1] = {
                widget = add_button,
                callback = function()
                    add_button.callback()
                end,
            }
            set_page_refs()
            return VerticalGroup:new{
                align = "center",
                VerticalSpan:new{ width = Screen:scaleBySize(16) },
                TextWidget:new{
                    text = _("Launcher"),
                    face = library_font.getFace(Font.sizemap and Font.sizemap["smallinfofont"] or 22),
                },
                VerticalSpan:new{ width = Screen:scaleBySize(12) },
                CenterContainer:new{
                    dimen = Geom:new{ w = panel_width, h = button_h },
                    add_button,
                },
                VerticalSpan:new{ width = Screen:scaleBySize(20) },
            }
        end

        local panel = VerticalGroup:new{
            align = "left",
            VerticalSpan:new{ width = pad },
        }

        for _i, row_entries in ipairs(page_rows) do
            rows[#rows + 1] = HorizontalGroup:new{ align = "top" }
            row_counts[#rows] = 0
            row_widths[#rows] = uniform_cell_w
            row_heads[#rows] = headed(row_entries) and row_entries
            local layout_row = {}
            if #row_entries > 0 then layout_rows[#layout_rows + 1] = layout_row end
            for _j, entry in ipairs(row_entries) do
                row_counts[#rows] = row_counts[#rows] + 1
                local dim = not entry._app_back
                    and (not entry_available(entry, touch_menu) or entry_disabled(entry))
                local quick_setting_id = entry.quick_setting_id
                local plugin_def = PluginActions.def(quick_setting_id, "launcher")
                local controls = entry.type == "quick_setting"
                    and State.quick_settings or nil
                local cell = make_cell{
                    cell_w = row_widths[#rows] or uniform_cell_w,
                    cell_h = cell_h,
                    pad = pad,
                    icon_size = icon_size,
                    circle_size = circle_size,
                    circle_border = circle_border,
                    label_face = label_face,
                    label_side_padding = label_side_padding,
                    label = Model.display_label(entry),
                    show_label = show_labels,
                    icon = select(2, PluginActions.display(entry)) or (entry.type == "folder" and DEFAULT_FOLDER_ICON or DEFAULT_ENTRY_ICON),
                    dim = dim,
                    dimmed = controls and controls.isDimmed and controls.isDimmed(quick_setting_id, "launcher"),
                    active = not dim and entry_active(entry),
                    callback = not dim and function()
                        activate_entry(touch_menu, entry)
                    end or nil,
                }
                rows[#rows][#rows[#rows] + 1] = cell
                layout_row[#layout_row + 1] = cell
                refs.buttons[#refs.buttons + 1] = {
                    widget = cell,
                    callback = cell.callback and function()
                        cell.callback()
                    end or nil,
                    hold_callback = not dim and ((TILE_HOLDS[quick_setting_id] or plugin_def and plugin_def.hold_callback)
                        and controls and type(controls.hold) == "function"
                        and function()
                            return controls.hold(quick_setting_id, touch_menu, "launcher")
                        end
                        or entry.type == "plugin" and function()
                            return PluginScan.hold(entry.plugin, touch_menu)
                        end) or nil,
                }
            end
        end

        local function break_header(head)
            local title = head._break_title
            if not head._divider then
                return TextWidget:new{
                    text = title, face = label_face, bold = true, padding = 0,
                    max_width = inner_w, truncate_with_ellipsis = true,
                }
            end
            local LineWidget = require("ui/widget/linewidget")
            local function rule(w)
                return LineWidget:new{ dimen = Geom:new{ w = w, h = Screen:scaleBySize(1) } }
            end
            if not title then return rule(inner_w) end
            local util = require("util")
            local gap = Screen:scaleBySize(12)
            local text = require("ffi/utf8proc").uppercase_dumb(title)
            -- Tracking would break joined scripts and combining marks, so space Latin only.
            if not text:find("[\204-\255]") then
                text = table.concat(util.splitToChars(text), "\u{2009}")
            end
            local label = TextWidget:new{
                text = text, face = library_font.getFace(math.floor(label_size * 0.8)), padding = 0,
                max_width = inner_w - 2 * gap - Screen:scaleBySize(48), truncate_with_ellipsis = true,
            }
            local rule_w = math.floor((inner_w - label:getSize().w) / 2) - gap
            return HorizontalGroup:new{ align = "center",
                rule(rule_w), HorizontalSpan:new{ width = gap }, label, HorizontalSpan:new{ width = gap }, rule(rule_w) }
        end

        for _i, row in ipairs(rows) do
            local filled = (row_counts[_i] or 0) > 0
            if row_heads[_i] then
                panel[#panel + 1] = CenterContainer:new{
                    dimen = Geom:new{ w = panel_width, h = title_h },
                    break_header(row_heads[_i]),
                }
                if filled then panel[#panel + 1] = VerticalSpan:new{ width = title_gap } end
            end
            if filled then
                local used = row_counts[_i] * (row_widths[_i] or uniform_cell_w)
                -- Centre within the inset box, not the full panel: a full row begins and ends exactly hpad from the edges.
                local lead = hpad + math.max(0, math.floor((inner_w - used) / 2))
                local trail = math.max(0, panel_width - used - lead)
                table.insert(row, 1, HorizontalSpan:new{ width = lead })
                row[#row + 1] = HorizontalSpan:new{ width = trail }
                panel[#panel + 1] = row
            end
            if _i < #rows then
                panel[#panel + 1] = VerticalSpan:new{ width = row_gap }
            end
        end
        panel[#panel + 1] = VerticalSpan:new{ width = pad }
        set_page_refs()
        return panel
    end

    local function create_panel(touch_menu)
        local buildStatusRow = SharedState.get(zen_plugin, "buildStatusRow")
        local function build_status_row()
            return type(buildStatusRow) == "function" and buildStatusRow(touch_menu.item_width, {
                padding = Screen:scaleBySize(6),
                font_name = "x_smallinfofont",
            })
        end
        local status_row = build_status_row()
        local top_padding = Screen:scaleBySize(8)
        local content = create_content_panel(touch_menu,
            status_row and top_padding + status_row:getSize().h or 0)
        if not status_row then return content end
        local panel = VerticalGroup:new{
            align = "left",
            VerticalSpan:new{ width = top_padding },
            status_row,
            content,
        }
        touch_menu._zen_panel_refs.status_row = { parent = panel, index = 2, build = build_status_row }
        return panel
    end

    State.build_app_launcher_preview = function(item_width)
        return create_panel{
            item_width = item_width,
            closeMenu = function() end,
            updateItems = function() end,
        }
    end

    local function make_app_launcher_tab(library_context)
        return {
            id = "app_launcher",
            icon = "app_launcher",
            remember = true,
            panel = create_panel,
            _zen_app_launcher_library = library_context == true,
        }
    end

    local function find_tab(tab_table, id)
        for i, tab in ipairs(tab_table or {}) do
            if tab.id == id then return i end
        end
    end

    State.open_app_launcher = function(touch_menu)
        if not (touch_menu and type(touch_menu.item_table) == "table"
                and type(touch_menu.updateItems) == "function") then
            return false
        end
        if touch_menu.item_table.id ~= "app_launcher" then
            touch_menu.item_table_stack = touch_menu.item_table_stack or {}
            table.insert(touch_menu.item_table_stack, touch_menu.item_table)
            local index = find_tab(touch_menu.tab_item_table, "app_launcher")
            touch_menu.item_table = index and touch_menu.tab_item_table[index]
                or make_app_launcher_tab(current_reader(touch_menu) == nil)
        end
        touch_menu.parent_id = nil
        touch_menu._app_launcher_folder_id = nil
        touch_menu._app_launcher_page = 1
        touch_menu:updateItems(1)
        return true
    end

    local function sync_tab(menu_self, library_context)
        if type(menu_self.tab_item_table) ~= "table" then return end
        local existing = find_tab(menu_self.tab_item_table, "app_launcher")
        if not is_tab_enabled() then
            if existing then
                table.remove(menu_self.tab_item_table, existing)
            end
            return
        end
        if existing then
            menu_self.tab_item_table[existing]._zen_app_launcher_library = library_context == true
            return
        end
        local zen_pos = find_tab(menu_self.tab_item_table, "zen_ui")
        local qs_pos = find_tab(menu_self.tab_item_table, "quicksettings")
        local insert_pos = qs_pos and (qs_pos + 1) or zen_pos or 1
        if find_tab(menu_self.tab_item_table, "zen_library_home") == 1 and (qs_pos or zen_pos) then
            insert_pos = qs_pos or (#menu_self.tab_item_table + 1)
        end
        table.insert(menu_self.tab_item_table,
            insert_pos,
            make_app_launcher_tab(library_context))
    end

    local function patch_menu_class(menu_class, library_context)
        if not menu_class or menu_class.__zen_app_launcher_tab_patched then return end
        menu_class.__zen_app_launcher_tab_patched = true
        local orig_sut = menu_class.setUpdateItemTable
        menu_class.setUpdateItemTable = function(self)
            orig_sut(self)
            sync_tab(self, library_context)
        end
        local orig_onShowMenu = menu_class.onShowMenu
        if type(orig_onShowMenu) == "function" then
            menu_class.onShowMenu = function(self, ...)
                sync_tab(self, library_context)
                return orig_onShowMenu(self, ...)
            end
        end
    end

    local ok_fm, FileManagerMenu = pcall(require, "apps/filemanager/filemanagermenu")
    if ok_fm then patch_menu_class(FileManagerMenu, true) end
    require("common/core/on_require").whenLoaded("apps/reader/readerui", function()
        patch_menu_class(require("apps/reader/modules/readermenu"), false)
    end)

    local TouchMenu = require("ui/widget/touchmenu")
    if not TouchMenu.__zen_app_launcher_page_patched then
        TouchMenu.__zen_app_launcher_page_patched = true
        local orig_init = TouchMenu.init
        TouchMenu.init = function(self, ...)
            self._app_launcher_page = 1
            return orig_init(self, ...)
        end
    end
    if not TouchMenu.__zen_app_launcher_back_patched then
        TouchMenu.__zen_app_launcher_back_patched = true
        local function reset_folder(self, refresh)
            if not self._app_launcher_folder_id then return false end
            self._app_launcher_folder_id = nil
            self._app_launcher_page = 1
            if refresh and self.updateItems then
                self:updateItems(1)
            end
            return true
        end

        local function leave_folder(self)
            if self.item_table and self.item_table.id == "app_launcher" then
                return reset_folder(self, true)
            end
            return false
        end

        local orig_switchMenuTab = TouchMenu.switchMenuTab
        TouchMenu.switchMenuTab = function(self, tab_num, ...)
            local current_is_launcher = self.item_table and self.item_table.id == "app_launcher"
            local next_tab = type(self.tab_item_table) == "table" and self.tab_item_table[tab_num] or nil
            if current_is_launcher and (not next_tab or next_tab.id ~= "app_launcher") then
                reset_folder(self, false)
                self._app_launcher_page = 1
            end
            return orig_switchMenuTab(self, tab_num, ...)
        end

        local orig_onCloseWidget = TouchMenu.onCloseWidget
        TouchMenu.onCloseWidget = function(self, ...)
            reset_folder(self, false)
            self._app_launcher_page = 1
            if orig_onCloseWidget then
                return orig_onCloseWidget(self, ...)
            end
        end

        local orig_onClose = TouchMenu.onClose
        TouchMenu.onClose = function(self, ...)
            if self.item_table and self.item_table.id == "app_launcher" then
                reset_folder(self, false)
                self._app_launcher_page = 1
            end
            if orig_onClose then
                return orig_onClose(self, ...)
            end
            return false
        end

        local orig_onBack = TouchMenu.onBack
        TouchMenu.onBack = function(self, ...)
            if leave_folder(self) then
                return true
            end
            return orig_onBack(self, ...)
        end

        local orig_onFocusMove = TouchMenu.onFocusMove
        TouchMenu.onFocusMove = function(self, args)
            local dx = type(args) == "table" and args[1] or 0
            if dx < 0 and self.selected and self.selected.x == 1 and leave_folder(self) then
                return true
            end
            return orig_onFocusMove(self, args)
        end
    end
end

return { apply = apply_app_launcher }
