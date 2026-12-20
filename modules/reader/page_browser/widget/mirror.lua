-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Bidi mirror ownership while overlays open over an RTL page browser.
return function(ctx)
    local UIManager = require("ui/uimanager")
    local BD = require("ui/bidi")
    local PageBrowserWidget = ctx.PageBrowserWidget

    -- Bidi isolation: the native browser's Bidi.invert() for an RTL book mirrors the whole UI, so overlays drop
    -- the mirror and the browser restores it when next painted on top. No re-invert on close: the reader may be gone.
    local ui_mirror_suspended = false
    local active_pbw

    local function ui_topmost_widget()
        local stack = UIManager._window_stack
        local entry = stack and stack[#stack]
        return entry and entry.widget
    end

    -- True when *we* are the ones keeping the UI mirrored, i.e. the page browser's init inverted it.
    local function mirror_owned()
        return active_pbw and active_pbw._zen_ui_mirror_owned
    end

    local function suspend_ui_mirror()
        if mirror_owned() and not ui_mirror_suspended then
            BD.resetInvert()
            ui_mirror_suspended = true
        end
    end

    -- The pull-down panel is built (and caches its offsets) in TouchMenu:init, i.e. before
    -- UIManager:show, so dropping the mirror at show time is too late for it. Hook it lazily:
    -- requiring touchmenu while the plugin is being loaded can hit a circular require.
    local touchmenu_hooked = false
    local function hook_touchmenu()
        if touchmenu_hooked then return end
        touchmenu_hooked = true
        local ok, TouchMenu = pcall(require, "ui/widget/touchmenu")
        if not ok or type(TouchMenu) ~= "table" or type(TouchMenu.init) ~= "function" then return end
        local tm_init = TouchMenu.init
        TouchMenu.init = function(self, ...)
            suspend_ui_mirror()
            return tm_init(self, ...)
        end
    end

    -- While an overlay is open the mirror is dropped, but the page browser may still be asked to
    -- lay itself out (a dialog's callback calls update() before the deferred restore). Run those
    -- passes with the mirror the layout was built for, then put the suspended state back.
    local function with_owned_mirror(fn)
        local pbw = active_pbw
        if not (pbw and pbw._zen_ui_mirror_owned and ui_mirror_suspended) then
            return fn()
        end
        BD.invert()
        local ok, result = pcall(fn)
        BD.resetInvert()
        if not ok then error(result) end
        return result
    end

    for _i, name in ipairs({ "update", "updateLayout" }) do
        local orig = PageBrowserWidget[name]
        if type(orig) == "function" then
            PageBrowserWidget[name] = function(self, ...)
                local args, n = { ... }, select("#", ...)
                return with_owned_mirror(function() return orig(self, unpack(args, 1, n)) end)
            end
        end
    end

    local _zen_ui_show = UIManager.show
    UIManager.show = function(self, widget, ...)
        if widget ~= active_pbw then suspend_ui_mirror() end
        return _zen_ui_show(self, widget, ...)
    end

    local _zen_ui_close = UIManager.close
    UIManager.close = function(self, widget, ...)
        local result = _zen_ui_close(self, widget, ...)
        if widget == active_pbw then
            if mirror_owned() then BD.resetInvert() end
            active_pbw = nil
            ui_mirror_suspended = false
        elseif ui_mirror_suspended and active_pbw then
            -- Give whatever the overlay was opening a chance to stack up first (a panel closes
            -- right before its settings page is shown). Only then restore, and repaint the page
            -- browser in full: a partial refresh leaves its right side blank.
            local pbw = active_pbw
            UIManager:nextTick(function()
                if ui_mirror_suspended and active_pbw == pbw and ui_topmost_widget() == pbw then
                    BD.invert()
                    ui_mirror_suspended = false
                    UIManager:setDirty(pbw, "ui")
                end
            end)
        end
        return result
    end

    local _orig_paintTo = PageBrowserWidget.paintTo
    PageBrowserWidget.paintTo = function(self, bb, x, y)
        if ui_mirror_suspended and active_pbw == self and self._zen_ui_mirror_owned
            and ui_topmost_widget() == self then
            BD.invert()
            ui_mirror_suspended = false
        end
        return _orig_paintTo(self, bb, x, y)
    end

    -- init and onClose hand the active browser over; the state stays here.
    function ctx.mirror_attach(pbw) active_pbw = pbw end
    function ctx.mirror_detach(pbw)
        if active_pbw == pbw then
            active_pbw = nil
            ui_mirror_suspended = false
        end
    end
    ctx.hook_touchmenu = hook_touchmenu
end
