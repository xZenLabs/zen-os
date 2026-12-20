-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

local Blitbuffer = require("ffi/blitbuffer")
local Button = require("ui/widget/button")
local CenterContainer = require("ui/widget/container/centercontainer")
local Device = require("device")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local InfoMessage = require("ui/widget/infomessage")
local InputContainer = require("ui/widget/container/inputcontainer")
local Menu = require("ui/widget/menu")
local ConfirmBox = require("ui/widget/confirmbox")
local MultiConfirmBox = require("ui/widget/multiconfirmbox")
local Size = require("ui/size")
local TextWidget = require("ui/widget/textwidget")
local UIManager = require("ui/uimanager")
local getFullRefreshMode = require("common/ui/refresh")
local CoverUtils = require("common/books/cover_utils")
local IconItem = require("common/ui/icon_menu_item")
local LanguageName = require("common/books/language_name")
local ZenButton = require("common/ui/zen_button")
local CoverWidget = require("modules/library/cover_art/cover_common")
local logger = require("common/core/zen_logger").new("modules/library/metadata_editor/screen")
local _ = require("gettext")
local T = require("ffi/util").template

local Screen = Device.screen
local EMPTY = _("Not set")
local FIELD_ORDER = {
    "title", "authors", "series", "genres", "language", "publisher", "description",
}

local FIELD_SPECS = {
    title = { label = _("Title") },
    authors = { label = _("Authors"), list = true },
    series = { label = _("Series") },
    genres = { label = _("Genres"), list = true },
    language = { label = _("Language") },
    publisher = { label = _("Publisher") },
    description = { label = _("Description"), long = true },
}

local trim = require("common/core/utils").trim

local function valid_number(value)
    local number = tonumber(trim(value))
    return number and number == number and number ~= math.huge and number ~= -math.huge
end

local function copy_value(value)
    if type(value) ~= "table" then return value end
    local copy = {}
    for key, item in pairs(value) do copy[key] = copy_value(item) end
    return copy
end

