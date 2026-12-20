-- The File Manager title row (back chevron, items, folder title) and its repaint.
return function(ctx)
    local Device = require("device")
    local Geom = require("ui/geometry")
    local HorizontalGroup = require("ui/widget/horizontalgroup")
    local HorizontalSpan = require("ui/widget/horizontalspan")
    local LeftContainer = require("ui/widget/container/leftcontainer")
    local OverlapGroup = require("ui/widget/overlapgroup")
    local RightContainer = require("ui/widget/container/rightcontainer")
    local UIManager = require("ui/uimanager")
    local Screen = Device.screen
    local Blitbuffer = require("ffi/blitbuffer")
    local LineWidget = require("ui/widget/linewidget")
    local Size = require("ui/size")
    local VerticalGroup = require("ui/widget/verticalgroup")
    local paths = require("common/core/paths")
    local Background = require("common/ui/background")
    local zen_plugin, config, h_padding = ctx.plugin, ctx.config, ctx.h_padding
    local isUIMagnified, fitTextWidget, _buildGroup = ctx.isUIMagnified, ctx.fitTextWidget, ctx.buildGroup

    -- KOReader's Button flattens its icon onto an opaque white tile (alpha=false); keep alpha and drop the white
    -- fill so a library background shows through. Each visible row, nested views too, needs its own callback.
    local function makeBackButton(icon_size, callback)
        local Button = require("ui/widget/button")
        local back_widget = Button:new{
            icon        = "chevron.left",
            icon_width  = icon_size,
            icon_height = icon_size,
            bordersize  = 0,
            padding     = 0,
            callback    = callback or function() end,
        }
        local lw = back_widget.label_widget
        if lw then
            lw.alpha = true
            lw:free()  -- drop the flattened (white-baked) bb so it re-renders with alpha
        end
        if back_widget.frame then
            back_widget.frame.background = nil
        end
        return back_widget
    end

    local function normalizeDirPath(path)
        if type(path) ~= "string" or path == "" then return nil end
        path = paths.normPath(path)
        if path ~= "/" then path = path:gsub("/+$", "") end
        return path ~= "" and path or "/"
    end

    local function clearRestoredItemFocus(file_chooser)
        local features = zen_plugin.config and zen_plugin.config.features
        if type(features) ~= "table" or features.browser_hide_underline ~= true then return end

        file_chooser.itemnumber = nil
        file_chooser.prev_itemnumber = nil
        local selected = file_chooser.selected
        local row = selected and file_chooser.layout and file_chooser.layout[selected.y]
        local item = row and row[selected.x]
        if item and type(item.onUnfocus) == "function" then
            item:onUnfocus()
        end
    end

    -- right_widget replaces the right items (Home's Done while editing).
    local function createStatusRow(path, file_manager, nav_title, right_widget)
        local CenterContainer = require("ui/widget/container/centercontainer")

        -- Detect whether we are inside a subfolder of, or at, the home directory
        local in_subfolder = false
        local folder_name = nil
        local home_dir = paths.getHomeDir()
        local norm_path = normalizeDirPath(path)
        if home_dir and path then
            if norm_path ~= home_dir and norm_path:sub(1, #home_dir + 1) == home_dir .. "/" then
                in_subfolder = true
                folder_name = path:match("([^/]+)/?$") or path
            end
        end

        -- Virtual series folders keep file_chooser.path at the parent dir, so the
        -- subfolder check above misses them. Treat being in a series view as a
        -- subfolder so the back chevron always shows and can exit the group.
        local item_table = file_manager and file_manager.file_chooser
            and file_manager.file_chooser.item_table
        local in_series_view = item_table and item_table.is_in_series_view == true
        if in_series_view then
            in_subfolder = true
        end

        local home_locked = paths.isHomeLocked()
        local features = zen_plugin.config.features
        local navbar = zen_plugin.config.navbar
        local folder_root = type(navbar) == "table"
            and normalizeDirPath(navbar.folder_path) or nil
        local at_folder_tab_root = type(features) == "table" and features.navbar == true
            and type(navbar) == "table"
            and type(navbar.show_tabs) == "table"
            and navbar.show_tabs.folder == true
            and folder_root ~= nil and folder_root ~= ""
            and norm_path == folder_root
            and not in_series_view
        local current_chooser = file_manager and file_manager.file_chooser
        local at_direct_archive_root = current_chooser
            and norm_path == current_chooser._zen_direct_archive_root
            and not in_series_view

        -- Direct folder tabs are roots; normal File Browser traversal can navigate upward.
        -- path must be non-nil — callers like collections pass nil for non-filesystem views.
        local show_back = path ~= nil and not at_folder_tab_root and not at_direct_archive_root
            and (in_subfolder or not home_locked)

        -- Back chevron is always pinned to the far-left when navigation is available
        local back_widget = nil
        local back_callback = nil
        local icon_size = Screen:scaleBySize(isUIMagnified() and 35 or 28)  -- 28 * 1.25 = 35
        if show_back then
            local ffiUtil = require("ffi/util")
            back_callback = function()
                local file_chooser = file_manager and file_manager.file_chooser
                if file_chooser and file_chooser.onFolderUp then
                    UIManager:scheduleIn(0.1, function()
                        if file_manager.file_chooser then
                            local active_chooser = file_manager.file_chooser
                            active_chooser:onFolderUp()
                            clearRestoredItemFocus(active_chooser)
                        end
                    end)
                    return
                end

                local parent = ffiUtil.dirname(path)
                if file_chooser and parent then
                    -- Defer the path change to avoid button dimen crash during feedback highlight
                    UIManager:scheduleIn(0.1, function()
                        if file_manager.file_chooser then
                            file_manager.file_chooser:changeToPath(parent)
                        end
                    end)
                end
            end
            back_widget = makeBackButton(icon_size, back_callback)
        end

        local left_content, left_items, left_values = _buildGroup(config.left_order or {})
        local right_content, right_items, right_values
        if right_widget then
            right_content = right_widget
        else
            right_content, right_items, right_values = _buildGroup(config.right_order or {})
        end

        -- Row height = max of all present widgets
        local row_height = Screen:scaleBySize(18)
        local function updateRowHeight(w)
            if w then
                local sz = w:getSize()
                if sz and sz.h > row_height then row_height = sz.h end
            end
        end
        updateRowHeight(back_widget)
        updateRowHeight(left_content)
        updateRowHeight(right_content)

        local screen_w    = Screen:getWidth()
        local inner_w     = screen_w - h_padding * 2
        local chevron_gap = Screen:scaleBySize(6)

        -- Left zone: h_padding + [chevron] + [gap] + [left_content]
        local left_group = HorizontalGroup:new{}
        table.insert(left_group, HorizontalSpan:new{ width = h_padding })
        if back_widget then
            table.insert(left_group, back_widget)
            if left_content then
                table.insert(left_group, HorizontalSpan:new{ width = chevron_gap })
            end
        end
        if left_content then
            table.insert(left_group, left_content)
        end

        -- Right zone width: right_content + h_padding
        local right_w = h_padding
            + (right_content and right_content:getSize().w or 0)

        -- Centered text can extend (screen_w/2 - side_w) each way: take the tighter side, doubled.
        local left_w = left_group:getSize().w
        local half_avail = math.floor(screen_w / 2) - math.max(left_w, right_w)
        local center_max_w = math.max(1, half_avail * 2)

        -- Center: nav_title override > folder name when in subfolder > configured center items
        local center_content, center_items, center_values
        if nav_title then
            center_content = fitTextWidget(nav_title, center_max_w)
        elseif in_subfolder and folder_name then
            center_content = fitTextWidget(folder_name, center_max_w)
        else
            center_content, center_items, center_values = _buildGroup(config.center_order or {})
        end

        updateRowHeight(center_content)

        local row = OverlapGroup:new{
            dimen = Geom:new{ w = screen_w, h = row_height },
            LeftContainer:new{
                dimen = Geom:new{ w = screen_w, h = row_height },
                left_group,
            },
        }

        if center_content then
            table.insert(row, CenterContainer:new{
                dimen = Geom:new{ w = screen_w, h = row_height },
                center_content,
            })
        end

        if right_content then
            table.insert(row, RightContainer:new{
                dimen = Geom:new{ w = screen_w, h = row_height },
                HorizontalGroup:new{
                    right_content,
                    HorizontalSpan:new{ width = h_padding },
                },
            })
        end

        local item_regions, item_values = {}, {}
        local function add_items(prefix, items, values, offset)
            for key, region in pairs(items or {}) do
                item_regions[prefix .. key] = Geom:new{
                    x = offset + region.x, y = 0, w = region.w, h = row_height,
                }
            end
            for key, value in pairs(values or {}) do item_values[prefix .. key] = value end
        end
        add_items("left:", left_items, left_values,
            left_w - (left_content and left_content:getSize().w or 0))
        if center_content then
            add_items("center:", center_items, center_values,
                math.floor((screen_w - center_content:getSize().w) / 2))
            if nav_title or folder_name then
                item_regions["center:title"] = Geom:new{
                    x = math.floor((screen_w - center_content:getSize().w) / 2),
                    y = 0, w = center_content:getSize().w, h = row_height,
                }
                item_values["center:title"] = (nav_title or folder_name)
                    .. "\0" .. center_max_w
            end
        end
        add_items("right:", right_items, right_values,
            screen_w - h_padding - (right_content and right_content:getSize().w or 0))
        row._zen_status_item_regions = item_regions
        row._zen_status_item_values = item_values

        -- Invisible overlay extending the back button's tap area below the status bar.
        if show_back and back_callback then
            local InputContainer = require("ui/widget/container/inputcontainer")
            local GestureRange = require("ui/gesturerange")
            local hitbox_extra = Screen:scaleBySize(30)
            local hitbox_w = Screen:scaleBySize(60)
            local hb_dimen = Geom:new{ w = hitbox_w, h = row_height + hitbox_extra }
            local back_hitbox = InputContainer:new{
                dimen = hb_dimen,
                ges_events = {
                    TapBack = { GestureRange:new{ ges = "tap", range = hb_dimen } },
                },
            }
            function back_hitbox:onTapBack() return back_widget:onTapSelectButton() end
            table.insert(row, back_hitbox)
            -- Store zone so FileManager.handleEvent can intercept taps from below the title bar.
            if file_manager then
                file_manager._zen_back_tap_zone = {
                    w = hitbox_w, h = row_height + hitbox_extra,
                    callback = function() return back_widget:onTapSelectButton() end,
                }
            end
        else
            if file_manager then file_manager._zen_back_tap_zone = nil end
        end

        if not config.show_bottom_border then
            return row
        end

        local border = LineWidget:new{
            dimen = Geom:new{ w = inner_w, h = Size.line.medium },
            background = Blitbuffer.COLOR_LIGHT_GRAY,
        }

        local vg = VerticalGroup:new{ align = "center", row }
        table.insert(vg, CenterContainer:new{
            dimen = Geom:new{ w = screen_w, h = Size.line.medium },
            border,
        })
        vg._zen_status_item_regions = item_regions
        vg._zen_status_item_values = item_values
        return vg
    end

    local function topmost_non_toast_widget()
        local stack = UIManager._window_stack
        if type(stack) ~= "table" then return end
        for index = #stack, 1, -1 do
            local widget = stack[index] and stack[index].widget
            if widget and not widget.toast then return widget end
        end
    end

    -- createStatusRow with a back button that always shows and calls back_callback: collections use it to go
    -- back to the list instead of up the filesystem.
    local function createStatusRowCustomBack(back_callback, title)
        local CenterContainer = require("ui/widget/container/centercontainer")
        local icon_size = Screen:scaleBySize(isUIMagnified() and 35 or 28)
        local back_widget = makeBackButton(icon_size, back_callback)
        local left_content   = _buildGroup(config.left_order   or {})
        local right_content  = _buildGroup(config.right_order  or {})

        local row_height = Screen:scaleBySize(18)
        local function updateRowHeight(w)
            if w then
                local sz = w:getSize()
                if sz and sz.h > row_height then row_height = sz.h end
            end
        end
        updateRowHeight(back_widget)
        updateRowHeight(left_content)
        updateRowHeight(right_content)

        local chevron_gap = Screen:scaleBySize(6)
        local screen_w    = Screen:getWidth()
        local inner_w     = screen_w - h_padding * 2

        -- Build left_group first so we can measure it for center_max_w.
        local left_group  = HorizontalGroup:new{}
        table.insert(left_group, HorizontalSpan:new{ width = h_padding })
        table.insert(left_group, back_widget)
        if left_content then
            table.insert(left_group, HorizontalSpan:new{ width = chevron_gap })
            table.insert(left_group, left_content)
        end

        local left_w  = left_group:getSize().w
        local right_w = h_padding + (right_content and right_content:getSize().w or 0)
        local half_avail = math.floor(screen_w / 2) - math.max(left_w, right_w)
        local center_max_w = math.max(1, half_avail * 2)

        local center_content
        if title then
            center_content = fitTextWidget(title, center_max_w)
        else
            center_content = _buildGroup(config.center_order or {})
        end
        updateRowHeight(center_content)

        local row = OverlapGroup:new{
            dimen = Geom:new{ w = screen_w, h = row_height },
            LeftContainer:new{
                dimen = Geom:new{ w = screen_w, h = row_height },
                left_group,
            },
        }
        if center_content then
            table.insert(row, CenterContainer:new{
                dimen = Geom:new{ w = screen_w, h = row_height },
                center_content,
            })
        end
        if right_content then
            table.insert(row, RightContainer:new{
                dimen = Geom:new{ w = screen_w, h = row_height },
                HorizontalGroup:new{
                    right_content,
                    HorizontalSpan:new{ width = h_padding },
                },
            })
        end

        -- Invisible overlay extending the back button's tap area below the status bar.
        if back_callback then
            local InputContainer = require("ui/widget/container/inputcontainer")
            local GestureRange = require("ui/gesturerange")
            local hitbox_extra = Screen:scaleBySize(30)
            local hitbox_w = Screen:scaleBySize(60)
            local hb_dimen = Geom:new{ w = hitbox_w, h = row_height + hitbox_extra }
            local back_hitbox = InputContainer:new{
                dimen = hb_dimen,
                ges_events = {
                    TapBack = { GestureRange:new{ ges = "tap", range = hb_dimen } },
                },
            }
            function back_hitbox:onTapBack() return back_widget:onTapSelectButton() end
            table.insert(row, back_hitbox)
        end

        if not config.show_bottom_border then
            return row, back_widget
        end
        local border = LineWidget:new{
            dimen      = Geom:new{ w = inner_w, h = Size.line.medium },
            background = Blitbuffer.COLOR_LIGHT_GRAY,
        }
        local vg = VerticalGroup:new{ align = "center", row }
        table.insert(vg, CenterContainer:new{
            dimen = Geom:new{ w = screen_w, h = Size.line.medium },
            border,
        })
        return vg, back_widget
    end

    -- Clears the regions, repaints the tree, then flushes: VerticalGroup/OverlapGroup don't clear their
    -- background, and marking the parent menu dirty freezes dithered widgets.
    local function repaintTitleBar(tb, regions, status_row)
        if not tb or not tb.dimen then return end
        regions = regions or { tb.dimen }
        local bb = Screen.bb
        if bb then
            local bg_path = Background.library_path(zen_plugin)
            for _i, region in ipairs(regions) do
                if bg_path == "" or not Background.paintScreenRegion(bb,
                        region.x, region.y, region.x, region.y,
                        region.w, region.h, bg_path) then
                    bb:paintRect(region.x, region.y, region.w, region.h, Blitbuffer.COLOR_WHITE)
                end
            end
        end
        if status_row then
            UIManager:widgetRepaint(status_row, tb.dimen.x,
                tb.dimen.y + tb.title_group[1]:getSize().h)
        else
            UIManager:widgetRepaint(tb, tb.dimen.x, tb.dimen.y)
        end
        -- CoverBrowser pages paint dithered; a plain "ui" refresh here renders a brighter box, so honor the top
        -- widget's dithering hint.
        local top_widget = topmost_non_toast_widget()
        local refresh_dither = top_widget and top_widget.dithered or nil
        for _i, region in ipairs(regions) do
            UIManager:setDirty(nil, "ui", region, refresh_dither)
        end
    end

    ctx.createStatusRow, ctx.createStatusRowCustomBack = createStatusRow, createStatusRowCustomBack
    ctx.topmost_non_toast_widget, ctx.repaintTitleBar = topmost_non_toast_widget, repaintTitleBar
end
