-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Rakuyomi part: opening and closing its library view and chapter list, and the close guard.
return function(M, ctx)
    local _ = require("gettext")
    local is_library_view, close_top_chapter_listing = ctx.is_library_view, ctx.close_top_chapter_listing
    local P = {}

    local is_real_exit_target

    local function append_file_opener_candidate(candidates, label, object)
        if type(object) == "table" and type(object.openChapterListingFromFile) == "function" then
            candidates[#candidates + 1] = {
                label = label,
                object = object,
            }
        end
    end

    local function append_file_opener_candidates(candidates, label, object)
        append_file_opener_candidate(candidates, label .. " method", object)
    end

    function P.openLibraryView(options)
        local fm = ctx.FileManager and ctx.FileManager.instance
        local rakuyomi = fm and fm.rakuyomi
        if rakuyomi then
            options = options or { hideTopClose = true }
            rakuyomi:openLibraryView(options)
            if options.forceLibraryView == true then
                close_top_chapter_listing()
                ctx.UIManager:nextTick(close_top_chapter_listing)
            end
            return true
        end

        local InfoMessage = require("ui/widget/infomessage")
        ctx.UIManager:show(InfoMessage:new{
            text = _("Rakuyomi plugin is not installed."),
        })
        return false
    end

    function P.openChapterListingFromFile(filepath, hide_top_close)
        if type(filepath) ~= "string" or filepath == "" then
            ctx.logger.warn("rakuyomi return: invalid chapter-list file")
            return false
        end

        local candidates = {}
        append_file_opener_candidates(candidates, "global RakuyomiShared", rawget(_G, "RakuyomiShared"))
        append_file_opener_candidates(candidates, "package.loaded RakuyomiShared", package.loaded.RakuyomiShared)

        local ok_shared, RakuyomiShared = pcall(require, "RakuyomiShared")
        if ok_shared then
            append_file_opener_candidates(candidates, "require RakuyomiShared", RakuyomiShared)
        end

        local fm = ctx.FileManager and ctx.FileManager.instance
        local rakuyomi = fm and fm.rakuyomi
        append_file_opener_candidates(candidates, "FileManager.rakuyomi", rakuyomi)
        append_file_opener_candidates(candidates, "FileManager.rakuyomi.shared", rakuyomi and rakuyomi.shared)
        append_file_opener_candidates(
            candidates,
            "FileManager.rakuyomi.RakuyomiShared",
            rakuyomi and rakuyomi.RakuyomiShared)

        for _i, candidate in ipairs(candidates) do
            local ok_open, opened = pcall(
                candidate.object.openChapterListingFromFile,
                candidate.object,
                filepath,
                hide_top_close)
            if ok_open and opened == true then
                return true
            elseif not ok_open then
                ctx.logger.warn(
                    "rakuyomi return: openChapterListingFromFile failed:",
                    candidate.label,
                    tostring(opened))
            end
        end

        return false
    end

    function P.closeLibraryView(widget)
        if not (is_library_view(widget) and type(widget.onClose) == "function") then
            return false
        end
        if widget._zen_rakuyomi_onclose_running then
            return false
        end
        widget._zen_rakuyomi_onclose_running = true
        local ok, err = pcall(widget.onClose, widget)
        widget._zen_rakuyomi_onclose_running = nil
        if not ok then error(err) end
        return true
    end

    local function isTransientCover(widget, library_view)
        if not widget or widget == library_view then return true end
        if widget.show_parent == library_view then return true end
        local fm = ctx.FileManager.instance
        local fm_menu = fm and fm.menu
        if fm_menu and (widget == fm_menu or widget == fm_menu.menu_container) then
            return true
        end
        return widget.is_popout == true
    end

    local function closeCoveredLibraryView()
        local stack = ctx.UIManager._window_stack
        if type(stack) ~= "table" then return end
        local library_view, library_index
        for i = #stack, 1, -1 do
            local widget = stack[i] and stack[i].widget
            if is_library_view(widget) then
                library_view = widget
                library_index = i
                break
            end
        end
        if not library_view or library_index == #stack then return end
        local top_widget = stack[#stack] and stack[#stack].widget
        if isTransientCover(top_widget, library_view) then
            return
        end
        if type(is_real_exit_target) == "function" and is_real_exit_target(top_widget) then
            M.closeLibraryView(library_view)
        end
    end

    local function isTopWidget(widget)
        local stack = ctx.UIManager._window_stack
        return type(stack) == "table" and stack[#stack] and stack[#stack].widget == widget
    end

    local function scheduleStackCleanup()
        if ctx.UIManager._zen_rakuyomi_stack_cleanup_pending then return end
        ctx.UIManager._zen_rakuyomi_stack_cleanup_pending = true
        ctx.UIManager:nextTick(function()
            ctx.UIManager._zen_rakuyomi_stack_cleanup_pending = nil
            closeCoveredLibraryView()
        end)
    end

    function P.installCloseGuard(exit_target_predicate)
        if type(exit_target_predicate) == "function" then
            is_real_exit_target = exit_target_predicate
        end
        if ctx.UIManager._zen_rakuyomi_close_guard_patched then return end
        ctx.UIManager._zen_rakuyomi_close_guard_patched = true
        local orig_show = ctx.UIManager.show
        ctx.UIManager.show = function(self, ...)
            local result = orig_show(self, ...)
            scheduleStackCleanup()
            return result
        end
        local orig_close = ctx.UIManager.close
        ctx.UIManager.close = function(self, widget, ...)
            if is_library_view(widget)
                    and not widget._zen_rakuyomi_onclose_running
                    and type(widget.onClose) == "function" then
                if not isTopWidget(widget) then
                    local result = orig_close(self, widget, ...)
                    scheduleStackCleanup()
                    return result
                end
                return M.closeLibraryView(widget)
            end
            local result = orig_close(self, widget, ...)
            scheduleStackCleanup()
            return result
        end
    end

    return P
end
