local BD = require("ui/bidi")
local Blitbuffer = require("ffi/blitbuffer")
local Event = require("ui/event")
local Screen = require("device").screen

local SETTING_KEY = "zen_breadcrumb_pins"
local MAX_HISTORY = 3
local MAX_SHOWN = 2

local M = {}

local function get_doc_settings(ui)
    local doc = ui and ui.doc_settings
    if doc and type(doc.readSetting) == "function" and type(doc.saveSetting) == "function" then
        return doc
    end
    return nil
end

local function load_raw(ui)
    local ds = get_doc_settings(ui)
    if not ds then return nil end
    local data = ds:readSetting(SETTING_KEY)
    if type(data) ~= "table" then return nil end
    return data
end

local function save_raw(ui, data)
    local ds = get_doc_settings(ui)
    if not ds then return false end
    ds:saveSetting(SETTING_KEY, data)
    return true
end

local function same_pin(a, b)
    if not a or not b then return false end
    if a.xpointer and b.xpointer then return a.xpointer == b.xpointer end
    return a.page == b.page
end

local function resolve_page(ui, pin, total_pages)
    if not pin then return nil end
    local page = pin.page
    local doc = ui and ui.document
    if ui and ui.rolling and pin.xpointer and doc and type(doc.getPageFromXPointer) == "function" then
        local ok, resolved = pcall(doc.getPageFromXPointer, doc, pin.xpointer)
        if ok and type(resolved) == "number" and resolved >= 1 then
            page = resolved
        end
    end
    if type(page) ~= "number" or page < 1 then return nil end
    if type(total_pages) == "number" and total_pages >= 1 and page > total_pages then
        page = total_pages
    end
    return page
end

function M.isEnabled(zen_plugin)
    local cfg = zen_plugin and zen_plugin.config and zen_plugin.config.reader_footer
    return type(cfg) == "table" and cfg.breadcrumb_pins == true
end

-- Stores up to 3 recent jump origins so 2 distinct history pins remain even when one matches the current page.
function M.recordJump(ui, from_page, to_page, from_xpointer)
    if type(from_page) ~= "number" or type(to_page) ~= "number" then return false end
    if from_page < 1 or to_page < 1 then return false end
    -- Ignore normal sequential page turns; only record actual jumps.
    if math.abs(to_page - from_page) <= 1 then return false end

    local pin = {
        page = from_page,
        xpointer = (ui and ui.rolling and type(from_xpointer) == "string" and from_xpointer ~= "")
            and from_xpointer or nil,
    }

    local data = load_raw(ui) or { history = {} }
    local old_history = type(data.history) == "table" and data.history or {}

    local next_history = { pin }
    for _i, existing in ipairs(old_history) do
        if #next_history >= MAX_HISTORY then break end
        if not same_pin(existing, pin) then
            next_history[#next_history + 1] = existing
        end
    end

    return save_raw(ui, { history = next_history })
end

function M.getPins(ui, total_pages, flow_opts)
    local data = load_raw(ui)
    if not data then return {} end
    local history = type(data.history) == "table" and data.history or {}
    local doc = ui and ui.document
    local use_flow = type(flow_opts) == "table" and flow_opts.use_flow == true
        and doc and type(doc.getPageFlow) == "function"
        and type(doc.getPageNumberInFlow) == "function"
        and type(doc.getTotalPagesInFlow) == "function"
    local cur_flow = use_flow and flow_opts.current_flow or nil
    local flow_total = use_flow and cur_flow and doc:getTotalPagesInFlow(cur_flow) or nil
    local exclude_page = type(flow_opts) == "table" and flow_opts.exclude_page or nil
    local denom = (type(total_pages) == "number" and total_pages > 1) and (total_pages - 1) or 1
    local out, seen = {}, {}

    for _i, pin in ipairs(history) do
        if #out >= MAX_SHOWN then break end
        local page = resolve_page(ui, pin, total_pages)
        if page and page ~= exclude_page and not seen[page] then
            local pct
            if use_flow and cur_flow and flow_total and flow_total >= 1 then
                if doc:getPageFlow(page) == cur_flow then
                    local flow_page = doc:getPageNumberInFlow(page)
                    local flow_denom = flow_total > 1 and (flow_total - 1) or 1
                    pct = math.max(0, math.min(1, (flow_page - 1) / flow_denom))
                end
            else
                pct = math.max(0, math.min(1, (page - 1) / denom))
            end
            if pct then
                seen[page] = true
                -- is_origin marks the most recent returned pin so it renders darker/clearer.
                out[#out + 1] = {
                    page = page,
                    xpointer = pin.xpointer,
                    is_origin = (#out == 0),
                    pct = pct,
                }
            end
        end
    end
    return out
end

function M.clear(ui)
    local ds = get_doc_settings(ui)
    if not ds then return false end
    ds:saveSetting(SETTING_KEY, nil)
    return true
end

local function pin_center_x(bar, x, w, pin)
    local mirrored = BD.mirroredUILayout()
    if bar.invert_direction then mirrored = not mirrored end
    local inset_h = (bar.margin_h or 0) + (bar.bordersize or 0)
    local fill_x = x + inset_h
    local fill_w = math.max(0, w - 2 * inset_h)
    local frac = mirrored and (1 - pin.pct) or pin.pct
    return fill_x + math.floor(fill_w * frac + 0.5)
end

function M.paintPins(bar, bb, x, y, pins)
    if type(pins) ~= "table" or #pins == 0 then return end
    local size = bar:getSize()
    if size.w == 0 or size.h == 0 then return end
    local base_r = math.max(Screen:scaleBySize(3), math.floor(size.h * 0.45))
    local cy = y + math.floor(size.h / 2)

    -- Draw older pin first, then immediately previous pin on top.
    for pass = 1, 2 do
        local draw_prev = (pass == 2)
        for _i, pin in ipairs(pins) do
            if pin.is_origin == draw_prev then
                local cx = pin_center_x(bar, x, size.w, pin)
                local r = draw_prev and (base_r + Screen:scaleBySize(1)) or base_r
                local d = 2 * r
                local color = draw_prev and Blitbuffer.COLOR_BLACK or Blitbuffer.COLOR_DARK_GRAY
                bb:paintRoundedRect(cx - r, cy - r, d, d, color, r)
            end
        end
    end
end

function M.findTappedPin(bar, ges, pins)
    if not bar or not bar.dimen or not ges or not ges.pos then return nil end
    if type(pins) ~= "table" or #pins == 0 then return nil end
    local hit_r = Screen:scaleBySize(14)
    local d = bar.dimen
    if ges.pos.y < d.y - hit_r or ges.pos.y > d.y + d.h + hit_r then
        return nil
    end
    local best, best_dist = nil, hit_r + 1
    for _i, pin in ipairs(pins) do
        local cx = pin_center_x(bar, d.x, d.w, pin)
        local dist = math.abs(ges.pos.x - cx)
        if dist <= hit_r and (dist < best_dist or (dist == best_dist and pin.is_origin)) then
            best = pin
            best_dist = dist
        end
    end
    return best
end

function M.gotoPin(ui, pin)
    if not ui or not pin then return false end
    local has_xpointer = ui.rolling and pin.xpointer
    if not has_xpointer and type(pin.page) ~= "number" then return false end
    if ui.link and type(ui.link.addCurrentLocationToStack) == "function" then
        ui.link:addCurrentLocationToStack()
    end
    if has_xpointer then
        ui:handleEvent(Event:new("GotoXPointer", pin.xpointer))
        return true
    end
    ui:handleEvent(Event:new("GotoPage", pin.page))
    return true
end

return M