local function normalize_list(value)
    if type(value) == "string" then
        local values = {}
        value = value:gsub("\r\n", "\n"):gsub("\r", "\n") .. "\n"
        for line in value:gmatch("(.-)\n") do
            line = trim(line)
            if line ~= "" then values[#values + 1] = line end
        end
        return values
    end
    local values = {}
    for _i, item in ipairs(type(value) == "table" and value or {}) do
        item = trim(item)
        if item ~= "" then values[#values + 1] = item end
    end
    return values
end

local function normalize_draft(value)
    value = type(value) == "table" and value or {}
    return {
        title = trim(value.title),
        authors = normalize_list(value.authors),
        series_name = trim(value.series_name or value.series),
        series_index = trim(value.series_index),
        genres = normalize_list(value.genres or value.keywords),
        language = trim(value.language),
        publisher = trim(value.publisher),
        description = trim(value.description),
        isbn = trim(value.isbn),
    }
end

local function same_value(left, right)
    if type(left) ~= type(right) then return false end
    if type(left) ~= "table" then return left == right end
    if #left ~= #right then return false end
    for index, value in ipairs(left) do
        if not same_value(value, right[index]) then return false end
    end
    return true
end

local function join_list(value, separator)
    return table.concat(type(value) == "table" and value or {}, separator or ", ")
end

local function series_text(draft)
    if draft.series_name == "" then return "" end
    if draft.series_index == "" then return draft.series_name end
    return draft.series_name .. " #" .. tostring(draft.series_index)
end

local function preview(value)
    value = tostring(value or ""):gsub("%s+", " ")
    return value ~= "" and value or EMPTY
end

local function has_value(key, draft)
    if key == "authors" or key == "genres" then return #draft[key] > 0 end
    if key == "series" then return draft.series_name ~= "" end
    return draft[key] ~= ""
end

local function file_name(file)
    return tostring(file or ""):match("([^/\\]+)$") or tostring(file or "")
end

local function file_extension(file)
    return file_name(file):match("(%.[^.]*)$") or ""
end

local function paint_focus_rectangle(bb, x, y, width, height, outset, radius)
    outset = outset or 0
    x, y = x - outset, y - outset
    width, height = width + outset * 2, height + outset * 2
    local line = math.max(1, Screen:scaleBySize(2))
    if radius and radius > 0 then
        bb:paintBorder(x, y, width, height, line,
            Blitbuffer.COLOR_BLACK, radius, false)
        return
    end
    bb:invertRect(x, y, width, line)
    bb:invertRect(x, y + height - line, width, line)
    if height > line * 2 then
        bb:invertRect(x, y + line, line, height - line * 2)
        bb:invertRect(x + width - line, y + line, line, height - line * 2)
    end
end

local MetadataEditor = Menu:extend{}

local CoverTap = InputContainer:extend{}

function CoverTap:init()
    local size = self[1]:getSize()
    self.dimen = Geom:new{ x = 0, y = 0, w = size.w, h = size.h }
    self.ges_events = {
        TapCover = { GestureRange:new{ ges = "tap", range = function() return self.dimen end } },
    }
end

function CoverTap:paintTo(bb, x, y)
    self.dimen.x, self.dimen.y = x, y
    self[1]:paintTo(bb, x, y)
    if self.focused then
        local outset = Screen:scaleBySize(2)
        paint_focus_rectangle(bb, x, y, self.dimen.w, self.dimen.h,
            outset, CoverWidget.rounded_enabled()
                and Screen:scaleBySize(8) + outset or 0)
    end
end

function CoverTap:onTapCover()
    return self.editor:_editCover()
end

local FieldTap = InputContainer:extend{}

function FieldTap:init()
    local size = self[1]:getSize()
    self.dimen = Geom:new{ x = 0, y = 0, w = size.w, h = size.h }
    self.ges_events = {
        TapField = { GestureRange:new{ ges = "tap", range = function() return self.dimen end } },
    }
end

function FieldTap:paintTo(bb, x, y)
    self.dimen.x, self.dimen.y = x, y
    self[1]:paintTo(bb, x, y)
    if self.focused then
        paint_focus_rectangle(bb, x, y, self.dimen.w, self.dimen.h,
            Screen:scaleBySize(2))
    end
end

function FieldTap:onTapField()
    if self.enabled and self.callback then self.callback() end
    return true
end

function FieldTap:onFocus()
    if self.editor.getFocusItem and self.editor:getFocusItem() ~= self then return false end
    self.focused = true
    UIManager:setDirty(self.editor, "fast", self.dimen)
    return true
end

function FieldTap:onUnfocus()
    if not self.focused then return false end
    self.focused = false
    UIManager:setDirty(self.editor, "fast", self.dimen)
    return true
end

CoverTap.onFocus = FieldTap.onFocus
CoverTap.onUnfocus = FieldTap.onUnfocus

local function zen_button(options, filled, radius)
    local button = Button:new(options)
    button._zen_filled = filled == true
    button.paintTo = function(self, bb, x, y)
        self.dimen.x, self.dimen.y = x, y
        local paint_filled = self._zen_filled ~= (self._zen_focused == true)
        local max_text_width = math.max(1, self.dimen.w - Screen:scaleBySize(12))
        if paint_filled then
            ZenButton.paintFilled(bb, x, y, self.dimen.w, self.dimen.h,
                self.text, self.text_font_size, radius, max_text_width)
        else
            ZenButton.paintOutlined(bb, x, y, self.dimen.w, self.dimen.h,
                self.text, self.text_font_size, radius, Screen:scaleBySize(1),
                max_text_width)
        end
        if self._zen_focused then
            paint_focus_rectangle(bb, x, y, self.dimen.w, self.dimen.h,
                Screen:scaleBySize(2))
        end
    end
    button.onFocus = function(self)
        self._zen_focused = true
        UIManager:setDirty(self.show_parent, "fast", self.dimen)
        return true
    end
    button.onUnfocus = function(self)
        self._zen_focused = false
        UIManager:setDirty(self.show_parent, "fast", self.dimen)
        return true
    end
    return button
end

local function uniform_covers_enabled()
    local config = require("config/manager").get()
    return type(config) == "table" and type(config.features) == "table"
        and config.features.browser_cover_mosaic_uniform == true
end

local function cover_thumbnail(source, max_w, max_h, face, color)
    local border = CoverUtils.BORDER_SIZE or Size.border.thin
    local inner_w = math.max(1, max_w - 2 * border)
    local inner_h = math.max(1, max_h - 2 * border)
    local uniform = uniform_covers_enabled()
    local cover
    if source and source.file then
        cover = CoverUtils.loadExplicitCover(source.file)
    elseif source and source.image and type(source.image.copy) == "function" then
        local ok_copy, image = pcall(source.image.copy, source.image)
        if ok_copy and image then
            local ok_size, width, height = pcall(function()
                return image:getWidth(), image:getHeight()
            end)
            if ok_size then
                cover = { data = image, w = width, h = height }
            elseif type(image.free) == "function" then
                image:free()
            end
        end
    end
    if cover then
        local width, height
        if uniform then
            width, height = CoverUtils.calcDims(inner_w, inner_h)
        else
            width, height = CoverUtils.fitDims(inner_w, inner_h, cover.w, cover.h)
        end
        local frame = CoverUtils.drawSingle(cover, inner_w, inner_h, border, uniform)
        return CoverWidget.decorate_cover_frame(frame), width + 2 * border, height + 2 * border
    end
    local width, height = CoverUtils.calcDims(inner_w, inner_h)
    local frame = FrameContainer:new{
        width = width + 2 * border,
        height = height + 2 * border,
        padding = 0,
        bordersize = border,
        background = Blitbuffer.COLOR_WHITE,
        CenterContainer:new{
            dimen = Geom:new{ w = width, h = height },
            TextWidget:new{ text = "—", face = face, fgcolor = color },
        },
    }
    return CoverWidget.decorate_cover_frame(frame), width + 2 * border, height + 2 * border
end

function MetadataEditor:_fieldChanged(key)
    if key == "series" then
        return self.draft.series_name ~= self.original.series_name
            or self.draft.series_index ~= self.original.series_index
    end
    return not same_value(self.draft[key], self.original[key])
end

function MetadataEditor:isDirty()
    return self:isMetadataDirty() or self.pending_cover ~= nil
end

function MetadataEditor:isMetadataDirty()
    for _i, key in ipairs(FIELD_ORDER) do
        if (key ~= "publisher" or self.edits_embedded) and self:_fieldChanged(key) then
            return true
        end
    end
    return false
end

function MetadataEditor:getDraft()
    return copy_value(self.draft)
end

function MetadataEditor:getPendingCover()
    return self.pending_cover and self.pending_cover.path or nil
end

function MetadataEditor:getPendingCoverSource()
    return self.pending_cover and self.pending_cover.source or nil
end

function MetadataEditor:setPendingCover(path, temporary, source)
    if type(path) ~= "string" or path == "" then return false end
    if self.pending_cover and self.pending_cover.temporary then
        os.remove(self.pending_cover.path)
    end
    self.pending_cover = {
        path = path,
        temporary = temporary == true,
        source = source,
    }
    logger.dbg("cover staged source=", tostring(source), " temporary=", tostring(temporary == true))
    self:_refresh("cover")
    if self._cover_picker then UIManager:setDirty(self._cover_picker, "ui") end
    return true
end

function MetadataEditor:clearPendingCover()
    if self.pending_cover and self.pending_cover.temporary then
        os.remove(self.pending_cover.path)
    end
    self.pending_cover = nil
    logger.dbg("staged cover cleared")
    self:_refresh("cover")
    if self._cover_picker then UIManager:setDirty(self._cover_picker, "ui") end
end

function MetadataEditor:markMetadataSaved()
    self.original = copy_value(self.draft)
    self:_syncTitleAction()
end

function MetadataEditor:_fieldPreview(key)
    if key == "authors" or key == "genres" then
        return preview(join_list(self.draft[key]))
    elseif key == "series" then
        return preview(series_text(self.draft))
    elseif key == "language" and self.draft.language ~= "" then
        local name = LanguageName.get(self.draft.language)
        if name ~= self.draft.language then
            return T(_("%1 · %2"), name, self.draft.language)
        end
    end
    return preview(self.draft[key])
end

function MetadataEditor:init()
    self.width = Screen:getWidth()
    self.height = Screen:getHeight()
    self.is_borderless = true
    self.is_popout = false
    self.covers_fullscreen = true
    self.title_bar_fm_style = true
    self.name = "zen_metadata_editor"
    self.is_enable_shortcut = false
    self.linesize = Size.line.thin
    self.line_color = Blitbuffer.COLOR_LIGHT_GRAY
    self.original = self.original or normalize_draft(self.metadata)
    self.draft = self.draft or normalize_draft(self.metadata)
    self.manual_fields = self.manual_fields or {}
    self.field_sources = self.field_sources or {}
    for _i, key in ipairs(FIELD_ORDER) do
        if self.field_sources[key] == nil then self.field_sources[key] = "original" end
    end
    self.edition_summary = trim(self.edition_summary)
    self.edition_provider = trim(self.edition_provider)
    self.item_table = self:_buildItems()
    self.custom_title_bar = self:_makeTitleBar()
    self._metadata_header = self:_makeMetadataHeader()
    self._metadata_header_h = self._metadata_header:getSize().h
    Menu.init(self)
    if Device.hasFewKeys and Device:hasFewKeys() then
        self.key_events = self.key_events or {}
        self.key_events.Close = { { "Back" } }
        self.key_events.Right = nil
        self.key_events.ZenMetadataFocusLeft = { { "Left" } }
        self.key_events.ZenMetadataFocusRight = { { "Right" } }
    end
    table.insert(self.content_group, self._metadata_header)
    self.content_group:resetLayout()
    self:_syncTitleAction()
end

function MetadataEditor:_save(close_all)
    if self.save_pending or not self:isDirty() then return true end
    if type(self.on_save) ~= "function" then return true end
    if self.edits_embedded and self.draft.title == "" then
        self:showError(_("An EPUB title is required."))
        return true
    elseif self.edits_embedded and self.draft.language == "" then
        self:showError(_("An EPUB language is required."))
        return true
    elseif self.draft.series_index ~= "" and not valid_number(self.draft.series_index) then
        self:showError(_("Series position must be a number."))
        return true
    end
    if self.draft.series_name == "" then self.draft.series_index = "" end
    self._save_close_all = close_all == true
    self:setSavePending(true)
    local ok, err = self.on_save(self:getDraft(), self)
    if ok == nil and err == nil then return true end
    return self:completeSave(ok, err)
end

function MetadataEditor:completeSave(ok, err)
    if not self.save_pending then return true end
    local close_all = self._save_close_all
    self._save_close_all = nil
    self:setSavePending(false)
    if not ok then
        self:showError(err or _("Saving metadata failed."))
        return true
    end
    self.original = copy_value(self.draft)
    self:_close(close_all)
    return true
end

function MetadataEditor:cancelSave()
    self._save_close_all = nil
    self:setSavePending(false)
    return true
end

function MetadataEditor:_requestRestore()
    if self.save_pending or type(self.on_restore) ~= "function" then return true end
    local function restore()
        local ok, err = self.on_restore(self)
        if ok == nil and err == nil then return end
        if not ok then
            self:showError(err or _("Restoring metadata failed."))
        else
            self:_close(false)
        end
    end
    UIManager:show(ConfirmBox:new{
        text = self:isDirty()
            and _("Restore the previous metadata and discard your unsaved changes?")
            or _("Restore the previous metadata for this book?"),
        cancel_text = _("Cancel"),
        ok_text = _("Restore"),
        ok_callback = restore,
    })
    return true
end

function MetadataEditor:_requestClose(close_all)
    if self.save_pending then return true end
    if not self:isDirty() then return self:_close(close_all) end
    UIManager:show(MultiConfirmBox:new{
        text = _("You have unsaved metadata changes."),
        cancel_text = _("Keep editing"),
        choice1_text = _("Discard"),
        choice1_callback = function() self:_close(close_all) end,
        choice2_text = _("Save"),
        choice2_callback = function() self:_save(close_all) end,
    })
    return true
end

function MetadataEditor:_close(close_all)
    if self._closed then return true end
    self._closed = true
    UIManager:close(self)
    if self.pending_cover and self.pending_cover.temporary then
        os.remove(self.pending_cover.path)
    end
    if self.current_cover and type(self.current_cover.free) == "function" then
        pcall(self.current_cover.free, self.current_cover)
    end
    self.pending_cover = nil
    self.current_cover = nil
    if close_all and self.on_close_all then
        self.on_close_all()
    elseif not close_all and self.on_back then
        self.on_back()
    end
    return true
end

function MetadataEditor:onMenuSelect(item)
    if item and type(item.callback) == "function" then item.callback() end
    return true
end

function MetadataEditor:onClose()
    return self:_requestClose(false)
end

function MetadataEditor:onCloseAllMenus()
    return self:_requestClose(true)
end

function MetadataEditor:setDraft(metadata)
    self.draft = normalize_draft(metadata)
    self:_refresh()
end

function MetadataEditor:setEditionSummary(summary, provider)
    self.edition_summary = trim(summary)
    if provider ~= nil then self.edition_provider = trim(provider) end
    self:_updateMetadataHeader()
    UIManager:setDirty(self, "ui")
end

function MetadataEditor:setFile(file)
    self.file = file
    self:_refresh("filename")
end

function MetadataEditor:setCustomCover(custom)
    self.has_custom_cover = custom == true
    self:_refresh("cover")
end

function MetadataEditor:setSavePending(pending)
    self.save_pending = pending == true
    self:_syncTitleAction()
    if self.layout then self:updateItems(nil, true) end
end

function MetadataEditor:setRestoreAvailable(available)
    available = available == true
    if self.can_restore == available then return end
    self.can_restore = available
    self:_refresh()
end

function MetadataEditor:showError(text)
    UIManager:show(InfoMessage:new{ text = tostring(text or _("Unknown error")) })
end

-- Shared with the parts, which add their methods.
local ctx = { FIELD_ORDER = FIELD_ORDER, FIELD_SPECS = FIELD_SPECS, valid_number = valid_number,
    copy_value = copy_value, normalize_list = normalize_list, normalize_draft = normalize_draft,
    join_list = join_list, series_text = series_text, preview = preview, has_value = has_value,
    file_name = file_name, file_extension = file_extension, CoverTap = CoverTap, FieldTap = FieldTap,
    zen_button = zen_button, cover_thumbnail = cover_thumbnail, logger = logger }
for _i, part in ipairs({ "content", "header", "editing" }) do
    require("modules/library/metadata_editor/screen/" .. part)(MetadataEditor, ctx)
end

local M = {}

function M.show(options)
    options = options or {}
    local editor = MetadataEditor:new(options)
    UIManager:show(editor, getFullRefreshMode())
    return editor
end

M.Widget = MetadataEditor
M.normalizeDraft = normalize_draft

IconItem.installMenuPatch()

return M
