-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- A panel another plugin registered (common/core/plugin_api), for Reader controls and the page browser: its own
-- widget, or its settings rows drawn like ours. Whatever fails in it is logged and stays in it.

local Api = require("common/core/plugin_api")
local Actions = require("common/core/plugin_actions")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local InputContainer = require("ui/widget/container/inputcontainer")
local Screen = require("device").screen
local _ = require("gettext")

---@class ZenPluginPanelModule
local M = {}

local ROW_HEIGHT, PAGER_HEIGHT = Screen:scaleBySize(52), Screen:scaleBySize(40)
local DIVIDER, PAD = Screen:scaleBySize(1), Screen:scaleBySize(8)

---@class ZenPluginPanelOptions
---@field surface "reader_controls"|"page_browser"
---@field width integer
---@field height integer the most it may take
---@field state { page?: integer } kept by the host between rebuilds
---@field show_parent table
---@field close fun()
---@field fill? boolean take the whole height, with a title over rows
---@field max_rows? integer rows a page

-- Not used again until it's opened anew, registered again or refreshed.
local function give_up(item)
    item.failed.panel = true
    require("ui/uimanager"):nextTick(function() Actions.notify(_("This panel is not available.")) end)
end

---@param id any
---@param surface string
---@return boolean
function M.available(id, surface)
    local item = Actions.isPanel(id) and Actions.registered(id, surface)
    return item and not item.failed.panel or false
end

-- The user opens it: worth another try after a failure.
---@param id string
function M.retry(id)
    local item = Api.get(id)
    if item then item.failed = {} end
end

---@class ZenPluginPanelWidget: ZenWidget
---@field layout table[] focusable widgets by row, for the host's own layout
local Panel = InputContainer:extend{}

function Panel:init()
    self.ges_events = {
        PluginPanelTap = { GestureRange:new{ ges = "tap", range = self.dimen } },
        PluginPanelSwipe = { GestureRange:new{ ges = "swipe", range = self.dimen } },
    }
end

function Panel:onPluginPanelTap(_arg, ges)
    for _i, cell in ipairs(self.cells or {}) do
        if cell.dimen and ges.pos:intersectWith(cell.dimen) then
            cell.callback()
            return true
        end
    end
end

function Panel:onPluginPanelSwipe(_arg, ges)
    local delta = ges.direction == "west" and 1 or ges.direction == "east" and -1
    if not (delta and self.goto_page) then return end
    self.goto_page(self.page + delta)
    return true
end

function Panel:onNextPage()
    if self.goto_page then self.goto_page(self.page + 1) end
    return true
end

function Panel:onPrevPage()
    if self.goto_page then self.goto_page(self.page - 1) end
    return true
end

---@param event table
---@return boolean?
function Panel:handleEvent(event)
    local ok, handled = Api.protect(self.item, event.handler, InputContainer.handleEvent, self, event)
    if ok then return handled end
    if event.handler ~= "onGesture" then return end
    Actions.notify()
    return true
end

---@param bb ZenBlitbuffer
---@param x number
---@param y number
function Panel:paintTo(bb, x, y)
    if self.item.failed.panel or Api.protect(self.item, "paintTo", InputContainer.paintTo, self, bb, x, y) then return end
    give_up(self.item)
    Api.queueRefresh(Actions.refresher(self.surface), true)
end

---@param full? boolean
function Panel:free(full)
    if self.freed then return end
    self.freed = true
    Api.protect(self.item, "free", InputContainer.free, self, full)
end
Panel.onCloseWidget = Panel.free

-- The plugin's own widget.
local function custom_body(item, ctx, opts)
    local widget = item.spec.build(ctx)
    if type(widget) ~= "table" or type(widget.paintTo) ~= "function" or type(widget.getSize) ~= "function" then
        error("build must return a widget", 0)
    end
    local size = widget:getSize()
    if size.w > ctx.width or size.h > ctx.height then
        if widget.free then widget:free() end
        error(("the widget is %dx%d, more than ctx.width x ctx.height, %dx%d"):format(
            size.w, size.h, ctx.width, ctx.height), 0)
    end
    local layout = {}
    for _i, row in ipairs(type(widget.layout) == "table" and widget.layout or {}) do
        if #row > 0 then layout[#layout + 1] = row end
    end
    -- The host moves the focus; two managers would both take the keys.
    if #layout > 0 and widget.disableFocusManagement then widget:disableFocusManagement(opts.show_parent) end
    return { widget, height = size.h, align = "center", layout = layout }
