-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- The download dialog: cover, title and author over the formats and the download folder.
return function(ctx)
    local _ = require("gettext")
    local BD              = require("ui/bidi")
    local Blitbuffer      = require("ffi/blitbuffer")
    local Font            = require("ui/font")
    local FrameContainer  = require("ui/widget/container/framecontainer")
    local FFIUtil         = require("ffi/util")
    local Geom            = require("ui/geometry")
    local HGroup          = require("ui/widget/horizontalgroup")
    local HSpan           = require("ui/widget/horizontalspan")
    local ImageWidget     = require("ui/widget/imagewidget")
    local LineWidget      = require("ui/widget/linewidget")
    local Size            = require("ui/size")
    local TextWidget      = require("ui/widget/textwidget")
    local UIManager       = require("ui/uimanager")
    local VGroup          = require("ui/widget/verticalgroup")
    local VSpan           = require("ui/widget/verticalspan")
    local CoverUtils      = require("common/books/cover_utils")
    local icons           = require("common/ui/icons/inline_icon_map")
    local apply_button_font = require("common/ui/library_button_font")
    local lfs             = require("libs/libkoreader-lfs")
    local Device = require("device")
    local Screen = Device.screen
    local OPDSBrowser, _corner_radius, _dl_pending = ctx.OPDSBrowser, ctx.corner_radius, ctx.dl_pending
    local downloaded_file, paintCornerBorderArcs = ctx.downloaded_file, ctx.paintCornerBorderArcs
    local paintCornerMasks, queue_download = ctx.paintCornerMasks, ctx.queue_download
    local rounded_corners_enabled = ctx.rounded_corners_enabled


    function OPDSBrowser:getCurrentDownloadDir()
        if self.sync then return self.settings.sync_dir end
        return G_reader_settings:readSetting("download_dir")
            or G_reader_settings:readSetting("lastdir")
            or require("device").home_dir
            or "/"
    end

    -- Left-aligned context-style download dialog with cover/title/author header.
    function OPDSBrowser:showDownloads(item)
        local acquisitions = item.acquisitions
        local filename, download_identity = self:getFileName(item)

        local ButtonDialog   = require("ui/widget/buttondialog")
        local ConfirmBox     = require("ui/widget/confirmbox")
        local LeftContainer  = require("ui/widget/container/leftcontainer")
        local Notification   = require("ui/widget/notification")
        local OPDSPSE        = require("opdspse")
        local TextViewer     = require("ui/widget/textviewer")
        local url_mod        = require("socket.url")
        local util           = require("util")

        local current_dir = self:getCurrentDownloadDir()

        -- Header geometry: exact inner-content width formula matching context_menu.lua.
        local border  = CoverUtils.BORDER_SIZE
        local gap     = Screen:scaleBySize(8)
        local dlg_w   = math.floor(math.min(Screen:getWidth(), Screen:getHeight()) * 0.9)
        local avail_w = dlg_w - 2 * (Size.border.window + Size.padding.button)
                               - 2 * (Size.padding.default + Size.margin.default)
        local cover_h        = Screen:scaleBySize(120)
        local cover_w        = math.floor(cover_h * 2 / 3)
        local framed_cover_w = cover_w + 2 * border
        local text_w         = math.max(avail_w - framed_cover_w - gap, Screen:scaleBySize(60))
        local framed_h       = cover_h + 2 * border

        local cover_inner
        if item.cover_bb then
            cover_inner = ImageWidget:new{
                image = item.cover_bb, width = cover_w, height = cover_h,
                image_disposable = false,
            }
        else
            cover_inner = LineWidget:new{
                dimen = Geom:new{ w = cover_w, h = cover_h },
                background = Blitbuffer.COLOR_LIGHT_GRAY,
            }
        end
        local framed_cover = FrameContainer:new{
            bordersize = border, padding = 0,
            cover_inner,
        }
        function framed_cover:paintTo(bb, x, y)
            FrameContainer.paintTo(self, bb, x, y)
            if not rounded_corners_enabled() then return end
            local w, h = self.dimen.w, self.dimen.h
            paintCornerMasks(bb, x, y, w, h, _corner_radius)
            paintCornerBorderArcs(bb, x, y, w, h,
                _corner_radius, border, Blitbuffer.COLOR_BLACK)
        end

        -- Text stack: sizes/spacing match context_menu.lua (cfont 20/17/14).
        local vstack = VGroup:new{ align = "left" }
        table.insert(vstack, TextWidget:new{
            text = item.title or item.text or "", face = Font:getFace("cfont", 20),
            bold = true, max_width = text_w,
        })
        local author = item.author
        if type(author) == "table" then
            author = (author.name or (author[1] and author[1].name)) or nil
        end
        if author and author ~= "" then
            table.insert(vstack, VSpan:new{ width = Screen:scaleBySize(2) })
            table.insert(vstack, TextWidget:new{
                text = author, face = Font:getFace("cfont", 17),
                max_width = text_w,
            })
        end
        local mandatory = item.mandatory and tostring(item.mandatory) or nil
        if mandatory and mandatory ~= "" then
            table.insert(vstack, VSpan:new{ width = Screen:scaleBySize(3) })
            table.insert(vstack, TextWidget:new{
                text = mandatory, face = Font:getFace("cfont", 14),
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

        local buttons = {}
        local identity = download_identity or filename
        local pending = identity and _dl_pending[identity]
        local local_file = not pending and item._zen_opds_downloaded and downloaded_file(self, item)
        if local_file then
            table.insert(buttons, {{ text = icons.reading .. "  " .. _("Read now"), align = "left", bold = true,
                callback = function()
                    UIManager:close(self.download_dialog)
                    local mgr = self._manager
                    if mgr then mgr.last_downloaded_file = nil end
                    if not (self.close_callback and pcall(self.close_callback)) then
                        UIManager:close(self)
                    end
                    local ui = mgr and mgr.ui
                    if ui then
                        if ui.document then
                            ui:switchDocument(local_file)
                        else
                            ui:openFile(local_file)
                        end
                    end
                end,
            }})
        end

        local function enqueue(path, href)
            queue_download{
                browser = self, identity = identity or path, path = path, url = href,
                username = self.root_catalog_username, password = self.root_catalog_password,
                title = item.title or item.text,
            }
        end

        for _i, acq in ipairs(acquisitions) do
            if acq.count then
                local a = acq
                table.insert(buttons, {{ text = icons.page_browser .. "  " .. _("Page stream"), align = "left", bold = true,
                    callback = function()
                        UIManager:close(self.download_dialog)
                        OPDSPSE:streamPages(a.href, a.count, false,
                            self.root_catalog_username, self.root_catalog_password)
                    end,
                }})
                table.insert(buttons, {{ text = icons.skip_forward .. "  " .. _("Stream from page"), align = "left", bold = true,
                    callback = function()
                        UIManager:close(self.download_dialog)
                        OPDSPSE:streamPages(a.href, a.count, true,
                            self.root_catalog_username, self.root_catalog_password)
                    end,
                }})
                if acq.last_read then
                    table.insert(buttons, {{ text = icons.history .. "  " .. _("Resume from page") .. " " .. acq.last_read, align = "left", bold = true,
                        callback = function()
                            UIManager:close(self.download_dialog)
                            OPDSPSE:streamPages(a.href, a.count, false,
                                self.root_catalog_username, self.root_catalog_password, a.last_read)
                        end,
                    }})
                end
            elseif acq.type ~= "borrow" then
                local filetype = OPDSBrowser.getFiletype(acq)
                if filetype then
                    local a  = acq
                    local fn = filename
                    table.insert(buttons, {{ text = icons.download .. "  " .. _( "Download") .. " " .. url_mod.unescape(a.title or string.upper(filetype)), align = "left", bold = true,
                        enabled = not pending,
                        callback = function()
                            UIManager:close(self.download_dialog)
                            self:runWhenConnected(function()
                                local p = self:getLocalDownloadPath(fn, filetype, a.href)
                                if not lfs.attributes(p) then return enqueue(p, a.href) end
                                UIManager:show(ConfirmBox:new{
                                    text = FFIUtil.template(_("The file %1 already exists. Do you want to overwrite it?"),
                                        BD.filepath(p)),
                                    ok_text = _("Overwrite"),
                                    ok_callback = function() enqueue(p, a.href) end,
                                })
                            end)
                        end,
                        hold_callback = function()
                            UIManager:close(self.download_dialog)
                            local p = self:getLocalDownloadPath(fn, filetype, a.href)
                            table.insert(self.downloads, {
                                file     = p, url = a.href,
                                info     = type(item.content) == "string"
                                           and util.htmlToPlainTextIfHtml(item.content) or "",
                                catalog  = self.root_catalog_title,
                                username = self.root_catalog_username,
                                password = self.root_catalog_password,
                            })
                            self._manager.updated = true
                            Notification:notify(_("Book added to download list"),
                                Notification.SOURCE_OTHER)
                        end,
                    }})
                end
            end
        end

        if type(item.content) == "string" then
            local content_ref = item.content
            local title_ref   = item.title or item.text
            table.insert(buttons, {{ text = icons.details .. "  " .. _("Description"), align = "left", bold = true,
                callback = function()
                    UIManager:show(TextViewer:new{
                        title = title_ref, title_multilines = true,
                        text  = util.htmlToPlainTextIfHtml(content_ref),
                        text_type = "book_info",
                    })
                end,
            }})
        end

        local item_ref = item
        table.insert(buttons, {{ text = icons.folder_open .. "  " .. _("Change folder"), align = "left", bold = true,
            callback = function()
                UIManager:close(self.download_dialog)
                require("ui/downloadmgr"):new{
                    onConfirm = function(path)
                        G_reader_settings:saveSetting("download_dir", path)
                        self:showDownloads(item_ref)
                    end,
                }:chooseDir(current_dir)
            end,
        }})

        self.download_dialog = ButtonDialog:new{
            _added_widgets = { header },
            buttons        = apply_button_font(buttons),
        }
        UIManager:show(self.download_dialog)
    end
end
