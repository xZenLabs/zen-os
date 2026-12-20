-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Long-press menu of an authors or series group.
return function(ctx)
    local BD = require("ui/bidi")
    local Blitbuffer = require("ffi/blitbuffer")
    local CenterContainer = require("ui/widget/container/centercontainer")
    local Cover = require("common/books/cover_utils")
    local Device = require("device")
    local FileChooser = require("ui/widget/filechooser")
    local FrameContainer = require("ui/widget/container/framecontainer")
    local Geom = require("ui/geometry")
    local HorizontalGroup = require("ui/widget/horizontalgroup")
    local HorizontalSpan = require("ui/widget/horizontalspan")
    local LeftContainer = require("ui/widget/container/leftcontainer")
    local TextWidget = require("ui/widget/textwidget")
    local UIManager = require("ui/uimanager")
    local VerticalGroup = require("ui/widget/verticalgroup")
    local VerticalSpan = require("ui/widget/verticalspan")
    local _ = require("gettext")
    local icons = require("common/ui/icons/inline_icon_map")
    local library_font = require("common/ui/fonts/library_font")
    local submenu_arrow = icons.arrow_right
    local zen_plugin, file_manager, self_fc, item = ctx.zen_plugin, ctx.file_manager, ctx.self_fc, ctx.item
    local archive_context_row = ctx.archive_context_row
    local apply_button_group_font = ctx.apply_button_group_font
    local new_context_menu_dialog = ctx.new_context_menu_dialog

    local group_files = item._zen_group_files
    local group_name  = item._zen_group_name or ""
    local sort_cb     = item._zen_sort_cb
    local display_cb  = item._zen_display_cb
    local Screen   = Device.screen
    local SizeR    = require("ui/size")
    local border   = Cover.BORDER_SIZE
    local gap      = Screen:scaleBySize(8)
    local dlg_w    = math.floor(math.min(Screen:getWidth(), Screen:getHeight()) * 0.9)
    local avail_w  = dlg_w - 2 * (SizeR.border.window + SizeR.padding.button)
                            - 2 * (SizeR.padding.default + SizeR.margin.default)

    -- Calculate cover dimensions respecting uniform_cover_ratio
    local ratio = Cover.getRatio()
    local cover_max_h = Screen:scaleBySize(140)
    local cover_max_w = math.floor(cover_max_h * ratio)

    -- Build fake chooser for group files
    local fake_chooser = {
        genItemTableFromPath = function()
            local entries = {}
            for _i, fpath in ipairs(group_files) do
                table.insert(entries, { path = fpath, is_file = true })
            end
            return entries
        end
    }

    -- Use unified makeCover for folder (gallery mode)
    local cover_widget = Cover.makeCover(group_name, fake_chooser, {
        is_folder = true,
        max_w = cover_max_w,
        max_h = cover_max_h,
        folder_name = group_name,
    })

    local framed_gallery = cover_widget or FrameContainer:new{
        padding    = 0,
        bordersize = border,
        width      = cover_max_w + 2 * border,
        height     = cover_max_h + 2 * border,
        background = Blitbuffer.COLOR_LIGHT_GRAY,
        CenterContainer:new{
            dimen = Geom:new{ w = cover_max_w, h = cover_max_h },
            VerticalSpan:new{ width = 1 },
        },
    }

    -- Apply rounded corners
    local plug = zen_plugin
    if plug and type(plug.config) == "table"
        and type(plug.config.features) == "table"
        and plug.config.features.browser_cover_rounded_corners == true then
        local r = Screen:scaleBySize(6)
        local r_inner = r - border
        local orig_pt = framed_gallery.paintTo
        framed_gallery.paintTo = function(frame_self, bb, x, y)
            orig_pt(frame_self, bb, x, y)
            if not (frame_self.dimen and frame_self.dimen.x) then return end
            local tx, ty = frame_self.dimen.x, frame_self.dimen.y
            local tw, th = frame_self.dimen.w, frame_self.dimen.h
            local wh = Blitbuffer.COLOR_WHITE
            local blk = Blitbuffer.COLOR_BLACK
            for j = 0, r - 1 do
                local inner = math.sqrt(r * r - (r - j) * (r - j))
                local cut = math.ceil(r - inner)
                if cut > 0 then
                    bb:paintRect(tx, ty + j, cut, 1, wh)
                    bb:paintRect(tx + tw - cut, ty + j, cut, 1, wh)
                    bb:paintRect(tx, ty + th - 1 - j, cut, 1, wh)
                    bb:paintRect(tx + tw - cut, ty + th - 1 - j, cut, 1, wh)
                end
            end
            for j = 0, r - 1 do
                for c = 0, r - 1 do
                    local dx, dy = r - c - 0.5, r - j - 0.5
                    local dist = math.sqrt(dx * dx + dy * dy)
                    if dist >= r_inner and dist <= r then
                        bb:paintRect(tx + c, ty + j, 1, 1, blk)
                        bb:paintRect(tx + tw - 1 - c, ty + j, 1, 1, blk)
                        bb:paintRect(tx + c, ty + th - 1 - j, 1, 1, blk)
                        bb:paintRect(tx + tw - 1 - c, ty + th - 1 - j, 1, 1, blk)
                    end
                end
            end
        end
    end

    local framed_h = cover_max_h + 2 * border
    local text_col_w = math.max(avail_w - cover_max_w - 2 * border - gap, Screen:scaleBySize(60))
    local n_files = #group_files
    local subtitle = item._zen_group_subtitle
        or (n_files == 1 and _("1 book") or (tostring(n_files) .. " " .. _("books")))
    local vstack = VerticalGroup:new{ align = "left" }
    table.insert(vstack, TextWidget:new{
        text = BD.auto(group_name),
        face = library_font.getScaledFace(20),
        bold = true,
        max_width = text_col_w,
    })
    table.insert(vstack, VerticalSpan:new{ width = Screen:scaleBySize(2) })
    table.insert(vstack, TextWidget:new{
        text = subtitle,
        face = library_font.getScaledFace(17),
        max_width = text_col_w,
    })

    local header_widget = LeftContainer:new{
        dimen = Geom:new{ w = avail_w, h = math.max(framed_h, vstack:getSize().h) },
        HorizontalGroup:new{
            align = "center",
            framed_gallery,
            HorizontalSpan:new{ width = gap },
            vstack,
        },
    }

    local buttons = {}
    if item._zen_prepend_buttons then
        for _i, row in ipairs(item._zen_prepend_buttons) do
            table.insert(buttons, row)
        end
    end
    if display_cb then
        table.insert(buttons, {{
            text = icons.display .. "  " .. _("Display") .. "  " .. submenu_arrow,
            align = "left",
            callback = function()
                UIManager:close(self_fc.file_dialog)
                display_cb()
            end,
        }})
    end
    if sort_cb then
        table.insert(buttons, {{
            text = icons.sort .. "  " .. _("Sort") .. "  " .. submenu_arrow,
            align = "left",
            callback = function()
                UIManager:close(self_fc.file_dialog)
                sort_cb()
            end,
        }})
    end

    local function showGroupFilterDialog()
        local cur_st = FileChooser.show_filter and FileChooser.show_filter.status
        local is_all = cur_st == nil
        local filter_dialog
        local function setGlobalFilter(new_status)
            if not FileChooser.show_filter then FileChooser.show_filter = {} end
            FileChooser.show_filter.status = new_status
            local gs = rawget(_G, "G_reader_settings")
            if gs then
                gs:saveSetting("show_filter", FileChooser.show_filter)
                pcall(gs.flush, gs)
            end
            self_fc:refreshPath()
            if item._zen_filter_refresh_cb then item._zen_filter_refresh_cb() end
        end
        local STATUS_OPTS = {
            { key = "new", icon = icons.status, label = _("Unread") },
            { key = "reading", icon = icons.reading, label = _("Reading") },
            { key = "tbr", icon = icons.tbr, label = _("To Be Read") },
            { key = "abandoned", icon = icons.on_hold, label = _("On hold") },
            { key = "complete", icon = icons.finished, label = _("Finished") },
        }
        local fbts = {}
        table.insert(fbts, {{
            text = _("All") .. (is_all and "  " .. icons.check or ""),
            align = "left",
            enabled = not is_all,
            callback = function()
                UIManager:close(filter_dialog)
                setGlobalFilter(nil)
            end,
        }})
        for _i, st in ipairs(STATUS_OPTS) do
            local is_active = cur_st and cur_st[st.key] == true
            table.insert(fbts, {{
                text = st.icon .. "  " .. st.label
                    .. (is_active and "  " .. icons.check or ""),
                align = "left",
                callback = function()
                    UIManager:close(filter_dialog)
                    local new_st = {}
                    if cur_st then
                        for _k, v in pairs(cur_st) do new_st[_k] = v end
                    end
                    if new_st[st.key] then new_st[st.key] = nil
                    else new_st[st.key] = true end
                    local n = 0
                    for _k, v in pairs(new_st) do if v then n = n + 1 end end
                    if n == 0 or n == #STATUS_OPTS then setGlobalFilter(nil)
                    else setGlobalFilter(new_st) end
                    UIManager:nextTick(showGroupFilterDialog)
                end,
            }})
        end
        filter_dialog = new_context_menu_dialog{
            title = _("Filter by status"),
            title_align = "center",
            buttons = apply_button_group_font(fbts),
        }
        UIManager:show(filter_dialog)
    end

    if item._zen_is_folder_view then
        local n_gf = 0
        if FileChooser.show_filter and FileChooser.show_filter.status then
            for _k, v in pairs(FileChooser.show_filter.status) do
                if v then n_gf = n_gf + 1 end
            end
        end
        table.insert(buttons, {{
            text = icons.filter .. "  " .. _("Filter")
                .. (n_gf > 0 and " (" .. n_gf .. ")" or "")
                .. "  " .. submenu_arrow,
            align = "left",
            callback = function()
                UIManager:close(self_fc.file_dialog)
                UIManager:nextTick(showGroupFilterDialog)
            end,
        }})
    end

    local archive_row = archive_context_row(
        file_manager, item.path, item.is_file)
    if archive_row then table.insert(buttons, archive_row) end

    if item._zen_extra_buttons then
        for _i, row in ipairs(item._zen_extra_buttons) do
            table.insert(buttons, row)
        end
    end

    self_fc.file_dialog = new_context_menu_dialog{
        buttons = apply_button_group_font(buttons),
        _added_widgets = { header_widget },
        _zen_cover_widget = framed_gallery,
    }
    UIManager:show(self_fc.file_dialog)
    return true
end
