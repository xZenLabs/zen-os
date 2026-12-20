-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

local Background = require("common/ui/background")
local MarkdownText = require("common/ui/markdown_text")
local Scale = require("common/ui/scale")
local WidgetResources = require("common/ui/widget_resources")
local Store = require("modules/library/home/notes_store")
local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local CheckMark = require("ui/widget/checkmark")
local FrameContainer = require("ui/widget/container/framecontainer")
local InputContainer = require("ui/widget/container/inputcontainer")
local TextBoxWidget = require("ui/widget/textboxwidget")
local TextWidget = require("ui/widget/textwidget")
local _ = require("gettext")

local MIN_FONT_SIZE = 8
local MAX_FONT_SIZE = 32
local DEFAULT_FONT_SIZE = 14
local DEFAULT_MAX_FONT_SIZE = 18

local function clamp_size(value, default)
    return math.max(MIN_FONT_SIZE, math.min(MAX_FONT_SIZE, math.floor(tonumber(value) or default)))
end

local function defaults(mcfg)
    mcfg.automatic_font_size = mcfg.automatic_font_size ~= false
    -- Sizes are stored only once set, so Reset font sizes finds nothing on a fresh install.
    mcfg.font_size = mcfg.font_size ~= nil and clamp_size(mcfg.font_size, DEFAULT_FONT_SIZE) or nil
    mcfg.max_font_size = mcfg.max_font_size ~= nil and clamp_size(mcfg.max_font_size, DEFAULT_MAX_FONT_SIZE) or nil
    mcfg.show_title = mcfg.show_title == true
    mcfg.title = type(mcfg.title) == "string" and mcfg.title or ""
end

local function title_text(mcfg)
    return mcfg.title ~= "" and mcfg.title or _("Notes")
end

