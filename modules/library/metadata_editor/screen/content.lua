-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Metadata editor screen part: the rows, book details, description, cover comparison and title bar.
return function(MetadataEditor, ctx)
    local BD = require("ui/bidi")
    local Blitbuffer = require("ffi/blitbuffer")
    local CenterContainer = require("ui/widget/container/centercontainer")
    local Device = require("device")
    local Font = require("ui/font")
    local Geom = require("ui/geometry")
    local HorizontalGroup = require("ui/widget/horizontalgroup")
    local HorizontalSpan = require("ui/widget/horizontalspan")
    local LeftContainer = require("ui/widget/container/leftcontainer")
    local TextBoxWidget = require("ui/widget/textboxwidget")
    local TextWidget = require("ui/widget/textwidget")
    local UIManager = require("ui/uimanager")
    local VerticalGroup = require("ui/widget/verticalgroup")
    local VerticalSpan = require("ui/widget/verticalspan")
    local CoverUtils = require("common/books/cover_utils")
    local IconItem = require("common/ui/icon_menu_item")
    local icons = require("common/ui/icons/inline_icon_map")
    local SolidCircle = require("common/ui/zen_solid_circle")
    local ZenSettingsTitleBar = require("common/ui/zen_settings_titlebar")
    local _ = require("gettext")
    local Screen = Device.screen
    local cover_thumbnail, FieldTap, preview = ctx.cover_thumbnail, ctx.FieldTap, ctx.preview
    local join_list, series_text, file_name, CoverTap = ctx.join_list, ctx.series_text, ctx.file_name, ctx.CoverTap

    function MetadataEditor:_buildItems()
        local items = {}
        local caret = BD.mirroredUILayout() and "chevron.left" or "chevron.right"
        items[#items + 1] = {
            text = _("Book details"),
            _zen_display_text = _("Book details"),
            _zen_settings_row = true,
            _zen_settings_content_func = function(width, height, face, enabled)
                return self:_bookDetailsContent(width, height, face, enabled)
            end,
            _zen_focus_border_only = true,
            _metadata_key = "details",
            callback = function() self:_editCover() end,
        }
        items[#items + 1] = {
            text = _("Description"),
            _zen_display_text = _("Description"),
            _zen_settings_row = true,
            _zen_settings_content_func = function(width, height, face, enabled)
                return self:_descriptionContent(width, height, face, enabled)
            end,
            _zen_focus_border_only = true,
            _zen_has_submenu = true,
            _zen_caret_icon = caret,
            _metadata_key = "description",
            callback = function() self:_editField("description") end,
        }
        return items
    end

    function MetadataEditor:_bookDetailsContent(width, height, _face, enabled)
        local pad = Screen:scaleBySize(12)
        local gap = Screen:scaleBySize(18)
        local cover_max_w = math.max(1, math.floor(width * 0.3))
        local cover_max_h = math.max(1, height - 2 * pad)
        local metadata_face = Font:getFace("xx_smallinfofont")
        local color = enabled and Blitbuffer.COLOR_BLACK or Blitbuffer.COLOR_DARK_GRAY
        local current = self.pending_cover and { file = self.pending_cover.path }
            or self.current_cover and { image = self.current_cover } or nil
        local thumbnail, thumb_w = cover_thumbnail(current, cover_max_w, cover_max_h,
            metadata_face, color)
        local text_w = math.max(1, width - IconItem.getSettingsLeftPadding()
            - thumb_w - gap - pad)
        local row_count = self.edits_embedded and 7 or 6
        local row_gap = Screen:scaleBySize(4)
        local row_h = math.max(1, math.min(Screen:scaleBySize(46),
            math.floor((height - 2 * pad - row_gap * (row_count - 1)) / row_count)))
        local label_gap = Screen:scaleBySize(6)
        local label_w = math.min(Screen:scaleBySize(82), math.floor(text_w * 0.25))
        local inputs_w = math.max(1, text_w - label_w - label_gap)
        local field_border = Screen:scaleBySize(1)
        local field_padding = Screen:scaleBySize(8)
        local field_h = math.max(1, row_h - Screen:scaleBySize(2))
        local details = VerticalGroup:new{ align = "left", HorizontalSpan:new{ width = text_w } }
        self._field_focus_rows = {}
        local function make_field(value, key)
            local inner_w = math.max(1, inputs_w - 2 * field_border)
            local field = FieldTap:new{
                editor = self,
                enabled = enabled,
                _metadata_key = key,
                callback = key == "filename"
                    and function() self:_editFilename() end
                    or function() self:_editField(key) end,
                SolidCircle:new{
                    width = inputs_w,
                    height = field_h,
                    radius = math.min(Screen:scaleBySize(7), math.floor(field_h / 2)),
                    bordersize = field_border,
                    background = Blitbuffer.COLOR_WHITE,
                    LeftContainer:new{
                        dimen = Geom:new{
                            w = inner_w,
                            h = math.max(1, field_h - 2 * field_border),
                        },
                        HorizontalGroup:new{
                            HorizontalSpan:new{ width = field_padding },
                            TextWidget:new{
                                text = preview(value),
                                max_width = math.max(1, inner_w - 2 * field_padding),
                                face = metadata_face,
                                fgcolor = color,
                                padding = 0,
                            },
                        },
                    },
                },
            }
            self._field_focus_rows[#self._field_focus_rows + 1] = { field }
            return field
        end
        local function add_row(label, key, value)
            local row = HorizontalGroup:new{
                align = "center",
                LeftContainer:new{
                    dimen = Geom:new{ w = label_w, h = row_h },
                    TextWidget:new{
                        text = label,
                        max_width = label_w,
                        face = metadata_face,
                        bold = true,
                        fgcolor = color,
                        padding = 0,
                    },
                },
                HorizontalSpan:new{ width = label_gap },
                make_field(value, key),
            }
            if #details > 1 then details[#details + 1] = VerticalSpan:new{ width = row_gap } end
            details[#details + 1] = row
        end
        add_row(_("Title"), "title", self.draft.title)
        add_row(_("Authors"), "authors", join_list(self.draft.authors))
        add_row(_("Series"), "series", series_text(self.draft))
        add_row(_("Genres"), "genres", join_list(self.draft.genres))
        add_row(_("Language"), "language", self.draft.language)
        if self.edits_embedded then add_row(_("Publisher"), "publisher", self.draft.publisher) end
        add_row(_("Filename"), "filename", file_name(self.file))
        self._cover_focus = CoverTap:new{
            editor = self,
            _metadata_key = "cover",
            thumbnail,
        }
        return CenterContainer:new{
            dimen = Geom:new{ w = width, h = height },
            HorizontalGroup:new{
                align = "center",
                allow_mirroring = false,
                HorizontalSpan:new{ width = IconItem.getSettingsLeftPadding() },
                self._cover_focus,
                HorizontalSpan:new{ width = gap },
                details,
            },
        }
    end

    function MetadataEditor:_descriptionContent(width, height, face, enabled)
        local left_pad = IconItem.getSettingsLeftPadding()
        local right_pad = Screen:scaleBySize(12)
        local vertical_pad = Screen:scaleBySize(12)
        local gap = Screen:scaleBySize(6)
        local color = enabled and Blitbuffer.COLOR_BLACK or Blitbuffer.COLOR_DARK_GRAY
        local text_w = math.max(1, width - left_pad - right_pad)
        local label = TextWidget:new{
            text = _("Description"),
            max_width = text_w,
            face = face,
            bold = true,
            fgcolor = color,
            padding = 0,
        }
        local preview_h = math.max(1, height - 2 * vertical_pad - label:getSize().h - gap)
        return CenterContainer:new{
            dimen = Geom:new{ w = width, h = height },
            HorizontalGroup:new{
                align = "center",
                HorizontalSpan:new{ width = left_pad },
                VerticalGroup:new{
                    align = "left",
                    label,
                    VerticalSpan:new{ width = gap },
                    TextBoxWidget:new{
                        text = preview(self.draft.description),
                        width = text_w,
                        height = preview_h,
                        face = Font:getFace("xx_smallinfofont"),
                        fgcolor = color,
                        alignment = "left",
                        alignment_strict = true,
                        height_overflow_show_ellipsis = true,
                    },
                },
            },
        }
    end

    function MetadataEditor:getCoverComparisonHeight()
        local gap = Screen:scaleBySize(20)
        local covers_w = math.floor(Screen:getWidth() * 0.75)
        local cover_w = math.max(1, math.floor((covers_w - gap) / 2))
        local ratio = math.max(0.1, CoverUtils.getRatio())
        return math.min(math.floor(Screen:getHeight() * 0.7),
            math.floor(cover_w / ratio) + Screen:scaleBySize(38))
    end

    function MetadataEditor:_coverComparisonContent(width, height)
        local gap = Screen:scaleBySize(20)
        local covers_w = math.floor(width * 0.75)
        local preview_w = math.max(1, math.floor((covers_w - gap) / 2))
        local available_h = math.max(1, height - Screen:scaleBySize(38))
        local face = Font:getFace("smallinfofont")
        local function preview_pair(label, source)
            local thumbnail = cover_thumbnail(source, preview_w, available_h,
                face, Blitbuffer.COLOR_BLACK)
            return CenterContainer:new{
                dimen = Geom:new{ w = preview_w, h = height },
                VerticalGroup:new{
                    align = "center",
                    TextWidget:new{ text = label, face = face, bold = true },
                    VerticalSpan:new{ width = Screen:scaleBySize(6) },
                    thumbnail,
                },
            }
        end
        local current = self.current_cover and { image = self.current_cover } or nil
        local pending = self.pending_cover and { file = self.pending_cover.path } or nil
        return CenterContainer:new{
            dimen = Geom:new{ w = width, h = height },
            HorizontalGroup:new{
                align = "center",
                allow_mirroring = false,
                preview_pair(_("Current"), current),
                HorizontalSpan:new{ width = gap },
                preview_pair(_("New"), pending),
            },
        }
    end

    function MetadataEditor:paintCoverComparison(bb, x, y, width, height)
        local content = self:_coverComparisonContent(width, height)
        content:paintTo(bb, x, y)
        content:free()
    end

    function MetadataEditor:showCoverFullscreen(x, width)
        local options = {
            fullscreen = true,
            with_title_bar = false,
        }
        if x < width / 2 then
            if not self.current_cover then return true end
            options.image = self.current_cover
            options.image_disposable = false
        else
            local path = self:getPendingCover()
            if not path then return true end
            options.file = path
        end
        local viewer = require("ui/widget/imageviewer"):new(options)
        viewer.onTap = function(viewer_self)
            viewer_self:onClose()
            return true
        end
        UIManager:show(viewer)
        return true
    end

    function MetadataEditor:_makeTitleBar()
        return ZenSettingsTitleBar:new{
            width = self.width,
            title = _("Edit metadata"),
            title_full_width = true,
            back_visible = true,
            search_visible = false,
            status_factory = function() end,
            show_parent = self,
            back_callback = function() return self:_requestClose(false) end,
            back_hold_callback = function() return self:_requestClose(false) end,
            close_callback = function() return self:_requestClose(true) end,
        }
    end

    function MetadataEditor:_syncTitleAction()
        local action
        if self:isDirty() and not self.save_pending then
            action = {
                text = icons.save .. "  " .. _("Save"),
                zen_button = true,
                filled = true,
                height = Screen:scaleBySize(36),
                padding_h = Screen:scaleBySize(16),
                text_font_size = 22,
                callback = function() return self:_save(false) end,
            }
        end
        self.title_bar:setAction(action)
        if self.layout then self.title_bar:installFocusLayout(self) end
    end
end
