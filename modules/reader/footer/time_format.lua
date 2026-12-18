local function apply_reader_footer_time_format()
    --[[
        Displays "time to chapter/book end" in the selected Zen format.
        Patches ReaderFooter.textGeneratorMap.chapter_time_to_read and book_time_to_read.
    --]]

    local ReaderFooter = require("apps/reader/modules/readerfooter")
    local _ = require("gettext")
    local T = require("ffi/util").template

    local orig_generators = {
        chapter_time_to_read = ReaderFooter.textGeneratorMap.chapter_time_to_read,
        book_time_to_read = ReaderFooter.textGeneratorMap.book_time_to_read,
    }

    -- Capture at apply time (while __ZEN_UI_PLUGIN is set); fall back to
    -- re-reading the global for late callers (same pattern as reader/status_bar.lua).
    local zen_plugin = rawget(_G, "__ZEN_UI_PLUGIN")

    -- Book time is opt-in: stock KOReader output until a Zen format is picked.
    local function get_time_format(key)
        local plugin = zen_plugin or rawget(_G, "__ZEN_UI_PLUGIN")
        local rf_config = plugin and plugin.config and plugin.config.reader_footer
        local fallback = key == "book_time_format" and "koreader" or "number"
        if type(rf_config) ~= "table" then return fallback end
        local format = rf_config[key]
        if format == "full" or format == "compact" or format == "number"
                or format == "koreader" then
            return format
        end
        if key == "chapter_time_format" and rf_config.verbose_chapter_time == true then
            return "full"
        end
        return fallback
    end

    local function format_short_duration(total_minutes)
        if total_minutes < 1 then return T(_("< %1m"), 1) end
        local hours = math.floor(total_minutes / 60)
        local minutes = total_minutes % 60
        if hours == 0 then return T(_("%1m"), minutes) end
        if minutes == 0 then return T(_("%1h"), hours) end
        return T(_("%1h %2m"), hours, minutes)
    end

    -- Leading hair-space (\u{200A}) separates from the preceding item without doubling
    -- the separator gap; nbsp (\u{00A0}) survives compact mode's gsub("%s", ...) in
    -- genAllFooterText, keeping the true width for dynamic filler layout.
    local hair = "\u{200A}"
    local nbsp = "\u{00A0}"

    local renderers = {
        chapter_time_to_read = {
            format_key = "chapter_time_format",
            pages_left = function(footer)
                return footer.ui.toc:getChapterPagesLeft(footer.pageno, true)
                    or footer.ui.document:getTotalPagesLeft(footer.pageno)
            end,
            full = function(total_minutes)
                local minutes = total_minutes < 1 and "< 1" or tostring(total_minutes)
                return T(_("%1 min left in chapter"), minutes)
            end,
            compact = function(total_minutes)
                local minutes = total_minutes < 1 and "< 1" or tostring(total_minutes)
                return T(_("%1 min left"), minutes)
            end,
        },
        book_time_to_read = {
            format_key = "book_time_format",
            pages_left = function(footer)
                return footer.ui.document:getTotalPagesLeft(footer.pageno)
            end,
            full = function(total_minutes)
                return T(_("%1 left in book"), format_short_duration(total_minutes))
            end,
            compact = function(total_minutes)
                return T(_("%1 left"), format_short_duration(total_minutes))
            end,
        },
    }

    for name, renderer in pairs(renderers) do
        local orig = orig_generators[name]
        if orig then
            ReaderFooter.textGeneratorMap[name] = function(footer)
                local format = get_time_format(renderer.format_key)
                if format == "koreader" then return orig(footer) end
                local stats = footer.ui.statistics
                -- avg_time > 0 also rules out NaN (NaN > 0 is false in LuaJIT)
                if not (stats and stats.settings and stats.settings.is_enabled
                        and stats.avg_time and stats.avg_time > 0) then
                    return ""
                end
                local left = renderer.pages_left(footer)
                if not left or left <= 0 then return "" end
                if type(stats._zenPagesInStatisticsUnits) == "function" then
                    left = stats:_zenPagesInStatisticsUnits(left)
                end
                local total_minutes = math.floor(left * stats.avg_time / 60)
                if format == "number" then
                    return hair .. format_short_duration(total_minutes)
                end
                return hair .. renderer[format](total_minutes):gsub(" ", nbsp)
            end
        end
    end
end

return { apply = apply_reader_footer_time_format }