-- One row per file line, so a cut never lands on a hard newline (KOReader draws no ellipsis there).
-- Task rows keep their file line number for toggling. Blank lines at either end are dropped.
local function parse(raw)
    local rows, n = {}, 0
    for line in (raw .. "\n"):gmatch("([^\n]*)\n") do
        n = n + 1
        line = line:gsub("\r$", "")
        local checked, text = Store.parseTask(line)
        rows[#rows + 1] = checked == nil and { text = line }
            or { line = n, raw = line, checked = checked, text = text }
    end
    local function blank(block) return block and not block.line and block.text:match("^%s*$") end
    while blank(rows[#rows]) do rows[#rows] = nil end
    while blank(rows[1]) do table.remove(rows, 1) end
    return rows
end

-- One row: a text box, behind a tick box for tasks. ellipsis marks rows cut after this one.
local function new_row(block, face, width, height, ellipsis)
    local text = ellipsis and block.text:gsub("[%s.,;:]+$", "") .. "…" or block.text
    local check = block.line and CheckMark:new{ checked = block.checked, face = face } or nil
    local check_w = check and check:getSize().w or 0
    local box = TextBoxWidget:new{
        text = block.placeholder and text or MarkdownText.render(text),
        face = face,
        width = math.max(1, width - check_w),
        height = height,
        fgcolor = block.checked and Blitbuffer.COLOR_DARK_GRAY
            or Blitbuffer.COLOR_BLACK,
        height_overflow_show_ellipsis = true,
    }
    local row = { block = block, widget = box, line_h = box:getLineHeight() }
    if check then
        local box_size = box:getSize()
        local check_y = math.max(0, box:getBaseline() - (check.baseline or 0))
        row.widget = WidgetResources.managedPaintWidget{
            dimen = Geom:new{ w = width, h = box_size.h },
            resources = { box, check },
            paintTo = function(_self, bb, x, y)
                check:paintTo(bb, x, y + check_y)
                box:paintTo(bb, x + check_w, y)
            end,
        }
    end
    row.h = row.widget:getSize().h
    return row
end

local function free_rows(rows, from)
    for i = from or 1, #rows do WidgetResources.free(rows[i].widget) end
end

-- Rows at one font size; stops past max_h so a long file never builds every row while probing.
local function build_rows(blocks, face, width, max_h)
    local rows, total = {}, 0
    for _i, block in ipairs(blocks) do
        local row = new_row(block, face, width)
        rows[#rows + 1] = row
        total = total + row.h
        if max_h and total > max_h then break end
    end
    return rows, total
end

local function face_for(size)
    return Font:getFace("smallinfofont", Scale.font(size))
end

local function new_title(mcfg, size, width)
    if not mcfg.show_title then return nil, 0 end
    local title = TextWidget:new{
        text = title_text(mcfg), face = face_for(size), bold = true, max_width = width,
    }
    return title, title:getSize().h
end

-- Largest size up to max_size at which the title and blocks fit in max_h, else the minimum.
local function largest_fitting(mcfg, blocks, width, max_h, max_size)
    local function fits(size)
        local title, title_h = new_title(mcfg, size, width)
        WidgetResources.free(title)
        local rows, total = build_rows(blocks, face_for(size), width, max_h - title_h)
        free_rows(rows)
        return title_h + total <= max_h
    end
    if fits(max_size) then return max_size end
    local low, high, best = MIN_FONT_SIZE, max_size - 1, MIN_FONT_SIZE
    while low <= high do
        local size = math.floor((low + high) / 2)
        if fits(size) then
            best, low = size, size + 1
        else
            high = size - 1
        end
    end
    return best
end

-- A row cut to at most room px; nil when not even one line fits. Glyphs taller than the line
-- spacing make a box outgrow its height, so it is rebuilt shorter by the overshoot.
local function fitted_row(block, face, width, room, ellipsis)
    local row = new_row(block, face, width, room, ellipsis)
    if row.h <= room then return row end
    local height = room - (row.h - room)
    WidgetResources.free(row.widget)
    if height < row.line_h then return nil end
    row = new_row(block, face, width, height, ellipsis)
    if row.h <= room then return row end
    WidgetResources.free(row.widget)
end

-- Places rows top-down within max_h; the last row that fits partly is cut with an ellipsis.
local function place_rows(rows, face, width, max_h)
    local y = 0
    for i, row in ipairs(rows) do
        if y + row.h > max_h then
            free_rows(rows, i)
            for k = #rows, i, -1 do rows[k] = nil end
            local cut = fitted_row(row.block, face, width, max_h - y)
            if cut then
                cut.y, rows[i] = y, cut
            elseif i > 1 then
                -- No room for another line: the row above ends with an ellipsis instead.
                local prev = rows[i - 1]
                WidgetResources.free(prev.widget)
                rows[i - 1] = fitted_row(prev.block, face, width, prev.h, true)
                if rows[i - 1] then rows[i - 1].y = prev.y end
            end
            return rows
        end
        row.y = y
        y = y + row.h
    end
    return rows
end

local function open_editor(id, title, on_saved)
    local InputDialog = require("ui/widget/inputdialog")
    local UIManager = require("ui/uimanager")
    local dialog
    dialog = InputDialog:new{
        title = title,
        input = (Store.read(id) or ""):gsub("\r\n", "\n"),
        fullscreen = true,
        allow_newline = true,
        cursor_at_end = true,
        add_nav_bar = true,
        buttons = { {
            { text = _("Cancel"), id = "close", callback = function() UIManager:close(dialog) end },
            {
                text = _("Save"),
                callback = function()
                    local text = dialog:getInputText()
                    UIManager:close(dialog)
                    if Store.save(id, text) then
                        on_saved()
                    else
                        local InfoMessage = require("ui/widget/infomessage")
                        UIManager:show(InfoMessage:new{ text = _("Could not save the note.") })
                    end
                end,
            },
        } },
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

local function build(ctx)
    local width, height = ctx.width, ctx.height
    local id = ctx.component_id or "notes"
    local mcfg = type(ctx.module_cfg) == "table" and ctx.module_cfg or {}
    defaults(mcfg)
    local Screen = Device.screen
    local pad_x, pad_y = Screen:scaleBySize(8), Screen:scaleBySize(4)
    local inner_w = math.max(1, width - pad_x * 2)
    local inner_h = math.max(1, height - pad_y * 2)
    local function rebuild()
        if ctx.rebuildItem then ctx.rebuildItem() end
    end

    local raw = Store.read(id)
    local blocks = raw and parse(raw) or {}
    if #blocks == 0 then blocks = { { placeholder = true, text = _("Tap to write a note") } } end

    -- A fixed size steps down only until the title and one line fit.
    local font_size = mcfg.automatic_font_size
        and largest_fitting(mcfg, blocks, inner_w, inner_h, mcfg.max_font_size or DEFAULT_MAX_FONT_SIZE)
        or largest_fitting(mcfg, { { text = "A" } }, inner_w, inner_h, mcfg.font_size or DEFAULT_FONT_SIZE)
    local title, title_h = new_title(mcfg, font_size, inner_w)
    if title_h > inner_h then
        WidgetResources.free(title)
        title, title_h = nil, 0
    end
    local body_h = inner_h - title_h
    local face = face_for(font_size)
    local rows = place_rows((build_rows(blocks, face, inner_w, body_h)), face, inner_w, body_h)

    local resources = { title }
    for _i, row in ipairs(rows) do resources[#resources + 1] = row.widget end
    local content = WidgetResources.managedPaintWidget{
        dimen = Geom:new{ w = width, h = height },
        resources = resources,
        paintTo = function(_self, bb, x, y)
            if title then title:paintTo(bb, x + pad_x, y + pad_y) end
            for _i, row in ipairs(rows) do
                row.widget:paintTo(bb, x + pad_x, y + pad_y + title_h + row.y)
            end
        end,
    }

    local tap = InputContainer:new{
        dimen = Geom:new{ w = width, h = height },
        ges_events = {
            TapNote = { GestureRange:new{ ges = "tap", range = Geom:new{
                x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight(),
            } } },
        },
    }
    tap.onTapNote = function(tap_self, _arg, ges)
        if not (tap_self.dimen and ges and ges.pos) then return false end
        if ctx.openTopMenu and ctx.openTopMenu(ges) then return true end
        if not tap_self.dimen:contains(ges.pos) then return false end
        local y = ges.pos.y - tap_self.dimen.y - pad_y - title_h
        for _i, row in ipairs(rows) do
            local block = row.block
            if block.line and y >= row.y and y < row.y + row.h then
                -- A file changed over USB since this build is left alone; the rebuild shows it.
                Store.toggle(id, block.line, block.raw)
                rebuild()
                return true
            end
        end
        open_editor(id, title_text(mcfg), rebuild)
        return true
    end
    tap[1] = FrameContainer:new{
        width = width,
        height = height,
        padding = 0,
        bordersize = 0,
        background = Background.tile_bg(Blitbuffer.COLOR_WHITE),
        content,
    }
    return tap
end

local function settings(item)
    local Items = require("modules/settings/items")
    local cfg, id = item.cfg, item.id
    defaults(cfg)
    local function changed(touchmenu_instance)
        item.save(true)
        if touchmenu_instance and touchmenu_instance.updateItems then touchmenu_instance:updateItems() end
    end
    local function size_spin(key, title, default, on_set)
        return Items.spin{
            text_func = function() return string.format("%s %d", title, cfg[key] or default) end,
            keep_menu_open = true,
            spin = function()
                return {
                    title_text = _("Notes font size"),
                    value = cfg[key] or default,
                    value_min = MIN_FONT_SIZE,
                    value_max = MAX_FONT_SIZE,
                    default_value = default,
                }
            end,
            on_set = function(value, touchmenu_instance)
                cfg[key] = value
                if on_set then on_set() end
                changed(touchmenu_instance)
            end,
        }
    end
    local max_size = size_spin("max_font_size", _("Maximum font size:"), DEFAULT_MAX_FONT_SIZE)
    max_size.enabled_func = function() return cfg.automatic_font_size end
    return {
        Items.toggle{
            text = _("Automatic font size"),
            cfg = cfg, key = "automatic_font_size", default_on = true, on_change = changed,
        },
        max_size,
        size_spin("font_size", _("Font size") .. ":", DEFAULT_FONT_SIZE, function()
            cfg.automatic_font_size = false
        end),
        Items.toggle{
            text = _("Show title"),
            cfg = cfg, key = "show_title", on_change = changed,
        },
        {
            text_func = function() return _("Title") .. ": " .. title_text(cfg) end,
            enabled_func = function() return cfg.show_title end,
            keep_menu_open = true,
            callback = function(touchmenu_instance)
                local InputDialog = require("ui/widget/inputdialog")
                local UIManager = require("ui/uimanager")
                local dialog
                dialog = InputDialog:new{
                    title = _("Title"),
                    input = cfg.title,
                    input_hint = _("Notes"),
                    buttons = { {
                        { text = _("Cancel"), id = "close", callback = function() UIManager:close(dialog) end },
                        {
                            text = _("Set"),
                            is_enter_default = true,
                            callback = function()
                                cfg.title = (dialog:getInputText() or ""):match("^%s*(.-)%s*$")
                                UIManager:close(dialog)
                                changed(touchmenu_instance)
                            end,
                        },
                    } },
                }
                UIManager:show(dialog)
                dialog:onShowKeyboard()
            end,
            separator = true,
        },
        {
            text = _("Edit note"),
            keep_menu_open = true,
            callback = function()
                open_editor(id, title_text(cfg), function() item.save(true) end)
            end,
        },
        {
            text = _("Note file"),
            help_text = Store.path(id),
            keep_menu_open = true,
            callback = function()
                local InfoMessage = require("ui/widget/infomessage")
                require("ui/uimanager"):show(InfoMessage:new{ text = Store.path(id) })
            end,
        },
    }
end

return {
    id = "notes",
    label = _("Notes"),
    size = { units = 2 },
    min_units = 1,
    widths = { 2, 3, 4, 6 },
    multiple = true,
    date_dependent = false,
    defaults = defaults,
    settings = settings,
    build = build,
}
