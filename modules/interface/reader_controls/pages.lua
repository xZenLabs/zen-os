-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Reader controls part: pagination and the visible page.
return function(ctx)
    local Device = require("device")
    local Screen = Device.screen
    local FrameContainer = require("ui/widget/container/framecontainer")
    local CenterContainer = require("ui/widget/container/centercontainer")
    local LeftContainer = require("ui/widget/container/leftcontainer")
    local HorizontalGroup = require("ui/widget/horizontalgroup")
    local HorizontalSpan = require("ui/widget/horizontalspan")
    local VerticalSpan = require("ui/widget/verticalspan")
    local LineWidget = require("ui/widget/linewidget")
    local Geom = require("ui/geometry")
    local Blitbuffer = require("ffi/blitbuffer")
    local Dots = ctx.Dots

    -- Rows split into pages that fit the budget; frees the rows of hidden pages.
    local function paginate(p, widgets)
        local tm, state, embedded, settings_page, budget = p.tm, p.state, p.embedded, p.settings_page, p.budget
        local divider_h = Screen:scaleBySize(1)
        local divider_padding = tm._reader_controls_embedded and Screen:scaleBySize(1.5) or 0
        local body_pages, used = { {} }, 0
        for i, item in ipairs(widgets) do
            -- A heading starts a new page with the row it titles rather than end one alone.
            local titled = item.heading and widgets[i + 1]
            -- Divider padding is respread below, so only the line counts toward fit.
            if used > 0 and (settings_page and #body_pages[#body_pages] >= (titled and 2 or 3)
                    or used + divider_h + item.height + (titled and divider_h + titled.height or 0) > budget) then
                body_pages[#body_pages + 1] = {}; used = 0
            end
            local page = body_pages[#body_pages]
            page[#page + 1] = item
            used = used + (used > 0 and divider_h or 0) + item.height
        end
        state.page = math.max(1, math.min(state.page, #body_pages))
        local visible_items = body_pages[state.page]
        if embedded and #visible_items > 0 then
            -- Spread rows into spare pager space without changing pagination.
            local spare = budget - #visible_items * divider_h
            for _i, item in ipairs(visible_items) do spare = spare - item.height end
            divider_padding = math.max(0, math.min(divider_padding + Screen:scaleBySize(2),
                math.floor(spare / (#visible_items * 2 - 1))))
        end
        -- Only painted controls participate in gesture hit testing.
        for page_index, page_items in ipairs(body_pages) do
            if page_index ~= state.page then
                for _i, item in ipairs(page_items) do item.widget:free() end
            end
        end
        return divider_h, divider_padding, body_pages, visible_items
    end

    -- The visible page with dividers, pager, section tabs and the refs gestures use.
    local function fill_panel(p, divider_h, divider_padding, body_pages, visible_items)
        local tm, state, embedded, w, pad, refs, panel = p.tm, p.state, p.embedded, p.w, p.pad, p.refs, p.panel
        local header_widgets, icon_button, height = p.header_widgets, p.icon_button, p.height
        local footer_padding, size, section_layout = p.footer_padding, p.size, p.section_layout
        local section_gap, pager_height = p.section_gap, p.pager_height
        panel:resetLayout()
        if embedded then
            panel[#panel + 1] = VerticalSpan:new{ width = divider_h + divider_padding }
        end
        local visible = {}
        for _i, item in ipairs(visible_items) do
            if divider_h > 0 and _i > 1 then
                panel[#panel + 1] = FrameContainer:new{ bordersize = 0, padding = 0,
                    padding_top = divider_padding, padding_bottom = divider_padding,
                    LineWidget:new{ dimen = Geom:new{ w = w, h = divider_h },
                        background = Blitbuffer.COLOR_LIGHT_GRAY } }
            end
            panel[#panel + 1] = item.widget
            refs.layout_rows[#refs.layout_rows + 1] = item.layout
            for _j, widget in ipairs(item.layout) do visible[widget] = true end
        end
        for i = #refs.buttons, 1, -1 do
            local item = refs.buttons[i]
            if not header_widgets[item.widget] and not visible[item.widget] then table.remove(refs.buttons, i) end
        end
        for i = #refs.sliders, 1, -1 do
            local found = false
            for widget in pairs(visible) do if widget.slider == refs.sliders[i].slider then found = true; break end end
            if not found then table.remove(refs.sliders, i) end
        end
        refs.page, refs.page_num = state.page, #body_pages
        refs.goto_page = function(page)
            state.page = (page - 1) % #body_pages + 1
            tm:updateItems(1)
        end
        local pager_layout = {}
        if #body_pages > 1 then
            local previous = icon_button("chevron.left", function() refs.goto_page(state.page - 1) end,
                pager_layout, Screen:scaleBySize(28), pager_height)
            local next_button = icon_button("chevron.right", function() refs.goto_page(state.page + 1) end,
                pager_layout, Screen:scaleBySize(28), pager_height)
            refs.pager = LeftContainer:new{ dimen = Geom:new{ w = w, h = pager_height },
                HorizontalGroup:new{ HorizontalSpan:new{ width = pad }, previous,
                    Dots:new{ dimen = Geom:new{ w = w - pad * 2 - previous:getSize().w - next_button:getSize().w,
                        h = pager_height }, page = state.page, pages = #body_pages,
                        dot_size = Screen:scaleBySize(8) }, next_button, HorizontalSpan:new{ width = pad } } }
        end
        if tm._reader_controls_embedded then
            panel:resetLayout()
            panel[#panel + 1] = VerticalSpan:new{
                width = math.max(0, height - footer_padding - size(refs.pager)
                    - refs.section_tabs:getSize().h - section_gap - panel:getSize().h),
            }
            if refs.pager then panel[#panel + 1] = refs.pager end
            panel[#panel + 1] = VerticalSpan:new{ width = section_gap }
            panel[#panel + 1] = CenterContainer:new{ dimen = Geom:new{ w = w, h = refs.section_tabs:getSize().h },
                refs.section_tabs }
            panel[#panel + 1] = VerticalSpan:new{ width = footer_padding }
            refs.layout_rows[#refs.layout_rows + 1] = pager_layout
            refs.layout_rows[#refs.layout_rows + 1] = section_layout
        elseif refs.pager then
            panel[#panel + 1] = refs.pager
            refs.layout_rows[#refs.layout_rows + 1] = pager_layout
        end
        for i = #refs.swipe_zones, 2, -1 do
            local painted = false
            for _j, item in ipairs(body_pages[state.page]) do
                if item.widget == refs.swipe_zones[i].widget then painted = true; break end
            end
            if not painted then table.remove(refs.swipe_zones, i) end
        end
        panel:resetLayout()
        refs.view, refs.view_page = state.section, state.page -- Content swaps need a color clean refresh.
        return LeftContainer:new{ dimen = Geom:new{ w = w, h = panel:getSize().h }, panel }
    end

    ctx.paginate, ctx.fill_panel = paginate, fill_panel
end