end

local ROW_TYPES = { toggle = true, button = true, choice = true }

local function check_row(row, i)
    local reason = type(row) ~= "table" and "expected a table"
        or not ROW_TYPES[row.type] and "unknown type: " .. tostring(row.type)
        or (type(row.label) ~= "string" or row.label == "") and "label must be a string"
        or type(row.callback) ~= "function" and "callback must be a function"
        or row.type == "choice" and (type(row.items) ~= "table" or #row.items == 0) and "items must be a list"
    if reason then error("row " .. i .. ": " .. reason, 0) end
end

local function text_width(text, face)
    local widget = require("ui/widget/textwidget"):new{ text = text, face = face }
    local width = widget:getSize().w
    widget:free()
    return width
end

-- One tab for each item, or the current one in a button with a menu when they don't fit.
local function choice_widget(row, width, act)
    local items, current, widest = {}, nil, 0
    local font_size, pad_h = 16, Screen:scaleBySize(4)
    for i, choice in ipairs(row.items) do
        local value, label = choice, choice
        if type(choice) == "table" then value, label = choice.value, choice.label end
        label = tostring(label)
        items[i] = { text = label, callback = function() if value ~= row.value then act(value) end end }
        if value == row.value then current = i end
        widest = math.max(widest, text_width(label, Font:getFace("cfont", font_size)))
    end
    if (widest + pad_h * 2 + DIVIDER) * #items <= width then
        return require("common/ui/zen_tab_bar"):new{ items = items, selected = current, width = width,
            font_size = font_size, padding_h = pad_h, cell_height = Screen:scaleBySize(32), focusable = true }
    end
    local button
    button = require("common/ui/zen_action_button"):new{ text = current and items[current].text or "–", width = width,
        height = Screen:scaleBySize(36), font_size = font_size, outlined = true, radius = Screen:scaleBySize(4),
        callback = function()
            local UIManager = require("ui/uimanager")
            local dialog
            local buttons = {}
            for i, item in ipairs(items) do
                buttons[i] = { { text = item.text .. (i == current and " ✓" or ""), callback = function()
                    UIManager:close(dialog)
                    item.callback()
                end } }
            end
            dialog = require("common/ui/zen_anchored_menu").new{ anchor = button.dimen, buttons = buttons, rows_per_page = 6 }
            UIManager:show(dialog)
        end }
    return button
end

-- Prefix of the ids tests tap: "<panel id>:<row>[:<choice>]".
local function row_widget(row, id, label_width, opts, act)
    local CenterContainer = require("ui/widget/container/centercontainer")
    local inner = opts.width - PAD * 2
    local control, cells
    if row.type == "button" then
        control = require("common/ui/zen_action_button"):new{ text = row.label, width = inner,
            height = Screen:scaleBySize(40), font_size = 18, outlined = true, radius = Screen:scaleBySize(4),
            callback = function() act() end }
        control.zen_id = id
        return CenterContainer:new{ dimen = Geom:new{ w = opts.width, h = ROW_HEIGHT }, control }, { control }, {}
    end
    local HorizontalGroup = require("ui/widget/horizontalgroup")
    local HorizontalSpan = require("ui/widget/horizontalspan")
    if row.type == "toggle" then
        local on = row.value and true or false
        row = { value = on, items = { { label = _("Off"), value = false }, { label = _("On"), value = true } }, label = row.label }
    end
    control = choice_widget(row, inner - label_width - PAD, act)
    cells = control.cells
    for i, cell in ipairs(cells or { control }) do cell.zen_id = cells and id .. ":" .. i or id end
    local Align = require(opts.fill and "ui/widget/container/leftcontainer" or "ui/widget/container/rightcontainer")
    local line = HorizontalGroup:new{ align = "center",
        Align:new{ dimen = Geom:new{ w = label_width, h = ROW_HEIGHT },
            require("ui/widget/textwidget"):new{ text = row.label, face = Font:getFace("x_smallinfofont"),
                max_width = label_width } },
        HorizontalSpan:new{ width = PAD }, control }
    return CenterContainer:new{ dimen = Geom:new{ w = opts.width, h = ROW_HEIGHT }, line }, cells or { control }, cells or {}
end

local function pager_widget(opts, page, pages, goto_page)
    local HorizontalGroup = require("ui/widget/horizontalgroup")
    local ZenIconButton = require("common/ui/zen_icon_button")
    local icon_utils = require("common/ui/icons/icon_utils")
    local icon_size = Screen:scaleBySize(28)
    local function arrow(name, delta)
        local directory = icon_utils.stockDir()
        return ZenIconButton:new{ file = icon_utils.resolveIcon(directory, name) or icon_utils.resolveLocalIcon(directory, name),
            width = icon_size, height = icon_size, padding = math.floor((PAGER_HEIGHT - icon_size) / 2),
            show_parent = opts.show_parent, callback = function() goto_page(page + delta) end }
    end
    local previous, next_button = arrow("chevron.left", -1), arrow("chevron.right", 1)
    return HorizontalGroup:new{ previous,
        require("common/ui/zen_page_dots"):new{ page = page, pages = pages, dot_size = Screen:scaleBySize(8),
            dimen = Geom:new{ w = opts.width - previous:getSize().w - next_button:getSize().w, h = PAGER_HEIGHT } },
        next_button }, { previous, next_button }
end

-- The plugin's settings, three kinds of row, a page at a time.
local function rows_body(item, ctx, opts)
    local rows = item.spec.rows(ctx)
    if type(rows) ~= "table" then error("rows must return a list", 0) end
    local VerticalGroup = require("ui/widget/verticalgroup")
    local face, label_width = Font:getFace("x_smallinfofont"), 0
    for i, row in ipairs(rows) do
        check_row(row, i)
        if row.type ~= "button" then label_width = math.max(label_width, text_width(row.label, face)) end
    end
    label_width = math.min(label_width, math.floor((opts.width - PAD * 2) * 0.45))
    local group, layout, cells = VerticalGroup:new{ align = "left" }, {}, {}
    if opts.fill then
        local TitleStyle = require("common/ui/zen_title_style")
        group[1] = require("ui/widget/titlebar"):new{ width = opts.width, title = item.spec.label, align = "center",
            title_face = TitleStyle.getTitleFace() }
    end
    local space = opts.height - group:getSize().h
    local function capacity(height)
        return math.max(1, math.min(opts.max_rows or math.huge, math.floor((height + DIVIDER) / (ROW_HEIGHT + DIVIDER))))
    end
    local per_page = capacity(space)
    if #rows > per_page then per_page = capacity(space - PAGER_HEIGHT) end
    local pages = math.max(1, math.ceil(#rows / per_page))
    local page = math.max(1, math.min(opts.state.page or 1, pages))
    opts.state.page = page
    for i = (page - 1) * per_page + 1, math.min(#rows, page * per_page) do
        local row = rows[i]
        local function act(...)
            if Api.protect(item, "row " .. i, row.callback, ...) then ctx.refresh() else Actions.notify() end
        end
        if i > (page - 1) * per_page + 1 then
            group[#group + 1] = require("ui/widget/linewidget"):new{ dimen = Geom:new{ w = opts.width, h = DIVIDER },
                background = require("ffi/blitbuffer").COLOR_LIGHT_GRAY }
        end
        local widget, focus_row, row_cells = row_widget(row, item.id .. ":" .. i, label_width, opts, act)
        group[#group + 1], layout[#layout + 1] = widget, focus_row
        for _j, cell in ipairs(row_cells) do cells[#cells + 1] = cell end
    end
    local goto_page
    if pages > 1 then
        goto_page = function(target)
            opts.state.page = (target - 1) % pages + 1
            ctx.refresh()
        end
        group[#group + 1], layout[#layout + 1] = pager_widget(opts, page, pages, goto_page)
    end
    group:resetLayout()
    return { group, height = group:getSize().h, layout = layout, cells = cells, goto_page = goto_page, page = page }
end

-- The panel's widget, freed by the host; nil when its plugin is away or it fails, which the user is told.
---@param id string
---@param opts ZenPluginPanelOptions
---@return ZenPluginPanelWidget?
function M.build(id, opts)
    local item = M.available(id, opts.surface) and Api.get(id)
    if not item then return nil end
    local ctx = Api.context(item, opts.surface, { width = opts.width, height = opts.height, close = opts.close,
        refresh = Actions.refresher(opts.surface), force = true })
    local ok, body = Api.protect(item, item.spec.rows and "rows" or "build",
        item.spec.rows and rows_body or custom_body, item, ctx, opts)
    if not ok then
        give_up(item)
        return nil
    end
    body.item, body.surface = item, opts.surface
    body.dimen = Geom:new{ w = opts.width, h = opts.fill and opts.height or body.height }
    return Panel:new(body)
end

return M
