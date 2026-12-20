-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Metadata editor screen part: field, filename, series and cover editing and the Hardcover lookup.
return function(MetadataEditor, ctx)
    local Device = require("device")
    local InputDialog = require("ui/widget/inputdialog")
    local MultiConfirmBox = require("ui/widget/multiconfirmbox")
    local MultiInputDialog = require("ui/widget/multiinputdialog")
    local UIManager = require("ui/uimanager")
    local ZenModalClose = require("common/ui/zen_modal_close")
    local _ = require("gettext")
    local Screen = Device.screen
    local trim = require("common/core/utils").trim
    local file_name, file_extension, FIELD_SPECS = ctx.file_name, ctx.file_extension, ctx.FIELD_SPECS
    local normalize_list, logger, valid_number = ctx.normalize_list, ctx.logger, ctx.valid_number
    local join_list, normalize_draft, FIELD_ORDER = ctx.join_list, ctx.normalize_draft, ctx.FIELD_ORDER
    local has_value, copy_value = ctx.has_value, ctx.copy_value

    function MetadataEditor:_fieldDialogButtons(close, save, field)
        return {{
            {
                text = _("Find metadata"),
                enabled = type(self.on_hardcover) == "function",
                callback = function()
                    close()
                    UIManager:nextTick(function() self:_openHardcover(field) end)
                end,
            },
            { text = _("Save"), callback = save },
        }}
    end

    function MetadataEditor:_editFilename()
        if self.save_pending or type(self.on_rename) ~= "function" then return true end
        local seed = file_name(self.file)
        local dialog
        local function rename()
            local basename = dialog:getInputText()
            if basename == seed then
                UIManager:close(dialog)
                return
            end
            if trim(basename) == "" or basename:find("/", 1, true)
                    or basename:find("\\", 1, true) then
                self:showError(_("Enter a valid filename."))
                return
            end
            if file_extension(basename):lower() ~= file_extension(seed):lower() then
                self:showError(_("Keep the current file extension."))
                return
            end
            local next_file, err = self.on_rename(basename, self)
            if not next_file then
                self:showError(err or _("Renaming the file failed."))
                return
            end
            self:setFile(next_file)
            UIManager:close(dialog)
        end
        local function changed() return dialog:getInputText() ~= seed end
        local function close() return self:_confirmDialogClose(dialog, changed, rename) end
        dialog = InputDialog:new{
            title = _("Filename"),
            input = seed,
            buttons = self:_fieldDialogButtons(
                function() UIManager:close(dialog) end, rename),
        }
        ZenModalClose.installDialog(dialog, close)
        UIManager:show(dialog)
        dialog:onShowKeyboard()
        return true
    end

    function MetadataEditor:_editCover()
        if self.save_pending or type(self.on_cover) ~= "function" then return true end
        self.on_cover(self)
        return true
    end

    function MetadataEditor:_openWith()
        if self.save_pending or type(self.on_open_with) ~= "function" then return true end
        self.on_open_with(self)
        return true
    end

    function MetadataEditor:onScreenResize()
        local requested_page = self.page or 1
        local requested_item = self.itemnumber
        self:init()
        if requested_item and self.item_table[requested_item] then
            self.itemnumber = requested_item
            self.page = self:getPageNumber(requested_item)
        else
            self.page = math.max(1, math.min(requested_page, self.page_num or 1))
        end
        self:updateItems(1, true)
        return false
    end

    function MetadataEditor:_refresh(key)
        self._metadata_focus_key = key
        self.item_table = self:_buildItems()
        self:_syncTitleAction()
        self:_updateMetadataHeader()
        local selected
        if key == "cover" or key == "filename"
                or (FIELD_SPECS[key] and key ~= "description") then
            key = "details"
        end
        for index, item in ipairs(self.item_table) do
            if item._metadata_key == key then selected = index break end
        end
        if selected then
            self.page = self:getPageNumber(selected)
            self.itemnumber = selected
        end
        self:updateItems(nil, false)
    end

    function MetadataEditor:_applyField(key, value)
        self.field_sources = self.field_sources or {}
        if key == "series" then
            self.draft.series_name = trim(value[1])
            local index = trim(value[2])
            self.draft.series_index = self.draft.series_name ~= "" and index or ""
        elseif FIELD_SPECS[key].list then
            self.draft[key] = normalize_list(value)
        else
            self.draft[key] = trim(value)
        end
        self.manual_fields[key] = true
        self.field_sources[key] = "manual"
        logger.dbg("draft field updated key=", key)
        self:_refresh(key)
    end

    function MetadataEditor:_confirmDialogClose(dialog, changed, apply)
        if not changed() then
            UIManager:close(dialog)
            return true
        end
        UIManager:show(MultiConfirmBox:new{
            text = _("You have unsaved changes."),
            cancel_text = _("Keep editing"),
            choice1_text = _("Discard"),
            choice1_callback = function() UIManager:close(dialog) end,
            choice2_text = _("Save"),
            choice2_callback = apply,
        })
        return true
    end

    function MetadataEditor:_editSeries()
        local seed = { self.draft.series_name, self.draft.series_index }
        local dialog
        local function apply()
            local values = dialog:getFields()
            local index = trim(values[2])
            if index ~= "" and not valid_number(index) then
                self:showError(_("Series position must be a number."))
                return
            end
            self:_applyField("series", values)
            UIManager:close(dialog)
        end
        local function changed()
            local values = dialog:getFields()
            return values[1] ~= seed[1] or values[2] ~= seed[2]
        end
        local function close() return self:_confirmDialogClose(dialog, changed, apply) end
        dialog = MultiInputDialog:new{
            title = _("Series"),
            fields = {
                { description = _("Name"), text = seed[1] },
                { description = _("Position"), text = seed[2] },
            },
            buttons = self:_fieldDialogButtons(
                function() UIManager:close(dialog) end, apply, "series"),
        }
        ZenModalClose.installDialog(dialog, close)
        UIManager:show(dialog)
        dialog:onShowKeyboard()
    end

    function MetadataEditor:_editField(key)
        if key == "series" then return self:_editSeries() end
        local spec = FIELD_SPECS[key]
        local seed = spec.list and join_list(self.draft[key], "\n") or self.draft[key]
        local dialog
        local function apply()
            local value = dialog:getInputText()
            if self.edits_embedded and (key == "title" or key == "language")
                    and trim(value) == "" then
                self:showError(key == "title"
                    and _("An EPUB title is required.")
                    or _("An EPUB language is required."))
                return
            end
            self:_applyField(key, value)
            UIManager:close(dialog)
        end
        local function changed() return dialog:getInputText() ~= seed end
        local function close() return self:_confirmDialogClose(dialog, changed, apply) end
        dialog = InputDialog:new{
            title = spec.label,
            input = seed,
            input_hint = spec.list and _("One per line") or spec.label,
            description = spec.list and _("Enter one value per line.") or nil,
            allow_newline = spec.list or spec.long,
            fullscreen = spec.long,
            condensed = spec.long,
            add_nav_bar = key ~= "description" and spec.long,
            use_available_height = spec.long,
            scroll_by_pan = spec.long,
            text_height = spec.list and Screen:scaleBySize(110) or nil,
            buttons = self:_fieldDialogButtons(
                function() UIManager:close(dialog) end, apply, key),
        }
        ZenModalClose.installDialog(dialog, close)
        UIManager:show(dialog)
        dialog:onShowKeyboard()
    end

    function MetadataEditor:applyHardcover(metadata, summary, source, source_label, only_key)
        local incoming = normalize_draft(metadata)
        source = trim(source)
        if source == "" then source = "hardcover" end
        only_key = FIELD_SPECS[only_key] and only_key or nil
        self.field_sources = self.field_sources or {}
        local applied, skipped = 0, 0
        for _i, key in ipairs(only_key and { only_key } or FIELD_ORDER) do
            if (key ~= "publisher" or self.edits_embedded) and has_value(key, incoming) then
                if not only_key
                        and (self.manual_fields[key] or self.field_sources[key] == "manual") then
                    skipped = skipped + 1
                elseif key == "series" then
                    self.draft.series_name = incoming.series_name
                    if only_key or incoming.series_index ~= "" then
                        self.draft.series_index = incoming.series_index
                    end
                    self.field_sources[key] = source
                    applied = applied + 1
                else
                    self.draft[key] = copy_value(incoming[key])
                    self.field_sources[key] = source
                    applied = applied + 1
                end
                if only_key then self.manual_fields[key] = nil end
            end
        end
        self.edition_summary = trim(summary)
        self.edition_provider = trim(source_label)
        if self.edition_provider == "" and source == "hardcover" then
            self.edition_provider = _("Hardcover")
        end
        logger.dbg("Provider draft merged source=", source,
            " applied=", applied, " retained=", skipped)
        self:_refresh()
        return skipped
    end

    function MetadataEditor:_openHardcover(only_key)
        if self.save_pending or type(self.on_hardcover) ~= "function" then return true end
        local metadata, summary = self.on_hardcover(self:getDraft(), self, only_key)
        if type(metadata) == "table" then
            self:applyHardcover(metadata, summary, nil, nil, only_key)
        elseif summary ~= nil then
            self:setEditionSummary(summary)
        end
        return true
    end
end
