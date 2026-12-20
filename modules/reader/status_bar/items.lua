-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Header item fetchers (device state, book and page info) and the display parts of an ordered slot.
return function(ctx)
    local Blitbuffer = require("ffi/blitbuffer")
    local BatteryIcon = require("common/ui/battery_icon")
    local Device = require("device")
    local T = require("ffi/util").template
    local datetime = require("datetime")
    local UIManager = require("ui/uimanager")
    local zen_utils = require("common/core/utils")
    local icon_utils = require("common/ui/icons/icon_utils")
    local pin_icon = icon_utils.resolveLocalIcon(icon_utils.pluginDir(), "pin")
    local inline_icons = require("common/ui/icons/inline_icon_map")
    local WifiState = require("common/device/wifi_state")
    local _ = require("gettext")
    local Bluetooth = require("modules/interface/bluetooth/bluetooth")
    local Screen = Device.screen
    local References = require("modules/reader/references/api")
    local zen_plugin = ctx.plugin

    -- Caches for slow item fetchers

    local cached_ram_text,  cached_ram_time  = nil, 0

    local colors = {
        wifi_on = Blitbuffer.ColorRGB32(0x33, 0x99, 0xFF, 0xFF),
        wifi_searching = Blitbuffer.COLOR_DARK_GRAY,
        wifi_off = Blitbuffer.ColorRGB32(0xDD, 0x33, 0x33, 0xFF),
        resource = Blitbuffer.ColorRGB32(0x33, 0xAA, 0x55, 0xFF),
        frontlight = Blitbuffer.ColorRGB32(0xFF, 0xAA, 0x00, 0xFF),
        battery_high = Blitbuffer.ColorRGB32(0x33, 0xAA, 0x55, 0xFF),
        battery_mid = Blitbuffer.ColorRGB32(0xFF, 0xAA, 0x00, 0xFF),
        battery_low = Blitbuffer.ColorRGB32(0xDD, 0x33, 0x33, 0xFF),
    }

    -- Item fetchers return (primary_text, suffix_or_nil)

    local function getWifiItem()
        local state = WifiState.get()
        if not state then return nil end
        if state == "searching" then
            return inline_icons.wifi_on, nil, colors.wifi_searching, true
        end
        if state == "on" then
            return inline_icons.wifi_on, nil, colors.wifi_on
        end
        local cfg = zen_plugin and zen_plugin.config and zen_plugin.config.reader_top_status_bar
        if type(cfg) == "table" and cfg.wifi_hide_when_off == true then return nil end
        return inline_icons.wifi_off, nil, colors.wifi_off
    end

    local function getBluetoothItem()
        if Bluetooth.isChanging and Bluetooth.isChanging() then
            return inline_icons.bluetooth_on, nil, colors.wifi_searching, true
        end
        local get_state = Bluetooth.getCachedState or Bluetooth.getState
        if get_state() then
            return inline_icons.bluetooth_on, nil, colors.wifi_on
        end
    end

    local function getRamItem()
        local now = os.time()
        if cached_ram_text and (now - cached_ram_time) < 30 then
            return inline_icons.settings_ram, " " .. cached_ram_text, colors.resource
        end
        local statm = io.open("/proc/self/statm", "r")
        if statm then
            local rss_pages = select(2, statm:read("*number", "*number"))
            statm:close()
            if rss_pages then
                cached_ram_text = string.format("%dM", math.floor(rss_pages / 256))
                cached_ram_time = now
                return inline_icons.settings_ram, " " .. cached_ram_text, colors.resource
            end
        end
        return inline_icons.settings_ram, " ?M", colors.resource
    end

    -- df runs once on first paint, then after a page-turn refresh when stale (getDiskFreeText caches 5 min).
    local disk_text, disk_at
    local function getDiskItem()
        local now = os.time()
        if not disk_text then
            disk_text, disk_at = zen_utils.getDiskFreeText() or "?", now
        elseif not ctx.disk_refresh and now - disk_at >= 300 then
            ctx.disk_refresh = function()
                ctx.disk_refresh = nil
                disk_text, disk_at = zen_utils.getDiskFreeText() or "?", os.time()
                ctx.repaintActiveHeaderSlots({ "disk" })
            end
            UIManager:nextTick(ctx.disk_refresh)
        end
        return inline_icons.settings_storage, " " .. disk_text, colors.resource
    end

    local function getFrontlightItem()
        local powerd = Device:getPowerDevice()
        if not powerd then return nil end
        if powerd:isFrontlightOn() then
            return "\xe2\x98\xbc", string.format(" %d", powerd:frontlightIntensity()), colors.frontlight
        end
        return "\xe2\x98\xbc", " " .. _("Off"), colors.frontlight
    end

    -- Icon is BatteryIcon's state key; buildSlotWidgets draws the icon for battery entries.
    local function getBatteryState()
        local key = BatteryIcon.stateKey()
        if not key then return nil end
        local batt_lvl = Device:getPowerDevice():getCapacity()
        local color = batt_lvl >= 50 and colors.battery_high
            or batt_lvl >= 20 and colors.battery_mid or colors.battery_low
        return key, batt_lvl, color
    end

    local function getBatteryItem()
        local symbol, level, color = getBatteryState()
        if not symbol then return nil end
        local cfg = zen_plugin and zen_plugin.config and zen_plugin.config.reader_top_status_bar
        if type(cfg) == "table" and cfg.battery_hide_percent == true then return symbol, nil, color end
        return symbol, level .. "%", color
    end

    local function getBatteryIconItem()
        local symbol, level, color = getBatteryState()
        if not symbol or level == nil then return nil end
        return symbol, nil, color
    end

    local function getBatteryPercentItem()
        local symbol, level = getBatteryState()
        if not symbol then return nil end
        return level .. "%", nil
    end

    local function getTimeItem()
        local use_12h = G_reader_settings:isTrue("twelve_hour_clock")
        return datetime.secondsToHour(os.time(), use_12h) or "", nil
    end

    local function getCustomTextItem()
        local cfg = zen_plugin and zen_plugin.config and zen_plugin.config.reader_top_status_bar
        local text = type(cfg) == "table" and cfg.custom_text
        if not text or text == "" then text = Device.model or "ZenOS" end
        return text ~= "" and text or nil, nil
    end

    local function getIncognitoItem()
        local features = zen_plugin and zen_plugin.config and zen_plugin.config.features
        if type(features) == "table" and features.incognito_mode == true then
            return inline_icons.incognito, nil
        end
        return nil
    end

    -- doc_ctx is the ReaderView; its .ui.doc_props has title/authors, .ui.toc has chapter.
    local function getBookTitleItem(doc_ctx)
        if not doc_ctx or not doc_ctx.ui then return nil end
        local props = doc_ctx.ui.doc_props
        local title = props and props.title
        if not title or title == "" then return nil end
        return zen_utils.truncateUtf8(title, 40, "..."), nil
    end

    local function getAuthorItem(doc_ctx)
        if not doc_ctx or not doc_ctx.ui then return nil end
        local props = doc_ctx.ui.doc_props
        local authors = props and props.authors
        if not authors or authors == "" then return nil end
        return zen_utils.truncateUtf8(authors, 30, "..."), nil
    end

    local function getChapterItem(doc_ctx)
        if not doc_ctx or not doc_ctx.ui then return nil end
        local toc = doc_ctx.ui.toc
        if not toc then return nil end
        local chapter = toc:getTocTitleOfCurrentPage()
        if not chapter or chapter == "" then return nil end
        return zen_utils.truncateUtf8(chapter, 35, "..."), nil
    end

    local function getFooter(doc_ctx)
        if doc_ctx and doc_ctx.footer and doc_ctx.footer.ui then
            return doc_ctx.footer
        end
        return doc_ctx and doc_ctx.ui and doc_ctx.ui.view and doc_ctx.ui.view.footer or nil
    end

    local function getPageInfo(doc_ctx)
        local footer = getFooter(doc_ctx)
        local ui = (footer and footer.ui) or (doc_ctx and doc_ctx.ui)
        local document = ui and ui.document or (doc_ctx and doc_ctx.document)
        if not document then return nil end

        local pageno = footer and tonumber(footer.pageno)
        local pages = footer and tonumber(footer.pages)
        if not pageno and type(document.getCurrentPage) == "function" then
            pageno = tonumber(document:getCurrentPage())
        end
        if not pages and type(document.getPageCount) == "function" then
            pages = tonumber(document:getPageCount())
        end
        if not (pageno and pages and pages > 0) then return nil end

        if ui and ui.pagemap and type(ui.pagemap.wantsPageLabels) == "function"
                and ui.pagemap:wantsPageLabels() then
            return ui.pagemap:getCurrentPageLabel(true),
                ui.pagemap:getLastPageLabel(true), pageno, pages
        end

        if type(document.hasHiddenFlows) == "function" and document:hasHiddenFlows() then
            local flow = document:getPageFlow(pageno)
            local page = document:getPageNumberInFlow(pageno)
            local flow_pages = document:getTotalPagesInFlow(flow)
            if page and flow_pages then
                if flow == 0 then
                    return page, flow_pages, page, flow_pages
                end
                return ("[%d"):format(page), ("%d]%d"):format(flow_pages, flow), page, flow_pages
            end
        end

        return pageno, pages, pageno, pages
    end

    local function getDisplayPageInfo(doc_ctx)
        local current, total, pageno = getPageInfo(doc_ctx)
        local cfg = zen_plugin and zen_plugin.config and zen_plugin.config.reader_top_status_bar
        if type(cfg) ~= "table" or cfg.page_count_scope ~= "chapter" then
            return current, total
        end
        local toc = doc_ctx and doc_ctx.ui and doc_ctx.ui.toc
        if not (toc and pageno and type(toc.getChapterPagesDone) == "function"
                and type(toc.getChapterPageCount) == "function") then
            return current, total
        end
        local done = toc:getChapterPagesDone(pageno)
        local count = toc:getChapterPageCount(pageno)
        if done == nil or not count or count <= 0 then return current, total end
        return done + 1, count
    end

    local function getPageProgressItem(doc_ctx)
        local current, total = getDisplayPageInfo(doc_ctx)
        if current == nil or total == nil then return nil end
        local cfg = zen_plugin and zen_plugin.config and zen_plugin.config.reader_top_status_bar
        if type(cfg) == "table" and cfg.page_separator == "of" then
            return T(_("%1 of %2"), current, total), nil
        end
        return ("%s / %s"):format(current, total), nil
    end

    local function getCurrentPageItem(doc_ctx)
        local current = getDisplayPageInfo(doc_ctx)
        return current ~= nil and tostring(current) or nil, nil
    end

    local function getTotalPagesItem(doc_ctx)
        local total = select(2, getDisplayPageInfo(doc_ctx))
        return total ~= nil and tostring(total) or nil, nil
    end

    local function getProgressRatio(doc_ctx)
        local footer = getFooter(doc_ctx)
        local percent = footer and tonumber(footer.percent_finished)
        if not percent and footer and type(footer.getBookProgress) == "function" then
            local ok, value = pcall(footer.getBookProgress, footer)
            percent = ok and tonumber(value) or nil
        end
        if not percent then
            local pageno, pages = select(3, getPageInfo(doc_ctx))
            if pageno and pages and pages > 0 then
                percent = pageno / pages
            end
        end
        if not percent then return nil end
        if percent < 0 then percent = 0 elseif percent > 1 then percent = 1 end
        return percent
    end

    local function getProgressPercentItem(doc_ctx)
        local percent = getProgressRatio(doc_ctx)
        if not percent then return nil end
        local footer = getFooter(doc_ctx)
        local digits = footer and footer.settings and footer.settings.progress_pct_format or "0"
        return ("%." .. digits .. "f%%"):format(percent * 100), nil
    end

    local function getPinItem(doc_ctx)
        local ui = doc_ctx and doc_ctx.ui
        if References.enabled(ui) and References.isPinned(ui, ui:getCurrentPage()) then
            return pin_icon
        end
    end

    local item_fetchers = {
        pin         = getPinItem,
        wifi        = getWifiItem,
        bluetooth   = getBluetoothItem,
        incognito   = getIncognitoItem,
        disk        = getDiskItem,
        ram         = getRamItem,
        frontlight  = getFrontlightItem,
        battery     = getBatteryItem,
        battery_icon = getBatteryIconItem,
        battery_percent = getBatteryPercentItem,
        time        = getTimeItem,
        custom_text = getCustomTextItem,
        book_title  = getBookTitleItem,
        author      = getAuthorItem,
        chapter     = getChapterItem,
        progress_percent = getProgressPercentItem,
        current_page     = getCurrentPageItem,
        total_pages      = getTotalPagesItem,
        page_progress    = getPageProgressItem,
    }

    -- Returns display-ready icon/label parts for an ordered slot.
    local function collectItemTexts(order, doc_ctx)
        if type(order) ~= "table" or #order == 0 then return {} end
        local cfg = zen_plugin and zen_plugin.config and zen_plugin.config.reader_top_status_bar
        local use_color = type(cfg) == "table" and cfg.colored == true
        local texts = {}
        for _i, key in ipairs(order) do
            local fn = item_fetchers[key]
            if fn then
                local icon, label, color, force_color = fn(doc_ctx)
                if icon ~= nil then
                    local text = label and (icon .. label) or icon
                    local entry = {
                        key = key,
                        text = text,
                        icon = icon,
                        label = label,
                        color = color and (use_color or force_color) and color or nil,
                    }
                    if key == "pin" then
                        entry.file, entry.text = icon, ""
                        entry.size = Screen:scaleBySize((cfg and cfg.font_size or 14) + 2)
                    elseif key == "battery" or key == "battery_icon" then
                        entry.battery = true
                    end
                    table.insert(texts, entry)
                end
            end
        end
        return texts
    end

    ctx.getPageInfo, ctx.getProgressRatio, ctx.collectItemTexts = getPageInfo, getProgressRatio, collectItemTexts
end
