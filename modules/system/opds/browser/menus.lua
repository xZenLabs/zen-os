-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- The catalog, facet and catalog-entry menus, and search.
return function(ctx)
    local _ = require("gettext")
    local Blitbuffer      = require("ffi/blitbuffer")
    local Font            = require("ui/font")
    local FrameContainer  = require("ui/widget/container/framecontainer")
    local Geom            = require("ui/geometry")
    local HGroup          = require("ui/widget/horizontalgroup")
    local HSpan           = require("ui/widget/horizontalspan")
    local InputContainer  = require("ui/widget/container/inputcontainer")
    local LineWidget      = require("ui/widget/linewidget")
    local Size            = require("ui/size")
    local TextWidget      = require("ui/widget/textwidget")
    local UIManager       = require("ui/uimanager")
    local VGroup          = require("ui/widget/verticalgroup")
    local VSpan           = require("ui/widget/verticalspan")
    local ZenModalClose   = require("common/ui/zen_modal_close")
    local CoverUtils      = require("common/books/cover_utils")
    local icons           = require("common/ui/icons/inline_icon_map")
    local apply_button_font = require("common/ui/library_button_font")
    local Device = require("device")
    local Screen = Device.screen
    local OPDSBrowser, _corner_radius = ctx.OPDSBrowser, ctx.corner_radius
    local get_opds_default_url, paintCornerBorderArcs = ctx.get_opds_default_url, ctx.paintCornerBorderArcs
    local paintCornerMasks, rounded_corners_enabled = ctx.paintCornerMasks, ctx.rounded_corners_enabled
    local set_opds_default_url = ctx.set_opds_default_url

    -- Anchor menus to the action button immediately left of Close.
    function OPDSBrowser:showOPDSMenu()
        local ButtonDialog = require("ui/widget/buttondialog")
        local dialog
        dialog = ButtonDialog:new{
            buttons = apply_button_font({
                {{ text = _("Add catalog"), align = "left",
                    callback = function()
                        UIManager:close(dialog); self:addEditCatalog()
                    end }},
                {},
                {{ text = _("Sync all catalogs"), align = "left",
                    callback = function()
                        UIManager:close(dialog)
                        self:runWhenConnected(function()
                            self.sync_force = false; self:checkSyncDownload()
                        end)
                    end }},
                {{ text = _("Force sync all catalogs"), align = "left",
                    callback = function()
                        UIManager:close(dialog)
                        self:runWhenConnected(function()
                            self.sync_force = true; self:checkSyncDownload()
                        end)
                    end }},
                {{ text = _("Set max number of files to sync"), align = "left",
                    callback = function() self:setMaxSyncDownload() end }},
                {{ text = _("Set sync folder"), align = "left",
                    callback = function() self:setSyncDir() end }},
                {{ text = _("Set file types to sync"), align = "left",
                    callback = function() self:setSyncFiletypes() end }},
            }),
            shrink_unneeded_width = true,
            anchor = function()
                return self.title_bar._zen_opds_action_button.image.dimen
            end,
        }
        UIManager:show(dialog)
    end

    function OPDSBrowser:showFacetMenu()
        local ButtonDialog = require("ui/widget/buttondialog")
        local ffiUtil      = require("ffi/util")
        local url_mod      = require("socket.url")
        local T            = ffiUtil.template
        local buttons      = {}
        local dialog
        local catalog_url  = self.paths[#self.paths].url

        table.insert(buttons, {{
            text = icons.add .. " " .. _("Add catalog"), align = "left",
            callback = function()
                UIManager:close(dialog); self:addSubCatalog(catalog_url)
            end,
        }})
        table.insert(buttons, {})

        if self.search_url then
            table.insert(buttons, {{
                text = icons.search .. " " .. _("Search"), align = "left",
                callback = function()
                    UIManager:close(dialog); self:searchCatalog(self.search_url)
                end,
            }})
            table.insert(buttons, {})
        end

        if self.facet_groups then
            for group_name, facets in ffiUtil.orderedPairs(self.facet_groups) do
                table.insert(buttons, {
                    { text = icons.filter .. " " .. group_name, enabled = false, align = "left" }
                })
                for __, link in ipairs(facets) do
                    local facet_text = link.title
                    if link["thr:count"] then
                        facet_text = T(_("%1 (%2)"), facet_text, link["thr:count"])
                    end
                    if link["opds:activeFacet"] == "true" then
                        facet_text = icons.check .. " " .. facet_text
                    end
                    table.insert(buttons, {{
                        text = facet_text, align = "left",
                        callback = function()
                            UIManager:close(dialog)
                            self:updateCatalog(url_mod.absolute(catalog_url, link.href))
                        end,
                    }})
                end
                table.insert(buttons, {})
            end
        end

        dialog = ButtonDialog:new{
            buttons = apply_button_font(buttons),
            shrink_unneeded_width = true,
            anchor = function()
                return self.title_bar._zen_opds_action_button.image.dimen
            end,
        }
        UIManager:show(dialog)
    end

    -- Keep the default URL in sync when a server's URL is changed via Edit.
    local orig_editCatalogFromInput = OPDSBrowser.editCatalogFromInput
    function OPDSBrowser:editCatalogFromInput(fields, item, no_refresh)
        local old_url = item and item.url
        orig_editCatalogFromInput(self, fields, item, no_refresh)
        if old_url then
            local saved_default = get_opds_default_url()
            if saved_default == old_url then
                local new_url = fields[2]:match("^%a+://") and fields[2] or "http://" .. fields[2]
                set_opds_default_url(new_url)
            end
        end
    end

    -- Hold on a root-list catalog entry: vertical single-column menu.
    function OPDSBrowser:onMenuHold(item)
        if #self.paths > 0 or item.idx == 1 then return true end
        local ButtonDialog   = require("ui/widget/buttondialog")
        local ConfirmBox     = require("ui/widget/confirmbox")
        local LeftContainer  = require("ui/widget/container/leftcontainer")
        local default_url    = get_opds_default_url()
        local is_default     = default_url == item.url

        -- Build the same cover+title header as showDownloads.
        local border      = CoverUtils.BORDER_SIZE
        local gap         = Screen:scaleBySize(8)
        local dlg_w       = math.floor(math.min(Screen:getWidth(), Screen:getHeight()) * 0.9)
        local avail_w     = dlg_w - 2 * (Size.border.window + Size.padding.button)
                                  - 2 * (Size.padding.default + Size.margin.default)
        local cover_h     = Screen:scaleBySize(120)
        local cover_w     = math.floor(cover_h * 2 / 3)
        local text_w      = math.max(avail_w - cover_w - 2 * border - gap, Screen:scaleBySize(60))
        local framed_h    = cover_h
        local CoverPlaceholder = InputContainer:extend{}
        function CoverPlaceholder:init()
            self.dimen = Geom:new{ w = cover_w, h = cover_h }
            self[1] = FrameContainer:new{
                bordersize = 0, padding = 0,
                LineWidget:new{
                    dimen = Geom:new{ w = cover_w, h = cover_h },
                    background = Blitbuffer.COLOR_LIGHT_GRAY,
                },
            }
        end
        function CoverPlaceholder:paintTo(bb, x, y)
            InputContainer.paintTo(self, bb, x, y)
            if not rounded_corners_enabled() then return end
            paintCornerMasks(bb, x, y, cover_w, cover_h, _corner_radius)
            paintCornerBorderArcs(bb, x, y, cover_w, cover_h,
                _corner_radius, border, Blitbuffer.COLOR_BLACK)
        end
        local framed_cover = CoverPlaceholder:new{}
        local vstack = VGroup:new{ align = "left" }
        table.insert(vstack, TextWidget:new{
            text = item.text or "", face = Font:getFace("cfont", 20),
            bold = true, max_width = text_w,
        })
        if item.mandatory and tostring(item.mandatory) ~= "" then
            table.insert(vstack, VSpan:new{ width = Screen:scaleBySize(3) })
            table.insert(vstack, TextWidget:new{
                text = tostring(item.mandatory), face = Font:getFace("cfont", 14),
                fgcolor = Blitbuffer.COLOR_DARK_GRAY, max_width = text_w,
            })
        end
        local header = LeftContainer:new{
            dimen = Geom:new{ w = avail_w, h = framed_h },
            HGroup:new{
                align = "center",
                framed_cover,
                HSpan:new{ width = gap },
                vstack,
            },
        }

        local dialog
        dialog = ButtonDialog:new{
            _added_widgets = { header },
            buttons = apply_button_font({
                {{ text = icons.sync .. "  " .. _("Sync"), align = "left",
                    callback = function()
                        UIManager:close(dialog)
                        self:runWhenConnected(function()
                            self.sync_force = false
                            self:checkSyncDownload(item.idx)
                        end)
                    end }},
                {{ text = icons.sync .. "  " .. _("Force sync"), align = "left",
                    callback = function()
                        UIManager:close(dialog)
                        self:runWhenConnected(function()
                            self.sync_force = true
                            self:checkSyncDownload(item.idx)
                        end)
                    end }},
                {},
                {{ text = is_default
                            and (icons.fav_remove .. "  " .. _("Remove default"))
                            or  (icons.fav_add .. "  " .. _("Set as default")),
                    align = "left",
                    callback = function()
                        UIManager:close(dialog)
                        if is_default then
                            set_opds_default_url()
                        else
                            set_opds_default_url(item.url)
                        end
                    end }},
                {},
                {{ text = icons.edit .. "  " .. _("Edit"), align = "left",
                    callback = function()
                        UIManager:close(dialog)
                        self:addEditCatalog(item)
                    end }},
                {},
                {{ text = icons.delete .. "  " .. _("Delete"), align = "left",
                    callback = function()
                        UIManager:show(ConfirmBox:new{
                            text     = _("Delete OPDS catalog?"),
                            ok_text  = _("Delete"),
                            ok_callback = function()
                                UIManager:close(dialog)
                                self:deleteCatalog(item)
                            end,
                        })
                    end }},
            }),
        }
        UIManager:show(dialog)
        return true
    end

    -- Custom search dialog matching library search.lua style.
    function OPDSBrowser:searchCatalog(item_url)
        local InputDialog  = require("ui/widget/inputdialog")
        local util         = require("util")
        local catalog_name = self.catalog_title or self.root_catalog_title or ""
        local browser      = self
        local dialog
        local function _doSearch()
            local search_str = util.urlEncode(dialog:getInputText())
            if search_str == "" then return end
            UIManager:close(dialog)
            browser.catalog_title = _("Search results")
            local search_url = item_url:gsub("%%s", function() return search_str end)
            browser:updateCatalog(search_url)
        end
        local orig_onTap = InputDialog.onTap
        dialog = InputDialog:new{
            title                       = _("Search") .. (catalog_name ~= "" and " " .. catalog_name or ""),
            input_hint                  = _("Alexandre Dumas"),
            buttons = {{
                {
                    text             = icons.search .. " " .. _("Search"),
                    is_enter_default = true,
                    callback         = _doSearch,
                },
            }},
        }
        ZenModalClose.installDialog(dialog, function() UIManager:close(dialog) end)
        -- Close keyboard + dialog on outside tap (mirrors library search).
        function dialog:onTap(arg, ges)
            if self.deny_keyboard_hiding then return end
            if self:isKeyboardVisible() then
                local kb = self._input_widget and self._input_widget.keyboard
                if kb and kb.dimen and ges.pos:notIntersectWith(kb.dimen)
                        and ges.pos:notIntersectWith(self.dialog_frame.dimen) then
                    self:onCloseKeyboard()
                    UIManager:close(self)
                    return true
                end
                return orig_onTap(self, arg, ges)
            else
                if ges.pos:notIntersectWith(self.dialog_frame.dimen) then
                    UIManager:close(self)
                    return true
                end
            end
        end
        UIManager:show(dialog)
        dialog:onShowKeyboard()
    end
end
