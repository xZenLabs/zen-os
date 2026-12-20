-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Putting the bar under the file browser, with key and hold handling.
return function(ctx)
    local Device = require("device")
    local FileManager = require("apps/filemanager/filemanager")
    local UIManager = require("ui/uimanager")
    local VerticalGroup = require("ui/widget/verticalgroup")
    local Screen = require("device").screen
    local createNavBar, getVisibleTabs = ctx.createNavBar, ctx.getVisibleTabs
    local resizeFileChooser, runTabCallback = ctx.resizeFileChooser, ctx.runTabCallback
    local setActiveTab, setSelectedWidgetFocus = ctx.setActiveTab, ctx.setSelectedWidgetFocus
    local shouldTrackActiveTab = ctx.shouldTrackActiveTab

    ctx.injectNavbar = function(fm)
        local fm_ui = fm[1]            -- FrameContainer wrapping file_chooser
        if not fm_ui then return end

        -- Another plugin (e.g. SimpleUI) may have wrapped fm[1] during orig_setupLayout,
        -- displacing the FrameContainer one level deeper. Use fm.file_chooser as an anchor
        -- to find the correct container before injecting.
        local real_fc = fm.file_chooser
        if real_fc and fm_ui[1] then
            local child1 = fm_ui[1]
            -- child1 should be real_fc (not injected) or VG{real_fc,...} (already injected).
            -- If neither, fm[1] was wrapped; check one level deeper.
            if child1 ~= real_fc and not (child1[1] and child1[1] == real_fc) then
                if child1[1] == real_fc or (child1[1] and child1[1][1] == real_fc) then
                    fm_ui = child1
                end
            end
        end

        local file_chooser
        if fm._navbar_injected then
            -- Already injected: fm_ui[1] is VerticalGroup{file_chooser, navbar}
            local maybe_group = fm_ui[1]
            if type(maybe_group) == "table" and maybe_group[1] then
                file_chooser = maybe_group[1]
            else
                -- Guard against stale state after toggling feature off.
                file_chooser = maybe_group
            end
        else
            file_chooser = real_fc or fm_ui[1]
        end
        if not file_chooser then return end

        local navbar = createNavBar()
        if not navbar then
            fm_ui[1] = file_chooser
            fm._navbar_injected = false
            resizeFileChooser(file_chooser, Screen:getHeight())
            return
        end

        fm._navbar_injected = true

        -- Update FileChooser height to account for (potentially changed) navbar height
        local navbar_h = navbar:getSize().h
        local new_height = Screen:getHeight() - navbar_h
        resizeFileChooser(file_chooser, new_height)

    -- Patch key navigation onto file_chooser instance (once per lifetime).
    -- Left/Right: drop/cycle navbar focus. Down from last item: drop to navbar.
    -- Press (held): context menu. Press (tap) / Return: activate.
    -- Up/Down/Back from navbar: return to file list. PgFwd/PgBack: page turns.
    if Device:hasKeys() and not file_chooser._zen_navbar_key_patched then
        file_chooser._zen_navbar_key_patched = true
        local cls_kp = file_chooser.onKeyPress
        local cls_kr = file_chooser.onKeyRelease
        local cls_ms = file_chooser.onMenuSelect
        local cls_press = file_chooser.onPress
        local HOLD_DELAY = 0.4
        local _press_hold_fn = nil   -- scheduled hold callback (nil = not pending)
        local _press_ctx = nil       -- "navbar" or "filelist" when hold pending
        local _back_btn_focused = false  -- status bar back chevron has keyboard focus

        local function repaintStatusBar()
            local fm2 = FileManager.instance
            if fm2 then
                fm2._zen_back_btn_focused = _back_btn_focused
                if fm2._updateStatusBar then fm2:_updateStatusBar() end
                UIManager:setDirty(fm2, "ui")
            end
        end

        local function repaintNavbar()
            local fm2 = FileManager.instance
            if fm2 then ctx.injectNavbar(fm2); UIManager:setDirty(fm2, "ui") end
        end

        -- Activate the currently focused navbar tab (tap behaviour).
        local function activateNavbarTab()
            local vis_tabs = getVisibleTabs()
            local idx = ctx.navbar_focused_idx
            ctx.navbar_focused_idx = nil
            local tab = vis_tabs and vis_tabs[idx]
            if not tab then return end
            local tid = tab.id
            local track = shouldTrackActiveTab(tid)
            if track and tid ~= ctx.active_tab then
                setActiveTab(tid)
            end
            runTabCallback(tid)
        end

        -- Focus the navbar at the active tab, starting from the given key direction.
        local function focusNavbar(direction, vis_tabs)
            _back_btn_focused = false  -- mutually exclusive with navbar focus
            setSelectedWidgetFocus(file_chooser, false)
            local n = #vis_tabs
            ctx.navbar_focused_idx = 1
            for i, tab in ipairs(vis_tabs) do
                if tab.id == ctx.active_tab then ctx.navbar_focused_idx = i; break end
            end
            if direction == "Right" then
                ctx.navbar_focused_idx = (ctx.navbar_focused_idx % n) + 1
            end
        end

        -- Cancel any pending hold timer, returning whether a tap should fire.
        local function cancelHold()
            if _press_hold_fn then
                UIManager:unschedule(_press_hold_fn)
                _press_hold_fn = nil
                local press = _press_ctx
                _press_ctx = nil
                return press  -- "navbar" or "filelist"
            end
            return nil
        end

        -- Show context menu for current directory (navbar hold = blank-space context).
        local function showCurrentDirMenu(fc)
            local item = {
                path = fc.path,
                is_file = false,
                is_go_up = false,
                text = fc.path:match("([^/]+)/?$") or fc.path,
            }
            fc:showFileDialog(item)
        end

        file_chooser.onKeyPress = function(fc, key)
            local vis_tabs = getVisibleTabs()
            local n = #vis_tabs
            if n > 0 then
                if ctx.navbar_focused_idx then
                    -- Navbar focused.
                    if key == "Left" then
                        ctx.navbar_focused_idx = ((ctx.navbar_focused_idx - 2) % n) + 1
                        repaintNavbar(); return true
                    elseif key == "Right" then
                        ctx.navbar_focused_idx = (ctx.navbar_focused_idx % n) + 1
                        repaintNavbar(); return true
                    elseif key == "Press" then
                        -- Hold = current-dir context menu; tap = activate tab.
                        _press_ctx = "navbar"
                        _press_hold_fn = function()
                            _press_hold_fn = nil; _press_ctx = nil
                            showCurrentDirMenu(fc)
                        end
                        UIManager:scheduleIn(HOLD_DELAY, _press_hold_fn)
                        return true
                    elseif key == "Return" then
                        -- Physical keyboard Enter = immediate activate.
                        activateNavbarTab(); return true
                    elseif key == "Back" then
                        ctx.navbar_focused_idx = nil
                        setSelectedWidgetFocus(fc, true)
                        repaintNavbar(); return true
                    end
                else
                    -- Back button focused.
                    -- "Back" event is handled via file_chooser.onBack below.
                    -- Only handle keyboard Enter / D-pad OK here.
                    if _back_btn_focused then
                        if key == "Return" or key == "Press" then
                            local fm2 = FileManager.instance
                            local back_zone = fm2 and fm2._zen_back_tap_zone
                            if back_zone and back_zone.callback then
                                back_zone.callback()
                            end
                            _back_btn_focused = false
                            repaintStatusBar()
                        else
                            _back_btn_focused = false
                            setSelectedWidgetFocus(fc, true)
                            repaintStatusBar()
                        end
                        return true
                    end
                    -- Left (or Right on full D-pad) → focus navbar.
                    local goes_to_nav = key == "Left"
                        or (key == "Right" and not Device:hasFewKeys())
                    if goes_to_nav then
                        focusNavbar(key, vis_tabs)
                        repaintNavbar(); return true
                    end
                    -- Press: hold = file context menu, tap = open (handled on release).
                    if key == "Press" then
                        _press_ctx = "filelist"
                        _press_hold_fn = function()
                            _press_hold_fn = nil; _press_ctx = nil
                            fc:sendHoldEventToFocusedWidget()
                        end
                        UIManager:scheduleIn(HOLD_DELAY, _press_hold_fn)
                        return true  -- don't open file on key-down; wait for release
                    end
                end
            end
            return cls_kp(fc, key)
        end

        file_chooser.onKeyRelease = function(fc, key)
            if key == "Press" then
                local press = cancelHold()
                if press == "navbar" then
                    activateNavbarTab(); return true
                elseif press == "filelist" then
                    -- Tap: pass Press to the class handler to open/select the item.
                    cls_kp(fc, key); return true
                end
                -- Hold already fired (fn was nil) — nothing to do.
                return true
            end
            return cls_kr and cls_kr(fc, key)
        end

        -- On non-touch, key-only devices (e.g Kindle 4 NT), Enter may be
        -- delivered as the menu selection event for the still-selected book.
        -- When our virtual navbar has focus, consume that path and activate the
        -- focused tab instead, so the list's retained selection is not opened.
        file_chooser.onMenuSelect = function(fc, item)
            if ctx.navbar_focused_idx then
                activateNavbarTab(); return true
            end
            return cls_ms and cls_ms(fc, item)
        end

        file_chooser.onPress = function(fc)
            if ctx.navbar_focused_idx then
                activateNavbarTab(); return true
            end
            return cls_press and cls_press(fc)
        end

        -- All d-pad moves dispatch as FocusMove events (args={dx,dy}), not onKeyPress.
        -- Patch onFocusMove to handle navbar focus cycling and last-row→navbar.
        local cls_fm = file_chooser.onFocusMove
        file_chooser.onFocusMove = function(fc, args)
            local dx = args and args[1] or 0
            local dy = args and args[2] or 0
            local vis_tabs = getVisibleTabs()
            local n = #vis_tabs
            if n > 0 then
                if ctx.navbar_focused_idx then
                    if dy == -1 then
                        -- Up from navbar → return to file list
                        ctx.navbar_focused_idx = nil
                        setSelectedWidgetFocus(fc, true)
                        repaintNavbar(); return true
                    elseif dx == -1 then
                        ctx.navbar_focused_idx = ((ctx.navbar_focused_idx - 2) % n) + 1
                        repaintNavbar(); return true
                    elseif dx == 1 then
                        ctx.navbar_focused_idx = (ctx.navbar_focused_idx % n) + 1
                        repaintNavbar(); return true
                    end
                    return true  -- consume any other move while navbar focused
                end
                if _back_btn_focused then
                    -- Any d-pad move while back button focused: unfocus and consume.
                    _back_btn_focused = false
                    setSelectedWidgetFocus(fc, true)
                    repaintStatusBar(); return true
                end
                if dy == 1 and fc.selected and fc.layout
                        and not fc.layout[fc.selected.y + 1] then
                    -- Down on last row → focus navbar
                    focusNavbar("Down", vis_tabs)
                    repaintNavbar(); return true
                end
                -- Up from first layout row → focus status bar back chevron.
                if dy == -1 and fc.selected and fc.layout
                        and not fc.layout[fc.selected.y - 1] then
                    local fm2 = FileManager.instance
                    local back_zone = fm2 and fm2._zen_back_tap_zone
                    if back_zone and back_zone.callback then
                        _back_btn_focused = true
                        setSelectedWidgetFocus(fc, false)
                        repaintStatusBar(); return true
                    end
                end
            end
            return cls_fm and cls_fm(fc, args)
        end

        -- Override onBack (the event fired by key_events.Back regardless of
        -- the physical key name or device Back-group mapping).
        local cls_ob = file_chooser.onBack
        file_chooser.onBack = function(fc)
            if _back_btn_focused then
                -- Back confirms the focused back-button chevron.
                local fm2 = FileManager.instance
                local back_zone = fm2 and fm2._zen_back_tap_zone
                if back_zone and back_zone.callback then back_zone.callback() end
                _back_btn_focused = false
                repaintStatusBar(); return true
            end
            if ctx.navbar_focused_idx then
                -- Back unfocuses the navbar row.
                ctx.navbar_focused_idx = nil
                setSelectedWidgetFocus(fc, true)
                repaintNavbar(); return true
            end
            -- Navigate to parent folder via zen back zone.
            local fm2 = FileManager.instance
            local back_zone = fm2 and fm2._zen_back_tap_zone
            if back_zone and back_zone.callback then
                back_zone.callback(); return true
            end
            return cls_ob and cls_ob(fc)
        end
    end

        fm_ui[1] = VerticalGroup:new{
            file_chooser,
            navbar,
        }
        if fm_ui.resetLayout then fm_ui:resetLayout() end
    end
end
